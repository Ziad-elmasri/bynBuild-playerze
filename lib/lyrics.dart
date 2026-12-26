import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core.dart';
import 'ui.dart';

class Line {
  Line(this.ms, this.text);
  final int ms;
  final String text;
}

List<Line> parseLrc(String source) {
  final tag = RegExp(r'\[(\d+):(\d+(?:\.\d+)?)\]');
  final lines = <Line>[];
  for (final row in const LineSplitter().convert(source)) {
    final tags = tag.allMatches(row).toList();
    if (tags.isEmpty) continue;
    final text = row.replaceAll(tag, '').trim();
    for (final m in tags) {
      lines.add(Line((int.parse(m[1]!) * 60000 + double.parse(m[2]!) * 1000).round(), text));
    }
  }
  return lines..sort((a, b) => a.ms.compareTo(b.ms));
}

/// Searches lrclib.net, a free lyrics database that needs no key.
Future<List<Map<String, dynamic>>> searchLyrics(Map<String, String> query) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final request = await client.getUrl(Uri.https('lrclib.net', '/api/search', query));
    request.headers.set(HttpHeaders.userAgentHeader, 'Playerze/1.0');
    final response = await request.close().timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) throw HttpException('HTTP ${response.statusCode}');
    final body = await response.transform(utf8.decoder).join().timeout(const Duration(seconds: 15));
    return (jsonDecode(body) as List).cast<Map<String, dynamic>>();
  } finally {
    client.close(force: true);
  }
}

final _tried = <String>{};

/// Changes whenever lyrics arrive from outside the lyrics view.
final lyricsVersion = ValueNotifier<int>(0);

void saveLyrics(String path, String text) {
  final timed = parseLrc(text);
  store.map('lyrics')[path] = <String, dynamic>{
    'synced': timed.isNotEmpty ? text : '',
    'plain': timed.isNotEmpty ? timed.map((l) => l.text).join('\n') : text.trim(),
  };
  store.data.remove('pendingLyrics');
  store.save();
  lyricsVersion.value++;
  pc.refresh();
  toast(t('تم حفظ الكلمات', 'Lyrics saved'));
}

/// Opens Google in the browser. Copied or shared text comes back to this song.
Future<void> googleLyrics(Item item) async {
  store.set('pendingLyrics', item.path);
  final query = '${t('كلمات اغنية', 'lyrics')} ${searchName(item)} ${item.singer}'.trim();
  try {
    await native.invokeMethod('web', {'url': Uri.https('www.google.com', '/search', {'q': query}).toString()});
    toast(t('انسخ الكلمات وارجع، أو ظللها وشاركها مع Playerze', 'Copy the lyrics and come back, or share them to Playerze'));
  } on PlatformException {
    toast(t('لا يوجد متصفح', 'No browser found'));
  }
}

String _offered = '';

/// Offers to use [text] (from the clipboard or a share) as the waiting song's lyrics.
Future<void> offerLyrics(String text, {bool shared = false}) async {
  final path = store.data['pendingLyrics'] as String? ?? (shared ? pc.current?.path : null);
  final item = path == null ? null : lib.byPath[path];
  if (item == null) {
    if (shared) toast(t('شغّل الأغنية أولاً ثم شارك الكلمات', 'Play the song first, then share the lyrics'));
    return;
  }
  // A real lyric has several lines; ignore links and single words.
  if (!shared && (text.trim().split('\n').length < 4 || text == _offered)) return;
  _offered = text;
  final context = navKey.currentContext;
  if (context == null) return;
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(t('إضافة كلمات "${item.name}"؟', 'Add lyrics to "${item.name}"?'), maxLines: 3),
      content: SingleChildScrollView(child: Text(text.trim(), maxLines: 12, overflow: TextOverflow.ellipsis)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(t('لا', 'No'))),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(t('إضافة', 'Add'))),
      ],
    ),
  );
  if (ok == true) {
    saveLyrics(item.path, text);
  } else {
    store.data.remove('pendingLyrics');
    store.save();
  }
}

Future<String> clipboardText() async => (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';

/// Quietly saves lyrics for the playing song. Only a result of the same length is accepted.
Future<void> autoFetchLyrics(Item item) async {
  if (item.duration <= 0 || lib.hasLyrics(item) || store.map('lyrics')[item.path] != null) return;
  if (!_tried.add(item.path)) return;
  try {
    final results = await searchLyrics(
      {'track_name': searchName(item), if (item.singer.isNotEmpty) 'artist_name': item.singer},
    );
    bool fits(Map r) => (((r['duration'] as num?) ?? 0) - item.duration / 1000).abs() <= 3;
    final good = results.where((r) => fits(r) && (r['syncedLyrics'] ?? r['plainLyrics']) != null).toList()
      ..sort((a, b) => (a['syncedLyrics'] == null ? 1 : 0).compareTo(b['syncedLyrics'] == null ? 1 : 0));
    if (good.isEmpty || store.map('lyrics')[item.path] != null) return;
    store.map('lyrics')[item.path] = <String, dynamic>{
      'synced': good.first['syncedLyrics'] ?? '',
      'plain': good.first['plainLyrics'] ?? '',
    };
    store.save();
    lyricsVersion.value++;
    pc.refresh();
  } catch (e) {
    // Offline or server trouble: try again the next time the app runs.
    debugPrint('auto lyrics: $e');
  }
}

/// Whether the lyrics options bar is open; its button sits in the player header.
final lyricsBar = ValueNotifier<bool>(false);

class LyricsView extends StatefulWidget {
  const LyricsView(this.item, {super.key});
  final Item item;
  @override
  State<LyricsView> createState() => _LyricsViewState();
}

class _LyricsViewState extends State<LyricsView> {
  final scroll = ScrollController();
  Map<String, dynamic> saved = {};
  List<Line> lines = [];
  List<GlobalKey> keys = [];
  bool loading = false;
  String? error;
  int active = -1;
  Timer? timer;
  DateTime touched = DateTime(2000);
  DateTime last = DateTime.now();
  final progress = ValueNotifier<double>(0);
  bool browsing = false;

  String get synced => saved['synced'] as String? ?? '';
  String get plain => saved['plain'] as String? ?? '';
  int get offset => saved['offset'] as int? ?? 0;
  double get pace => (saved['pace'] as num?)?.toDouble() ?? 50;
  String get mode => saved['mode'] as String? ?? (lines.isNotEmpty ? 'sync' : 'scroll');

  @override
  void initState() {
    super.initState();
    _init();
    lyricsVersion.addListener(_reload);
    timer = Timer.periodic(Duration(milliseconds: store.reduce ? 80 : 33), (_) => _tick());
  }

  @override
  void dispose() {
    timer?.cancel();
    lyricsVersion.removeListener(_reload);
    scroll.dispose();
    progress.dispose();
    super.dispose();
  }

  void _reload() {
    final stored = store.map('lyrics')[widget.item.path] as Map<String, dynamic>?;
    if (stored != null && mounted) {
      error = null;
      loading = false;
      _use(Map.of(stored), save: false);
    }
  }

  Future<void> _paste() async {
    final text = await clipboardText();
    if (text.trim().isEmpty) {
      toast(t('الحافظة فارغة، انسخ الكلمات أولاً', 'Clipboard is empty; copy the lyrics first'));
    } else {
      saveLyrics(widget.item.path, text);
    }
  }

  Future<void> _init() async {
    final stored = store.map('lyrics')[widget.item.path] as Map<String, dynamic>?;
    if (stored != null) {
      _use(Map.of(stored), save: false);
      return;
    }
    final p = widget.item.path;
    final dot = p.lastIndexOf('.');
    if (dot > 0) {
      try {
        final file = File('${p.substring(0, dot)}.lrc');
        if (await file.exists()) {
          final text = await file.readAsString();
          if (mounted) _useText(text);
          return;
        }
      } catch (_) {
        // The side file is unreadable without file access; fall back to the internet.
      }
    }
    await _online();
  }

  void _use(Map<String, dynamic> data, {bool save = true}) {
    saved = data;
    lines = parseLrc(synced);
    keys = List.generate(lines.length, (_) => GlobalKey());
    active = -1;
    if (save) _save();
    if (mounted) setState(() {});
  }

  void _useText(String text) {
    final timed = parseLrc(text).isNotEmpty;
    _use({
      'synced': timed ? text : '',
      'plain': timed ? parseLrc(text).map((l) => l.text).join('\n') : text,
    });
  }

  void _save() {
    final isNew = store.map('lyrics')[widget.item.path] == null;
    store.map('lyrics')[widget.item.path] = saved;
    store.save();
    if (isNew) pc.refresh();
  }

  void _setting(String key, Object value) {
    saved[key] = value;
    _save();
    setState(() => active = -1);
  }

  Future<void> _online([String? text]) async {
    setState(() {
      loading = true;
      error = null;
    });
    final item = widget.item;
    try {
      var results = await searchLyrics(
        text != null
            ? {'q': text}
            : {'track_name': searchName(item), if (item.singer.isNotEmpty) 'artist_name': item.singer},
      );
      if (results.isEmpty && text == null) results = await searchLyrics({'q': '${searchName(item)} ${item.singer}'.trim()});
      if (results.isEmpty && text == null) results = await searchLyrics({'q': searchName(item)});
      if (!mounted) return;
      results = results.where((r) => r['syncedLyrics'] != null || r['plainLyrics'] != null).toList();
      if (results.isEmpty) {
        error = t('لم يتم العثور على كلمات', 'No lyrics found');
      } else {
        // Prefer a result of the same length that has timed lines.
        int score(Map r) =>
            (((r['duration'] as num?) ?? 0) - item.duration / 1000).abs().round() +
            (r['syncedLyrics'] == null ? 10 : 0);
        results.sort((a, b) => score(a).compareTo(score(b)));
        var best = results.first;
        if (text != null) {
          final chosen = await sheet<Map<String, dynamic>>((context) => ListView(shrinkWrap: true, children: [
                for (final r in results)
                  ListTile(
                    title: Text('${r['trackName']}'),
                    subtitle: Text('${r['artistName']} • ${fmt((((r['duration'] as num?) ?? 0) * 1000).toInt())}'),
                    trailing: r['syncedLyrics'] != null ? const Icon(Icons.timer_outlined) : null,
                    onTap: () => Navigator.pop(context, r),
                  ),
              ]));
          if (chosen == null || !mounted) return;
          best = chosen;
        }
        _use({'synced': best['syncedLyrics'] ?? '', 'plain': best['plainLyrics'] ?? ''});
      }
    } on SocketException {
      error = t('لا يوجد اتصال بالإنترنت', 'No internet connection');
    } on TimeoutException {
      error = t('انتهت مهلة الاتصال', 'Connection timed out');
    } catch (e) {
      error = '${t('تعذّر جلب الكلمات', 'Could not fetch lyrics')}: $e';
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void _tick() {
    if (!mounted) return;
    final now = DateTime.now();
    final dt = now.difference(last).inMicroseconds / 1e6;
    last = now;
    final held = now.difference(touched).inSeconds < 3;
    if (held != browsing) setState(() => browsing = held);

    if (mode == 'scroll') {
      if (!held && pc.playing && scroll.hasClients) {
        scroll.jumpTo((scroll.offset + pace * dt.clamp(0.0, 0.1)).clamp(0.0, scroll.position.maxScrollExtent));
      }
      return;
    }
    if (mode != 'sync' || lines.isEmpty) return;
    final position = pc.player.state.position.inMilliseconds + offset;
    final i = lines.lastIndexWhere((line) => line.ms <= position);
    if (i >= 0) {
      final end = i + 1 < lines.length ? lines[i + 1].ms : lines[i].ms + 4000;
      progress.value = (position - lines[i].ms) / ((end - lines[i].ms) * 0.85).clamp(1, 8000);
    }
    if (i == active) return;
    setState(() => active = i);
    if (i < 0 || held) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = mounted && i < keys.length ? keys[i].currentContext : null;
      if (target != null) {
        Scrollable.ensureVisible(target,
            alignment: 0.38, duration: const Duration(milliseconds: 650), curve: Curves.easeInOutCubicEmphasized);
      }
    });
  }

  Widget _words(Line line, bool on) {
    final color = Theme.of(context).colorScheme.onSurface;
    final primary = Theme.of(context).colorScheme.primary;
    final words = line.text.isEmpty ? ['♪'] : line.text.split(' ');
    Widget text(double lit) => Text.rich(
          TextSpan(children: [
            for (var w = 0; w < words.length; w++)
              TextSpan(
                text: '${words[w]} ',
                style: TextStyle(
                  color: on ? Color.lerp(color.withValues(alpha: 0.35), color, (lit - w).clamp(0.0, 1.0)) : color,
                  shadows: on && lit > w && !store.saver && !store.reduce
                      ? [Shadow(color: primary.withValues(alpha: (lit - w).clamp(0.0, 1.0)), blurRadius: 16)]
                      : null,
                ),
              ),
          ]),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w800, height: 1.4),
        );
    if (!on) return text(0);
    return ValueListenableBuilder<double>(
      valueListenable: progress,
      builder: (_, p, __) => text(p * words.length),
    );
  }

  /// The sung line is sharp and lights up word by word; the others blur and fade with distance.
  Widget _line(int i) {
    final line = lines[i];
    final on = i == active;
    final distance = (i - (active < 0 ? 0 : active)).abs();
    final plainEffects = browsing || store.reduce || store.saver;
    final blur = on || plainEffects || distance > 8 ? 0.0 : (0.8 + distance * 0.7).clamp(0.0, 4.0);
    final opacity = on ? 1.0 : (browsing ? 0.7 : (0.62 - distance * 0.08).clamp(0.2, 0.62));
    return InkWell(
      key: keys[i],
      onTap: () {
        touched = DateTime(2000);
        pc.seek(Duration(milliseconds: (line.ms - offset).clamp(0, 1 << 31)));
      },
      child: AnimatedScale(
        scale: on ? 1 : 0.86,
        duration: const Duration(milliseconds: 500),
        curve: Curves.easeOutBack,
        child: AnimatedOpacity(
          opacity: opacity,
          duration: const Duration(milliseconds: 400),
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: blur),
            duration: const Duration(milliseconds: 400),
            builder: (_, sigma, child) => ImageFiltered(
              enabled: sigma > 0.1,
              imageFilter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.decal),
              child: child,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 24),
              child: SizedBox(width: double.infinity, child: _words(line, on)),
            ),
          ),
        ),
      ),
    );
  }

  void _options() {
    sheet((context) => ListView(shrinkWrap: true, children: [
          option(context, Icons.travel_explore, t('بحث في جوجل', 'Search Google'), () => googleLyrics(widget.item)),
          option(context, Icons.content_paste, t('لصق الكلمات المنسوخة', 'Paste copied lyrics'), _paste),
          if (lines.isNotEmpty)
            option(context, Icons.auto_awesome, t('متزامنة مع الأغنية', 'Synced with the song'),
                () => _setting('mode', 'sync'),
                selected: mode == 'sync'),
          option(context, Icons.push_pin_outlined, t('ثابتة', 'Static'), () => _setting('mode', 'static'),
              selected: mode == 'static'),
          option(context, Icons.swap_vert, t('تمرير تلقائي', 'Auto scroll'), () => _setting('mode', 'scroll'),
              selected: mode == 'scroll'),
          option(context, Icons.search, t('بحث في الإنترنت', 'Search online'), () async {
            final q = await askText(t('اسم الأغنية والمغني', 'Song and artist'),
                initial: '${searchName(widget.item)} ${widget.item.singer}'.trim());
            if (q != null && q.isNotEmpty && mounted) await _online(q);
          }),
          option(context, Icons.upload_file, t('استيراد ملف LRC أو نص', 'Import LRC or text file'), () async {
            final path = await pickFile('*/*');
            if (path == null) return;
            try {
              final text = await File(path).readAsString();
              if (mounted) _useText(text);
            } catch (_) {
              toast(t('الملف ليس نصاً صالحاً', 'Not a valid text file'));
            }
          }),
          option(context, Icons.edit_note, t('كتابة أو تعديل', 'Write or edit'), _edit),
        ]));
  }

  Future<void> _edit() async {
    final controller = TextEditingController(text: synced.isNotEmpty ? synced : plain);
    final text = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t('الكلمات', 'Lyrics')),
        content: TextField(controller: controller, maxLines: 12, minLines: 8),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(t('إلغاء', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(context, controller.text), child: Text(t('حفظ', 'Save'))),
        ],
      ),
    );
    if (text != null && mounted) _useText(text);
  }

  Widget _toolbar() => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Glass(
          radius: 22,
          blur: false,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              const SizedBox(width: 8),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
                    for (final m in [
                      if (lines.isNotEmpty) ('sync', t('متزامنة', 'Synced')),
                      ('static', t('ثابتة', 'Static')),
                      ('scroll', t('تمشي تلقائياً', 'Auto scroll')),
                    ])
                      Padding(
                        padding: const EdgeInsetsDirectional.only(end: 6),
                        child: ChoiceChip(
                          label: Text(m.$2),
                          selected: mode == m.$1,
                          onSelected: (_) => _setting('mode', m.$1),
                        ),
                      ),
                  ]),
                ),
              ),
              IconButton(onPressed: _options, icon: const Icon(Icons.tune)),
            ]),
            if (mode == 'scroll')
              Row(children: [
                const SizedBox(width: 14),
                const Icon(Icons.speed, size: 20),
                Expanded(child: Slider(value: pace, min: 5, max: 80, onChanged: (v) => _setting('pace', v))),
                Text('${pace.round()}'),
                const SizedBox(width: 14),
              ]),
            if (mode == 'sync' && lines.isNotEmpty)
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Text(t('ضبط التوقيت', 'Timing')),
                IconButton(onPressed: () => _setting('offset', offset - 500), icon: const Icon(Icons.remove)),
                Text('${(offset / 1000).toStringAsFixed(1)}s', textDirection: TextDirection.ltr),
                IconButton(onPressed: () => _setting('offset', offset + 500), icon: const Icon(Icons.add)),
              ]),
          ]),
        ),
      );

  /// Soft fade at the top and bottom edges of the lyrics.
  Widget _fade(Widget child) => store.reduce || store.saver
      ? child
      : ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (r) => const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.transparent, Colors.black, Colors.black, Colors.transparent],
            stops: [0, 0.12, 0.85, 1],
          ).createShader(r),
          child: child,
        );

  @override
  Widget build(BuildContext context) {
    if (loading) return const Center(child: CircularProgressIndicator());
    final empty = synced.isEmpty && plain.isEmpty;
    final text = plain.isNotEmpty ? plain : lines.map((l) => l.text).join('\n');
    if (empty) {
      return Center(
        child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(error ?? t('لا توجد كلمات', 'No lyrics'), textAlign: TextAlign.center),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _online,
            icon: const Icon(Icons.refresh),
            label: Text(t('بحث تلقائي', 'Search automatically')),
          ),
          FilledButton.tonalIcon(
            onPressed: () => googleLyrics(widget.item),
            icon: const Icon(Icons.travel_explore),
            label: Text(t('بحث في جوجل', 'Search Google')),
          ),
          OutlinedButton.icon(
            onPressed: _paste,
            icon: const Icon(Icons.content_paste),
            label: Text(t('لصق الكلمات المنسوخة', 'Paste copied lyrics')),
          ),
          TextButton(onPressed: _options, child: Text(t('خيارات أخرى', 'More options'))),
        ])),
      );
    }
    return Column(children: [
      // Hidden until asked for, so the words get the whole screen.
      ValueListenableBuilder<bool>(
        valueListenable: lyricsBar,
        builder: (_, open, __) => AnimatedSize(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic,
          child: open ? _toolbar() : const SizedBox(width: double.infinity),
        ),
      ),
      Expanded(
        child: LayoutBuilder(
          builder: (context, box) => Listener(
            onPointerMove: (_) => touched = DateTime.now(),
            child: _fade(
              SingleChildScrollView(
                controller: scroll,
                padding: EdgeInsets.only(top: box.maxHeight * 0.3, bottom: box.maxHeight * 0.5),
                child: SizedBox(
                  width: double.infinity,
                  child: mode == 'sync' && lines.isNotEmpty
                      ? Column(children: [for (var i = 0; i < lines.length; i++) _line(i)])
                      : Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: Text(text,
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 22, height: 1.9, fontWeight: FontWeight.w700)),
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    ]);
  }
}
