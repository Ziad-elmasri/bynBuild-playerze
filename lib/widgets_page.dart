import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core.dart';
import 'ui.dart';

/// Add home screen widgets from inside the app and choose how they look.
class WidgetsPage extends StatelessWidget {
  const WidgetsPage({super.key});

  Future<void> _add(String kind) async {
    var ok = false;
    try {
      ok = await native.invokeMethod<bool>('pinWidget', {'kind': kind}) == true;
    } on PlatformException catch (e) {
      debugPrint('pin widget: ${e.message}');
    }
    if (!ok) {
      toast(t('جهازك لا يدعم الإضافة من هنا: اضغط مطولاً على الشاشة الرئيسية ثم اختر الودجت',
          'Your launcher cannot add it from here: long press the home screen and pick Widgets'));
    }
  }

  void _set(String key, Object value) {
    store.set(key, value);
    pushWidgetStyle();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Backdrop(
          child: SafeArea(
            child: ListenableBuilder(
              listenable: Listenable.merge([store, pc]),
              builder: (context, _) => Column(children: [
                AppBar(primary: false, title: Text(t('الودجت', 'Widgets'))),
                Expanded(child: _body(context)),
              ]),
            ),
          ),
        ),
      );

  Widget _body(BuildContext context) {
    final theme = Theme.of(context);
    final mode = store.get('wMode', 'cover');
    final palette = store.get('wPalette', 0).clamp(0, palettes.length - 1);
    final black = store.get('wBlack', false);
    final image = store.get('wImage', '');
    final glass = store.get('wLook', 'solid') == 'glass';
    final tinted = store.get('wGlassTint', true);
    final colors = black
        ? const [Color(0xFF2A2A30), Color(0xFF000000)]
        : [palettes[palette].$3, palettes[palette].$4];

    Widget card(String title, List<Widget> children) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Glass(
            blur: false,
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(title, style: theme.textTheme.titleMedium),
              const SizedBox(height: 10),
              ...children,
            ]),
          ),
        );

    Widget circle(List<Color> c, bool selected, String tip, VoidCallback onTap) => Tooltip(
          message: tip,
          child: GestureDetector(
            onTap: onTap,
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(colors: c),
                border: Border.all(width: 3, color: selected ? theme.colorScheme.onSurface : Colors.white24),
              ),
            ),
          ),
        );

    return ListView(padding: const EdgeInsets.all(12), children: [
      card(t('المعاينة', 'Preview'), [_preview(colors, mode, image)]),
      card(t('أضف إلى الشاشة الرئيسية', 'Add to home screen'), [
        for (final (kind, icon, title, hint) in [
          ('mini', Icons.album_rounded, t('مشغل مصغّر (مقترحة)', 'Mini player (recommended)'),
              t('غلاف وشريط تقدم وأزرار، مرنة', 'Cover, progress bar and buttons; flexible')),
          ('flex', Icons.aspect_ratio_rounded, t('مرنة (مقترحة)', 'Flexible (recommended)'),
              t('يتغير شكلها حسب الحجم', 'Changes shape with its size')),
          ('card', Icons.view_agenda_rounded, t('كارت', 'Card'), '4×2'),
          ('bar', Icons.horizontal_rule_rounded, t('شريط', 'Bar'), '4×1'),
          ('square', Icons.crop_square_rounded, t('مربعة', 'Square'), '2×2'),
        ])
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(icon, color: theme.colorScheme.primary),
            title: Text(title),
            subtitle: Text(hint),
            trailing: FilledButton.tonal(onPressed: () => _add(kind), child: Text(t('إضافة', 'Add'))),
          ),
      ]),
      card(t('نص الودجت', 'Widget text'), [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(t('الكلمات بدل اسم الأغنية', 'Lyrics instead of the song name')),
          subtitle: Text(t('لو للأغنية كلمات متزامنة، يظهر السطر الحالي واسم الأغنية تحته',
              'When the song has synced lyrics, the current line shows and the song name goes below')),
          value: store.get('wLyric', true),
          onChanged: (v) => _set('wLyric', v),
        ),
      ]),
      card(t('أشكال الودجت', 'Widget styles'), [
        Text(t('شكل الودجت المرنة وهي عريضة (٤×٢)', 'Flexible widget look when wide (4×2)')),
        const SizedBox(height: 8),
        SegmentedButton<String>(
          showSelectedIcon: false,
          segments: [
            ButtonSegment(value: 'player', label: Text(t('مشغل كامل', 'Full player'))),
            ButtonSegment(value: 'card', label: Text(t('كارت', 'Card'))),
          ],
          selected: {store.get('wFlexShape', 'player') == 'card' ? 'card' : 'player'},
          onSelectionChanged: (s) => _set('wFlexShape', s.first),
        ),
        const SizedBox(height: 12),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(t('زجاج سائل', 'Liquid glass')),
          subtitle: Text(t('أطفئه للرجوع للألوان العادية', 'Turn off to go back to the normal colors')),
          value: glass,
          onChanged: (v) => _set('wLook', v ? 'glass' : 'solid'),
        ),
        if (glass) ...[
          SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(value: false, label: Text(t('شفاف فقط', 'Clear only'))),
              ButtonSegment(value: true, label: Text(t('شفاف متلوّن', 'Tinted'))),
            ],
            selected: {tinted},
            onSelectionChanged: (s) => _set('wGlassTint', s.first),
          ),
          const SizedBox(height: 8),
          Text(t('شفافية الزجاج', 'Glass clarity')),
          Slider(
            value: store.get('wGlass', 0.6).clamp(0.0, 1.0),
            onChanged: (v) => store.set('wGlass', v),
            onChangeEnd: (_) => pushWidgetStyle(),
          ),
          Text(
            tinted
                ? t('اللون من الغلاف أو الثيم حسب اختيارك تحت', 'The tint comes from the cover or the theme, as chosen below')
                : t('زجاج شفاف بدون لون', 'Clear glass with no tint'),
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
        ],
        if (!glass || tinted) ...[
        SegmentedButton<String>(
          showSelectedIcon: false,
          segments: [
            ButtonSegment(value: 'theme', label: Text(t('ثيم ثابت', 'Theme'))),
            ButtonSegment(value: 'cover', label: Text(t('لون الغلاف', 'Cover'))),
            ButtonSegment(value: 'blend', label: Text(t('دمج الاثنين', 'Blend'))),
          ],
          selected: {mode},
          onSelectionChanged: (s) => _set('wMode', s.first),
        ),
        const SizedBox(height: 8),
        Text(
          mode == 'cover'
              ? t('الودجت يأخذ لون غلاف الأغنية، والثيم المختار يظهر عند عدم وجود غلاف',
                  'Uses the song cover color; the theme shows when there is no cover')
              : mode == 'blend'
                  ? t('يدمج لون الغلاف مع الثيم المختار', 'Mixes the cover color with your theme')
                  : t('لون الثيم المختار دائماً', 'Always the chosen theme'),
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        Wrap(spacing: 10, runSpacing: 10, children: [
          for (var i = 0; i < palettes.length; i++)
            circle([palettes[i].$3, palettes[i].$4], !black && palette == i, t(palettes[i].$1, palettes[i].$2), () {
              store.data['wBlack'] = false;
              _set('wPalette', i);
            }),
          circle(const [Color(0xFF2A2A30), Color(0xFF000000)], black, t('أسود', 'Black'), () => _set('wBlack', true)),
        ]),
        ],
      ]),
      card(t('صورة وشفافية', 'Picture & transparency'), [
        Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () async {
                final path = await pickFile('image/*');
                if (path != null) _set('wImage', path);
              },
              icon: const Icon(Icons.image_rounded),
              label: Text(image.isEmpty ? t('صورة من اختيارك', 'Your picture') : t('تغيير الصورة', 'Change picture')),
            ),
          ),
          if (image.isNotEmpty)
            IconButton(
              tooltip: t('إزالة', 'Remove'),
              onPressed: () => _set('wImage', ''),
              icon: const Icon(Icons.close_rounded),
            ),
        ]),
        const SizedBox(height: 8),
        if (!glass) Text(t('وضوح الخلفية', 'Background opacity')),
        if (!glass) Slider(
          value: store.get('wOpacity', 1.0).clamp(0.3, 1.0),
          min: 0.3,
          onChanged: (v) => store.set('wOpacity', v),
          // The widgets are redrawn once, when the finger is lifted.
          onChangeEnd: (_) => pushWidgetStyle(),
        ),
      ]),
    ]);
  }

  Widget _preview(List<Color> theme, String mode, String image) {
    final item = pc.current;
    final cover = mode == 'cover' && item != null;
    final clear = store.get('wLook', 'solid') == 'glass' && !store.get('wGlassTint', true);
    final base = clear ? const [Color(0xFF2C303A), Color(0xFF2C303A)] : cover ? tint : (mode == 'blend' && item != null)
        ? [Color.lerp(theme[0], tint[0], 0.55)!, Color.lerp(theme[1], tint[1], 0.55)!]
        : theme;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Opacity(
        opacity: store.get('wLook', 'solid') == 'glass' ? 1.0 : store.get('wOpacity', 1.0).clamp(0.3, 1.0),
        child: Container(
          height: 118,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(26),
            border: store.get('wLook', 'solid') == 'glass' ? Border.all(color: Colors.white54, width: 1.5) : null,
            gradient: LinearGradient(
              colors: store.get('wLook', 'solid') == 'glass'
                  ? [
                      Color.lerp(Color.lerp(base[0], Colors.black, 0.3)!, Colors.white, 0.1)!
                          .withValues(alpha: 0.88 - 0.67 * store.get('wGlass', 0.6).clamp(0.0, 1.0)),
                      Color.lerp(base[1], Colors.black, 0.55)!
                          .withValues(alpha: 0.88 - 0.67 * store.get('wGlass', 0.6).clamp(0.0, 1.0)),
                    ]
                  : [Color.lerp(base[0], Colors.black, 0.4)!, Color.lerp(base[1], Colors.black, 0.78)!],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            image: image.isEmpty
                ? null
                : DecorationImage(
                    image: ResizeImage(FileImage(File(image)), width: 600),
                    fit: BoxFit.cover,
                    colorFilter: const ColorFilter.mode(Colors.black45, BlendMode.darken),
                  ),
          ),
          child: Row(children: [
            if (item != null)
              Art(item, size: 92, radius: 18)
            else
              ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: const ColoredBox(
                  color: Colors.white24,
                  child: SizedBox(width: 92, height: 92, child: Icon(Icons.music_note_rounded, color: Colors.white)),
                ),
              ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Text(item?.name ?? 'Playerze',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                Text(item?.subtitle ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white70, fontSize: 12)),
                const SizedBox(height: 8),
                const Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                  Icon(Icons.skip_previous_rounded, color: Colors.white),
                  Icon(Icons.play_circle_fill_rounded, color: Colors.white, size: 36),
                  Icon(Icons.skip_next_rounded, color: Colors.white),
                ]),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
