import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'core.dart';

const palettes = <(String, String, Color, Color)>[
  ('بلايرز', 'Playerze', Color(0xFF29C5F6), Color(0xFFF0409E)),
  ('بنفسجي', 'Violet', Color(0xFF7C5CFF), Color(0xFFFF5C8A)),
  ('أخضر', 'Green', Color(0xFF12A867), Color(0xFF7BD63C)),
  ('أزرق', 'Blue', Color(0xFF2979FF), Color(0xFF22C7E8)),
  ('أحمر', 'Red', Color(0xFFE53950), Color(0xFFFF8A4C)),
  ('برتقالي', 'Orange', Color(0xFFF57C00), Color(0xFFFFC43D)),
  ('وردي', 'Pink', Color(0xFFE0409A), Color(0xFFB36BFF)),
  ('تركواز', 'Teal', Color(0xFF009E9A), Color(0xFF4DD6A8)),
  ('ذهبي', 'Gold', Color(0xFFB8860B), Color(0xFFE6C068)),
];

/// The two colors of the theme the user picked.
List<Color> get accent {
  final p = palettes[store.get('palette2', 0).clamp(0, palettes.length - 1)];
  return [p.$3, p.$4];
}

/// Colors of the playing artwork when "match the cover" is on, otherwise the theme colors.
List<Color> get tint {
  final look = ambience.look;
  return look != null && store.get('artTheme', true) && !store.saver ? [look.color, look.second] : accent;
}

class Look {
  Look(this.color, this.second, this.blurred);
  final Color color, second;
  final ui.Image blurred;
}

final ambience = Ambience();

/// Prepares colors and a pre-blurred copy of the cover once per track, so showing it costs nothing.
class Ambience extends ChangeNotifier {
  Look? look;
  String? _key;
  final _cache = <String, Look>{};

  Future<void> update() async {
    final item = pc.current;
    final key = item == null ? null : '${item.path}|${item.cover}';
    if (key == _key) return;
    _key = key;
    Look? next;
    try {
      final path = item == null ? null : await lib.thumb(item);
      if (path != null) next = _cache[path] ??= await _make(path);
    } catch (e) {
      debugPrint('cover colors: $e');
    }
    if (_key != key) return;
    if (_cache.length > 24) _cache.remove(_cache.keys.first);
    look = next;
    notifyListeners();
  }

  Future<Look> _make(String path) async {
    final bytes = await File(path).readAsBytes();
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: 72);
    final image = (await codec.getNextFrame()).image;
    codec.dispose();

    // Group saturated pixels by hue and keep the two strongest groups.
    final data = (await image.toByteData())!;
    final weight = List<double>.filled(12, 0);
    final hue = List<double>.filled(12, 0);
    final sat = List<double>.filled(12, 0);
    for (var i = 0; i + 3 < data.lengthInBytes; i += 4 * 7) {
      final c = HSVColor.fromColor(Color.fromARGB(255, data.getUint8(i), data.getUint8(i + 1), data.getUint8(i + 2)));
      final w = c.saturation * c.value;
      final b = (c.hue ~/ 30) % 12;
      weight[b] += w;
      hue[b] += c.hue * w;
      sat[b] += c.saturation * w;
    }
    final order = List.generate(12, (i) => i)..sort((a, b) => weight[b].compareTo(weight[a]));
    Color pick(int b, Color fallback) => weight[b] < 1
        ? fallback
        : HSVColor.fromAHSV(1, hue[b] / weight[b], (sat[b] / weight[b]).clamp(0.45, 0.85), 0.9).toColor();
    final first = pick(order[0], accent[0]);
    final second = pick(order[1], Color.lerp(first, accent[1], 0.5)!);

    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawImage(
      image,
      Offset.zero,
      Paint()..imageFilter = ui.ImageFilter.blur(sigmaX: 7, sigmaY: 7, tileMode: TileMode.clamp),
    );
    final picture = recorder.endRecording();
    final blurred = await picture.toImage(image.width, image.height);
    picture.dispose();
    image.dispose();
    return Look(first, second, blurred);
  }
}

/// Frosted "liquid glass" surface. Blur is used only on a few floating panels to stay light.
class Glass extends StatelessWidget {
  const Glass({super.key, required this.child, this.radius = 24, this.padding = EdgeInsets.zero, this.blur = true});
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final bool blur;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final useBlur = blur && !store.reduce && !store.saver;
    const white = Colors.white;
    final top = store.saver ? 0.09 : (dark ? 0.14 : 0.78);
    final bottom = store.saver ? 0.06 : (dark ? 0.05 : 0.5);
    final box = Container(
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [white.withValues(alpha: top), white.withValues(alpha: bottom)],
        ),
        border: Border.all(color: white.withValues(alpha: store.saver ? 0.08 : (dark ? 0.18 : 0.85))),
      ),
      child: Material(type: MaterialType.transparency, child: child),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: useBlur
          ? BackdropFilter.grouped(filter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14), child: box)
          : box,
    );
  }
}

/// Page background: custom picture or soft theme glows, blended with the playing cover.
class Backdrop extends StatelessWidget {
  const Backdrop({super.key, required this.child, this.strong = false});
  final Widget child;
  final bool strong;

  @override
  Widget build(BuildContext context) => Stack(fit: StackFit.expand, children: [
        RepaintBoundary(
          child: ListenableBuilder(listenable: Listenable.merge([store, ambience]), builder: _layers),
        ),
        RepaintBoundary(child: child),
      ]);

  Widget _layers(BuildContext context, Widget? _) {
    final theme = Theme.of(context);
    final base = theme.scaffoldBackgroundColor;
    if (store.saver) return const ColoredBox(color: Colors.black);
    // Pure white or pure black: nothing is painted over the colour (a picture of your own still shows).
    if (store.plainTheme != 0 && store.get('bgImage', '').isEmpty) return ColoredBox(color: base);
    final dark = theme.brightness == Brightness.dark;
    final custom = store.get('bgImage', '');
    if (store.reduce && custom.isEmpty) {
      // One flat gradient instead of several full screen layers.
      return DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color.alphaBlend(tint[0].withValues(alpha: 0.2), base),
              base,
              Color.alphaBlend(tint[1].withValues(alpha: 0.14), base),
            ],
          ),
        ),
      );
    }
    final look = ambience.look;
    final showArt = strong || store.get('artTheme', true);
    final colors = tint;

    Widget glow(Alignment at, Color color, double alpha) => DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: at,
              radius: 1.1,
              colors: [color.withValues(alpha: alpha), color.withValues(alpha: 0)],
            ),
          ),
        );

    return ColoredBox(
      color: base,
      child: Stack(fit: StackFit.expand, children: [
        if (custom.isNotEmpty) ...[
          Image.file(File(custom),
              fit: BoxFit.cover,
              cacheWidth: 1080,
              gaplessPlayback: true,
              errorBuilder: (_, __, ___) => const SizedBox()),
          ColoredBox(color: base.withValues(alpha: store.get('bgDim', 0.55))),
        ],
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 700),
          layoutBuilder: (current, previous) =>
              Stack(fit: StackFit.expand, children: [...previous, if (current != null) current]),
          child: look != null && showArt
              ? Opacity(
                  key: ObjectKey(look),
                  opacity: strong ? (dark ? 0.7 : 0.45) : (dark ? 0.28 : 0.18),
                  child: RawImage(image: look.blurred, fit: BoxFit.cover, filterQuality: FilterQuality.medium),
                )
              : const SizedBox(),
        ),
        glow(Alignment.topLeft, colors[0], dark ? 0.34 : 0.24),
        glow(Alignment.bottomRight, colors[1], dark ? 0.28 : 0.2),
        // The logo theme has a third, warm glow.
        if (store.get('palette2', 0) == 0) glow(Alignment.topRight, const Color(0xFFF6B94A), dark ? 0.16 : 0.14),
        if (strong)
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [base.withValues(alpha: 0.05), base.withValues(alpha: 0.65)],
              ),
            ),
          ),
      ]),
    );
  }
}
