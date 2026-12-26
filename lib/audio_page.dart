import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'actions.dart';
import 'core.dart';
import 'lyrics.dart';
import 'sheets.dart';
import 'trim_page.dart';
import 'ui.dart';
import 'video_page.dart';
import 'viz.dart';

class AudioPage extends StatefulWidget {
  const AudioPage({super.key});
  @override
  State<AudioPage> createState() => _AudioPageState();
}

class _AudioPageState extends State<AudioPage> {
  bool lyrics = false;

  /// The video of a video song shown right here in the music player (the MV button).
  bool _mv = false;
  double tapX = 0;
  double pulled = 0;

  @override
  void initState() {
    super.initState();
    lyricsBar.value = false;
  }

  bool? _sideways;

  /// Sideways the system bar slides away, as in a game; a swipe from the edge brings it back for a moment.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final sideways = MediaQuery.orientationOf(context) == Orientation.landscape;
    if (sideways == _sideways) return;
    _sideways = sideways;
    SystemChrome.setEnabledSystemUIMode(sideways ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
  }

  @override
  void dispose() {
    _pillTimer?.cancel();
    _pill?.remove();
    // The video player keeps its own full screen when it replaces this page.
    if (!pc.videoOpen) SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    // The picture was only wanted here: give the video decoder back when leaving.
    if (_mv) Future.microtask(() => pc.setAudioOnly(true));
    super.dispose();
  }

  Widget _action(IconData icon, String tip, VoidCallback onTap, {bool on = false}) => IconButton(
        tooltip: tip,
        onPressed: onTap,
        isSelected: on,
        color: on ? Theme.of(context).colorScheme.primary : null,
        icon: Icon(icon),
      );

  Future<void> _toggleMv() async {
    final on = !_mv;
    setState(() => _mv = on);
    await pc.setAudioOnly(!on);
  }

  /// A video playing as a song: the MV button shows its picture right here, and the same button hides it.
  Widget _withBack(Widget art, Item item) {
    if (!item.video) return art;
    final showing = _mv && !pc.audioOnly;
    return Stack(fit: StackFit.expand, children: [
      if (showing)
        ColoredBox(
          color: Colors.black,
          child: Video(
            controller: pc.video,
            controls: NoVideoControls,
            fit: BoxFit.contain,
            pauseUponEnteringBackgroundMode: false,
          ),
        )
      else
        art,
      Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: FilledButton.tonalIcon(
            onPressed: _toggleMv,
            icon: Icon(showing ? Icons.close_rounded : Icons.ondemand_video_rounded, size: 18),
            label: Text(showing ? t('إخفاء الفيديو', 'Hide video') : 'MV'),
          ),
        ),
      ),
    ]);
  }

  Future<void> _showVideo() async {
    _mv = false;
    await pc.setAudioOnly(false);
    if (mounted) Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const VideoPage()));
  }

  List<PlayerAction> _actions() {
    final item = pc.current;
    if (item == null) return const [];
    return [
      PlayerAction('lyrics', Icons.lyrics_outlined, t('الكلمات', 'Lyrics'), () {
        if (mounted) setState(() => lyrics = !lyrics);
      }, on: lib.hasLyrics(item)),
      PlayerAction('viz', Icons.equalizer_rounded, t('مرئي الموسيقى', 'Music visualizer'), vizSheet,
          on: store.get('viz', false)),
      PlayerAction('speed', Icons.speed_rounded, t('السرعة', 'Speed'), speedSheet, on: pc.speed != 1),
      PlayerAction('equalizer', Icons.graphic_eq_rounded, t('المعادل', 'Equalizer'), equalizerSheet,
          on: store.get('eqOn', false)),
      PlayerAction('sleep', Icons.bedtime_outlined, t('مؤقت النوم', 'Sleep timer'), sleepSheet,
          on: pc.sleepAt != null || pc.sleepAtEnd),
      PlayerAction('queue', Icons.queue_music_rounded, t('قائمة الانتظار', 'Queue'), queueSheet),
      PlayerAction('playlist', Icons.playlist_add_rounded, t('إضافة لقائمة', 'Add to playlist'),
          () => addToPlaylistSheet([item])),
      PlayerAction('edit', Icons.edit_note_rounded, t('تعديل البيانات', 'Edit info'), () => editSheet(item)),
      PlayerAction('trim', Icons.content_cut_rounded, t('قص ورنة', 'Trim'), () {
        navKey.currentState?.push(MaterialPageRoute(builder: (_) => TrimPage(item)));
      }),
      PlayerAction('share', Icons.share_rounded, t('مشاركة', 'Share'), () => shareItem(item)),
      if (item.video) PlayerAction('video', Icons.fullscreen_rounded, t('الفيديو بملء الشاشة', 'Full screen video'), _showVideo),
    ];
  }

  /// Swiping down closes the page with the very same animation as the back button.
  Widget _draggable(Widget child) => GestureDetector(
        behavior: HitTestBehavior.translucent,
        onVerticalDragStart: (_) => pulled = 0,
        onVerticalDragUpdate: (d) => pulled += d.delta.dy,
        onVerticalDragEnd: (d) {
          final speed = d.primaryVelocity ?? 0;
          if ((pulled > 90 && speed >= 0) || speed > 600) Navigator.maybePop(context);
        },
        child: child,
      );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([pc, store, lib]),
      builder: (context, _) {
        final item = pc.current;
        if (item == null) {
          return Scaffold(appBar: AppBar(), body: Center(child: Text(t('لا يوجد تشغيل', 'Nothing playing'))));
        }
        return Scaffold(
          body: Backdrop(
            strong: true,
            child: SafeArea(
              child: OrientationBuilder(builder: (context, orientation) {
                final wide = orientation == Orientation.landscape;
                return AnimatedSwitcher(
                  duration: Duration(milliseconds: store.reduce ? 0 : 350),
                  child: lyrics ? (wide ? _lyricsWide(item) : _lyricsTall(item)) : _draggable(_player(item, wide)),
                );
              }),
            ),
          ),
        );
      },
    );
  }

  Widget _player(Item item, bool wide) => Column(key: const ValueKey('player'), children: [
        Row(children: [
          IconButton(
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 32),
          ),
          Expanded(
            child: Text('${pc.index + 1} / ${pc.queue.length}',
                textAlign: TextAlign.center, textDirection: TextDirection.ltr),
          ),
          IconButton(
            tooltip: t('المزيد', 'More'),
            onPressed: () => moreSheet(
              audioBar,
              _actions,
              onChanged: () {
                if (mounted) setState(() {});
              },
              fileOptions: () => itemMenu(item),
            ),
            icon: const Icon(Icons.more_vert),
          ),
        ]),
        Expanded(
          child: wide
              ? Row(textDirection: TextDirection.ltr, children: [
                  Expanded(child: _artwork(item)),
                  Expanded(child: Center(child: SingleChildScrollView(child: _controls(item)))),
                ])
              : Column(children: [Expanded(child: _artwork(item)), _controls(item)]),
        ),
      ]);

  Widget _lyricsHeader(Item item) => _draggable(
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
          leading: Art(item, size: 48),
          title: Name(item.name),
          subtitle: Text(item.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            if (store.map('lyrics')[item.path] != null || lib.hasLyrics(item))
              ValueListenableBuilder<bool>(
                valueListenable: lyricsBar,
                builder: (_, open, __) => IconButton(
                  tooltip: t('خيارات الكلمات', 'Lyrics options'),
                  isSelected: open,
                  color: open ? Theme.of(context).colorScheme.primary : null,
                  onPressed: () => lyricsBar.value = !open,
                  icon: const Icon(Icons.display_settings_rounded),
                ),
              ),
            IconButton.filledTonal(
              tooltip: t('إغلاق الكلمات', 'Close lyrics'),
              onPressed: () {
                lyricsBar.value = false;
                setState(() => lyrics = false);
              },
              icon: const Icon(Icons.close_rounded),
            ),
          ]),
        ),
      );

  Widget _transport({double size = 34}) => Directionality(
        textDirection: TextDirection.ltr,
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          IconButton(iconSize: size, onPressed: pc.previous, icon: const Icon(Icons.skip_previous_rounded)),
          const SizedBox(width: 16),
          IconButton.filled(
            iconSize: size,
            onPressed: pc.toggle,
            icon: Icon(pc.playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
          ),
          const SizedBox(width: 16),
          IconButton(iconSize: size, onPressed: pc.next, icon: const Icon(Icons.skip_next_rounded)),
        ]),
      );

  /// Portrait lyrics: full height text with a compact player below.
  Widget _lyricsTall(Item item) => Column(key: const ValueKey('lyrics'), children: [
        _lyricsHeader(item),
        Expanded(child: LyricsView(item, key: ValueKey(item.path))),
        const SeekBar(mix: true),
        _transport(),
        const SizedBox(height: 4),
      ]);

  /// Landscape lyrics: player on the left, the words get the full height on the right.
  Widget _lyricsWide(Item item) => Row(key: const ValueKey('lyricsWide'), textDirection: TextDirection.ltr, children: [
        SizedBox(
          width: (MediaQuery.sizeOf(context).width * 0.38).clamp(240.0, 360.0),
          child: Column(children: [
            _lyricsHeader(item),
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: AspectRatio(aspectRatio: 1, child: _withBack(Art(item, radius: 20, hero: true), item)),
                ),
              ),
            ),
            const SeekBar(mix: true),
            _transport(size: 28),
          ]),
        ),
        Expanded(child: LyricsView(item, key: ValueKey(item.path))),
      ]);

  final _artKey = GlobalKey();
  OverlayEntry? _pill;
  Timer? _pillTimer;

  /// Small glass pill for the double-tap skip, instead of a wide snack bar.
  void _seekPill(String text, bool forward) {
    _pill?.remove();
    _pillTimer?.cancel();
    // Right under the artwork, in the free space above the controls.
    final screen = MediaQuery.sizeOf(context);
    final sideways = screen.width > screen.height;
    var top = screen.height * 0.58;
    var left = 0.0, width = screen.width;
    final box = _artKey.currentContext?.findRenderObject();
    if (box is RenderBox && box.attached) {
      final at = box.localToGlobal(Offset.zero);
      // Centred on the artwork itself; on its lower part when the screen is turned sideways.
      left = at.dx;
      width = box.size.width;
      top = sideways ? at.dy + box.size.height - 64 : at.dy + box.size.height - 8;
    }
    final entry = OverlayEntry(
      builder: (context) => Positioned(
        left: left,
        width: width,
        top: top,
        child: IgnorePointer(
          child: Center(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(30),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.38),
                    borderRadius: BorderRadius.circular(30),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(forward ? Icons.fast_forward_rounded : Icons.fast_rewind_rounded, color: Colors.white, size: 20),
                    const SizedBox(width: 8),
                    Text(text,
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.4,
                            decoration: TextDecoration.none)),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    _pill = entry;
    Overlay.of(context).insert(entry);
    _pillTimer = Timer(const Duration(milliseconds: 800), () {
      entry.remove();
      if (_pill == entry) _pill = null;
    });
  }

  Widget _artwork(Item item) => LayoutBuilder(
        builder: (context, box) => GestureDetector(
          key: _artKey,
          behavior: HitTestBehavior.opaque,
          onDoubleTapDown: (d) => tapX = d.localPosition.dx,
          onDoubleTap: () {
            final forward = tapX > box.maxWidth / 2;
            pc.seekBy(forward ? store.seekStep : -store.seekStep);
            _seekPill('${forward ? '+' : '−'}${store.seekStep}s', forward);
          },
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: AspectRatio(
                aspectRatio: 1,
                child: AnimatedScale(
                  scale: pc.playing ? 1 : 0.86,
                  duration: const Duration(milliseconds: 450),
                  curve: Curves.easeOutBack,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(32),
                      boxShadow: store.reduce
                          ? null
                          : [BoxShadow(color: tint[0].withValues(alpha: 0.55), blurRadius: 48, spreadRadius: 2)],
                    ),
                    child: Hero(
                      tag: 'art',
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(32),
                        child: Stack(fit: StackFit.expand, children: [
                          _withBack(Art(item, radius: 32, hero: true), item),
                          if (store.get('viz', false) && pc.playing)
                            const Align(
                              alignment: Alignment.bottomCenter,
                              child: FractionallySizedBox(heightFactor: 0.45, widthFactor: 1, child: VizView()),
                            ),
                        ]),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  /// Off: plain arrows. All: arrows lit. One song: lit with a "1" badge. A short message says which.
  Widget repeatButton() {
    final scheme = Theme.of(context).colorScheme;
    final names = [
      t('بدون تكرار', 'Repeat off'),
      t('تكرار كل الأغاني', 'Repeat all songs'),
      t('تكرار هذه الأغنية', 'Repeat this song'),
    ];
    return Tooltip(
      message: names[pc.repeat],
      child: GestureDetector(
        onTap: () {
          pc.cycleRepeat();
          toast(names[pc.repeat]);
        },
        child: Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: pc.repeat > 0 ? scheme.primary.withValues(alpha: 0.2) : Colors.transparent,
          ),
          child: Stack(alignment: Alignment.center, children: [
            Icon(Icons.repeat_rounded, color: pc.repeat > 0 ? scheme.primary : null),
            if (pc.repeat == 2)
              Positioned(
                right: 9,
                top: 9,
                child: CircleAvatar(
                  radius: 7,
                  backgroundColor: scheme.primary,
                  child: Text('1',
                      textScaler: TextScaler.noScaling,
                      style: TextStyle(fontSize: 10, height: 1, fontWeight: FontWeight.w700, color: scheme.onPrimary)),
                ),
              ),
          ]),
        ),
      ),
    );
  }

  Widget _controls(Item item) {
    final shown = audioBar.shown(_actions());
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Glass(
        radius: 30,
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            contentPadding: const EdgeInsetsDirectional.only(start: 16, end: 12),
            title: Name(item.name, style: Theme.of(context).textTheme.titleLarge),
            subtitle: Text(item.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: _action(
              store.isFav(item.path) ? Icons.favorite : Icons.favorite_border,
              t('المفضلة', 'Favorite'),
              () => store.toggleFav(item.path),
              on: store.isFav(item.path),
            ),
          ),
          const SeekBar(mix: true),
          Directionality(
            textDirection: TextDirection.ltr,
            child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
              _action(Icons.shuffle_rounded, t('عشوائي', 'Shuffle'), pc.toggleShuffle, on: pc.shuffle),
              IconButton(iconSize: 40, onPressed: pc.previous, icon: const Icon(Icons.skip_previous_rounded)),
              IconButton.filled(
                iconSize: 42,
                onPressed: pc.toggle,
                icon: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  transitionBuilder: (child, a) => ScaleTransition(scale: a, child: child),
                  child:
                      Icon(pc.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, key: ValueKey(pc.playing)),
                ),
              ),
              IconButton(iconSize: 40, onPressed: pc.next, icon: const Icon(Icons.skip_next_rounded)),
              repeatButton(),
            ]),
          ),
          if (shown.isNotEmpty)
            Directionality(
              textDirection: TextDirection.ltr,
              child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                for (final a in shown) _action(a.icon, a.label, a.run, on: a.on),
              ]),
            ),
        ]),
      ),
    );
  }
}
