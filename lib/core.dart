import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'lyrics.dart';
import 'mixer.dart';
import 'theme.dart';

const native = MethodChannel('playerze');
final navKey = GlobalKey<NavigatorState>();
final messengerKey = GlobalKey<ScaffoldMessengerState>();
final store = Store();
final lib = Library();
final pc = PlayerCore();

String t(String ar, String en) => store.lang == 'ar' ? ar : en;

void toast(String message) {
  messengerKey.currentState
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message), behavior: SnackBarBehavior.floating));
}

String fmt(int ms) {
  final d = Duration(milliseconds: max(0, ms));
  final s = (d.inSeconds % 60).toString().padLeft(2, '0');
  if (d.inHours == 0) return '${d.inMinutes}:$s';
  return '${d.inHours}:${(d.inMinutes % 60).toString().padLeft(2, '0')}:$s';
}

/// Song title without the extras that confuse lyric searches ("Official Video", brackets, ids...).
String searchName(Item item) {
  var name = item.name
      .replaceAll(RegExp(r'\([^)]*\)|\[[^\]]*\]|\{[^}]*\}'), ' ')
      .replaceAll(RegExp(r'(official|music|lyrics?|video|audio|clip|hd|4k|mp3)\b', caseSensitive: false), ' ')
      .replaceAll(RegExp('(فيديو كليب|الكليب الرسمي|حصريا|حصرياً|كلمات)'), ' ')
      .replaceAll('_', ' ')
      .split('|')
      .first;
  final singer = item.singer;
  if (singer.isNotEmpty) name = name.replaceAll(RegExp(RegExp.escape(singer), caseSensitive: false), ' ');
  name = name.replaceAll(RegExp(r'^[\s\-–]+|[\s\-–]+$'), '').replaceAll(RegExp(r'\s+'), ' ').trim();
  return name.isEmpty ? item.name : name;
}

/// Sends the chosen widget look to Android.
Future<void> pushWidgetStyle() async {
  final p = palettes[store.get('wPalette', 0).clamp(0, palettes.length - 1)];
  final black = store.get('wBlack', false);
  await native.invokeMethod('widgetStyle', {
    'mode': store.get('wMode', 'cover'),
    'c1': black ? 0xFF2A2A30 : p.$3.toARGB32(),
    'c2': black ? 0xFF000000 : p.$4.toARGB32(),
    'image': store.get('wImage', ''),
    'opacity': store.get('wOpacity', 1.0),
    'look': store.get('wLook', 'solid'),
    'glass': store.get('wGlass', 0.6),
    'tint': store.get('wGlassTint', true),
    'lyricOn': store.get('wLyric', true),
    'flexShape': store.get('wFlexShape', 'player'),
  });
}

/// Power saving mode dims this app's window; otherwise the system brightness is used.
Future<void> applyBrightness() => native.invokeMethod('brightness', {'value': store.saver ? 0.15 : -1.0});

String fmtSize(int bytes) => bytes >= 1 << 30
    ? '${(bytes / (1 << 30)).toStringAsFixed(2)} GB'
    : '${(bytes / (1 << 20)).toStringAsFixed(1)} MB';

class Item {
  Item({
    required this.path,
    required this.title,
    this.artist = '',
    this.album = '',
    this.duration = 0,
    this.size = 0,
    this.added = 0,
    this.width = 0,
    this.height = 0,
    this.video = false,
    this.systemHidden = false,
  });

  factory Item.fromMap(Map m) {
    String clean(Object? v) => (v == null || v == '<unknown>') ? '' : '$v';
    int number(Object? v) => v is num ? v.toInt() : 0;
    return Item(
      path: '${m['path']}',
      title: '${m['title']}',
      artist: clean(m['artist']),
      album: clean(m['album']),
      duration: number(m['duration']),
      size: number(m['size']),
      added: number(m['added']),
      width: number(m['width']),
      height: number(m['height']),
      video: m['video'] == true,
      systemHidden: m['hidden'] == true,
    );
  }

  final String path, title, artist, album;
  final int duration, size, added, width, height;
  final bool video, systemHidden;

  Map get _meta => (store.map('meta')[path] as Map?) ?? const {};
  String _edited(String key, String original) {
    final v = _meta[key] as String?;
    return v == null || v.isEmpty ? original : v;
  }

  /// A video that is really a song: chosen by the user, or (when never chosen) one carrying singer or album tags.
  bool get asSong {
    if (!video) return false;
    final chosen = store.map('asSong')[path];
    if (chosen is bool) return chosen;
    if (duration <= 0 || duration > 15 * 60 * 1000) return false;
    if (artist.isNotEmpty || album.isNotEmpty) return true;
    // Untagged files (downloaded clips): a song-length video outside camera, chat and screen-recording folders.
    final lower = path.toLowerCase();
    const notSongs = ['/dcim/', '/camera', '/whatsapp', '/telegram', '/screenrecord', '/screenshots', '/recordings', '/snapchat', '/instagram', '/facebook', '/messenger', '/movies/', '/status'];
    return duration >= 90 * 1000 && duration <= 10 * 60 * 1000 && !notSongs.any(lower.contains);
  }

  String get name => _edited('title', title);
  String get singer => _edited('artist', artist);
  String get albumName => _edited('album', album);
  String? get cover => _meta['cover'] as String?;
  String get folderPath => path.contains('/') ? path.substring(0, path.lastIndexOf('/')) : '';
  String get folder => folderPath.split('/').last;
  String get fileName => path.split('/').last;
  String get subtitle => singer.isNotEmpty ? singer : folder;

  String get quality {
    final p = min(width, height), l = max(width, height);
    if (p == 0) return '';
    if (l >= 7000) return '8K';
    if (l >= 3800) return '4K';
    if (l >= 2500) return '2K';
    if (l >= 1900 || p >= 1000) return '1080p';
    if (l >= 1200 || p >= 700) return '720p';
    return '${p}p';
  }
}

/// All settings and user data, kept in one JSON file.
class Store extends ChangeNotifier {
  Map<String, dynamic> data = {};
  late String filesDir;
  Timer? _timer;

  Future<void> load() async {
    final dirs = (await native.invokeMapMethod<String, String>('dirs'))!;
    filesDir = dirs['files']!;
    final file = File('$filesDir/playerze.json');
    try {
      if (await file.exists()) {
        data = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
        // Someone who already uses the app does not need the welcome screens.
        if (data.isNotEmpty) data['onboarded'] ??= true;
      }
    } catch (_) {
      await file.copy('$filesDir/playerze.bad.json');
      data = {};
    }
  }

  Map<String, dynamic> map(String key) => (data[key] ??= <String, dynamic>{}) as Map<String, dynamic>;
  List<dynamic> list(String key) => (data[key] ??= <dynamic>[]) as List<dynamic>;

  T get<T>(String key, T fallback) {
    final v = data[key];
    if (v is T) return v;
    if (fallback is double && v is num) return v.toDouble() as T;
    return fallback;
  }

  void set(String key, Object? value) {
    data[key] = value;
    changed();
  }

  String get lang => get('lang', 'ar');
  bool get reduce => get('reduce', false);

  /// Newest first until the user picks another order.
  int get sortBy => get('sortBy', SortBy.newest.index);
  bool get saver => get('saver', false);

  /// 0 normal, 1 pure white, 2 pure black (the theme choices after System, Light and Dark).
  int get plainTheme {
    final v = get('theme', 0);
    return v == 3 ? 1 : (v == 4 ? 2 : 0);
  }
  int get seekStep => get('seek', 10);

  void changed() {
    notifyListeners();
    save();
  }

  /// Saves shortly after the last change, without rebuilding the UI.
  void save() {
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 600), flush);
  }

  void flush() {
    try {
      final tmp = File('$filesDir/playerze.tmp')..writeAsStringSync(jsonEncode(data), flush: true);
      tmp.renameSync('$filesDir/playerze.json');
    } catch (e) {
      toast(t('تعذّر حفظ البيانات', 'Could not save data'));
    }
  }

  bool isFav(String path) => list('favs').contains(path);
  void toggleFav(String path) {
    isFav(path) ? list('favs').remove(path) : list('favs').add(path);
    changed();
  }

  Map<String, dynamic> get playlists => map('playlists');
  void addToPlaylist(String name, Iterable<Item> items) {
    final paths = (playlists[name] ??= <dynamic>[]) as List;
    for (final i in items) {
      if (!paths.contains(i.path)) paths.add(i.path);
    }
    changed();
  }

  void editMeta(String path, Map<String, String?> values) {
    final m = (map('meta')[path] ??= <String, dynamic>{}) as Map;
    m.addAll(values);
    changed();
  }

  /// Moves everything saved about a file to its new path (after renaming it).
  void movePath(String from, String to) {
    for (final key in ['meta', 'resume', 'plays', 'lyrics', 'watched']) {
      final m = map(key);
      if (m.containsKey(from)) m[to] = m.remove(from);
    }
    for (final l in [list('favs'), list('hidden'), ...playlists.values.cast<List>()]) {
      final i = l.indexOf(from);
      if (i >= 0) l[i] = to;
    }
    changed();
  }
}

enum SortBy { name, newest, duration, size }

class Library extends ChangeNotifier {
  List<Item> all = [];
  Map<String, Item> byPath = {};
  bool loading = true;
  bool denied = false;
  bool _busy = false;

  Future<void> load() async {
    if (_busy) return;
    _busy = true;
    loading = true;
    notifyListeners();
    try {
      denied = await native.invokeMethod<bool>('permission') != true;
      if (!denied) {
        final deep = store.get('deep', false);
        final raw = await native.invokeListMethod<Object?>('scan', {'deep': deep}) ?? [];
        all = raw.map((e) => Item.fromMap(e as Map)).toList();
        byPath = {for (final i in all) i.path: i};
      }
    } on PlatformException catch (e) {
      toast('${t('تعذّر فحص الملفات', 'Scan failed')}: ${e.message}');
    } finally {
      loading = false;
      _busy = false;
      notifyListeners();
    }
  }

  void refresh() => notifyListeners();

  // Sorted lists are kept until something changes, so scrolling and tab switches stay light.
  final _cache = <String, Object>{};

  @override
  void notifyListeners() {
    _cache.clear();
    super.notifyListeners();
  }

  bool isHidden(Item i) => i.systemHidden || store.list('hidden').contains(i.path);

  Iterable<Item> get visible {
    final hideShort = store.get('hideShort', true);
    // Clips the user cut in the app stay visible even when short.
    return all.where((i) =>
        !isHidden(i) &&
        !(hideShort && !i.video && i.duration > 0 && i.duration < 30000 && !i.path.contains('/Music/Playerze/')));
  }

  List<Item> get songs => _cached('songs', () {
        return sorted(visible.where((i) => (!i.video || (store.get('songVideos', true) && i.asSong)) && !isFolderSkipped(i.folderPath)));
      });

  // Chat apps, voice notes, call and recorder folders, and system sounds are not songs.
  static final _notMusic = RegExp(
      r'whatsapp|recording|recorder|callrec|voice[ _-]?(note|record|memo)|/ptt(/|$)|/(ringtones|notifications|alarms)(/|$)',
      caseSensitive: false);

  /// Left out of the songs list: chosen by the user, or by default for non-music folders.
  bool isFolderSkipped(String path) =>
      store.list('hiddenFolders').contains(path) ||
      (_notMusic.hasMatch(path) && !store.list('shownFolders').contains(path));

  void showFolder(String path, bool show) {
    final hidden = store.list('hiddenFolders'), shown = store.list('shownFolders');
    hidden.remove(path);
    shown.remove(path);
    (show ? shown : hidden).add(path);
    refresh();
    store.changed();
  }

  /// Every folder that holds audio, with its number of files.
  Map<String, int> get audioFolders {
    final out = <String, int>{};
    for (final i in visible.where((i) => !i.video)) {
      out[i.folderPath] = (out[i.folderPath] ?? 0) + 1;
    }
    return out;
  }
  void setAsSong(Item item, bool value) {
    store.map('asSong')[item.path] = value;
    store.save();
    notifyListeners();
  }

  List<Item> get videos => _cached('videos', () => sorted(visible.where((i) => i.video)));
  T _cached<T extends Object>(String key, T Function() make) => (_cache[key] ??= make()) as T;
  List<Item> get hidden => sorted(all.where(isHidden));

  List<Item> fromPaths(Iterable<dynamic> paths) =>
      [for (final p in paths) if (byPath[p] != null) byPath[p]!];

  List<Item> get favorites => fromPaths(store.list('favs'));

  List<Item> get recent {
    final plays = store.map('plays');
    final items = fromPaths(plays.keys).where((i) => !isHidden(i)).toList()
      ..sort((a, b) => (plays[b.path]['t'] as int).compareTo(plays[a.path]['t'] as int));
    return items.take(100).toList();
  }

  List<Item> get mostPlayed {
    final plays = store.map('plays');
    final items = fromPaths(plays.keys).where((i) => !isHidden(i)).toList()
      ..sort((a, b) => (plays[b.path]['n'] as int).compareTo(plays[a.path]['n'] as int));
    return items.take(100).toList();
  }

  List<Item> sorted(Iterable<Item> items) {
    final by = SortBy.values[store.sortBy];
    final list = items.toList()
      ..sort((a, b) => switch (by) {
            SortBy.name => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
            SortBy.newest => b.added.compareTo(a.added),
            SortBy.duration => b.duration.compareTo(a.duration),
            SortBy.size => b.size.compareTo(a.size),
          });
    return store.get('sortReverse', false) ? list.reversed.toList() : list;
  }

  /// by: 'folder', 'artist' or 'album'
  Map<String, List<Item>> groups(String by) => _cached('$by|${store.lang}', () => _group(by));

  Map<String, List<Item>> _group(String by) {
    final out = <String, List<Item>>{};
    for (final i in sorted(visible)) {
      if (by != 'folder' && i.video && (by == 'artist' ? i.singer : i.albumName).isEmpty) continue;
      var key = by == 'folder' ? i.folderPath : (by == 'artist' ? i.singer : i.albumName);
      if (key.isEmpty) key = t('غير معروف', 'Unknown');
      (out[key] ??= []).add(i);
    }
    final keys = out.keys.toList()
      ..sort((a, b) => a.split('/').last.toLowerCase().compareTo(b.split('/').last.toLowerCase()));
    return {for (final k in keys) k: out[k]!};
  }

  // ---------- thumbnails ----------
  final _thumbs = <String, Future<String?>>{};
  final _ready = <String, String?>{};

  String? thumbNow(Item item) => item.cover ?? _ready[item.path];

  Future<String?> thumb(Item item) {
    final cover = item.cover;
    if (cover != null) return Future.value(cover);
    if (item.path.startsWith('content:')) return Future.value(null);
    return _thumbs[item.path] ??= native
        .invokeMethod<String>('thumb', {'path': item.path, 'video': item.video})
        .then((v) => _ready[item.path] = v)
        .catchError((_) => null);
  }

  // ---------- lyrics ----------
  final _sideFiles = <String, bool>{};

  bool hasLyrics(Item item) {
    if (item.video && !item.asSong) return false;
    final saved = store.map('lyrics')[item.path] as Map?;
    if (saved != null) {
      return '${saved['synced'] ?? ''}'.isNotEmpty || '${saved['plain'] ?? ''}'.isNotEmpty;
    }
    return _sideFiles[item.path] ??= _hasSideFile(item.path);
  }

  bool _hasSideFile(String path) {
    final dot = path.lastIndexOf('.');
    return dot > 0 && !path.startsWith('content:') && File('${path.substring(0, dot)}.lrc').existsSync();
  }

  // ---------- file operations ----------
  Future<bool> _canWrite() async {
    if (await native.invokeMethod<bool>('allFiles', {'request': false}) == true) return true;
    toast(t('فعّل إذن إدارة الملفات ثم أعد المحاولة', 'Allow file management, then try again'));
    await native.invokeMethod('allFiles', {'request': true});
    return false;
  }

  Future<void> renameFile(Item item, String newName) async {
    final name = newName.trim();
    if (name.isEmpty || name.contains('/') || !await _canWrite()) return;
    final dot = item.fileName.lastIndexOf('.');
    final ext = dot > 0 ? item.fileName.substring(dot) : '';
    final target = '${item.folderPath}/$name$ext';
    if (target == item.path) return;
    if (await File(target).exists()) {
      toast(t('يوجد ملف بنفس الاسم', 'A file with this name already exists'));
      return;
    }
    try {
      await File(item.path).rename(target);
      store.movePath(item.path, target);
      await native.invokeMethod('rescan', {
        'paths': [item.path, target]
      });
      await load();
      pc.renamed(item.path, target);
    } on FileSystemException catch (e) {
      toast('${t('فشلت إعادة التسمية', 'Rename failed')}: ${e.osError?.message ?? ''}');
    }
  }

  Future<void> deleteFile(Item item) async {
    if (!await _canWrite()) return;
    try {
      await pc.remove(item.path);
      await File(item.path).delete();
      await native.invokeMethod('rescan', {
        'paths': [item.path]
      });
      all.removeWhere((i) => i.path == item.path);
      byPath.remove(item.path);
      notifyListeners();
    } on FileSystemException catch (e) {
      toast('${t('فشل الحذف', 'Delete failed')}: ${e.osError?.message ?? ''}');
    }
  }
}

class PlayerCore extends ChangeNotifier {
  late final Player player;
  late final VideoController video;
  Future<void>? _ready;

  List<Item> queue = [];
  List<Item> _ordered = [];
  int index = -1;
  bool shuffle = false;
  int repeat = 0; // 0 off, 1 all, 2 one
  double speed = 1;
  bool audioOnly = false;
  bool videoOpen = false;
  bool inPip = false;
  DateTime? sleepAt;
  bool sleepAtEnd = false;
  Duration? loopA, loopB;
  Map<String, dynamic>? eqInfo;
  int? _session;

  // Crossfade: a second, temporary player finishes the old song while the new one fades in.
  String? _tailFor, _tailReady;
  Timer? _fade;
  bool _switching = false;
  int _cuts = 0;
  String audioOutput = '';
  int _tick = 0;

  void refresh() => notifyListeners();

  Item? get current => index >= 0 && index < queue.length ? queue[index] : null;
  bool get playing => player.state.playing;

  void init() {
    player = Player(configuration: const PlayerConfiguration(title: 'Playerze', bufferSize: 16 * 1024 * 1024));
    video = VideoController(player);
    shuffle = store.get('shuffle', false);
    repeat = store.get('repeat', 0);
    _ready = _setup();
    _checkCrash();
    lyricsVersion.addListener(() => _lyricPath = '');
    // The heart in the notification follows the favorites.
    store.addListener(() {
      final c = current;
      final on = c != null && store.isFav(c.path);
      if (on != _favShown) {
        _favShown = on;
        unawaited(sync());
      }
    });
    player.stream.playing.listen((on) {
      trail(on ? 'playing' : 'paused');
      sync();
      notifyListeners();
    });
    player.stream.duration.listen((_) => sync());
    player.stream.width.listen((_) => sync());
    player.stream.completed.listen((done) {
      if (done) _completed();
    });
    player.stream.position.listen((p) {
      final a = loopA, b = loopB;
      if (a != null && b != null && p >= b) player.seek(a);
      _transition(p);
      _lyricTick(p);
    });
    player.stream.error.listen((e) {
      // Side files (.lrc lyrics, subtitles) mpv cannot read are not playback errors.
      final text = '$e'.toLowerCase();
      if (text.contains('external file') || text.contains('.lrc') || text.contains('subtitle')) return;
      toast('${t('تعذّر التشغيل', 'Playback error')}: $e');
    });
    Timer.periodic(const Duration(seconds: 1), (_) => _everySecond());
  }

  /// Some phones (game modes, other apps taking the speaker) leave our audio output silent while the
  /// song keeps "playing". Reopening only the output brings the sound back without touching playback.
  Future<void> reloadAudio() async {
    try {
      if (current == null || !player.state.playing) return;
      await (player.platform as NativePlayer).command(['ao-reload']);
      trail('ao-reload');
    } catch (_) {}
  }

  /// Uses Android's AudioTrack output with our own session so the equalizer can attach to it.
  Future<void> _setup() async {
    // The first time, a phone with little memory starts in light mode by itself.
    if (!store.get('autoPerf', false)) {
      store.set('autoPerf', true);
      try {
        if (await native.invokeMethod<bool>('lowRam') == true) store.set('reduce', true);
      } catch (_) {}
    }
    try {
      final p = player.platform;
      final session = await native.invokeMethod<int>('session');
      _session = session;
      if (p is NativePlayer && session != null) {
        await p.setProperty('ao', 'audiotrack,opensles');
        await p.setProperty('audiotrack-session-id', '$session');
        await p.setProperty('audio-display', 'no');
        // One fixed output format, so the audio device is not reopened (a pause and a risk) between songs.
        await p.setProperty('audio-samplerate', '48000');
        await p.setProperty('audio-channels', 'stereo');
        // A longer audio buffer rides out short stalls of a busy phone instead of cutting the sound.
        await p.setProperty('audio-buffer', '0.5');
      }
      await applyEffects();
    } catch (e) {
      debugPrint('audio setup: $e');
    }
    await applyPerformance();
  }

  /// Performance mode: smaller picture cache and cheaper video decoding for weak phones.
  Future<void> applyPerformance() async {
    final light = store.reduce;
    PaintingBinding.instance.imageCache.maximumSizeBytes = (light ? 16 : 40) << 20;
    final p = player.platform;
    if (p is! NativePlayer) return;
    try {
      await p.setProperty('vd-lavc-fast', light ? 'yes' : 'no');
      await p.setProperty('vd-lavc-skiploopfilter', light ? 'nonref' : 'default');
      await p.setProperty('framedrop', light ? 'decoder+vo' : 'vo');
      await p.setProperty('vd-lavc-threads', light ? '2' : '0');
      // A small read-ahead buffer saves memory, which is what weak phones run short of.
      await p.setProperty('demuxer-max-bytes', light ? '6MiB' : '50MiB');
      await p.setProperty('demuxer-max-back-bytes', light ? '1MiB' : '10MiB');
    } catch (e) {
      debugPrint('performance: $e');
    }
  }

  Future<void> applyEffects([List<double>? gains]) async {
    final result = await native.invokeMapMethod<String, dynamic>('effects', {
      'on': store.get('eqOn', false),
      'gains': gains ?? (store.data['eqGains'] as List?)?.map((e) => (e as num).toDouble()).toList(),
      'bass': store.get('eqBass', 0),
      'loud': store.get('eqLoud', 0),
    });
    eqInfo = result;
  }

  Future<void> checkOutput() async {
    final p = player.platform;
    if (p is NativePlayer && current != null) audioOutput = await p.getProperty('current-ao');
  }

  /// Seconds of overlap between songs: crossfade, a tiny overlap for gapless, or none.
  double get _overlap {
    if (store.get('mixOn', true)) {
      // Automatic: no fixed limit, the mix lasts as long as the song's own ending allows.
      // Manual: never longer than the chosen number of seconds.
      if (store.get('mixAuto', true)) return 30;
      return (store.get('mixSecs', 12) as num).toDouble();
    }
    return store.get('gapless', false) ? 0.35 : 0;
  }

  final _mixer = Mixer();
  Future<void> _openLock = Future.value();

  /// How long the next song usually takes to start; the blend begins this much earlier.
  int _loadMs = 1200;

  /// If the app died while analysing or mixing last time, turns that part off so it cannot keep happening.
  Future<void> _checkCrash() async {
    try {
      final hit = await native.invokeMethod<String>('mixCrashed') ?? '';
      if (hit == 'mix') {
        store.set('mixOn', false);
      } else if (hit == 'analysis') {
        store.set('mixSmart', false);
      } else {
        return;
      }
      Future.delayed(const Duration(seconds: 2), () {
        toast(hit == 'mix'
            ? t('التطبيق قفل أثناء الدمج، فاتقفل الدمج. تقدر تفتحه من الإعدادات', 'The app closed while mixing, so mixing was turned off. You can turn it back on in Settings')
            : t('التطبيق قفل أثناء تحليل الأغاني، فاتقفل التحليل الذكي والدمج بقى عادي', 'The app closed while analysing songs, so smart analysis is off and mixing is plain'));
      });
    } catch (_) {}
  }

  void _guard(bool on) {
    try {
      unawaited(native.invokeMethod<void>('mixGuard', {'on': on}).catchError((Object _) {}));
    } catch (_) {}
  }

  /// Leaves a short note of what the player is doing, to explain a crash if one happens.
  void trail(String line) {
    try {
      unawaited(native.invokeMethod<void>('trail', line).catchError((Object _) {}));
    } catch (_) {}
  }

  /// Whether this song can blend into the next one at all.
  bool _mixable(Item item, Duration total) {
    if (_overlap == 0 || (item.video && !audioOnly && !item.asSong) || queue.length < 2) return false;
    if (repeat == 2 || sleepAtEnd || loopA != null) return false;
    if (index >= queue.length - 1 && repeat != 1) return false;
    final nx = queue[(index + 1) % queue.length];
    if (nx.video && !nx.asSong) return false;
    return total.inMilliseconds >= 25000;
  }

  /// How this song hands over to the next one: chosen by listening to both, or a plain
  /// overlap at the very end when they could not be analysed.
  MixPlan? get plan {
    final item = current;
    final secs = _overlap;
    final total = player.state.duration;
    if (item == null || total == Duration.zero || !_mixable(item, total)) return null;
    final next = queue[(index + 1) % queue.length];
    // Gapless: the silence at the end and start is skipped; without analysis, start a little early.
    if (secs < 1) {
      return (store.get('mixSmart', true) ? _mixer.plan(item, next, secs, speed) : null) ??
          MixPlan(total - Duration(milliseconds: (1200 * speed).round()), secs, Duration.zero);
    }
    if (!store.get('mixSmart', true)) return MixPlan(total - Duration(milliseconds: (6000 * speed).round()), 6, Duration.zero);
    final smart = _mixer.plan(item, next, secs, speed);
    if (smart != null) return smart;
    // Not analysed (yet, or at all): gapless if it is on, otherwise a plain short blend at the very end.
    if (store.get('gapless', false)) {
      return MixPlan(total - Duration(milliseconds: (1200 * speed).round()), 0.35, Duration.zero);
    }
    return MixPlan(total - Duration(milliseconds: (6000 * speed).round()), 6, Duration.zero);
  }

  /// Where in this song the blend into the next one starts, or null when it will not happen.
  Duration? get mixAt {
    final p = plan;
    return p != null && p.secs >= 1 ? p.at : null;
  }

  bool get mixing => _fade != null;

  /// Whether the second song is sped up or slowed a little to match the first one's tempo.
  bool get _beatOn => store.get('mixOn', true) && store.get('beatOn', true);

  Timer? _rampRate;

  bool _fadedDown = false;

  /// Without mixing: the song's volume sinks gently over its last seconds, and the next one rises the same way.
  void _softEnd(Item item, Duration position, Duration total) {
    final on = !store.get('mixOn', true) && store.get('fadeOn', false) &&
        !item.video && repeat != 2 && loopA == null && total.inSeconds >= 15;
    if (!on) {
      if (_fadedDown) {
        _fadedDown = false;
        player.setVolume(100);
      }
      return;
    }
    final left = (total - position).inMilliseconds / speed / 1000;
    if (left <= 3 && left >= 0) {
      final k = left / 3;
      player.setVolume(100 * k * k);
      _fadedDown = true;
    } else if (_fadedDown) {
      _fadedDown = false;
      player.setVolume(100);
    }
  }

  void _riseVolume(int token) {
    var step = 0;
    player.setVolume(0);
    Timer.periodic(const Duration(milliseconds: 100), (timer) {
      step++;
      if (token != _loadToken || step >= 30) {
        player.setVolume(100);
        timer.cancel();
        return;
      }
      final k = step / 30;
      player.setVolume(100 * k * k);
    });
  }

  /// After a beat-matched blend, brings the song back to its normal speed gently.
  void _easeRate(double from) {
    _rampRate?.cancel();
    var step = 0;
    _rampRate = Timer.periodic(const Duration(milliseconds: 250), (timer) {
      step++;
      final k = (step / 24).clamp(0.0, 1.0);
      player.setRate(from + (speed - from) * k);
      if (k >= 1) timer.cancel();
    });
  }

  void _transition(Duration position) {
    final item = current;
    if (_switching || item == null || !playing || _fade != null) return;
    final total = player.state.duration;
    _softEnd(item, position, total);
    if (!_mixable(item, total)) return;
    // Listen to the end of this song and the start of the next, once playback has settled.
    if (_overlap > 0 && store.get('mixSmart', true) && position > const Duration(seconds: 4)) {
      unawaited(_mixer.prepare(item));
      unawaited(_mixer.prepare(queue[(index + 1) % queue.length]));
    }
    final p = plan;
    if (p == null) return;
    final start = _tailFor == item.path ? _tailAt : p.at - Duration(milliseconds: ((_loadMs * 1.3 + 400) * speed).round());
    if (position >= start - const Duration(seconds: 9)) unawaited(_warm(queue[(index + 1) % queue.length]));
    if (_tailFor != item.path && position >= start - const Duration(seconds: 3)) {
      unawaited(_prepareTail(item, start));
    }
    if (_tailReady == item.path && position >= start - const Duration(milliseconds: 700)) unawaited(_handover(p));
  }

  String? _warmed;

  /// Where the old song's second copy was set to start; fixed once chosen, so the two never drift apart.
  Duration _tailAt = Duration.zero;

  /// Reads the start of the next file ahead of time, so the phone has it at hand when the blend begins.
  Future<void> _warm(Item next) async {
    if (_warmed == next.path || next.path.startsWith('content:')) return;
    _warmed = next.path;
    try {
      final f = await File(next.path).open();
      await f.read(1 << 20);
      final length = await f.length();
      if (length > (1 << 19)) {
        await f.setPosition(length - (1 << 18));
        await f.read(1 << 18);
      }
      await f.close();
    } catch (_) {}
  }

  Future<void> _prepareTail(Item item, Duration from) async {
    trail('prepare tail ${from.inSeconds}s');
    _tailFor = item.path;
    _tailAt = from;
    try {
      final ok = await native.invokeMethod<bool>('tailPrepare', {
        'path': item.path,
        'pos': from.inMilliseconds,
        'speed': speed,
      });
      if (ok == true && _tailFor == item.path) _tailReady = item.path;
    } catch (e) {
      debugPrint('mix: $e');
    }
  }

  Future<void> _handover(MixPlan plan) async {
    final secs = plan.secs;
    trail('handover ${secs.toStringAsFixed(1)}s next ${plan.nextStart.inSeconds}s');
    _tailReady = null;
    _guard(true);
    // Start the second copy at the exact moment the song reaches the point it was set to,
    // measured from the player itself, so nothing is skipped and nothing is repeated.
    try {
      final np = player.platform;
      if (np is NativePlayer) {
        final now = (double.tryParse(await np.getProperty('time-pos')) ?? 0) * 1000;
        final wait = ((_tailAt.inMilliseconds - now) / speed).round() - 70;
        if (wait < -400) {
          // Too late to line up: let the song end by itself.
          await native.invokeMethod<void>('tailStop').catchError((Object _) {});
          _guard(false);
          return;
        }
        trail('tail wait ${wait}ms');
        if (wait > 0) await Future.delayed(Duration(milliseconds: min(wait, 1500)));
      }
    } catch (_) {}
    final length = (secs * 1000).round();
    var passed = 0;
    // Claim the transition before any await so it cannot start twice.
    var loaded = false, held = 0;
    _fade = Timer.periodic(const Duration(milliseconds: 50), (timer) {
      // The old song stays at full volume until the next one is ready, then the blend runs in full.
      if (!loaded && (held += 50) < 4000) return;
      passed += 50;
      final k = (passed / length).clamp(0.0, 1.0);
      // Equal power curves: the loudness stays even while one song leaves and the next arrives.
      native.invokeMethod<void>('tailVolume', {'v': cos(k * pi / 2)}).catchError((Object _) {});
      if (loaded) player.setVolume(secs < 1 ? 100 : 100 * sin(k * pi / 2));
      if (k >= 1) _endFade();
    });
    _switching = true;
    final from = index, cuts = _cuts;
    final token0 = _loadToken + 1;
    try {
      // The old song continues on the second player; this one is silent until the next song is ready.
      // The old song's second copy starts first, and only then is this one silenced,
      // so there is no cut in between.
      // The second copy starts silent and rises while this player sinks, over a short moment,
      // so the change of player is never a hole or a repeated piece.
      await native.invokeMethod<void>('tailVolume', {'v': 0.0}).catchError((Object _) {});
      if (await native.invokeMethod<bool>('tailPlay') != true) {
        _endFade();
        return;
      }
      const steps = 8;
      for (var i = 1; i <= steps; i++) {
        final k = i / steps;
        native.invokeMethod<void>('tailVolume', {'v': sin(k * pi / 2)}).catchError((Object _) {});
        player.setVolume(100 * cos(k * pi / 2));
        await Future.delayed(const Duration(milliseconds: 25));
      }
      await player.setVolume(0);
      // Pause, next or previous pressed meanwhile wins over the automatic change.
      if (cuts != _cuts || index != from) return;
      saveResume();
      index = (index + 1) % queue.length;
      final clock = Stopwatch()..start();
      await _load(from: plan.nextStart > Duration.zero ? plan.nextStart : null);
      _loadMs = ((_loadMs * 0.5) + (clock.elapsedMilliseconds * 0.5)).round().clamp(300, 4000);
      trail('next song loaded in ${clock.elapsedMilliseconds} ms');
      loaded = true;
    } catch (e) {
      debugPrint('crossfade: $e');
      _endFade();
    } finally {
      _switching = false;
    }
  }

  /// Stops an overlap because something else was asked for.
  void _cancelFade() {
    _cuts++;
    _endFade();
  }

  void _endFade() {
    _fade?.cancel();
    _fade = null;
    _guard(false);
    _tailFor = _tailReady = null;
    native.invokeMethod<void>('tailStop').catchError((Object _) {});
    player.setVolume(100);
  }

  Future<void> pause() async {
    _userToken++;
    if (_fade != null) _cancelFade();
    await player.pause();
    saveResume();
  }

  /// Redraws everything with what is really playing, e.g. after returning from the background.
  void resync() {
    notifyListeners();
    sync();
  }

  /// Replaces the queue around the current item without interrupting it.
  void adopt(List<Item> items, int at) {
    _ordered = List.of(items);
    queue = List.of(items);
    index = at;
    if (shuffle) _shuffleQueue();
    audioOnly = false;
    updateVideoTrack();
    if (items[at].video) player.play();
    notifyListeners();
    sync();
  }

  void playList(List<Item> items, int start, {bool? shuffled}) {
    if (items.isEmpty) return;
    if (shuffled != null) {
      shuffle = shuffled;
      store.set('shuffle', shuffle);
    }
    _ordered = List.of(items);
    queue = List.of(items);
    index = start.clamp(0, items.length - 1);
    if (shuffle) _shuffleQueue(random: shuffled == true);
    audioOnly = false;
    _cancelFade();
    _load();
  }

  /// What is playing right now, to bring it back after something else was previewed.
  PlaySnapshot? snapshot() {
    if (current == null) return null;
    return PlaySnapshot(List.of(queue), List.of(_ordered), index, player.state.position, playing, audioOnly);
  }

  void restore(PlaySnapshot s) {
    _ordered = List.of(s.ordered);
    queue = List.of(s.queue);
    index = s.index;
    audioOnly = s.audioOnly;
    _cancelFade();
    _load(play: s.playing, from: s.position);
  }

  void _shuffleQueue({bool random = false}) {
    final first = random ? queue[Random().nextInt(queue.length)] : queue[index];
    queue = List.of(queue)
      ..remove(first)
      ..shuffle()
      ..insert(0, first);
    index = 0;
  }

  int _loadToken = 0, _userToken = 0;

  Future<void> _load({bool play = true, Duration? from, double? rate}) async {
    _rampRate?.cancel();
    final item = current;
    if (item == null) return;
    final token = ++_loadToken;
    trail('load ${item.title}${from != null ? ' from ${from.inSeconds}s' : ''}${rate != null ? ' rate ${rate.toStringAsFixed(2)}' : ''}');
    loopA = loopB = null;
    // Show the new title and cover at once, even while the screen is off.
    notifyListeners();
    await _ready;
    if (!item.path.startsWith('content:') && !await File(item.path).exists()) {
      toast(t('الملف غير موجود', 'File not found'));
      return;
    }
    // A newer tap replaced this one while it was waiting.
    if (token != _loadToken) return;
    Duration? start;
    final saved = store.map('resume')[item.path] as int?;
    if (item.video && saved != null && store.get('resumeOn', true)) start = Duration(milliseconds: saved);
    start = from ?? start;
    // An explicit zero, so a start point used for fading is never reused.
    final asked = _userToken;
    // One file opens at a time, and the picture is switched off before the open for songs,
    // so a closed video screen can never be called back while the next file is being opened.
    final before = _openLock;
    final mine = Completer<void>();
    _openLock = mine.future;
    try {
      await before.timeout(const Duration(seconds: 16), onTimeout: () {});
      if (token != _loadToken) return;
      await player.setVideoTrack(item.video && !audioOnly ? VideoTrack.auto() : VideoTrack.no());
      try {
        // Lyrics files next to songs must never be opened as subtitles.
        await (player.platform as NativePlayer).setProperty('sub-auto', item.video ? 'fuzzy' : 'no');
      } catch (_) {}
      await player.open(Media(item.path, start: start ?? Duration.zero), play: play).timeout(const Duration(seconds: 15));
    } on TimeoutException {
      toast(t('الملف بطيء في الفتح', 'The file is slow to open'));
    } finally {
      mine.complete();
    }
    if (token != _loadToken) return;
    if (play) {
      // If the song still has not started a moment later, start it, unless the user paused or chose another.
      Future.delayed(const Duration(seconds: 3), () {
        final s = player.state;
        if (token == _loadToken && asked == _userToken && !s.playing && !s.completed && current == item) {
          player.play();
        }
      });
    }
    await player.setRate(rate ?? speed);
    if (_fadedDown) {
      _fadedDown = false;
      _riseVolume(token);
    }
    await updateVideoTrack();
    final plays = store.map('plays');
    final old = plays[item.path] as Map?;
    plays[item.path] = {'n': ((old?['n'] as int?) ?? 0) + 1, 't': DateTime.now().millisecondsSinceEpoch};
    store.save();
    notifyListeners();
    sync();
    if ((!item.video || item.asSong) && store.get('autoLyrics', true)) unawaited(autoFetchLyrics(item));
  }

  Future<void> updateVideoTrack() async {
    final show = current?.video == true && !audioOnly;
    await player.setVideoTrack(show ? VideoTrack.auto() : VideoTrack.no());
  }

  Future<void> setAudioOnly(bool value) async {
    audioOnly = value;
    await updateVideoTrack();
    notifyListeners();
    sync();
  }

  Future<void> toggle() async {
    if (current == null) return;
    _userToken++;
    if (_fade != null) _cancelFade();
    if (player.state.completed) {
      await player.seek(Duration.zero);
      await player.play();
    } else {
      await player.playOrPause();
    }
  }

  Future<void> seek(Duration to) async {
    final total = player.state.duration;
    var p = to < Duration.zero ? Duration.zero : to;
    if (total > Duration.zero && p > total) p = total;
    await player.seek(p);
    sync(position: p);
  }

  Future<void> seekBy(int seconds) => seek(player.state.position + Duration(seconds: seconds));

  void next() {
    if (queue.isEmpty) return;
    _cancelFade();
    saveResume();
    index = (index + 1) % queue.length;
    _load();
  }

  void previous() {
    if (queue.isEmpty) return;
    _cancelFade();
    saveResume();
    index = (index - 1 + queue.length) % queue.length;
    _load();
  }

  void jump(int i) {
    _cancelFade();
    saveResume();
    index = i;
    _load();
  }

  void _completed() {
    // The old song ending while the next one is being opened must not skip a song.
    if (_switching) return;
    final item = current;
    if (item != null) {
      store.map('resume').remove(item.path);
      if (item.video) store.map('watched')[item.path] = true;
    }
    if (sleepAtEnd) {
      sleepAtEnd = false;
      player.pause();
      notifyListeners();
    } else if (repeat == 2) {
      _load();
    } else if (index < queue.length - 1 || repeat == 1) {
      index = (index + 1) % queue.length;
      _load();
    }
  }

  void toggleShuffle() {
    shuffle = !shuffle;
    store.set('shuffle', shuffle);
    final item = current;
    if (item != null) {
      if (shuffle) {
        _shuffleQueue();
      } else {
        queue = _ordered.where((i) => queue.any((q) => q.path == i.path)).toList()
          ..addAll(queue.where((q) => !_ordered.any((i) => i.path == q.path)));
        index = max(0, queue.indexWhere((i) => i.path == item.path));
      }
    }
    notifyListeners();
  }

  void cycleRepeat() {
    repeat = (repeat + 1) % 3;
    store.set('repeat', repeat);
    notifyListeners();
  }

  Future<void> setSpeed(double value) async {
    speed = double.parse(value.clamp(0.25, 4.0).toStringAsFixed(2));
    _rampRate?.cancel();
    await player.setRate(speed);
    notifyListeners();
    sync();
  }

  void enqueue(Iterable<Item> items, {bool next = false}) {
    if (queue.isEmpty) {
      playList(items.toList(), 0);
      return;
    }
    var at = next ? index + 1 : queue.length;
    for (final i in items) {
      queue.insert(at++, i);
      _ordered.add(i);
    }
    toast(t('تمت الإضافة للقائمة', 'Added to queue'));
    notifyListeners();
  }

  void reorderQueue(int from, int to) {
    if (to > from) to--;
    queue.insert(to, queue.removeAt(from));
    // Follow the playing song by position, which also works when a song is queued twice.
    if (from == index) {
      index = to;
    } else {
      if (from < index) index--;
      if (to <= index) index++;
    }
    notifyListeners();
  }

  void removeAt(int i) {
    if (i == index) return;
    queue.removeAt(i);
    if (i < index) index--;
    notifyListeners();
  }

  Future<void> remove(String path) async {
    if (current?.path == path) {
      await stop();
    } else {
      final item = current;
      queue.removeWhere((i) => i.path == path);
      index = queue.indexWhere((i) => identical(i, item));
      notifyListeners();
    }
  }

  void renamed(String from, String to) {
    final fresh = lib.byPath[to];
    if (fresh == null) return;
    queue = [for (final i in queue) i.path == from ? fresh : i];
    _ordered = [for (final i in _ordered) i.path == from ? fresh : i];
    notifyListeners();
  }

  Future<void> stop() async {
    saveResume();
    _cancelFade();
    await native.invokeMethod<void>('tailStop').catchError((Object _) {});
    await player.stop();
    queue = [];
    _ordered = [];
    index = -1;
    sleepAt = null;
    notifyListeners();
    await native.invokeMethod('state', {'playing': false, 'video': false});
    await native.invokeMethod('stopService');
  }

  void saveResume() {
    final item = current;
    if (item == null || !item.video) return;
    final pos = player.state.position.inMilliseconds, total = player.state.duration.inMilliseconds;
    if (total < 60000) return;
    if (pos > 5000 && pos < total * 0.95) {
      store.map('resume')[item.path] = pos;
    } else if (pos >= total * 0.95) {
      store.map('resume').remove(item.path);
      store.map('watched')[item.path] = true;
    }
    store.save();
  }

  void setSleep(Duration? after, {bool atEnd = false}) {
    sleepAt = after == null ? null : DateTime.now().add(after);
    sleepAtEnd = atEnd;
    player.setVolume(100);
    notifyListeners();
  }

  Duration _lastPos = Duration.zero;
  int _stall = 0;

  void _everySecond() {
    final item = current;
    if (item == null) return;
    _tick++;
    // The mini player widget shows the song's progress; only its bar is redrawn, every few seconds.
    if (playing && _tick % 5 == 0) {
      native.invokeMethod<void>('widgetProgress', {
        'position': player.state.position.inMilliseconds,
        'duration': player.state.duration.inMilliseconds,
      }).catchError((Object _) {});
    }
    // Playing but the position does not move: the output is stuck. Reopen it, then start again.
    if (playing && !player.state.buffering && !_switching && _fade == null) {
      final pos = player.state.position, total = player.state.duration;
      if (pos == _lastPos && pos > const Duration(seconds: 2) && total - pos > const Duration(seconds: 3)) {
        _stall++;
        if (_stall == 2) {
          trail('stalled at ${pos.inSeconds}s: reload audio');
          unawaited(reloadAudio());
        } else if (_stall == 4) {
          trail('stalled: play again');
          unawaited(player.play());
        }
      } else {
        _stall = 0;
      }
      _lastPos = pos;
    } else {
      _stall = 0;
    }
    if (playing && !player.state.buffering) {
      final stats = store.map('stats');
      final key = item.video ? 'video' : 'audio';
      stats[key] = ((stats[key] as int?) ?? 0) + 1;
      if (_tick % 10 == 0) {
        saveResume();
        store.save();
      }
    }
    final end = sleepAt;
    if (end != null) {
      final left = end.difference(DateTime.now()).inSeconds;
      if (left <= 0) {
        sleepAt = null;
        pause();
        player.setVolume(100);
        notifyListeners();
      } else if (left <= 10) {
        player.setVolume(left * 10.0);
      }
    }
  }

  // ---------- the sung line, shown in the notification ----------
  String lyricNow = '';
  String _lyricPath = '';
  List<Line> _lyricLines = const [];
  int _lyricIndex = -2;
  bool _favShown = false;

  List<Line> _loadLyricLines(Item item) {
    try {
      final saved = store.map('lyrics')[item.path] as Map?;
      var text = '${saved?['synced'] ?? ''}';
      if (text.isEmpty && saved == null && !item.path.startsWith('content:')) {
        final dot = item.path.lastIndexOf('.');
        if (dot > 0) {
          final file = File('${item.path.substring(0, dot)}.lrc');
          if (file.existsSync()) text = file.readAsStringSync();
        }
      }
      return text.isEmpty ? const [] : parseLrc(text);
    } catch (_) {
      return const [];
    }
  }

  void _lyricTick(Duration p) {
    final item = current;
    if (item == null || !store.get('lyricNotif', true)) {
      if (lyricNow.isNotEmpty) {
        lyricNow = '';
        unawaited(sync());
      }
      return;
    }
    // Rebuilt whenever the song changes or its saved lyrics appear or change.
    final stored = store.map('lyrics')[item.path] as Map?;
    final key = '${item.path}|${stored == null ? -1 : '${stored['synced'] ?? ''}'.length}';
    if (_lyricPath != key) {
      _lyricPath = key;
      _lyricLines = _loadLyricLines(item);
      _lyricIndex = -2;
    }
    if (_lyricLines.isEmpty) {
      if (lyricNow.isNotEmpty) {
        lyricNow = '';
        unawaited(sync());
      }
      return;
    }
    final saved = store.map('lyrics')[item.path] as Map?;
    final ms = p.inMilliseconds + ((saved?['offset'] as int?) ?? 0);
    var lo = 0, hi = _lyricLines.length - 1, at = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (_lyricLines[mid].ms <= ms) {
        at = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    if (at == _lyricIndex) return;
    _lyricIndex = at;
    lyricNow = at >= 0 ? _lyricLines[at].text : '';
    unawaited(sync(position: p));
  }

  /// Tells Android what is playing (notification, lock screen, picture in picture).
  Future<void> sync({Duration? position}) async {
    final item = current;
    if (item == null) return;
    try {
      await native.invokeMethod('state', {
        'playing': playing,
        'video': videoOpen && item.video && !audioOnly,
        'mix': store.get('mix', false),
        'w': player.state.width ?? (item.width > 0 ? item.width : 16),
        'h': player.state.height ?? (item.height > 0 ? item.height : 9),
      });
      final art = await lib.thumb(item);
      if (current?.path != item.path) return;
      await native.invokeMethod('notify', {
        'title': item.name,
        'artist': item.subtitle,
        'art': art,
        'lyric': lyricNow,
        'fav': store.isFav(item.path),
        'playing': playing,
        'position': (position ?? player.state.position).inMilliseconds,
        'duration': player.state.duration.inMilliseconds,
        'speed': speed,
      });
    } on PlatformException catch (e) {
      debugPrint('notification: ${e.message}');
    }
  }
}

/// A saved moment of playback: the list, the song and where it was.
class PlaySnapshot {
  PlaySnapshot(this.queue, this.ordered, this.index, this.position, this.playing, this.audioOnly);
  final List<Item> queue, ordered;
  final int index;
  final Duration position;
  final bool playing, audioOnly;
}
