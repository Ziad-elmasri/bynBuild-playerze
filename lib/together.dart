import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'core.dart';
import 'theme.dart';
import 'ui.dart';

const _port = 48500;

/// A connection that carries small messages and pieces of a song file.
class _Link {
  _Link(this.socket, {required this.onJson, required this.onChunk, required this.onClosed}) {
    socket.setOption(SocketOption.tcpNoDelay, true);
    socket.listen(_data, onDone: _close, onError: (Object _) => _close(), cancelOnError: true);
  }

  final Socket socket;
  final void Function(Map<String, dynamic>) onJson;
  final void Function(Uint8List) onChunk;
  final void Function(_Link) onClosed;
  Uint8List _pending = Uint8List(0);
  bool closed = false;

  void _data(Uint8List d) {
    if (_pending.isEmpty) {
      _pending = d;
    } else {
      final joined = Uint8List(_pending.length + d.length)
        ..setAll(0, _pending)
        ..setAll(_pending.length, d);
      _pending = joined;
    }
    while (_pending.length >= 5) {
      final len = ByteData.sublistView(_pending, 1, 5).getUint32(0);
      if (_pending.length < 5 + len) break;
      final type = _pending[0];
      final body = Uint8List.fromList(Uint8List.sublistView(_pending, 5, 5 + len));
      _pending = Uint8List.fromList(Uint8List.sublistView(_pending, 5 + len));
      if (type == 1) {
        onJson(jsonDecode(utf8.decode(body)) as Map<String, dynamic>);
      } else {
        onChunk(body);
      }
    }
  }

  void _close() {
    if (closed) return;
    closed = true;
    onClosed(this);
  }

  void _frame(int type, List<int> body) {
    if (closed) return;
    try {
      final header = ByteData(5)
        ..setUint8(0, type)
        ..setUint32(1, body.length);
      socket.add(header.buffer.asUint8List());
      socket.add(body);
    } catch (_) {
      _close();
    }
  }

  void send(Map<String, dynamic> message) => _frame(1, utf8.encode(jsonEncode(message)));

  Future<void> sendFile(File file) async {
    try {
      await for (final chunk in file.openRead()) {
        if (closed) return;
        _frame(2, chunk);
        await socket.flush();
      }
    } catch (_) {
      _close();
    }
  }

  void close() {
    closed = true;
    try {
      socket.destroy();
    } catch (_) {}
  }
}

/// Listening together: one phone hosts, friends join, and everyone hears the same second of the same song.
class Together extends ChangeNotifier {
  /// 0 not in a session, 1 hosting, 2 joined.
  int role = 0;
  String status = '';
  List<String> addresses = [];
  int guests = 0;

  ServerSocket? _server;
  final _links = <_Link>[];
  Timer? _tick;
  StreamSubscription<bool>? _playSub;
  String? _watching;
  int _trackId = 0;

  // Guest side.
  _Link? _host;
  int _offset = 0;
  int _bestRtt = 1 << 30;
  int _want = -1;
  Map<String, dynamic>? _state;
  Item? _playing;
  IOSink? _out;
  File? _incoming;
  int _received = 0, _expected = 0;
  double progress = 0;

  int get adjust => store.get('togetherAdj', 0);

  int get _now => DateTime.now().millisecondsSinceEpoch;

  Directory get _dir => Directory('${store.filesDir}/together');

  Future<List<String>> _findAddresses() async {
    final out = <String>[];
    try {
      for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        for (final a in i.addresses) {
          if (!a.isLoopback) out.add(a.address);
        }
      }
    } catch (_) {}
    return out;
  }

  // ---------- host ----------
  Future<void> host() async {
    if (role != 0) return;
    try {
      _server = await ServerSocket.bind(InternetAddress.anyIPv4, _port, shared: true);
    } catch (e) {
      status = t('تعذّر بدء الجلسة', 'Could not start the session');
      notifyListeners();
      return;
    }
    role = 1;
    guests = 0;
    addresses = await _findAddresses();
    status = t('بانتظار أصدقائك', 'Waiting for your friends');
    _server!.listen((socket) {
      late _Link link;
      link = _Link(socket,
          onJson: (m) => _hostGot(link, m),
          onChunk: (_) {},
          onClosed: (l) {
            _links.remove(l);
            guests = _links.length;
            notifyListeners();
          });
      _links.add(link);
      guests = _links.length;
      notifyListeners();
    });
    pc.addListener(_pcChanged);
    _playSub = pc.player.stream.playing.listen((_) => _sendState());
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => _sendState());
    _watching = null;
    _pcChanged();
    notifyListeners();
  }

  void _pcChanged() {
    final item = pc.current;
    if (role != 1 || item == null || item.path == _watching) return;
    _watching = item.path;
    _trackId++;
    final info = _trackInfo(item);
    for (final l in _links) {
      l.send(info);
    }
  }

  Map<String, dynamic> _trackInfo(Item item) => {
        't': 'track',
        'id': _trackId,
        'name': item.name,
        'file': item.fileName,
        'size': item.size,
        'dur': item.duration,
      };

  void _sendState([_Link? only]) {
    if (role != 1 || pc.current == null) return;
    final message = {
      't': 'state',
      'id': _trackId,
      'playing': pc.player.state.playing,
      'pos': pc.player.state.position.inMilliseconds,
      'at': _now,
    };
    if (only != null) {
      only.send(message);
    } else {
      for (final l in _links) {
        l.send(message);
      }
    }
  }

  Future<void> _hostGot(_Link link, Map<String, dynamic> m) async {
    switch (m['t']) {
      case 'ping':
        link.send({'t': 'pong', 'c': m['c'], 's': _now});
      case 'hello':
        final item = pc.current;
        if (item != null) {
          link.send(_trackInfo(item));
          _sendState(link);
        }
        notifyListeners();
      case 'need':
        final item = pc.current;
        if (item == null || m['id'] != _trackId) return;
        final file = File(item.path);
        if (!await file.exists()) return;
        link.send({'t': 'file', 'id': _trackId, 'size': await file.length()});
        await link.sendFile(file);
        link.send({'t': 'fileEnd', 'id': _trackId});
    }
  }

  // ---------- guest ----------
  /// Tries every address from a scanned code until one answers.
  Future<bool> joinAny(String addresses) async {
    for (final a in addresses.split(',')) {
      if (a.trim().isNotEmpty && await join(a)) return true;
    }
    return false;
  }

  Future<bool> join(String address) async {
    if (role != 0) return false;
    try {
      final socket = await Socket.connect(address.trim(), _port, timeout: const Duration(seconds: 6));
      role = 2;
      status = t('متصل. بانتظار الأغنية', 'Connected. Waiting for a song');
      _bestRtt = 1 << 30;
      _offset = 0;
      _want = -1;
      _state = null;
      _host = _Link(socket, onJson: _guestGot, onChunk: _chunk, onClosed: (_) => leave(message: t('انتهت الجلسة', 'The session ended')));
      _host!.send({'t': 'hello'});
      for (var i = 0; i < 6; i++) {
        Future.delayed(Duration(milliseconds: 120 * i), () => _host?.send({'t': 'ping', 'c': _now}));
      }
      _tick = Timer.periodic(const Duration(milliseconds: 800), (_) => _apply());
      notifyListeners();
      return true;
    } catch (e) {
      status = t('تعذّر الاتصال. تأكد من العنوان ومن أنكما على نفس الشبكة', 'Could not connect. Check the address and the network');
      notifyListeners();
      return false;
    }
  }

  Future<void> _guestGot(Map<String, dynamic> m) async {
    switch (m['t']) {
      case 'pong':
        final now = _now;
        final rtt = now - (m['c'] as int);
        if (rtt < _bestRtt) {
          _bestRtt = rtt;
          _offset = (m['s'] as int) + rtt ~/ 2 - now;
        }
      case 'track':
        await _guestTrack(m);
      case 'file':
        _expected = m['size'] as int;
        _received = 0;
        final file = File('${_dir.path}/${m['id']}.dat');
        await _dir.create(recursive: true);
        _incoming = file;
        _out = file.openWrite();
        status = t('جارٍ استلام الأغنية', 'Receiving the song');
        notifyListeners();
      case 'fileEnd':
        await _out?.flush();
        await _out?.close();
        _out = null;
        final pending = _pendingTrack;
        final file = _incoming;
        if (pending != null && file != null && pending['id'] == m['id']) {
          // The player needs a name with the right ending to recognise the format.
          final ext = (pending['file'] as String).contains('.') ? (pending['file'] as String).split('.').last : 'mp3';
          final named = await file.rename('${_dir.path}/${m['id']}.$ext');
          _start(Item(
            path: named.path,
            title: pending['name'] as String,
            duration: pending['dur'] as int,
            size: pending['size'] as int,
          ));
        }
      case 'state':
        _state = m;
        _apply();
    }
  }

  Map<String, dynamic>? _pendingTrack;

  Future<void> _guestTrack(Map<String, dynamic> m) async {
    _want = m['id'] as int;
    _pendingTrack = m;
    _state = null;
    // Already have the same song on this phone: no need to receive it.
    Item? mine;
    for (final i in lib.all) {
      if (!i.video && i.size == m['size'] && i.fileName == m['file']) {
        mine = i;
        break;
      }
    }
    if (mine != null) {
      _start(mine);
    } else {
      status = t('جارٍ طلب الأغنية من صديقك', 'Asking your friend for the song');
      progress = 0;
      _host?.send({'t': 'need', 'id': _want});
      notifyListeners();
    }
  }

  void _chunk(Uint8List data) {
    _out?.add(data);
    _received += data.length;
    progress = _expected > 0 ? _received / _expected : 0;
    notifyListeners();
  }

  void _start(Item item) {
    _playing = item;
    status = t('تسمعان معاً الآن', 'Listening together');
    pc.playList([item], 0);
    notifyListeners();
    Future.delayed(const Duration(milliseconds: 1500), _apply);
  }

  void _apply() {
    final s = _state;
    if (role != 2 || s == null || _playing == null || pc.current?.path != _playing!.path) return;
    final playing = s['playing'] == true;
    final host = (s['pos'] as int);
    final target = host + (playing ? _now + _offset - (s['at'] as int) : 0) + adjust;
    final player = pc.player;
    if (playing != player.state.playing) {
      playing ? player.play() : player.pause();
    }
    final here = player.state.position.inMilliseconds;
    if ((here - target).abs() > (playing ? 250 : 600) && target >= 0) {
      player.seek(Duration(milliseconds: target));
    }
  }

  void setAdjust(int ms) {
    store.set('togetherAdj', ms);
    notifyListeners();
    _apply();
  }

  Future<void> leave({String? message}) async {
    if (role == 0) return;
    final was = role;
    role = 0;
    _tick?.cancel();
    await _playSub?.cancel();
    _playSub = null;
    pc.removeListener(_pcChanged);
    for (final l in _links) {
      l.close();
    }
    _links.clear();
    _host?.close();
    _host = null;
    await _server?.close();
    _server = null;
    await _out?.close();
    _out = null;
    guests = 0;
    progress = 0;
    _playing = null;
    _pendingTrack = null;
    status = message ?? '';
    if (was == 2) {
      try {
        if (await _dir.exists()) await _dir.delete(recursive: true);
      } catch (_) {}
    }
    notifyListeners();
  }
}

final together = Together();

class TogetherPage extends StatefulWidget {
  const TogetherPage({super.key});
  @override
  State<TogetherPage> createState() => _TogetherPageState();
}

class _TogetherPageState extends State<TogetherPage> {
  final address = TextEditingController();

  @override
  void dispose() {
    address.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        extendBody: true,
        body: Backdrop(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              AppBar(primary: false, backgroundColor: Colors.transparent, title: Text(t('استماع مشترك', 'Listen together'))),
              Expanded(
                child: ListenableBuilder(
                  listenable: together,
                  builder: (context, _) => ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 130), children: [
                    Glass(
                      blur: false,
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        t('أنت وصديقك تسمعان نفس الأغنية في نفس الثانية. يعمل على نفس شبكة الواي فاي، أو بهوت سبوت أحد الهاتفين، أو بمشاركة الإنترنت عبر البلوتوث. لا يحتاج إنترنت.',
                            'You and a friend hear the same song at the same second. Works on the same Wi-Fi, on one phone\'s hotspot, or over Bluetooth tethering. No internet needed.'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (together.role == 0) ..._start(context) else if (together.role == 1) ..._hosting(context) else ..._joined(context),
                    if (together.status.isNotEmpty && together.role == 0)
                      Padding(padding: const EdgeInsets.only(top: 12), child: Text(together.status)),
                  ]),
                ),
              ),
            ]),
          ),
        ),
        bottomNavigationBar: const SafeArea(child: MiniPlayer()),
      );

  List<Widget> _start(BuildContext context) => [
        FilledButton.icon(
          onPressed: together.host,
          icon: const Icon(Icons.wifi_tethering_rounded),
          label: Text(t('ابدأ جلسة (أنا من يشغّل)', 'Start a session (I play the music)')),
        ),
        const SizedBox(height: 16),
        Text(t('أو انضم لصديق', 'Or join a friend')),
        const SizedBox(height: 8),
        FilledButton.tonalIcon(
          onPressed: () async {
            final code = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => const CodeScanPage()));
            if (code != null) await together.joinAny(code);
          },
          icon: const Icon(Icons.qr_code_scanner_rounded),
          label: Text(t('امسح الكود', 'Scan the code')),
        ),
        const SizedBox(height: 12),
        Text(t('أو اكتب العنوان:', 'Or type the address:')),
        const SizedBox(height: 8),
        TextField(
          controller: address,
          keyboardType: TextInputType.number,
          textDirection: TextDirection.ltr,
          decoration: InputDecoration(
            border: const OutlineInputBorder(),
            labelText: t('عنوان صديقك (مثل 192.168.43.1)', 'Your friend\'s address (like 192.168.43.1)'),
          ),
        ),
        const SizedBox(height: 8),
        FilledButton.tonalIcon(
          onPressed: () => together.join(address.text),
          icon: const Icon(Icons.login_rounded),
          label: Text(t('انضم', 'Join')),
        ),
      ];

  List<Widget> _hosting(BuildContext context) => [
        Glass(
          blur: false,
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (together.addresses.isNotEmpty) ...[
              Center(
                child: Container(
                  color: Colors.white,
                  padding: const EdgeInsets.all(10),
                  child: QrImageView(data: 'playerze://${together.addresses.join(',')}', size: 200),
                ),
              ),
              const SizedBox(height: 8),
              Center(child: Text(t('اطلب من صديقك مسح هذا الكود من Playerze', 'Ask your friend to scan this code in Playerze'))),
              const SizedBox(height: 12),
            ],
            Text(t('أو أعطه أحد هذه العناوين:', 'Or give him one of these addresses:')),
            const SizedBox(height: 8),
            for (final a in together.addresses)
              SelectableText(a, textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
            if (together.addresses.isEmpty) Text(t('لا توجد شبكة. شغّل الواي فاي أو الهوت سبوت', 'No network. Turn on Wi-Fi or the hotspot')),
            const SizedBox(height: 10),
            Text('${t('المتصلون', 'Connected')}: ${together.guests}'),
            const SizedBox(height: 6),
            Text(t('شغّل أي أغنية من الأغاني الآن، وسيسمعها صديقك معك. التحكم كله عندك.',
                'Play any song now and your friend hears it with you. You control everything.')),
          ]),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: together.leave,
          icon: const Icon(Icons.stop_circle_outlined),
          label: Text(t('إنهاء الجلسة', 'End the session')),
        ),
      ];

  List<Widget> _joined(BuildContext context) => [
        Glass(
          blur: false,
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(together.status),
            if (together.progress > 0 && together.progress < 1) ...[
              const SizedBox(height: 8),
              LinearProgressIndicator(value: together.progress),
            ],
            const SizedBox(height: 14),
            Text('${t('ضبط التزامن', 'Sync adjust')}: ${together.adjust} ${t('ملي ثانية', 'ms')}'),
            Slider(
              value: together.adjust.toDouble(),
              min: -600,
              max: 600,
              divisions: 24,
              onChanged: (v) => together.setAdjust(v.round()),
            ),
            Text(t('لو سماعتك بلوتوث وتسمع الصوت متأخراً، حرّكه حتى يتطابق الصوتان.',
                'With Bluetooth headphones, move this until both sounds line up.')),
          ]),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: together.leave,
          icon: const Icon(Icons.logout_rounded),
          label: Text(t('مغادرة', 'Leave')),
        ),
      ];
}

/// Camera page that reads the host's code.
class CodeScanPage extends StatefulWidget {
  const CodeScanPage({super.key, this.prefix = 'playerze://', this.title});
  final String prefix;
  final String? title;
  @override
  State<CodeScanPage> createState() => CodeScanPageState();
}

class CodeScanPageState extends State<CodeScanPage> {
  final controller = MobileScannerController();
  bool done = false;
  double zoom = 0, startZoom = 0;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  /// Takes the host's address out of whatever the camera or a picture shows.
  void _found(BarcodeCapture? capture) {
    if (done || capture == null) return;
    for (final b in capture.barcodes) {
      final v = b.rawValue;
      if (v != null && v.startsWith(widget.prefix)) {
        done = true;
        Navigator.pop(context, v.substring(widget.prefix.length));
        return;
      }
    }
  }

  Future<void> _fromPicture() async {
    final path = await pickFile('image/*');
    if (path == null) return;
    final capture = await controller.analyzeImage(path);
    if (capture == null || capture.barcodes.isEmpty) {
      toast(t('لم أجد كوداً في الصورة', 'No code found in that picture'));
      return;
    }
    _found(capture);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(widget.title ?? t('امسح كود صديقك', 'Scan your friend\'s code')),
          actions: [
            IconButton(
              tooltip: t('من صورة في جهازك', 'From a picture on your phone'),
              onPressed: _fromPicture,
              icon: const Icon(Icons.image_rounded),
            ),
          ],
        ),
        // Pinch with two fingers to zoom in or out.
        body: GestureDetector(
          onScaleStart: (_) => startZoom = zoom,
          onScaleUpdate: (d) {
            zoom = (startZoom + (d.scale - 1) * 0.5).clamp(0.0, 1.0);
            controller.setZoomScale(zoom);
          },
          child: MobileScanner(controller: controller, onDetect: _found),
        ),
      );
}
