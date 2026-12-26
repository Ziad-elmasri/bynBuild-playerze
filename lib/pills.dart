import 'package:flutter/material.dart';

/// Top tabs where the coloured capsule slides with the finger, stretching a little, and the
/// words change colour as it passes over them.
class SlidingPills extends StatefulWidget {
  const SlidingPills({
    super.key,
    required this.controller,
    required this.index,
    required this.icons,
    required this.titles,
    required this.onTap,
  });
  final PageController controller;
  final int index;
  final List<IconData> icons;
  final List<String> titles;
  final ValueChanged<int> onTap;

  @override
  State<SlidingPills> createState() => _SlidingPillsState();
}

class _SlidingPillsState extends State<SlidingPills> {
  final scroll = ScrollController();
  final starts = <double>[];
  final widths = <double>[];

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_follow);
    WidgetsBinding.instance.addPostFrameCallback((_) => _follow());
  }

  @override
  void didUpdateWidget(SlidingPills old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_follow);
      widget.controller.addListener(_follow);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_follow);
    scroll.dispose();
    super.dispose();
  }

  double get _page {
    final c = widget.controller;
    if (c.positions.length == 1 && c.position.haveDimensions) return c.page ?? widget.index.toDouble();
    return widget.index.toDouble();
  }

  /// Start and width of the capsule for a position between two tabs.
  (double, double) _capsule(double page) {
    final a = page.floor().clamp(0, widths.length - 1);
    final b = page.ceil().clamp(0, widths.length - 1);
    final f = (page - a).clamp(0.0, 1.0);
    // The front edge runs ahead of the back edge, like a drop being pulled.
    final left = starts[a] + (starts[b] - starts[a]) * Curves.easeIn.transform(f);
    final rightA = starts[a] + widths[a], rightB = starts[b] + widths[b];
    final right = rightA + (rightB - rightA) * Curves.easeOut.transform(f);
    return (left, right - left);
  }

  /// Keeps the capsule in the middle of the strip.
  void _follow() {
    if (!mounted || !scroll.hasClients || widths.isEmpty) return;
    final (start, width) = _capsule(_page);
    final target = 14 + start + width / 2 - scroll.position.viewportDimension / 2;
    scroll.jumpTo(target.clamp(0.0, scroll.position.maxScrollExtent));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final base = DefaultTextStyle.of(context).style.merge(const TextStyle(fontSize: 14, fontWeight: FontWeight.w600));
    final scaler = MediaQuery.textScalerOf(context);
    starts.clear();
    widths.clear();
    var x = 0.0;
    for (var i = 0; i < widget.titles.length; i++) {
      final painter = TextPainter(
        text: TextSpan(text: widget.titles[i], style: base),
        textDirection: Directionality.of(context),
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      // A thin separator sits after the first tab.
      if (i == 1) x += 9.5;
      starts.add(x);
      widths.add(painter.width.ceilToDouble() + 16 + 19 + 6 + 18);
      x += widths.last + 8;
      painter.dispose();
    }
    final total = x;

    return SizedBox(
      height: 48,
      child: SingleChildScrollView(
        controller: scroll,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: SizedBox(
          width: total,
          height: 48,
          child: AnimatedBuilder(
            animation: widget.controller,
            builder: (context, _) {
              final page = _page;
              final (left, width) = _capsule(page);
              return Stack(children: [
                for (var i = 0; i < widths.length; i++)
                  PositionedDirectional(
                    start: starts[i],
                    width: widths[i],
                    top: 0,
                    bottom: 0,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(24),
                        color: scheme.onSurface.withValues(alpha: 0.08),
                      ),
                    ),
                  ),
                PositionedDirectional(
                  start: starts[1] - 9.5,
                  width: 1.5,
                  top: 13,
                  height: 22,
                  child: ColoredBox(color: scheme.onSurface.withValues(alpha: 0.25)),
                ),
                PositionedDirectional(
                  start: left,
                  width: width,
                  top: 0,
                  bottom: 0,
                  child: DecoratedBox(
                    decoration: BoxDecoration(borderRadius: BorderRadius.circular(24), color: scheme.primary),
                  ),
                ),
                for (var i = 0; i < widths.length; i++)
                  PositionedDirectional(
                    start: starts[i],
                    width: widths[i],
                    top: 0,
                    bottom: 0,
                    child: Semantics(
                      button: true,
                      selected: i == widget.index,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => widget.onTap(i),
                        child: Builder(builder: (context) {
                          final near = (1 - (page - i).abs()).clamp(0.0, 1.0);
                          final color = Color.lerp(scheme.onSurfaceVariant, scheme.onPrimary, near)!;
                          return Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                            Icon(widget.icons[i], size: 19, color: color),
                            const SizedBox(width: 6),
                            Text(widget.titles[i], maxLines: 1, style: base.copyWith(color: color)),
                          ]);
                        }),
                      ),
                    ),
                  ),
              ]);
            },
          ),
        ),
      ),
    );
  }
}
