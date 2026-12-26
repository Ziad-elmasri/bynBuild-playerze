import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'core.dart';
import 'theme.dart';
import 'together.dart' show CodeScanPage;
import 'ui.dart';

String _size(int bytes) {
  if (bytes >= 1 << 30) return '${(bytes / (1 << 30)).toStringAsFixed(2)} GB';
  if (bytes >= 1 << 20) return '${(bytes / (1 << 20)).toStringAsFixed(1)} MB';
  return '${(bytes / 1024).toStringAsFixed(0)} KB';
}

String _mime(String name) {
  final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
  const video = {
    'mp4': 'video/mp4', 'mkv': 'video/x-matroska', 'webm': 'video/webm', '3gp': 'video/3gpp',
    'mov': 'video/quicktime', 'avi': 'video/x-msvideo', 'ts': 'video/mp2t', 'm4v': 'video/mp4',
  };
  const audio = {
    'mp3': 'audio/mpeg', 'm4a': 'audio/mp4', 'aac': 'audio/aac', 'ogg': 'audio/ogg', 'opus': 'audio/ogg',
    'wav': 'audio/x-wav', 'flac': 'audio/flac', 'amr': 'audio/amr',
  };
  return video[ext] ?? audio[ext] ?? 'application/octet-stream';
}

/// A scrolling list of files with check boxes and a search box.
class _Picker extends StatefulWidget {
  const _Picker({required this.items, required this.chosen, required this.onChanged});
  final List<Item> items;
  final Set<String> chosen;
  final VoidCallback onChanged;
  @override
  State<_Picker> createState() => _PickerState();
}

class _PickerState extends State<_Picker> {
  String query = '';

  @override
  Widget build(BuildContext context) {
    final q = query.trim().toLowerCase();
    final shown = q.isEmpty
        ? widget.items
        : widget.items.where((i) => '${i.name} ${i.singer} ${i.fileName}'.toLowerCase().contains(q)).toList();
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
        child: Row(children: [
          Expanded(
            child: TextField(
              decoration: InputDecoration(
                isDense: true,
                prefixIcon: const Icon(Icons.search_rounded),
                hintText: t('بحث', 'Search'),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(30)),
              ),
              onChanged: (v) => setState(() => query = v),
            ),
          ),
          const SizedBox(width: 8),
          IconButton.filledTonal(
            tooltip: t('تحديد الكل / إلغاء', 'Select all / none'),
            onPressed: () {
              final all = shown.every((i) => widget.chosen.contains(i.path));
              for (final i in shown) {
                all ? widget.chosen.remove(i.path) : widget.chosen.add(i.path);
              }
              widget.onChanged();
              setState(() {});
            },
            icon: const Icon(Icons.done_all_rounded),
          ),
        ]),
      ),
      Expanded(
        child: ListView.builder(
          itemCount: shown.length,
          itemExtent: 64,
          itemBuilder: (_, n) {
            final i = shown[n];
            final on = widget.chosen.contains(i.path);
            return ListTile(
              dense: true,
              leading: Art(i, size: 44, radius: 10),
              title: Name(i.name),
              subtitle: Text('${i.subtitle}  •  ${_size(i.size)}', maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: Checkbox(
                value: on,
                onChanged: (_) {
                  on ? widget.chosen.remove(i.path) : widget.chosen.add(i.path);
                  widget.onChanged();
                  setState(() {});
                },
              ),
              onTap: () {
                on ? widget.chosen.remove(i.path) : widget.chosen.add(i.path);
                widget.onChanged();
                setState(() {});
              },
            );
          },
        ),
      ),
    ]);
  }
}

Widget _shell(BuildContext context, String title, Widget body, {List<Widget> actions = const []}) => Scaffold(
      body: Backdrop(
        child: SafeArea(
          child: Column(children: [
            AppBar(primary: false, title: Text(title), actions: actions),
            Expanded(child: body),
          ]),
        ),
      ),
    );

// ---------------------------------------------------------------------------------------------
// Video to audio
// ---------------------------------------------------------------------------------------------

/// Takes the sound out of videos. The sound is copied as it is, so it takes a moment however big the video is.
class ConvertPage extends StatefulWidget {
  const ConvertPage({super.key});
  @override
  State<ConvertPage> createState() => _ConvertPageState();
}

class _ConvertPageState extends State<ConvertPage> {
  final chosen = <String>{};
  bool busy = false;
  int done = 0, failed = 0, total = 0;
  String current = '';
  bool mp3 = store.get('convMp3', false);
  int kbps = store.get('convKbps', 192);

  Future<void> _run() async {
    final items = [for (final i in lib.videos) if (chosen.contains(i.path)) i];
    if (items.isEmpty) return;
    setState(() {
      busy = true;
      done = 0;
      failed = 0;
      total = items.length;
    });
    for (final i in items) {
      if (!mounted) return;
      setState(() => current = i.name);
      try {
        await native.invokeMethod<String>('audioOf', {'path': i.path, 'name': i.name, 'mp3': mp3, 'kbps': kbps});
        done++;
      } on PlatformException catch (e) {
        failed++;
        debugPrint('convert: ${e.message}');
      }
      if (mounted) setState(() {});
    }
    chosen.clear();
    await lib.load();
    if (!mounted) return;
    setState(() => busy = false);
    toast(failed == 0
        ? t('تم تحويل $done، وهي في مجلد Music/Playerze', 'Converted $done, saved in Music/Playerze')
        : t('تم $done وفشل $failed', 'Done $done, failed $failed'));
  }

  @override
  Widget build(BuildContext context) {
    final videos = lib.videos;
    return _shell(
      context,
      t('تحويل الفيديو إلى صوت', 'Video to audio'),
      Column(children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            ChoiceChip(
              label: const Text('M4A'),
              selected: !mp3,
              onSelected: busy ? null : (_) => setState(() {
                    mp3 = false;
                    store.set('convMp3', false);
                  }),
            ),
            ChoiceChip(
              label: const Text('MP3'),
              selected: mp3,
              onSelected: busy ? null : (_) => setState(() {
                    mp3 = true;
                    store.set('convMp3', true);
                  }),
            ),
            if (mp3)
              for (final k in [128, 192, 256, 320])
                ChoiceChip(
                  label: Text('$k'),
                  selected: kbps == k,
                  onSelected: busy ? null : (_) => setState(() {
                        kbps = k;
                        store.set('convKbps', k);
                      }),
                ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Text(
            mp3
                ? t('MP3: يفكّ الصوت ويضغطه من جديد، فهو أبطأ شوية وفيه فقد جودة بسيط، لكنه يعمل على أي جهاز.',
                    'MP3: decodes and compresses the sound again, so it is a little slower with a slight quality loss, but plays on any device.')
                : t('يأخذ الصوت من الفيديو كما هو بلا إعادة ضغط، فيكون سريعاً جداً مهما كبر الفيديو. الناتج M4A بدون فقد جودة.',
                    'M4A: copies the sound out of the video without re-encoding, so it is very fast and loses no quality.'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        Expanded(
          child: videos.isEmpty
              ? Center(child: Text(t('لا توجد فيديوهات', 'No videos')))
              : _Picker(items: videos, chosen: chosen, onChanged: () => setState(() {})),
        ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: busy
              ? Column(mainAxisSize: MainAxisSize.min, children: [
                  LinearProgressIndicator(value: total == 0 ? null : (done + failed) / total),
                  const SizedBox(height: 6),
                  Text('${done + failed}/$total  •  $current', maxLines: 1, overflow: TextOverflow.ellipsis),
                ])
              : SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: chosen.isEmpty ? null : _run,
                    icon: const Icon(Icons.audiotrack_rounded),
                    label: Text(t('تحويل ${chosen.length}', 'Convert ${chosen.length}')),
                  ),
                ),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------------------------
// Fast file transfer on the local network
// ---------------------------------------------------------------------------------------------

const _transferPort = 48600;

Future<List<String>> _localAddresses() async {
  final out = <String>[];
  try {
    final all = await NetworkInterface.list(type: InternetAddressType.IPv4);
    // The hotspot and Wi-Fi first.
    all.sort((a, b) {
      int rank(String n) => RegExp(r'wlan|ap|swlan|wifi', caseSensitive: false).hasMatch(n) ? 0 : 1;
      return rank(a.name).compareTo(rank(b.name));
    });
    for (final i in all) {
      for (final a in i.addresses) {
        if (!a.isLoopback) out.add(a.address);
      }
    }
  } catch (_) {}
  return out;
}

/// Shares chosen files over the local network (Wi-Fi or hotspot): no mobile data is used.
class _Sender extends ChangeNotifier {
  HttpServer? _server;
  List<Item> items = [];
  final token = (Random.secure().nextInt(1 << 30) + (1 << 30)).toRadixString(36);
  List<String> addresses = [];
  int sentBytes = 0;
  bool running = false;

  Future<bool> start(List<Item> chosen, {List<String>? fixed}) async {
    items = chosen;
    try {
      _server = await HttpServer.bind(InternetAddress.anyIPv4, _transferPort, shared: true);
    } catch (_) {
      return false;
    }
    _server!.autoCompress = false;
    addresses = fixed ?? await _localAddresses();
    running = true;
    _server!.listen(_handle, onError: (Object _) {});
    notifyListeners();
    return true;
  }

  Future<void> _handle(HttpRequest req) async {
    try {
      final parts = req.uri.pathSegments;
      if (parts.isEmpty || parts.first != token) {
        req.response.statusCode = HttpStatus.forbidden;
        await req.response.close();
        return;
      }
      if (parts.length == 2 && parts[1] == 'list') {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode([
          for (final i in items) {'name': i.fileName, 'size': i.size, 'mime': _mime(i.fileName)}
        ]));
        await req.response.close();
      } else if (parts.length == 3 && parts[1] == 'f') {
        final n = int.tryParse(parts[2]) ?? -1;
        if (n < 0 || n >= items.length) {
          req.response.statusCode = HttpStatus.notFound;
          await req.response.close();
          return;
        }
        final file = File(items[n].path);
        final length = await file.length();
        req.response.headers.contentType = ContentType.binary;
        req.response.contentLength = length;
        await req.response.addStream(file.openRead().map((c) {
          sentBytes += c.length;
          return c;
        }));
        await req.response.close();
        notifyListeners();
      } else {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
      }
    } catch (_) {
      try {
        await req.response.close();
      } catch (_) {}
    }
  }

  Future<void> stop() async {
    running = false;
    try {
      await _server?.close(force: true);
    } catch (_) {}
    _server = null;
  }
}

/// Fetches the files another phone shares.
class _Receiver extends ChangeNotifier {
  bool busy = false;
  String status = '';
  String current = '';
  int fileNo = 0, fileCount = 0;
  int doneBytes = 0, totalBytes = 0;
  double speed = 0;
  bool cancelled = false;
  HttpClient? _client;

  void cancel() {
    cancelled = true;
    _client?.close(force: true);
  }

  /// [code] looks like `token@ip1,ip2`.
  Future<void> fetch(String code) async {
    final at = code.indexOf('@');
    if (at < 1) {
      status = t('الكود غير صحيح', 'Invalid code');
      notifyListeners();
      return;
    }
    final token = code.substring(0, at);
    final rest = code.substring(at + 1).split('|');
    final hosts = rest.first.split(',');
    busy = true;
    cancelled = false;
    status = t('جاري الاتصال...', 'Connecting...');
    doneBytes = totalBytes = fileNo = fileCount = 0;
    notifyListeners();
    final client = HttpClient()
      ..autoUncompress = false
      ..connectionTimeout = const Duration(seconds: 3);
    _client = client;
    final saves = <Future<void>>[];
    try {
      if (rest.length >= 3) {
        status = t('جاري الاتصال بشبكة الهاتف الآخر... وافق على الطلب الذي يظهر', 'Joining the other phone\'s network... accept the prompt');
        notifyListeners();
        final joined = await native.invokeMethod<bool>('directJoin', {'ssid': rest[1], 'pass': rest.sublist(2).join('|')});
        if (joined != true) {
          status = t('تعذّر الاتصال بـ Wi-Fi Direct. اسمح بالأذونات وأعد المحاولة', 'Could not join Wi-Fi Direct. Allow the permissions and try again');
          return;
        }
      }
      String? base;
      List<dynamic>? list;
      for (final h in hosts) {
        try {
          final req = await client.getUrl(Uri.parse('http://$h:$_transferPort/$token/list'));
          final res = await req.close().timeout(const Duration(seconds: 4));
          if (res.statusCode == 200) {
            list = jsonDecode(await utf8.decodeStream(res)) as List<dynamic>;
            base = 'http://$h:$_transferPort/$token';
            break;
          }
          await res.drain<void>();
        } catch (_) {}
      }
      if (list == null || base == null) {
        status = t('تعذّر الاتصال. تأكد أن الهاتفين على نفس الواي فاي أو الهوت سبوت', 'Could not connect. Both phones must be on the same Wi-Fi or hotspot');
        return;
      }
      fileCount = list.length;
      totalBytes = list.fold<int>(0, (a, e) => a + ((e as Map)['size'] as num).toInt());
      notifyListeners();
      final started = DateTime.now();
      final dir = Directory('${(await Directory.systemTemp.createTemp('recv')).path}');
      for (var n = 0; n < list.length && !cancelled; n++) {
        final e = list[n] as Map;
        final name = '${e['name']}'.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
        current = name;
        fileNo = n + 1;
        status = t('جاري الاستلام', 'Receiving');
        notifyListeners();
        final req = await client.getUrl(Uri.parse('$base/f/$n'));
        final res = await req.close();
        if (res.statusCode != 200) {
          await res.drain<void>();
          continue;
        }
        final temp = File('${dir.path}/$n.part');
        final sink = temp.openWrite();
        var tick = DateTime.now();
        await for (final chunk in res) {
          if (cancelled) break;
          sink.add(chunk);
          doneBytes += chunk.length;
          final now = DateTime.now();
          if (now.difference(tick).inMilliseconds > 250) {
            tick = now;
            speed = doneBytes / max(1, now.difference(started).inMilliseconds) * 1000;
            notifyListeners();
          }
        }
        await sink.close();
        if (cancelled) {
          temp.deleteSync();
          break;
        }
        // The copy into the music or gallery folder runs while the next file is already arriving.
        saves.add(native.invokeMethod<String>('saveIncoming', {'path': temp.path, 'name': name, 'mime': '${e['mime']}'}).then((_) {}));
      }
      status = t('جاري الحفظ...', 'Saving...');
      notifyListeners();
      await Future.wait(saves);
      status = cancelled ? t('أُلغي', 'Cancelled') : t('تم الاستلام. الملفات في مجلدات Playerze', 'Done. The files are in the Playerze folders');
      await lib.load();
    } catch (e) {
      status = '${t('انقطع الاتصال', 'Connection lost')}: $e';
    } finally {
      if (rest.length >= 3) {
        try {
          await native.invokeMethod<void>('directStop');
        } catch (_) {}
      }
      busy = false;
      client.close(force: true);
      notifyListeners();
    }
  }
}

class TransferPage extends StatelessWidget {
  const TransferPage({super.key});

  @override
  Widget build(BuildContext context) => _shell(
        context,
        t('نقل الملفات', 'Transfer files'),
        ListView(padding: const EdgeInsets.all(16), children: [
          Text(
            t('انقل الأغاني والفيديوهات بين هاتفين على نفس الواي فاي أو الهوت سبوت، من غير إنترنت ولا بيانات. السرعة حسب سرعة الشبكة.',
                'Move songs and videos between two phones on the same Wi-Fi or hotspot, with no internet or mobile data. Speed depends on the network.'),
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 16),
          _bigButton(context, Icons.north_east_rounded, t('إرسال', 'Send'), Colors.deepOrange,
              () => Navigator.push(context, lightRoute(const _SendPage()))),
          const SizedBox(height: 12),
          _bigButton(context, Icons.south_west_rounded, t('استلام', 'Receive'), Colors.blue,
              () => Navigator.push(context, lightRoute(const _ReceivePage()))),
        ]),
      );

  Widget _bigButton(BuildContext context, IconData icon, String label, Color color, VoidCallback onTap) => Material(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(22),
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 26),
            child: Row(children: [
              Icon(icon, color: color, size: 34),
              const SizedBox(width: 16),
              Expanded(child: Text(label, style: TextStyle(color: color, fontSize: 20, fontWeight: FontWeight.w700))),
              Icon(Icons.chevron_right_rounded, color: color),
            ]),
          ),
        ),
      );
}

class _SendPage extends StatefulWidget {
  const _SendPage();
  @override
  State<_SendPage> createState() => _SendPageState();
}

class _SendPageState extends State<_SendPage> {
  final chosen = <String>{};
  _Sender? sender;
  bool direct = false;
  String ssid = '', pass = '';
  bool starting = false;

  @override
  void dispose() {
    if (direct) native.invokeMethod<void>('directStop').catchError((Object _) {});
    sender?.stop();
    sender?.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final picked = [for (final i in lib.all) if (chosen.contains(i.path)) i];
    setState(() => starting = true);
    final s = _Sender();
    try {
      if (direct) {
        final info = await native.invokeMethod<Map<Object?, Object?>>('directStart');
        if (info == null || info['asked'] != null) {
          toast(t('اسمح بالأذونات ثم اضغط إرسال مرة أخرى', 'Allow the permissions, then tap Send again'));
          return;
        }
        ssid = '${info['ssid']}';
        pass = '${info['pass']}';
      }
      if (!await s.start(picked, fixed: direct ? ['192.168.49.1'] : null)) {
        toast(t('تعذّر بدء الإرسال', 'Could not start sending'));
        return;
      }
      if (!mounted) return;
      setState(() => sender = s);
    } on PlatformException catch (e) {
      toast('${t('تعذّر بدء Wi-Fi Direct', 'Could not start Wi-Fi Direct')}: ${e.message}');
    } finally {
      if (mounted) setState(() => starting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = sender;
    if (s == null) {
      final all = [...lib.songs, ...lib.videos];
      return _shell(
        context,
        t('اختر ما تريد إرساله', 'Choose what to send'),
        Column(children: [
          Expanded(child: _Picker(items: all, chosen: chosen, onChanged: () => setState(() {}))),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
            child: Wrap(spacing: 8, children: [
              ChoiceChip(
                label: Text(t('واي فاي / هوت سبوت', 'Wi-Fi / hotspot')),
                selected: !direct,
                onSelected: (_) => setState(() => direct = false),
              ),
              if (Platform.isAndroid)
                ChoiceChip(
                  label: Text(t('Wi-Fi Direct (بدون راوتر)', 'Wi-Fi Direct (no router)')),
                  selected: direct,
                  onSelected: (_) => setState(() => direct = true),
                ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: chosen.isEmpty || starting ? null : _start,
                icon: const Icon(Icons.qr_code_2_rounded),
                label: Text(t('إرسال ${chosen.length}', 'Send ${chosen.length}')),
              ),
            ),
          ),
        ]),
      );
    }
    final code = '${s.token}@${s.addresses.join(',')}${direct ? '|$ssid|$pass' : ''}';
    return _shell(
      context,
      t('إرسال', 'Send'),
      ListenableBuilder(
        listenable: s,
        builder: (context, _) => ListView(padding: const EdgeInsets.all(16), children: [
          if (s.addresses.isEmpty)
            Text(t('لا توجد شبكة. شغّل الواي فاي أو الهوت سبوت', 'No network. Turn on Wi-Fi or the hotspot'))
          else ...[
            Center(
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18)),
                child: QrImageView(data: 'playerze-files://$code', size: 220),
              ),
            ),
            const SizedBox(height: 12),
            Text(t('على الهاتف الآخر: نقل الملفات ← استلام ← امسح الكود', 'On the other phone: Transfer files → Receive → scan the code'),
                textAlign: TextAlign.center),
            const SizedBox(height: 8),
            Center(
              child: TextButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: code));
                  toast(t('تم نسخ الكود', 'Code copied'));
                },
                icon: const Icon(Icons.copy_rounded, size: 18),
                label: Text(t('نسخ الكود', 'Copy code')),
              ),
            ),
          ],
          const SizedBox(height: 8),
          Text('${s.items.length} ${t('ملف', 'files')}  •  ${_size(s.items.fold<int>(0, (a, i) => a + i.size))}',
              textAlign: TextAlign.center),
          Text('${t('أُرسل', 'Sent')}: ${_size(s.sentBytes)}', textAlign: TextAlign.center),
          const SizedBox(height: 8),
          Text(t('أبقِ هذه الشاشة مفتوحة حتى ينتهي الاستلام.', 'Keep this screen open until the other phone is done.'),
              textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
        ]),
      ),
    );
  }
}

class _ReceivePage extends StatefulWidget {
  const _ReceivePage();
  @override
  State<_ReceivePage> createState() => _ReceivePageState();
}

class _ReceivePageState extends State<_ReceivePage> {
  final receiver = _Receiver();
  final text = TextEditingController();

  @override
  void dispose() {
    receiver.cancel();
    receiver.dispose();
    text.dispose();
    super.dispose();
  }

  Future<void> _scan() async {
    final code = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => CodeScanPage(prefix: 'playerze-files://', title: t('امسح كود المرسل', 'Scan the sender\'s code'))),
    );
    if (code != null) receiver.fetch(code);
  }

  @override
  Widget build(BuildContext context) => _shell(
        context,
        t('استلام', 'Receive'),
        ListenableBuilder(
          listenable: receiver,
          builder: (context, _) {
            final r = receiver;
            return ListView(padding: const EdgeInsets.all(16), children: [
              if (!r.busy) ...[
                FilledButton.icon(
                  onPressed: _scan,
                  icon: const Icon(Icons.qr_code_scanner_rounded),
                  label: Text(t('مسح الكود', 'Scan the code')),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: text,
                  textDirection: TextDirection.ltr,
                  decoration: InputDecoration(
                    labelText: t('أو الصق الكود هنا', 'Or paste the code here'),
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.download_rounded),
                      onPressed: () => r.fetch(text.text.trim()),
                    ),
                  ),
                ),
              ] else ...[
                const SizedBox(height: 12),
                LinearProgressIndicator(value: r.totalBytes == 0 ? null : r.doneBytes / r.totalBytes, minHeight: 8),
                const SizedBox(height: 10),
                Text('${r.fileNo}/${r.fileCount}  •  ${r.current}', maxLines: 2, overflow: TextOverflow.ellipsis),
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: Text('${_size(r.doneBytes)} / ${_size(r.totalBytes)}   •   ${(r.speed / (1 << 20)).toStringAsFixed(1)} MB/s'),
                ),
                const SizedBox(height: 12),
                OutlinedButton(onPressed: r.cancel, child: Text(t('إلغاء', 'Cancel'))),
              ],
              if (r.status.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(r.status),
              ],
            ]);
          },
        ),
      );
}
