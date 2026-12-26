import 'dart:math';

import 'package:flutter/material.dart';

import 'core.dart';
import 'ui.dart';

class SeekBar extends StatefulWidget {
  const SeekBar({super.key, this.color, this.mix = false});
  final Color? color;

  /// Shows when this song will blend into the next one.
  final bool mix;
  @override
  State<SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<SeekBar> with SingleTickerProviderStateMixin {
  double? drag;
  bool pressed = false;
  late final AnimationController sweep = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400));

  @override
  void initState() {
    super.initState();
    // The glow is still on weak phones and when saving power.
    if (widget.mix && !store.reduce && !store.saver) sweep.repeat();
  }

  @override
  void dispose() {
    sweep.dispose();
    super.dispose();
  }

  /// "Mix 3:36" in small letters with a soft glow sweeping across; English, so it moves left to right.
  Widget _mixLabel(Duration at) {
    final color = Theme.of(context).colorScheme.primary;
    final base = (widget.color ?? Theme.of(context).colorScheme.onSurface).withValues(alpha: 0.5);
    final word = pc.mixing ? 'Mixing' : (store.get('mixTime', false) ? 'Mix  ${fmt(at.inMilliseconds)}' : 'Mix');
    final text = Text(word,
        textDirection: TextDirection.ltr,
        style: const TextStyle(fontSize: 10.5, letterSpacing: 0.6, fontWeight: FontWeight.w500, color: Colors.white));
    return Padding(
      padding: const EdgeInsets.only(top: 0, bottom: 2),
      child: AnimatedBuilder(
        animation: sweep,
        builder: (_, child) => ShaderMask(
          blendMode: BlendMode.srcIn,
          shaderCallback: (rect) => LinearGradient(
            colors: [base, pc.mixing ? color : Color.lerp(base, color, 0.85)!, base],
            stops: const [0.2, 0.5, 0.8],
            transform: _Slide(sweep.value),
          ).createShader(rect),
          child: child,
        ),
        child: text,
      ),
    );
  }

  /// The look of the bar, from Settings. Style 0 is the original look.
  SliderThemeData _sliderStyle(BuildContext context, double scale) {
    final base = SliderTheme.of(context);
    switch (store.get('seekStyle', 0) as int) {
      case 1:
        return base.copyWith(
            trackHeight: 2, thumbShape: RoundSliderThumbShape(enabledThumbRadius: 5 * scale, elevation: 0));
      case 2:
        return base.copyWith(
            trackHeight: 10,
            trackShape: const RoundedRectSliderTrackShape(),
            thumbShape: SliderComponentShape.noThumb,
            overlayShape: SliderComponentShape.noOverlay);
      case 3:
        return base.copyWith(
            trackHeight: 4, thumbShape: RoundSliderThumbShape(enabledThumbRadius: 10 * scale, elevation: 6));
      case 4:
        return base.copyWith(trackHeight: 4, thumbShape: _GlyphThumb('♪', scale));
      case 5:
        return base.copyWith(trackHeight: 4, thumbShape: _GlyphThumb('✦', scale));
      case 6:
        return base.copyWith(trackHeight: 4, thumbShape: _GlyphThumb('♥', scale));
      default:
        return base;
    }
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(child: _bar());

  Widget _bar() {
    final style = TextStyle(color: widget.color, fontSize: 12);
    return Directionality(
      textDirection: TextDirection.ltr,
      child: StreamBuilder<Duration>(
        stream: pc.player.stream.position,
        builder: (_, snap) {
          final total = pc.player.state.duration.inMilliseconds.toDouble();
          final position = (snap.data ?? pc.player.state.position).inMilliseconds.toDouble();
          final value = (drag ?? position).clamp(0.0, max(total, 1.0)).toDouble();
          final at = widget.mix ? pc.mixAt : null;
          final row = Row(children: [
            const SizedBox(width: 12),
            Text(fmt(value.toInt()), style: style),
            Expanded(
              // The chosen handle shrinks while the finger holds the bar and springs back on release.
              child: TweenAnimationBuilder<double>(
                tween: Tween<double>(end: pressed ? 0.6 : 1.0),
                duration: const Duration(milliseconds: 240),
                curve: pressed ? Curves.easeOut : Curves.easeOutBack,
                builder: (context, scale, _) => SliderTheme(
                  data: _sliderStyle(context, scale),
                  child: Slider(
                    value: value,
                    max: max(total, 1.0),
                    onChangeStart: (_) => setState(() => pressed = true),
                    onChanged: (v) => setState(() => drag = v),
                    onChangeEnd: (v) async {
                      setState(() => pressed = false);
                      await pc.seek(Duration(milliseconds: v.toInt()));
                      if (mounted) setState(() => drag = null);
                    },
                  ),
                ),
              ),
            ),
            Text(fmt(total.toInt()), style: style),
            const SizedBox(width: 12),
          ]);
          if (at == null) return row;
          return Column(mainAxisSize: MainAxisSize.min, children: [row, _mixLabel(at)]);
        },
      ),
    );
  }
}

/// A small symbol in the colour of the bar instead of the round handle.
class _GlyphThumb extends SliderComponentShape {
  const _GlyphThumb(this.glyph, this.scale);
  final String glyph;
  final double scale;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => const Size(26, 26);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: glyph,
        style: TextStyle(fontSize: 24 * scale, color: sliderTheme.thumbColor ?? sliderTheme.activeTrackColor, height: 1),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(context.canvas, center - Offset(painter.width / 2, painter.height / 2));
  }
}

/// Moves the glow across the text as the animation runs.
class _Slide extends GradientTransform {
  const _Slide(this.t);
  final double t;

  @override
  Matrix4? transform(Rect bounds, {TextDirection? textDirection}) =>
      Matrix4.translationValues(bounds.width * (t * 2 - 1), 0, 0);
}

void speedSheet() {
  sheet((context) => ListenableBuilder(
        listenable: pc,
        builder: (context, _) => ListView(shrinkWrap: true, padding: const EdgeInsets.all(16), children: [
          Center(child: Text('${pc.speed}x', style: Theme.of(context).textTheme.headlineMedium)),
          Directionality(
            textDirection: TextDirection.ltr,
            child: Slider(value: pc.speed, min: 0.25, max: 4, divisions: 75, onChanged: pc.setSpeed),
          ),
          Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
            for (final s in [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0, 4.0])
              ChoiceChip(label: Text('${s}x'), selected: pc.speed == s, onSelected: (_) => pc.setSpeed(s)),
          ]),
        ]),
      ));
}

void sleepSheet() {
  sheet((context) {
    final end = pc.sleepAt;
    return ListView(shrinkWrap: true, children: [
      ListTile(
        title: Text(t('مؤقت النوم', 'Sleep timer'), style: Theme.of(context).textTheme.titleLarge),
        subtitle: end != null
            ? Text('${t('متبقي', 'Remaining')}: ${fmt(end.difference(DateTime.now()).inMilliseconds)}')
            : null,
      ),
      for (final m in [5, 10, 15, 30, 45, 60, 90])
        option(context, Icons.bedtime_outlined, '$m ${t('دقيقة', 'minutes')}',
            () => pc.setSleep(Duration(minutes: m))),
      option(context, Icons.edit, t('مدة مخصصة', 'Custom'), () async {
        final m = int.tryParse(await askText(t('عدد الدقائق', 'Minutes')) ?? '');
        if (m != null && m > 0) pc.setSleep(Duration(minutes: m));
      }),
      option(context, Icons.last_page, t('عند نهاية المقطع الحالي', 'End of current track'),
          () => pc.setSleep(null, atEnd: true),
          selected: pc.sleepAtEnd),
      if (end != null || pc.sleepAtEnd)
        option(context, Icons.close, t('إيقاف المؤقت', 'Turn off'), () => pc.setSleep(null)),
    ]);
  });
}

void queueSheet() {
  // Opens at the song that is playing.
  final scroll = ScrollController(initialScrollOffset: max(0, pc.index - 1) * 68.0);
  sheet(
    // The sheet itself does not follow the finger, so dragging a song never closes it.
    draggable: false,
    (context) => ListenableBuilder(
      listenable: pc,
      builder: (context, _) {
        // Keys stay with their song while it moves, even if it is queued twice.
        final seen = <String, int>{};
        final keys = [for (final i in pc.queue) '${i.path}#${seen[i.path] = (seen[i.path] ?? 0) + 1}'];
        return SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.7,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(children: [
                Expanded(
                  child: Text(t('قائمة الانتظار • اسحب من ☰ للترتيب', 'Queue • drag ☰ to reorder'),
                      style: Theme.of(context).textTheme.titleSmall),
                ),
                IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
              ]),
            ),
            Expanded(
              child: ReorderableListView.builder(
                scrollController: scroll,
                itemExtent: 68,
                buildDefaultDragHandles: false,
                proxyDecorator: dragProxy,
                itemCount: pc.queue.length,
                onReorder: pc.reorderQueue,
                itemBuilder: (_, i) {
                  final item = pc.queue[i];
                  final active = i == pc.index;
                  return ReorderableDelayedDragStartListener(
                    key: ValueKey(keys[i]),
                    index: i,
                    child: ListTile(
                      contentPadding: const EdgeInsetsDirectional.only(start: 12, end: 4),
                      selected: active,
                      leading: Art(item, size: 44),
                      title: Name(item.name),
                      subtitle: Text(item.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
                      onTap: () => pc.jump(i),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        if (active)
                          const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Icon(Icons.equalizer))
                        else ...[
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            tooltip: t('إزالة', 'Remove'),
                            onPressed: () => pc.removeAt(i),
                            icon: const Icon(Icons.close_rounded),
                          ),
                        ],
                        dragHandle(i),
                      ]),
                    ),
                  );
                },
              ),
            ),
          ]),
        );
      },
    ),
  );
}

/// Preset gains (dB) at these anchor frequencies; interpolated onto the phone's real bands.
const _anchors = [60.0, 230.0, 910.0, 3600.0, 14000.0];
const _presets = <(String, String, List<double>)>[
  ('عادي', 'Flat', [0, 0, 0, 0, 0]),
  ('باص قوي', 'Bass boost', [7, 5, 1, 0, 0]),
  ('صوت واضح', 'Vocal', [-2, 0, 4, 4, 1]),
  ('روك', 'Rock', [5, 3, -1, 3, 4]),
  ('بوب', 'Pop', [-1, 2, 5, 2, -1]),
  ('كلاسيك', 'Classical', [4, 3, -1, 2, 4]),
  ('تريبل', 'Treble', [0, 0, 1, 5, 7]),
  ('إلكترو', 'Electronic', [6, 3, 0, 3, 5]),
  ('طرب', 'Tarab', [2, 3, 4, 2, 1]),
  ('سهرة هادية', 'Late night', [-3, 1, 3, 1, -4]),
];

double _interpolate(List<double> g, double f) {
  if (f <= _anchors.first) return g.first;
  for (var i = 1; i < _anchors.length; i++) {
    if (f <= _anchors[i]) {
      final x = log(f / _anchors[i - 1]) / log(_anchors[i] / _anchors[i - 1]);
      return g[i - 1] + (g[i] - g[i - 1]) * x;
    }
  }
  return g.last;
}

Future<void> equalizerSheet() async {
  try {
    await pc.applyEffects();
    await pc.checkOutput();
  } catch (e) {
    debugPrint('equalizer: $e');
  }
  final info = pc.eqInfo;
  if (info == null) {
    toast(t('المعادل غير مدعوم على هذا الجهاز', 'Equalizer is not supported on this device'));
    return;
  }
  final freqs = (info['freqs'] as List).map((e) => (e as num).toDouble()).toList();
  final lo = (info['min'] as num).toDouble(), hi = (info['max'] as num).toDouble();
  var gains = (store.data['eqGains'] as List?)?.map((e) => (e as num).toDouble()).toList();
  if (gains == null || gains.length != freqs.length) gains = List<double>.filled(freqs.length, 0);
  final values = gains;

  sheet((context) => StatefulBuilder(builder: (context, setState) {
        void apply({bool on = true}) {
          store.data['eqGains'] = values;
          store.set('eqOn', on);
          pc.applyEffects(values);
          setState(() {});
        }

        Widget extra(String label, String key, int max) => ListTile(
              title: Text(label),
              subtitle: Slider(
                value: store.get(key, 0).toDouble(),
                max: max.toDouble(),
                onChanged: (v) {
                  store.data[key] = v.round();
                  apply();
                },
              ),
            );

        return ListView(shrinkWrap: true, padding: const EdgeInsets.symmetric(horizontal: 8), children: [
          SwitchListTile(
            title: Text(t('المعادل الصوتي', 'Equalizer'), style: Theme.of(context).textTheme.titleLarge),
            value: store.get('eqOn', false),
            onChanged: (v) => apply(on: v),
          ),
          if (pc.audioOutput.isNotEmpty && pc.audioOutput != 'audiotrack')
            Text(t('مخرج الصوت الحالي لا يدعم المعادل', 'The current audio output does not support the equalizer'),
                textAlign: TextAlign.center),
          Wrap(spacing: 6, alignment: WrapAlignment.center, children: [
            for (final p in _presets)
              ActionChip(
                label: Text(t(p.$1, p.$2)),
                onPressed: () {
                  for (var i = 0; i < values.length; i++) {
                    values[i] = _interpolate(p.$3, freqs[i]).clamp(lo, hi).toDouble();
                  }
                  apply();
                },
              ),
          ]),
          SizedBox(
            height: 230,
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: Row(children: [
                for (var i = 0; i < values.length; i++)
                  Expanded(
                    child: Column(children: [
                      Text(values[i].toStringAsFixed(0)),
                      Expanded(
                        child: RotatedBox(
                          quarterTurns: 3,
                          child: Slider(
                            value: values[i].clamp(lo, hi).toDouble(),
                            min: lo,
                            max: hi,
                            onChanged: (v) {
                              values[i] = v;
                              apply();
                            },
                          ),
                        ),
                      ),
                      Text(freqs[i] >= 1000 ? '${(freqs[i] / 1000).toStringAsFixed(1)}k' : '${freqs[i].round()}'),
                    ]),
                  ),
              ]),
            ),
          ),
          extra(t('تعزيز الباص', 'Bass boost'), 'eqBass', 1000),
          extra(t('تعزيز مستوى الصوت', 'Loudness boost'), 'eqLoud', 1500),
        ]);
      }));
}
