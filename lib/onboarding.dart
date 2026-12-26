import 'package:flutter/material.dart';

import 'core.dart';
import 'theme.dart';

/// Shown once, before the first entry: language, permissions and the look.
class OnboardingPage extends StatefulWidget {
  const OnboardingPage({super.key});
  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> {
  static const _last = 3;
  int page = 0;
  bool asking = false, allowed = false, notify = false;

  Future<void> _allow() async {
    setState(() => asking = true);
    await lib.load();
    var on = await native.invokeMethod<bool>('notifications', {'request': false}) == true;
    if (!on && !lib.denied) await native.invokeMethod<bool>('notifications', {'request': true});
    if (!mounted) return;
    setState(() {
      asking = false;
      allowed = !lib.denied;
      notify = on;
    });
  }

  void _next() {
    if (page < _last) {
      setState(() => page++);
    } else {
      store.set('onboarded', true);
      if (!allowed) lib.load();
    }
  }

  Widget _choice({required bool selected, required VoidCallback onTap, required Widget child}) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          color: selected ? scheme.primary.withValues(alpha: 0.18) : scheme.onSurface.withValues(alpha: 0.06),
          border: Border.all(width: 2, color: selected ? scheme.primary : Colors.transparent),
        ),
        child: child,
      ),
    );
  }

  Widget _row(String title, bool selected, VoidCallback onTap, {IconData? icon, String? subtitle}) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: _choice(
          selected: selected,
          onTap: onTap,
          child: Row(children: [
            if (icon != null) ...[Icon(icon), const SizedBox(width: 14)],
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                if (subtitle != null) Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
              ]),
            ),
            if (selected) Icon(Icons.check_circle_rounded, color: Theme.of(context).colorScheme.primary),
          ]),
        ),
      );

  Widget _heading(IconData icon, String title, String body) => Column(children: [
        Container(
          width: 96,
          height: 96,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(colors: accent),
            boxShadow: [BoxShadow(color: accent[0].withValues(alpha: 0.4), blurRadius: 30)],
          ),
          child: Icon(icon, size: 48, color: Colors.white),
        ),
        const SizedBox(height: 18),
        Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        Text(body, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyMedium),
        const SizedBox(height: 24),
      ]);

  Widget _welcome() => Column(children: [
        _heading(Icons.play_arrow_rounded, t('أهلاً بك في Playerze', 'Welcome to Playerze'),
            t('موسيقاك وفيديوهاتك في مكان واحد. اختر لغتك للبدء', 'Your music and videos in one place. Pick your language')),
        _row('العربية', store.lang == 'ar', () => store.set('lang', 'ar')),
        _row('English', store.lang == 'en', () => store.set('lang', 'en')),
      ]);

  Widget _permissions() => Column(children: [
        _heading(Icons.lock_open_rounded, t('إذنين بس', 'Just two permissions'),
            t('من غيرهم التطبيق مش هيشوف ملفاتك', 'Without them the app cannot see your files')),
        _row(t('الأغاني والفيديوهات', 'Music and videos'), allowed, _allow,
            icon: Icons.library_music_rounded, subtitle: t('لعرض وتشغيل ملفاتك', 'To list and play your files')),
        _row(t('الإشعارات', 'Notifications'), notify, _allow,
            icon: Icons.notifications_rounded,
            subtitle: t('للتحكم في التشغيل ومعرفة التحديثات', 'For playback controls and update news')),
        const SizedBox(height: 6),
        SizedBox(
          width: double.infinity,
          child: FilledButton.tonalIcon(
            onPressed: asking || allowed ? null : _allow,
            icon: Icon(allowed ? Icons.check_rounded : Icons.touch_app_rounded),
            label: Text(allowed ? t('تم السماح', 'Allowed') : t('سماح', 'Allow')),
          ),
        ),
      ]);

  Widget _colors() {
    final theme = store.get('theme', 0);
    return Column(children: [
      _heading(Icons.palette_rounded, t('اختر شكلك', 'Choose your look'), t('تقدر تغيّره في أي وقت', 'You can change it any time')),
      Wrap(spacing: 12, runSpacing: 12, alignment: WrapAlignment.center, children: [
        for (var i = 0; i < palettes.length; i++)
          GestureDetector(
            onTap: () => store.set('palette2', i),
            child: Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(colors: [palettes[i].$3, palettes[i].$4]),
                border: Border.all(
                    width: 3,
                    color: store.get('palette2', 0) == i ? Theme.of(context).colorScheme.onSurface : Colors.transparent),
              ),
            ),
          ),
      ]),
      const SizedBox(height: 20),
      Wrap(spacing: 8, runSpacing: 4, alignment: WrapAlignment.center, children: [
        for (final e in {
          0: t('تلقائي', 'System'),
          1: t('فاتح', 'Light'),
          2: t('داكن', 'Dark'),
          3: t('أبيض نقي', 'Pure white'),
          4: t('أسود نقي', 'Pure black'),
        }.entries)
          ChoiceChip(label: Text(e.value), selected: theme == e.key, onSelected: (_) => store.set('theme', e.key)),
      ]),
    ]);
  }

  Widget _lists() {
    final pills = store.get('layout', 'bar') == 'pills';
    return Column(children: [
      _heading(Icons.view_carousel_rounded, t('مكان القوائم', 'Where the lists go'),
          t('الأغاني والفيديو والقوائم', 'Songs, videos and playlists')),
      _row(t('شريط سفلي', 'Bottom bar'), !pills, () => store.set('layout', 'bar'), icon: Icons.call_to_action_rounded),
      _row(t('تبويبات علوية', 'Top tabs'), pills, () => store.set('layout', 'pills'),
          icon: Icons.web_asset_rounded, subtitle: t('تنقّل بالسحب', 'Swipe between lists')),
      if (pills) ...[
        const SizedBox(height: 4),
        Text(t('حركة التبويبات', 'Tab animation')),
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: [
          ChoiceChip(
              label: Text(t('انزلاق', 'Sliding')),
              selected: store.get('tabAnim', 'slide') == 'slide',
              onSelected: (_) => store.set('tabAnim', 'slide')),
          ChoiceChip(
              label: Text(t('كلاسيكي', 'Classic')),
              selected: store.get('tabAnim', 'slide') == 'classic',
              onSelected: (_) => store.set('tabAnim', 'classic')),
        ]),
      ],
    ]);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Backdrop(
          child: SafeArea(
            child: ListenableBuilder(
              listenable: store,
              builder: (context, _) {
                final body = [_welcome, _permissions, _colors, _lists][page]();
                return Column(children: [
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 260),
                      child: SingleChildScrollView(
                        key: ValueKey(page),
                        padding: const EdgeInsets.fromLTRB(22, 36, 22, 12),
                        child: body,
                      ),
                    ),
                  ),
                  Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    for (var i = 0; i <= _last; i++)
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        width: i == page ? 22 : 8,
                        height: 8,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(4),
                          color: Theme.of(context).colorScheme.onSurface.withValues(alpha: i == page ? 0.9 : 0.25),
                        ),
                      ),
                  ]),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 14, 22, 14),
                    child: Row(children: [
                      if (page > 0) TextButton(onPressed: () => setState(() => page--), child: Text(t('رجوع', 'Back'))),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton(
                          style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 15)),
                          onPressed: asking ? null : _next,
                          child: Text(page == 0
                              ? t('البدء', 'Start')
                              : page == _last
                                  ? t('ادخل التطبيق', 'Enter the app')
                                  : t('التالي', 'Next')),
                        ),
                      ),
                    ]),
                  ),
                ]);
              },
            ),
          ),
        ),
      );
}
