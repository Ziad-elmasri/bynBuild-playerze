import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core.dart';
import 'sheets.dart';
import 'theme.dart';
import 'ui.dart';

const _bands = 32;
final _styles = [
  ('تناغم', 'Harmony'),
  ('ارتداد', 'Bounce'),
  ('تدفق', 'Flow'),
  ('صعود', 'Rise'),
];

/// Live bars or waves that move with the sound being played. Reads the sound only while it is on screen and playing.
class VizView extends StatefulWidget {
  const VizView({super.key});
  @override
  State<VizView> createState() => _VizViewState();
}

class _VizViewState extends State<VizView> {
  final levels = ValueNotifier<List<double>>(List.filled(_bands, 0));
  final peaks = List<double>.filled(_bands, 0);
  Timer? timer;
  bool failed = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      final r = await native.invokeMethod<String>('vizStart');
      if (r == 'asked') {
        toast(t('اسمح بالإذن ثم افتح المرئي مرة أخرى', 'Allow the permission, then open the visualizer again'));
        failed = true;
        return;
      }
    } on PlatformException {
      failed = true;
      toast(t('هذا الهاتف لا يدعم مرئي الموسيقى', 'This phone does not support the music visualizer'));
      return;
    }
    if (!mounted) return;
    timer = Timer.periodic(const Duration(milliseconds: 50), (_) => _tick());
  }

  Future<void> _tick() async {
    final playing = pc.playing;
    List<double> next;
    if (playing) {
      try {
        final bytes = await native.invokeMethod<Uint8List>('vizFrame');
        if (bytes == null || bytes.length < _bands) return;
        next = [for (var i = 0; i < _bands; i++) bytes[i] / 255.0];
      } catch (_) {
        return;
      }
    } else {
      next = List.filled(_bands, 0);
    }
    // Rises quickly and falls slowly, so it looks smooth.
    final old = levels.value;
    final out = [
      for (var i = 0; i < _bands; i++) next[i] > old[i] ? old[i] + (next[i] - old[i]) * 0.6 : old[i] * 0.82 + next[i] * 0.18,
    ];
    for (var i = 0; i < _bands; i++) {
      peaks[i] = max(out[i], peaks[i] - 0.012);
    }
    if (mounted) levels.value = out;
  }

  @override
  void dispose() {
    timer?.cancel();
    native.invokeMethod<void>('vizStop').catchError((Object _) {});
    levels.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = store.get('vizStyle', 0) as int;
    final color = Theme.of(context).colorScheme.primary;
    return IgnorePointer(
      child: RepaintBoundary(
        child: ValueListenableBuilder<List<double>>(
          valueListenable: levels,
          builder: (_, v, __) => CustomPaint(
            size: Size.infinite,
            painter: VizPainter(v, style, color, tint.length > 1 ? tint[1] : color, peaks),
          ),
        ),
      ),
    );
  }
}

class VizPainter extends CustomPainter {
  VizPainter(this.v, this.style, this.a, this.b, [this.peaks]);
  final List<double> v;
  final int style;
  final Color a, b;
  final List<double>? peaks;

  Path _wave(Size s, double scale, double phase) {
    final path = Path()..moveTo(0, s.height);
    final n = v.length;
    final points = [
      for (var i = 0; i < n; i++)
        Offset(s.width * i / (n - 1), s.height - s.height * (v[(i + phase.round()) % n]).clamp(0.0, 1.0) * scale),
    ];
    path.lineTo(points.first.dx, points.first.dy);
    for (var i = 0; i < n - 1; i++) {
      final mid = Offset((points[i].dx + points[i + 1].dx) / 2, (points[i].dy + points[i + 1].dy) / 2);
      path.quadraticBezierTo(points[i].dx, points[i].dy, mid.dx, mid.dy);
    }
    path
      ..lineTo(points.last.dx, points.last.dy)
      ..lineTo(s.width, s.height)
      ..close();
    return path;
  }

  @override
  void paint(Canvas canvas, Size s) {
    final n = v.length;
    switch (style) {
      case 0:
        for (var layer = 0; layer < 3; layer++) {
          final paint = Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [a.withValues(alpha: 0.55 - layer * 0.14), b.withValues(alpha: 0.05)],
            ).createShader(Offset.zero & s);
          canvas.drawPath(_wave(s, 1 - layer * 0.18, layer * 3.0), paint);
        }
      case 1:
        final w = s.width / n;
        final paint = Paint()..color = a.withValues(alpha: 0.85);
        final cap = Paint()..color = b.withValues(alpha: 0.95);
        for (var i = 0; i < n; i++) {
          final h = s.height * v[i].clamp(0.02, 1.0);
          final x = i * w + w * 0.18;
          canvas.drawRRect(RRect.fromLTRBR(x, s.height - h, x + w * 0.64, s.height, Radius.circular(w * 0.2)), paint);
          final pk = (peaks == null ? v[i] : peaks![i]).clamp(0.02, 1.0);
          canvas.drawRect(Rect.fromLTWH(x, s.height - s.height * pk - 5, w * 0.64, 3), cap);
        }
      case 2:
        final mid = s.height / 2;
        final top = Path()..moveTo(0, mid);
        final bottom = Path()..moveTo(0, mid);
        for (var i = 0; i < n; i++) {
          final x = s.width * i / (n - 1);
          final h = s.height * 0.48 * v[i].clamp(0.0, 1.0);
          final side = i.isEven ? 1.0 : -1.0;
          top.lineTo(x, mid - h * side);
          bottom.lineTo(x, mid + h * side);
        }
        for (final path in [top, bottom]) {
          canvas.drawPath(
              path,
              Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = 6
                ..color = a.withValues(alpha: 0.25)
                ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6));
          canvas.drawPath(
              path,
              Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = 2.2
                ..strokeJoin = StrokeJoin.round
                ..color = b);
        }
      default:
        final w = s.width / n;
        for (var i = 0; i < n; i++) {
          final h = s.height * v[i].clamp(0.02, 1.0);
          final x = i * w + w * 0.15;
          final rect = Rect.fromLTRB(x, s.height - h, x + w * 0.7, s.height);
          canvas.drawRRect(
              RRect.fromRectAndCorners(rect, topLeft: Radius.circular(w), topRight: Radius.circular(w)),
              Paint()
                ..shader = LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [a.withValues(alpha: 0.35), b],
                ).createShader(rect));
        }
    }
  }

  @override
  bool shouldRepaint(VizPainter old) => old.v != v || old.style != style || old.a != a;
}

/// The window that switches the visualizer on and chooses its look.
void vizSheet() {
  sheet((context) => ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final on = store.get('viz', false) as bool;
          final current = store.get('vizStyle', 0) as int;
          final scheme = Theme.of(context).colorScheme;
          // A frozen, made-up shape only to show what each look is like.
          final sample = [for (var i = 0; i < _bands; i++) 0.25 + 0.65 * (0.5 + 0.5 * sin(i * 0.55)) * (0.6 + 0.4 * cos(i * 0.21))];
          return ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 4, 16, 20), children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(t('مرئي الموسيقى', 'Music visualizer'), style: Theme.of(context).textTheme.titleLarge),
              subtitle: Text(t('يتحرك مع الصوت الذي يعمل الآن. يحتاج إذن الميكروفون لقراءة مستوى الصوت فقط، ولا يسجّل شيئاً.',
                  'Moves with the sound that is playing. Needs the microphone permission only to read the sound level; nothing is recorded.')),
              value: on,
              onChanged: (v) => store.set('viz', v),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 118,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _styles.length,
                separatorBuilder: (_, __) => const SizedBox(width: 10),
                itemBuilder: (_, n) => GestureDetector(
                  onTap: () => store.set('vizStyle', n),
                  child: Container(
                    width: 150,
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      color: current == n ? scheme.primaryContainer : Colors.transparent,
                      border: Border.all(color: current == n ? scheme.primary : scheme.outlineVariant, width: 1.5),
                    ),
                    child: Column(children: [
                      Expanded(
                        child: CustomPaint(
                          size: Size.infinite,
                          painter: VizPainter(sample, n, scheme.primary, tint.length > 1 ? tint[1] : scheme.secondary),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(t(_styles[n].$1, _styles[n].$2)),
                    ]),
                  ),
                ),
              ),
            ),
          ]);
        },
      ));
}
