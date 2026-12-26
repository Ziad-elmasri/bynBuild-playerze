import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'actions.dart';
import 'core.dart';
import 'sheets.dart';
import 'status.dart';
import 'trim_page.dart';
import 'ui.dart';

class VideoPage extends StatefulWidget {
  const VideoPage({super.key});
  @override
  State<VideoPage> createState() => _VideoPageState();
}

class _VideoPageState extends State<VideoPage> {
  static int pages = 0;
  static const fits = [
    ('احتواء', 'Fit'),
    ('ملء الشاشة (قص)', 'Fill (crop)'),
    ('تمديد', 'Stretch'),
    ('الحجم الأصلي', 'Original'),
    ('16:9', '16:9'),
    ('4:3', '4:3'),
  ];

  bool controls = true;
  bool locked = false;
  bool userRotated = false;
  bool leaving = false;
  bool holding = false;
  _Osd? osd;
  int skipped = 0;
  Timer? hideTimer, osdTimer;
  Offset tap = Offset.zero;
  String? dragKind;
  double dragValue = 0;
  Duration dragTo = Duration.zero;
  StreamSubscription<int?>? sizeSub;

  @override
  void initState() {
    super.initState();
    pages++;
    pc.videoOpen = true;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    sizeSub = pc.player.stream.width.listen((_) => _autoRotate());
    _autoRotate();
    _autoHide();
    pc.sync();
  }

  @override
  void dispose() {
    hideTimer?.cancel();
    osdTimer?.cancel();
    sizeSub?.cancel();
    // A newer video page may already be on screen; leave its playback alone.
    if (--pages > 0) {
      super.dispose();
      return;
    }
    pc.videoOpen = false;
    pc.saveResume();
    if (!pc.audioOnly && pc.current?.video == true) pc.player.pause();
    native.invokeMethod('orient', {'mode': 'auto'});
    applyBrightness();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    pc.sync();
    super.dispose();
  }

  void _autoRotate() {
    if (userRotated || leaving) return;
    final w = pc.player.state.width ?? pc.current?.width ?? 0;
    final h = pc.player.state.height ?? pc.current?.height ?? 0;
    if (w > 0 && h > 0) native.invokeMethod('orient', {'mode': w > h ? 'landscape' : 'portrait'});
  }

  void _autoHide() {
    hideTimer?.cancel();
    hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && pc.playing) setState(() => controls = false);
    });
  }

  void _show(IconData icon, String text, {bool keep = false, double? level, int side = 0}) {
    osdTimer?.cancel();
    setState(() => osd = _Osd(icon, text, level, side));
    if (!keep) {
      osdTimer = Timer(const Duration(milliseconds: 900), () {
        skipped = 0;
        if (mounted) setState(() => osd = null);
      });
    }
  }

  void _skip(bool forward) {
    // Repeated double taps add up: 10s, 20s, 30s...
    if (osd?.side != (forward ? 1 : -1)) skipped = 0;
    skipped += store.seekStep;
    pc.seekBy(forward ? store.seekStep : -store.seekStep);
    _show(forward ? Icons.fast_forward_rounded : Icons.fast_rewind_rounded, '${forward ? '+' : '-'}${skipped}s',
        side: forward ? 1 : -1);
  }

  void _hold(bool start) {
    final action = store.get('longPress', 'speed');
    if (start) {
      holding = true;
      if (action == 'speed') {
        final rate = store.get('longSpeed', 2.0);
        pc.player.setRate(rate);
        _show(Icons.fast_forward_rounded, '${rate}x', keep: true);
      } else if (action == 'pause') {
        pc.player.pause();
        _show(Icons.pause_rounded, t('إيقاف مؤقت', 'Paused'), keep: true);
      } else if (action == 'mute') {
        pc.player.setVolume(0);
        _show(Icons.volume_off_rounded, t('صامت', 'Muted'), keep: true);
      }
    } else if (holding) {
      holding = false;
      if (action == 'speed') pc.player.setRate(pc.speed);
      if (action == 'pause') pc.player.play();
      if (action == 'mute') pc.player.setVolume(100);
      setState(() => osd = null);
    }
  }

  // Zoom state (pinch) and which gesture the current touch turned out to be.
  final xf = ValueNotifier<(double, Offset)>((1.0, Offset.zero));
  int _kind = 0; // 0 undecided, 1 pinch zoom, 2 vertical (brightness / volume), 3 horizontal seek
  double _zoomBase = 1;
  Offset _panBase = Offset.zero, _focalBase = Offset.zero, _moved = Offset.zero;

  void _zoomTo(double z, Offset pan, Size size) {
    z = z.clamp(1.0, 5.0);
    final mx = size.width * (z - 1) / 2, my = size.height * (z - 1) / 2;
    xf.value = (z, Offset(pan.dx.clamp(-mx, mx), pan.dy.clamp(-my, my)));
  }

  void _scaleStart(ScaleStartDetails d, Size size) {
    _kind = d.pointerCount >= 2 ? 1 : 0;
    _moved = Offset.zero;
    _zoomBase = xf.value.$1;
    _panBase = xf.value.$2;
    _focalBase = d.localFocalPoint;
    dragTo = pc.player.state.position;
    dragKind = null;
    if (_kind == 0) {
      final kind = d.localFocalPoint.dx < size.width / 2 ? 'brightness' : 'volume';
      native.invokeMethod<double>(kind).then((v) {
        dragValue = v ?? 0.5;
        pendingKind = kind;
      });
    }
  }

  String? pendingKind;

  void _scaleUpdate(ScaleUpdateDetails d, Size size) {
    if (d.pointerCount >= 2 && _kind != 1) {
      // A second finger arrived: this touch is a pinch, whatever it was before.
      _kind = 1;
      dragKind = null;
      _zoomBase = xf.value.$1;
      _panBase = xf.value.$2;
      _focalBase = d.localFocalPoint;
      setState(() => osd = null);
    }
    if (_kind == 1) {
      _zoomTo(_zoomBase * d.scale, _panBase + (d.localFocalPoint - _focalBase), size);
      _show(Icons.zoom_in_rounded, '×${xf.value.$1.toStringAsFixed(1)}');
      return;
    }
    if (_kind == 0) {
      _moved += d.focalPointDelta;
      if (_moved.distance < 16) return;
      _kind = _moved.dx.abs() > _moved.dy.abs() * 1.2 ? 3 : 2;
      if (_kind == 2) dragKind = pendingKind;
    }
    if (_kind == 2) {
      _verticalUpdate(d.focalPointDelta.dy, size.height);
    } else if (_kind == 3) {
      dragTo += Duration(milliseconds: (d.focalPointDelta.dx / size.width * 90000).round());
      final total = pc.player.state.duration;
      if (dragTo < Duration.zero) dragTo = Duration.zero;
      if (dragTo > total) dragTo = total;
      _show(dragTo >= pc.player.state.position ? Icons.fast_forward_rounded : Icons.fast_rewind_rounded,
          '${fmt(dragTo.inMilliseconds)} / ${fmt(total.inMilliseconds)}',
          keep: true);
    }
  }

  void _scaleEnd(ScaleEndDetails d) {
    if (_kind == 3) {
      pc.seek(dragTo);
      setState(() => osd = null);
    }
    if (_kind == 1 && xf.value.$1 < 1.04) xf.value = (1.0, Offset.zero);
    dragKind = null;
    _kind = 0;
  }

  void _verticalUpdate(double dy, double height) {
    final kind = dragKind;
    if (kind == null) return;
    dragValue = (dragValue - dy / height * 1.3).clamp(0.0, 1.0);
    native.invokeMethod(kind, {'value': dragValue});
    final icon = kind == 'brightness'
        ? (dragValue > 0.5 ? Icons.brightness_high_rounded : Icons.brightness_low_rounded)
        : dragValue == 0
            ? Icons.volume_off_rounded
            : (dragValue > 0.5 ? Icons.volume_up_rounded : Icons.volume_down_rounded);
    _show(icon, '${(dragValue * 100).round()}%', level: dragValue);
  }

  void _tracks() {
    final tracks = pc.player.state.tracks;
    final now = pc.player.state.track;
    String label(String id, String? title, String? language) => id == 'no'
        ? t('إيقاف', 'Off')
        : id == 'auto'
            ? t('تلقائي', 'Auto')
            : [title, language].whereType<String>().join(' - ').ifEmpty('#$id');
    sheet((context) => ListView(shrinkWrap: true, children: [
          ListTile(title: Text(t('الصوت', 'Audio track'))),
          for (final a in tracks.audio)
            option(context, Icons.audiotrack, label(a.id, a.title, a.language), () => pc.player.setAudioTrack(a),
                selected: now.audio.id == a.id),
          ListTile(title: Text(t('الترجمة', 'Subtitles'))),
          for (final s in tracks.subtitle)
            option(context, Icons.subtitles, label(s.id, s.title, s.language), () => pc.player.setSubtitleTrack(s),
                selected: now.subtitle.id == s.id),
          option(context, Icons.upload_file, t('إضافة ملف ترجمة', 'Load subtitle file'), () async {
            final path = await pickFile('*/*');
            if (path != null) await pc.player.setSubtitleTrack(SubtitleTrack.uri(path));
          }),
        ]));
  }

  void _fitSheet() {
    sheet((context) => ListView(shrinkWrap: true, children: [
          for (var i = 0; i < fits.length; i++)
            option(context, Icons.aspect_ratio, t(fits[i].$1, fits[i].$2), () {
              store.set('fit', i);
              setState(() {});
            }, selected: store.get('fit', 0) == i),
        ]));
  }

  void _loop() {
    final p = pc.player.state.position;
    if (pc.loopA == null) {
      pc.loopA = p;
      _show(Icons.repeat_on_rounded, 'A ${fmt(p.inMilliseconds)}');
    } else if (pc.loopB == null && p > pc.loopA!) {
      pc.loopB = p;
      _show(Icons.repeat_on_rounded, 'A ↔ B');
    } else {
      pc.loopA = pc.loopB = null;
      _show(Icons.repeat_rounded, t('تم إلغاء تكرار المقطع', 'A-B repeat off'));
    }
    setState(() {});
  }

  Future<void> _screenshot() async {
    try {
      final bytes = await pc.player.screenshot();
      final ok = bytes != null && await native.invokeMethod<bool>('saveImage', {'bytes': bytes}) == true;
      _show(ok ? Icons.check_circle_rounded : Icons.error_outline_rounded,
          ok ? t('تم حفظ اللقطة', 'Screenshot saved') : t('تعذّر حفظ اللقطة', 'Screenshot failed'));
    } on PlatformException {
      _show(Icons.error_outline_rounded, t('تعذّر حفظ اللقطة', 'Screenshot failed'));
    }
  }

  Widget _video() {
    final item = pc.current;
    if (item == null || !item.video || pc.audioOnly) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (item != null) Art(item, size: 200, radius: 28),
          const SizedBox(height: 12),
          const Icon(Icons.headphones_rounded, color: Colors.white70, size: 36),
        ]),
      );
    }
    final mode = store.get('fit', 0);
    Widget surface(BoxFit fit) => Video(
          key: ValueKey(fit),
          controller: pc.video,
          controls: NoVideoControls,
          fit: fit,
          pauseUponEnteringBackgroundMode: false,
        );
    if (mode == 4 || mode == 5) {
      return Center(child: AspectRatio(aspectRatio: mode == 4 ? 16 / 9 : 4 / 3, child: surface(BoxFit.fill)));
    }
    final w = pc.player.state.width, h = pc.player.state.height;
    if (mode == 3 && w != null && h != null) {
      // One video pixel per screen pixel, shrunk only if larger than the screen.
      final ratio = MediaQuery.devicePixelRatioOf(context);
      return Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: SizedBox(width: w / ratio, height: h / ratio, child: surface(BoxFit.contain)),
        ),
      );
    }
    return surface(mode == 1 ? BoxFit.cover : (mode == 2 ? BoxFit.fill : BoxFit.contain));
  }

  Future<void> _pip() async {
    if (pc.audioOnly || pc.current?.video != true) {
      toast(t('النافذة العائمة للفيديو فقط', 'Picture in picture is for video only'));
      return;
    }
    final result = await native.invokeMethod<String>('pip');
    if (result == 'permission') {
      toast(t('فعّل النافذة العائمة للتطبيق ثم ارجع وحاول', 'Allow picture in picture, then try again'));
    } else if (result != 'ok') {
      toast(t('النافذة العائمة غير مدعومة على هذا الجهاز', 'Picture in picture is not supported'));
    }
  }

  List<PlayerAction> _actions() {
    final item = pc.current;
    return [
      PlayerAction('lock', Icons.lock_outline_rounded, t('قفل', 'Lock'), () {
        if (mounted) setState(() => locked = true);
      }),
      PlayerAction('rotate', Icons.screen_rotation_rounded, t('تدوير', 'Rotate'), () {
        userRotated = true;
        native.invokeMethod('orient', {'mode': 'current'});
      }),
      PlayerAction('aspect', Icons.aspect_ratio_rounded, t('قياس الشاشة', 'Aspect'), _fitSheet),
      PlayerAction('speed', Icons.speed_rounded, t('السرعة', 'Speed'), speedSheet, on: pc.speed != 1),
      PlayerAction('pip', Icons.picture_in_picture_alt_rounded, t('نافذة عائمة', 'Floating'), _pip),
      PlayerAction('subtitles', Icons.subtitles_outlined, t('الصوت والترجمة', 'Audio & subs'), _tracks),
      PlayerAction('audio', Icons.headphones_rounded, t('صوت فقط', 'Audio only'),
          () => pc.setAudioOnly(!pc.audioOnly),
          on: pc.audioOnly),
      if (item != null)
        PlayerAction(
            'asSong',
            Icons.library_music_rounded,
            item.asSong ? t('إخفاء من الأغاني', 'Hide from Songs') : t('عرض ضمن الأغاني', 'Show in Songs'),
            () {
              lib.setAsSong(item, !item.asSong);
              toast(item.asSong ? t('يظهر الآن ضمن الأغاني', 'Now shown in Songs') : t('بقي في الفيديوهات فقط', 'Only in Videos now'));
            },
            on: item.asSong),
      PlayerAction('queue', Icons.queue_music_rounded, t('قائمة الانتظار', 'Queue'), queueSheet),
      PlayerAction('equalizer', Icons.graphic_eq_rounded, t('المعادل', 'Equalizer'), equalizerSheet,
          on: store.get('eqOn', false)),
      PlayerAction('sleep', Icons.bedtime_outlined, t('مؤقت النوم', 'Sleep timer'), sleepSheet,
          on: pc.sleepAt != null || pc.sleepAtEnd),
      PlayerAction('repeat', pc.repeat == 2 ? Icons.repeat_one_rounded : Icons.repeat_rounded,
          t('تكرار', 'Repeat'), () {
            pc.cycleRepeat();
            toast([t('بدون تكرار', 'Repeat off'), t('تكرار الكل', 'Repeat all'), t('تكرار هذا الفيديو', 'Repeat this video')][pc.repeat]);
          },
          on: pc.repeat > 0),
      PlayerAction('shuffle', Icons.shuffle_rounded, t('عشوائي', 'Shuffle'), pc.toggleShuffle, on: pc.shuffle),
      PlayerAction('ab', Icons.repeat_on_outlined, t('تكرار A-B', 'A-B repeat'), _loop, on: pc.loopA != null),
      PlayerAction('shot', Icons.photo_camera_outlined, t('لقطة', 'Screenshot'), _screenshot),
      if (item != null)
        PlayerAction('trim', Icons.content_cut_rounded, t('قص فيديو / صوت', 'Cut video / sound'), () {
          navKey.currentState?.push(MaterialPageRoute(builder: (_) => TrimPage(item)));
        }),
    ];
  }

  Widget _strip() => SizedBox(
        height: 64,
        child: ListView.builder(
          scrollDirection: Axis.horizontal,
          itemCount: pc.queue.length,
          itemExtent: 92,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          itemBuilder: (_, n) {
            final on = n == pc.index;
            return GestureDetector(
              onTap: () => pc.jump(n),
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 3, vertical: 4),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: on ? Colors.white : Colors.transparent, width: 2),
                ),
                child: Opacity(opacity: on ? 1 : 0.6, child: Art(pc.queue[n], radius: 8)),
              ),
            );
          },
        ),
      );

  Widget _round(IconData icon, VoidCallback onTap, {double size = 28, bool filled = false}) => IconButton(
        iconSize: size,
        style: IconButton.styleFrom(
          backgroundColor: filled ? Colors.white : Colors.black38,
          foregroundColor: filled ? Colors.black87 : Colors.white,
          padding: const EdgeInsets.all(12),
        ),
        onPressed: () {
          _autoHide();
          onTap();
        },
        icon: Icon(icon),
      );

  /// Simple layout: title on top, transport in the middle, seek bar and chosen buttons below.
  Widget _overlay() {
    final item = pc.current;
    final shown = videoBar.shown(_actions());
    final wide = MediaQuery.orientationOf(context) == Orientation.landscape;
    return Theme(
      data: ThemeData(
        brightness: Brightness.dark,
        useMaterial3: true,
        fontFamily: 'AppFont',
        colorScheme: ColorScheme.fromSeed(seedColor: accent[0], brightness: Brightness.dark),
        sliderTheme: const SliderThemeData(
          trackHeight: 3,
          thumbShape: RoundSliderThumbShape(enabledThumbRadius: 7),
        ),
      ),
      child: Stack(fit: StackFit.expand, children: [
        // Soft shades instead of boxes keep the picture clean and cost less than blur.
        // Touches pass through them to the gestures underneath.
        const IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xB3000000), Color(0x00000000), Color(0x00000000), Color(0xCC000000)],
                stops: [0, 0.28, 0.65, 1],
              ),
            ),
          ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Column(children: [
              Row(children: [
                IconButton(
                  color: Colors.white,
                  onPressed: () => Navigator.maybePop(context),
                  icon: const Icon(Icons.arrow_back_rounded),
                ),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(item?.name ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600)),
                    if (item != null)
                      Text([item.quality, '${pc.index + 1}/${pc.queue.length}'].where((s) => s.isNotEmpty).join('  •  '),
                          textDirection: TextDirection.ltr,
                          style: const TextStyle(color: Colors.white70, fontSize: 12)),
                  ]),
                ),
                if (wide) const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: PhoneStatus()),
                IconButton(
                  color: Colors.white,
                  tooltip: t('المزيد', 'More'),
                  onPressed: () => moreSheet(
                    videoBar,
                    _actions,
                    onChanged: () {
                      if (mounted) setState(() {});
                    },
                    fileOptions: () {
                      if (item != null) itemMenu(item);
                    },
                  ),
                  icon: const Icon(Icons.more_vert),
                ),
              ]),
              // Upright there is no room beside the title, so it sits on its own line.
              if (!wide)
                const Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: Padding(padding: EdgeInsets.symmetric(horizontal: 12), child: PhoneStatus()),
                ),
              Expanded(
                // Hidden while a message is shown so the two never overlap.
                child: osd != null
                    ? const SizedBox()
                    : Center(
                        child: Directionality(
                          textDirection: TextDirection.ltr,
                          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                            _round(Icons.skip_previous_rounded, pc.previous, size: 30),
                            const SizedBox(width: 28),
                            _round(pc.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, pc.toggle,
                                size: 40, filled: true),
                            const SizedBox(width: 28),
                            _round(Icons.skip_next_rounded, pc.next, size: 30),
                          ]),
                        ),
                      ),
              ),
              const SeekBar(color: Colors.white),
              if (store.get('videoStrip', false) && pc.queue.length > 1) _strip(),
              Directionality(
                textDirection: TextDirection.ltr,
                child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                  for (final a in shown)
                    IconButton(
                      tooltip: a.label,
                      color: a.on ? accent[1] : Colors.white,
                      onPressed: () {
                        _autoHide();
                        a.run();
                      },
                      icon: Icon(a.icon),
                    ),
                ]),
              ),
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _message(_Osd m) {
    if (m.side != 0) {
      // Double tap: a soft half circle on the tapped side.
      return Align(
        alignment: m.side > 0 ? Alignment.centerRight : Alignment.centerLeft,
        child: TweenAnimationBuilder<double>(
          key: ValueKey(m.text),
          tween: Tween(begin: 0.7, end: 1),
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutBack,
          builder: (_, v, child) => Transform.scale(scale: v, child: child),
          child: Container(
            width: 150,
            height: 150,
            margin: const EdgeInsets.symmetric(horizontal: 28),
            decoration: const BoxDecoration(color: Colors.black45, shape: BoxShape.circle),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(m.icon, color: Colors.white, size: 52),
              Text(m.text,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
      );
    }
    // The speed badge shown while holding stays small and out of the way.
    final small = holding;
    return Align(
      alignment: Alignment(0, small ? -0.78 : -0.5),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.62),
          borderRadius: BorderRadius.circular(40),
          border: Border.all(color: Colors.white24),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: small ? 14 : 20, vertical: small ? 6 : 12),
          child: Row(mainAxisSize: MainAxisSize.min, textDirection: TextDirection.ltr, children: [
            Icon(m.icon, color: accent[0], size: small ? 20 : 28),
            SizedBox(width: small ? 8 : 12),
            if (m.level != null) ...[
              SizedBox(
                width: 130,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: m.level,
                    minHeight: 6,
                    color: Colors.white,
                    backgroundColor: Colors.white24,
                  ),
                ),
              ),
              const SizedBox(width: 12),
            ],
            Text(m.text,
                style: TextStyle(color: Colors.white, fontSize: small ? 14 : 17, fontWeight: FontWeight.w600)),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !locked,
      // Turn the screen back as soon as leaving starts, not after the animation.
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop || pages > 1) return;
        leaving = true;
        native.invokeMethod('orient', {'mode': 'auto'});
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: ListenableBuilder(
          listenable: Listenable.merge([pc, store, lib]),
          builder: (context, _) {
            if (pc.inPip) return _video();
            return LayoutBuilder(builder: (context, box) {
              return Stack(fit: StackFit.expand, children: [
                ValueListenableBuilder<(double, Offset)>(
                  valueListenable: xf,
                  child: _video(),
                  builder: (_, v, child) => v.$1 == 1
                      ? child!
                      : ClipRect(
                          child: Transform.translate(offset: v.$2, child: Transform.scale(scale: v.$1, child: child)),
                        ),
                ),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    setState(() => controls = !controls);
                    _autoHide();
                  },
                  onDoubleTapDown: locked ? null : (d) => tap = d.localPosition,
                  onDoubleTap: locked
                      ? null
                      : () {
                          final x = tap.dx / box.maxWidth;
                          if (x > 0.35 && x < 0.65) {
                            pc.toggle();
                          } else {
                            _skip(x >= 0.65);
                          }
                        },
                  onLongPressStart: locked ? null : (_) => _hold(true),
                  onLongPressEnd: locked ? null : (_) => _hold(false),
                  onLongPressCancel: locked ? null : () => _hold(false),
                  onScaleStart: locked ? null : (d) => _scaleStart(d, box.biggest),
                  onScaleUpdate: locked ? null : (d) => _scaleUpdate(d, box.biggest),
                  onScaleEnd: locked ? null : _scaleEnd,
                ),
                if (!locked)
                  IgnorePointer(
                    ignoring: !controls,
                    child: AnimatedOpacity(
                      opacity: controls ? 1 : 0,
                      duration: const Duration(milliseconds: 220),
                      // Remove the blur layers entirely while hidden to save GPU.
                      child: Visibility(visible: controls, maintainState: true, child: _overlay()),
                    ),
                  ),
                if (locked && controls)
                  SafeArea(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: IconButton.filled(
                        iconSize: 32,
                        onPressed: () => setState(() => locked = false),
                        icon: const Icon(Icons.lock),
                      ),
                    ),
                  ),
                if (osd != null) IgnorePointer(child: SafeArea(child: _message(osd!))),
              ]);
            });
          },
        ),
      ),
    );
  }
}

class _Osd {
  const _Osd(this.icon, this.text, this.level, this.side);
  final IconData icon;
  final String text;
  final double? level;

  /// -1 left and 1 right for double tap skips, 0 for the top message.
  final int side;
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}
