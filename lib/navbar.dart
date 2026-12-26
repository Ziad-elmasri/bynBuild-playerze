import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'theme.dart';

/// Bottom bar with a liquid indicator. Hold or drag across it to move between pages.
class LiquidNav extends StatefulWidget {
  const LiquidNav({super.key, required this.index, required this.items, required this.onChanged});
  final int index;
  final List<(IconData, String)> items;
  final ValueChanged<int> onChanged;

  @override
  State<LiquidNav> createState() => _LiquidNavState();
}

class _LiquidNavState extends State<LiquidNav> {
  double? finger;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final n = widget.items.length;
    return Glass(
      radius: 32,
      child: SizedBox(
        height: 66,
        child: LayoutBuilder(builder: (context, box) {
          final w = box.maxWidth / n;

          void pick(double dx) {
            var i = (dx / w).floor().clamp(0, n - 1);
            if (rtl) i = n - 1 - i;
            if (i != widget.index) {
              HapticFeedback.selectionClick();
              widget.onChanged(i);
            }
          }

          void move(double dx) {
            setState(() => finger = dx);
            pick(dx);
          }

          void release() => setState(() => finger = null);

          final held = finger != null;
          final slot = rtl ? n - 1 - widget.index : widget.index;
          final left = held ? (finger! - w / 2).clamp(0.0, box.maxWidth - w) : slot * w;

          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) => pick(d.localPosition.dx),
            onLongPressStart: (d) => move(d.localPosition.dx),
            onLongPressMoveUpdate: (d) => move(d.localPosition.dx),
            onLongPressEnd: (_) => release(),
            onLongPressCancel: release,
            onHorizontalDragStart: (d) => move(d.localPosition.dx),
            onHorizontalDragUpdate: (d) => move(d.localPosition.dx),
            onHorizontalDragEnd: (_) => release(),
            onHorizontalDragCancel: release,
            child: Stack(children: [
              AnimatedPositioned(
                duration: Duration(milliseconds: held ? 90 : 420),
                curve: held ? Curves.easeOut : Curves.easeOutBack,
                left: left,
                top: 6,
                bottom: 6,
                width: w,
                child: AnimatedScale(
                  scale: held ? 1.1 : 1,
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutBack,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(28),
                        gradient: LinearGradient(colors: [
                          tint[0].withValues(alpha: held ? 0.5 : 0.34),
                          tint[1].withValues(alpha: held ? 0.4 : 0.22),
                        ]),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
                      ),
                    ),
                  ),
                ),
              ),
              Row(children: [
                for (var i = 0; i < n; i++)
                  Expanded(
                    child: Semantics(
                      button: true,
                      selected: i == widget.index,
                      onTap: () => widget.onChanged(i),
                      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                        AnimatedScale(
                          scale: i == widget.index ? 1.18 : 1,
                          duration: const Duration(milliseconds: 250),
                          curve: Curves.easeOutBack,
                          child: Icon(widget.items[i].$1,
                              color: i == widget.index ? scheme.primary : scheme.onSurfaceVariant),
                        ),
                        const SizedBox(height: 2),
                        Text(widget.items[i].$2,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: i == widget.index ? FontWeight.w700 : FontWeight.w400)),
                      ]),
                    ),
                  ),
              ]),
            ]),
          );
        }),
      ),
    );
  }
}
