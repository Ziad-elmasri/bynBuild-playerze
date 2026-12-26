import 'dart:convert';

import 'package:flutter/gestures.dart' show DeviceGestureSettings;
import 'package:flutter/physics.dart' show SpringDescription;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core.dart';
import 'instagram_image.dart';
import 'navbar.dart';
import 'playlists.dart';
import 'pills.dart';
import 'sheets.dart';
import 'tools.dart';
import 'update.dart';
import 'together.dart';
import 'ui.dart';
import 'widgets_page.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

// Bottom bar order, starting from the reading side.
const _videos = 0, _music = 1, _playlists = 2, _libraryTab = 3;

class _HomePageState extends State<HomePage> {
  int tab = _music;
  String group = 'folder';
  PageController? _pages;
  final _pillKeys = [for (var i = 0; i < 4; i++) GlobalKey()];
  final _libScroll = ScrollController();

  bool get _pills {
    final on = store.get('layout', 'bar') == 'pills';
    if (!on) _pages = null;
    return on;
  }

  void _goTo(int i) {
    final c = _pages;
    if (c != null && c.hasClients) {
      c.animateToPage(i, duration: const Duration(milliseconds: 280), curve: Curves.easeOutCubic);
    } else {
      setState(() => tab = i);
    }
  }

  /// The second layout: round tabs on top; swipe anywhere to go to the next list.
  Widget _pillBar(List<IconData> icons, List<String> titles) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: 48,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Row(children: [
          for (var i = 0; i < 4; i++) ...[
            if (i == 1)
              Container(
                width: 1.5,
                height: 22,
                margin: const EdgeInsetsDirectional.only(end: 8),
                color: scheme.onSurface.withValues(alpha: 0.25),
              ),
            Padding(
              key: _pillKeys[i],
              padding: const EdgeInsetsDirectional.only(end: 8),
              child: GestureDetector(
                onTap: () => _goTo(i),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(24),
                    color: i == tab ? scheme.primary : scheme.onSurface.withValues(alpha: 0.08),
                    border: Border.all(color: scheme.onSurface.withValues(alpha: i == tab ? 0 : 0.12)),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(icons[i], size: 19, color: i == tab ? scheme.onPrimary : scheme.onSurfaceVariant),
                    const SizedBox(width: 6),
                    Text(titles[i],
                        style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: i == tab ? scheme.onPrimary : scheme.onSurfaceVariant)),
                  ]),
                ),
              ),
            ),
          ],
        ]),
      ),
    );
  }

  void _push(Widget page) => Navigator.push(context, MaterialPageRoute(builder: (_) => page));

  void _sortSheet() {
    final labels = [
      t('أبجدي', 'Name'),
      t('الأحدث', 'Newest'),
      t('المدة', 'Duration'),
      t('الحجم', 'Size'),
    ];
    sheet((context) => ListView(shrinkWrap: true, children: [
          for (var i = 0; i < labels.length; i++)
            option(context, Icons.sort, labels[i], () {
              store.set('sortBy', i);
              lib.refresh();
            }, selected: store.sortBy == i),
          option(context, Icons.swap_vert, t('عكس الترتيب', 'Reverse order'), () {
            store.set('sortReverse', !store.get('sortReverse', false));
            lib.refresh();
          }, selected: store.get('sortReverse', false)),
        ]));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([lib, store]),
      builder: (context, _) {
        final titles = [
          t('الفيديو', 'Videos'),
          t('الأغاني', 'Songs'),
          t('القوائم', 'Playlists'),
          t('المكتبة', 'Library'),
        ];
        final icons = [Icons.movie_rounded, Icons.music_note_rounded, Icons.queue_music_rounded, Icons.folder_rounded];
        return BackdropGroup(
            child: Scaffold(
          extendBody: true,
          body: Backdrop(
            child: SafeArea(
              bottom: false,
              child: Column(children: [
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(18, 8, 6, 4),
                  child: Row(children: [
                    Expanded(
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: ShaderMask(
                          shaderCallback: (r) => LinearGradient(colors: accent).createShader(r),
                          child: const Text('Playerze',
                              style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900, color: Colors.white)),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: t('توفير الطاقة', 'Power saving'),
                      isSelected: store.saver,
                      color: store.saver ? Theme.of(context).colorScheme.primary : null,
                      onPressed: () {
                        store.set('saver', !store.saver);
                        applyBrightness();
                      },
                      icon: const Icon(Icons.battery_saver_rounded),
                    ),
                    IconButton(onPressed: () => _push(const SearchPage()), icon: const Icon(Icons.search_rounded)),
                    IconButton(onPressed: _sortSheet, icon: const Icon(Icons.sort_rounded)),
                    IconButton(onPressed: () => _push(const SettingsPage()), icon: const Icon(Icons.settings_rounded)),
                  ]),
                ),
                if (_pills)
                  store.get('tabAnim', 'slide') == 'classic'
                      ? _pillBar(icons, titles)
                      : SlidingPills(
                          controller: _pages ??= PageController(initialPage: tab),
                          index: tab,
                          icons: icons,
                          titles: titles,
                          onTap: _goTo,
                        ),
                Expanded(
                  child: _pills
                      ? _SteadyPages(
                          child: PageView(
                          key: const ValueKey('pages'),
                          controller: _pages ??= PageController(initialPage: tab),
                          physics: const _FirmPagePhysics(),
                          onPageChanged: (i) {
                            setState(() => tab = i);
                            // Slide the tab strip so the chosen tab is always fully visible.
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              final ctx = _pillKeys[i].currentContext;
                              if (ctx != null) {
                                Scrollable.ensureVisible(ctx,
                                    alignment: 0.5, duration: const Duration(milliseconds: 280), curve: Curves.easeOutCubic);
                              }
                            });
                          },
                          children: [
                            for (var i = 0; i < 4; i++)
                              KeyedSubtree(key: ValueKey('page$i'), child: _PageOwnTouch(child: _body(i))),
                          ],
                          ),
                        )
                      : AnimatedSwitcher(
                          duration: const Duration(milliseconds: 250),
                          child: KeyedSubtree(key: ValueKey(tab), child: _body(tab)),
                        ),
                ),
              ]),
            ),
          ),
          bottomNavigationBar: SafeArea(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const MiniPlayer(),
              if (!_pills)
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
                  child: LiquidNav(
                    index: tab,
                    items: [for (var i = 0; i < 4; i++) (icons[i], titles[i])],
                    onChanged: (i) => setState(() => tab = i),
                  ),
                )
              else
                const SizedBox(height: 6),
            ]),
          ),
        ));
      },
    );
  }

  Widget _body(int tab) {
    // Not const, so it redraws whenever the playlists change.
    // ignore: prefer_const_constructors
    if (tab == _playlists) return PlaylistsTab();
    if (lib.denied) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.lock_open_rounded, size: 64),
            const SizedBox(height: 12),
            Text(t('نحتاج إذن الوصول للموسيقى والفيديو', 'Permission to access music and videos is needed'),
                textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton(onPressed: lib.load, child: Text(t('السماح', 'Allow'))),
            Text(
              t('إن لم تظهر النافذة، فعّل الإذن من إعدادات التطبيق', 'If no dialog appears, enable it in app settings'),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ]),
        ),
      );
    }
    if (lib.loading && lib.all.isEmpty) return const Center(child: CircularProgressIndicator());
    if (tab == _libraryTab) return _library();
    final music = tab == _music;
    final items = music ? lib.songs : lib.videos;
    return Column(children: [
      // The lists are just lists: a song or video starts in order from its own player, and shuffle is there too.
      // Hiding folders lives in Settings.
      Expanded(
        child: RefreshIndicator(
          onRefresh: lib.load,
          child: ItemList(items,
              songs: music,
              key: ValueKey(tab),
              empty: music ? t('لا توجد أغانٍ', 'No songs found') : t('لا توجد فيديوهات', 'No videos found')),
        ),
      ),
    ]);
  }

  Widget _library() {
    final groups = lib.groups(group);
    final names = groups.keys.toList();
    return Column(children: [
      SegmentedButton<String>(
        showSelectedIcon: false,
        segments: [
          ButtonSegment(value: 'folder', label: Text(t('الفولدرات', 'Folders'))),
          ButtonSegment(value: 'artist', label: Text(t('المغنيين', 'Artists'))),
          ButtonSegment(value: 'album', label: Text(t('الألبومات', 'Albums'))),
        ],
        selected: {group},
        onSelectionChanged: (s) => setState(() => group = s.first),
      ),
      Expanded(
        child: GlassScroll(
          controller: _libScroll,
          child: ListView.builder(
          controller: _libScroll,
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 180),
          itemCount: names.length,
          itemBuilder: (_, i) {
            final key = names[i];
            final items = groups[key]!;
            final by = group;
            final label = by == 'folder' ? key.split('/').last : key;
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Glass(
                blur: false,
                radius: 18,
                child: ListTile(
                  leading: Art(items.first, size: 48),
                  title: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text('${items.length} ${t('ملف', 'files')}'),
                  onTap: () => _push(CollectionPage(label, () => lib.groups(by)[key] ?? [])),
                ),
              ),
            );
          },
        ),
        ),
      ),
    ]);
  }
}

class PlayButtons extends StatelessWidget {
  const PlayButtons(this.items, {super.key, this.trailing});
  final List<Item> items;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Row(children: [
          Expanded(
            child: FilledButton.icon(
              onPressed: items.isEmpty ? null : () => play(items, 0, shuffled: false),
              icon: const Icon(Icons.play_arrow_rounded),
              label: Text(t('تشغيل بالترتيب', 'Play in order')),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: FilledButton.tonalIcon(
              onPressed: items.isEmpty ? null : () => play(items, 0, shuffled: true),
              icon: const Icon(Icons.shuffle_rounded),
              label: Text(t('عشوائي', 'Shuffle')),
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 6), trailing!],
        ]),
      );
}

/// Choose which folders feed the songs list, e.g. to leave out voice notes.
void foldersSheet() {
  sheet((context) => ListenableBuilder(
        listenable: Listenable.merge([lib, store]),
        builder: (context, _) {
          final folders = lib.audioFolders;
          final keys = folders.keys.toList()
            ..sort((a, b) => a.split('/').last.toLowerCase().compareTo(b.split('/').last.toLowerCase()));
          return ListView(shrinkWrap: true, children: [
            ListTile(
              title: Text(t('فولدرات قائمة الأغاني', 'Folders in the songs list'),
                  style: Theme.of(context).textTheme.titleMedium),
              subtitle: Text(t('أطفئ أي فولدر (مثل تسجيلات واتساب) ليختفي من الأغاني، ويظل موجوداً في المكتبة',
                  'Switch off a folder (like voice notes) to leave it out; it stays in the library')),
            ),
            for (final path in keys)
              SwitchListTile(
                title: Name(path.split('/').last),
                subtitle: Text('${folders[path]} • ${path.replaceFirst('/storage/emulated/0/', '')}',
                    maxLines: 2, overflow: TextOverflow.ellipsis, textDirection: TextDirection.ltr),
                value: !lib.isFolderSkipped(path),
                onChanged: (on) => lib.showFolder(path, on),
              ),
          ]);
        },
      ));
}

/// The developer's account: the picture glows gently and opens Instagram.
class InstagramButton extends StatefulWidget {
  const InstagramButton({super.key});
  @override
  State<InstagramButton> createState() => _InstagramButtonState();
}

class _InstagramButtonState extends State<InstagramButton> with SingleTickerProviderStateMixin {
  static final _picture = base64Decode(instagramImage);
  late final glow = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600), value: 0.6);

  @override
  void initState() {
    super.initState();
    // A still glow on weak phones or when saving power.
    if (!store.reduce && !store.saver) glow.repeat(reverse: true);
  }

  @override
  void dispose() {
    glow.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    try {
      await native.invokeMethod('web', {'url': 'https://www.instagram.com/ziad__elmasri?fqnt=NWRtZ205OGozZGQ0'});
    } on PlatformException {
      toast(t('تعذّر فتح الرابط', 'Could not open the link'));
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Semantics(
            button: true,
            label: 'Instagram',
            child: GestureDetector(
              onTap: _open,
              child: RepaintBoundary(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: AnimatedBuilder(
                    animation: glow,
                    builder: (_, child) => DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(18),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFFE8407A).withValues(alpha: 0.35 + glow.value * 0.45),
                            blurRadius: 10 + glow.value * 18,
                            spreadRadius: glow.value * 2,
                          ),
                        ],
                      ),
                      child: child,
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(18),
                      child: Image.memory(_picture, width: 62, height: 62, gaplessPlayback: true),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ]),
      );
}

class SearchPage extends StatefulWidget {
  const SearchPage({super.key});
  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  String query = '';
  int filter = 0;

  /// Ignores common Arabic spelling differences (hamza, ta marbuta, alef maqsura).
  String _normal(String s) => s
      .toLowerCase()
      .replaceAll(RegExp('[أإآ]'), 'ا')
      .replaceAll('ة', 'ه')
      .replaceAll('ى', 'ي')
      .replaceAll(RegExp('[ً-ٟ]'), '');

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Backdrop(
          child: SafeArea(
            bottom: false,
            child: ListenableBuilder(
              listenable: Listenable.merge([lib, store]),
              builder: (context, _) {
                final q = _normal(query.trim());
                final results = q.isEmpty
                    ? <Item>[]
                    : lib
                        .sorted(lib.visible)
                        .where((i) =>
                            (filter == 0 || i.video == (filter == 2)) &&
                            _normal('${i.name} ${i.singer} ${i.albumName} ${i.folder} ${i.fileName}').contains(q))
                        .toList();
                return Column(children: [
                  AppBar(
                    primary: false,
                    title: TextField(
                      autofocus: true,
                      decoration: InputDecoration(
                        hintText: t('ابحث عن أغنية أو فيديو...', 'Search songs and videos...'),
                        border: InputBorder.none,
                      ),
                      onChanged: (v) => setState(() => query = v),
                    ),
                  ),
                  Wrap(spacing: 8, children: [
                    for (final (i, label) in [t('الكل', 'All'), t('موسيقى', 'Music'), t('فيديو', 'Video')].indexed)
                      ChoiceChip(label: Text(label), selected: filter == i, onSelected: (_) => setState(() => filter = i)),
                  ]),
                  Expanded(
                    child: ItemList(results,
                        empty: q.isEmpty ? t('اكتب للبحث', 'Type to search') : t('لا توجد نتائج', 'No results')),
                  ),
                ]);
              },
            ),
          ),
        ),
        bottomNavigationBar: const SafeArea(child: MiniPlayer()),
      );
}

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    Widget row(IconData icon, Color color, String id, String title, String subtitle) => ListTile(
          leading: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: color.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(12)),
            child: Icon(icon, color: color, size: 22),
          ),
          title: Text(title),
          subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => Navigator.push(context, lightRoute(SettingsSection(id, title))),
        );
    Widget group(String title, List<Widget> rows) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
            child: Text(title,
                style: TextStyle(
                    fontSize: 13, fontWeight: FontWeight.w600, color: Theme.of(context).colorScheme.primary)),
          ),
          Glass(blur: false, padding: const EdgeInsets.symmetric(vertical: 4), child: Column(children: rows)),
          const SizedBox(height: 10),
        ]);

    return Scaffold(
      body: Backdrop(
        child: SafeArea(
          child: ListenableBuilder(
            listenable: store,
            builder: (context, _) => Column(children: [
              AppBar(primary: false, title: Text(t('الإعدادات', 'Settings'))),
              Expanded(
                child: ListView(padding: const EdgeInsets.all(12), children: [
                  group(t('الشكل والتشغيل', 'Look and playback'), [
                    row(Icons.palette_rounded, Colors.pinkAccent, 'look', t('المظهر', 'Appearance'),
                        t('الألوان، اللغة، القوائم، شريط التقدم', 'Colours, language, lists, seek bar')),
                    row(Icons.play_circle_rounded, Colors.blue, 'play', t('التشغيل', 'Playback'),
                        t('اللمس، الكلمات، المعادل', 'Gestures, lyrics, equalizer')),
                    row(Icons.join_inner_rounded, Colors.deepPurpleAccent, 'mix', t('الدمج والانتقال', 'Mix & transitions'),
                        t('التلاشي، بلا فجوات', 'Crossfade, gapless')),
                    row(Icons.notifications_rounded, Colors.orange, 'sound', t('الصوت والإشعار', 'Sound & notification'),
                        t('مع التطبيقات الأخرى، كلمات الإشعار', 'Other apps, lyrics in notification')),
                  ]),
                  group(t('ملفاتك وأدواتك', 'Your files and tools'), [
                    row(Icons.folder_rounded, Colors.amber.shade700, 'files', t('المكتبة والملفات', 'Library & files'),
                        t('الفولدرات، الفحص، رمز المخفية', 'Folders, scanning, hidden PIN')),
                    row(Icons.handyman_rounded, Colors.teal, 'tools', t('الأدوات', 'Tools'),
                        t('تحويل، نقل، استماع مشترك، ودجت', 'Convert, transfer, together, widgets')),
                    row(Icons.speed_rounded, Colors.green, 'perf', t('الأداء والبطارية', 'Performance & battery'),
                        t('للأجهزة الضعيفة وتوفير الطاقة', 'Weak phones and power saving')),
                  ]),
                  group(t('التطبيق', 'The app'), [
                    const UpdateTile(),
                    SwitchListTile(
                      secondary: const Icon(Icons.autorenew_rounded),
                      title: Text(t('التحقق تلقائياً', 'Check automatically')),
                      subtitle: Text(t('عند الفتح وكل 12 ساعة مع إشعار', 'On opening and every 12 hours, with a notification')),
                      value: store.get('autoUpdate', true),
                      onChanged: (v) async {
                        store.set('autoUpdate', v);
                        if (v) await native.invokeMethod<bool>('notifications', {'request': true});
                        await scheduleUpdates();
                      },
                    ),
                    row(Icons.timelapse_rounded, Colors.cyan, 'time', t('وقت التشغيل', 'Listening time'),
                        t('الموسيقى والفيديو', 'Music and video')),
                    row(Icons.info_rounded, Colors.blueGrey, 'about', t('عن التطبيق', 'About'),
                        t('المطور، تقرير الأعطال', 'Developer, crash report')),
                  ]),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class SettingsSection extends StatelessWidget {
  const SettingsSection(this.id, this.title, {super.key});
  final String id, title;

  String _hm(int seconds) => '${seconds ~/ 3600}h ${seconds % 3600 ~/ 60}m';

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Backdrop(
          child: SafeArea(
            child: ListenableBuilder(
              listenable: store,
              builder: (context, _) => Column(children: [
                AppBar(primary: false, title: Text(title)),
                Expanded(child: _list(context)),
              ]),
            ),
          ),
        ),
      );

  Widget _list(BuildContext context) {
    Widget card(String section, String heading, List<Widget> children) => Padding(
          key: ValueKey('$section/$heading'),
          padding: const EdgeInsets.only(bottom: 12),
          child: Glass(
            blur: false,
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              // A page with a single card already has its name on top.
              if (heading != title)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(heading, style: Theme.of(context).textTheme.titleMedium),
                ),
              ...children,
            ]),
          ),
        );

    Widget chips<T>(String key, T current, Map<T, String> values) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Wrap(spacing: 8, children: [
            for (final e in values.entries)
              ChoiceChip(label: Text(e.value), selected: e.key == current, onSelected: (_) => store.set(key, e.key)),
          ]),
        );

    Widget label(String text) =>
        Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 0), child: Text(text));

    final stats = store.map('stats');
    final audio = (stats['audio'] as int?) ?? 0;
    final video = (stats['video'] as int?) ?? 0;

    final cards = <Widget>[
      card('look', t('الثيم والخلفية', 'Theme & background'), [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Wrap(spacing: 10, runSpacing: 10, children: [
            for (var i = 0; i < palettes.length; i++)
              Tooltip(
                message: t(palettes[i].$1, palettes[i].$2),
                child: GestureDetector(
                  onTap: () => store.set('palette2', i),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 250),
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(colors: [palettes[i].$3, palettes[i].$4]),
                      border: Border.all(
                        width: 3,
                        color: store.get('palette2', 0) == i
                            ? Theme.of(context).colorScheme.onSurface
                            : Colors.transparent,
                      ),
                    ),
                  ),
                ),
              ),
          ]),
        ),
        SwitchListTile(
          title: Text(t('دمج ألوان الغلاف مع الثيم', 'Blend cover colors into the theme')),
          value: store.get('artTheme', true),
          onChanged: (v) => store.set('artTheme', v),
        ),
        ListTile(
          leading: const Icon(Icons.wallpaper),
          title: Text(t('خلفية من صورك', 'Your own background')),
          trailing: store.get('bgImage', '').isEmpty
              ? null
              : IconButton(icon: const Icon(Icons.close), onPressed: () => store.set('bgImage', '')),
          onTap: () async {
            final path = await pickFile('image/*');
            if (path != null) store.set('bgImage', path);
          },
        ),
        if (store.get('bgImage', '').isNotEmpty) ...[
          label(t('تعتيم الخلفية', 'Background dimming')),
          Slider(
            value: store.get('bgDim', 0.55),
            min: 0.2,
            max: 0.9,
            onChanged: (v) => store.set('bgDim', v),
          ),
        ],
      ]),
      card('look', t('المظهر', 'Appearance'), [
        chips('lang', store.lang, {'ar': 'العربية', 'en': 'English'}),
        chips('theme', store.get('theme', 0), {0: t('تلقائي', 'System'), 1: t('فاتح', 'Light'), 2: t('داكن', 'Dark'), 3: t('أبيض نقي', 'Pure white'), 4: t('أسود نقي', 'Pure black')}),
      ]),
      card('look', t('القوائم', 'Lists'), [
        label(t('شكل القوائم', 'List layout')),
        chips('layout', store.get('layout', 'bar'), {
          'bar': t('شريط سفلي', 'Bottom bar'),
          'pills': t('تبويبات علوية + سحب', 'Top tabs + swipe'),
        }),
        if (store.get('layout', 'bar') == 'pills') ...[
          label(t('حركة التبويبات', 'Tab animation')),
          chips('tabAnim', store.get('tabAnim', 'slide'), {
            'slide': t('انزلاق (الجديد)', 'Sliding (new)'),
            'classic': t('كلاسيكي', 'Classic'),
          }),
        ],
        label(t('مقبض التمرير في القوائم', 'List scroll handle')),
        chips('scrollStyle', store.get('scrollStyle', 'none'), {
          'none': t('بدون', 'None'),
          'handle': t('المقبض الزجاجي', 'Glass handle'),
          'bar': t('شريط رفيع', 'Thin bar'),
        }),
        label(t('شكل رصّ الأغاني', 'Song list style')),
        chips('listStyle', store.get('listStyle', 1), {
          0: t('صغير', 'Small'),
          1: t('وسط', 'Medium'),
          2: t('كبير', 'Large'),
        }),
      ]),
      card('look', t('المشغّل والفيديو', 'Player and video'), [
        label(t('شكل شريط التقدم', 'Seek bar style')),
        chips('seekStyle', store.get('seekStyle', 0), {
          0: t('الافتراضي', 'Default'),
          1: t('رفيع', 'Thin'),
          2: t('سميك', 'Thick'),
          3: t('نقطة متوهجة', 'Glow dot'),
          4: '♪',
          5: '✦',
          6: '♥',
        }),
        SwitchListTile(
          title: Text(t('شريط مشاهدة الفيديو', 'Video watch bar')),
          subtitle: Text(t('يظهر تحت الصورة: وقفت في النص أو خلّصته', 'Shown on the thumbnail: stopped midway or finished')),
          value: store.get('watchBar', true),
          onChanged: (v) => store.set('watchBar', v),
        ),
        if (store.get('watchBar', true))
          chips('watchStyle', store.get('watchStyle', 0), {
            0: t('لون الثيم', 'Theme colour'),
            1: t('أحمر', 'Red'),
            2: t('أبيض', 'White'),
            3: t('حبة', 'Pill'),
          }),
      ]),
      card('play', t('التشغيل', 'Playback'), [
        label(t('مدة التقديم والتأخير بضغطتين', 'Double tap seek time')),
        chips('seek', store.seekStep, {for (final s in [5, 10, 15, 20, 30, 60]) s: '$s ${t('ث', 's')}'}),
        label(t('الضغط المطوّل على الفيديو', 'Long press on video')),
        chips('longPress', store.get('longPress', 'speed'), {
          'speed': t('تسريع', 'Speed up'),
          'pause': t('إيقاف مؤقت', 'Pause'),
          'mute': t('كتم الصوت', 'Mute'),
          'none': t('لا شيء', 'Nothing'),
        }),
        if (store.get('longPress', 'speed') == 'speed')
          chips('longSpeed', store.get('longSpeed', 2.0), {
            for (final s in [0.25, 0.5, 1.5, 2.0, 3.0, 4.0]) s: '${s}x'
          }),
        SwitchListTile(
          title: Text(t('استكمال الفيديو من حيث توقفت', 'Resume videos where you left off')),
          value: store.get('resumeOn', true),
          onChanged: (v) => store.set('resumeOn', v),
        ),
        SwitchListTile(
          title: Text(t('شريط الفيديوهات أسفل المشغّل', 'Video strip in the player')),
          subtitle: Text(t('صور مصغّرة للتنقل بين الفيديوهات', 'Thumbnails to jump between videos')),
          value: store.get('videoStrip', false),
          onChanged: (v) => store.set('videoStrip', v),
        ),
        SwitchListTile(
          title: Text(t('جلب الكلمات تلقائياً', 'Fetch lyrics automatically')),
          subtitle: Text(t('يرسل اسم الأغنية والمغني إلى lrclib.net', 'Sends the song and artist name to lrclib.net')),
          value: store.get('autoLyrics', true),
          onChanged: (v) => store.set('autoLyrics', v),
        ),
        ListTile(
          leading: const Icon(Icons.graphic_eq),
          title: Text(t('المعادل الصوتي', 'Equalizer')),
          onTap: equalizerSheet,
        ),
      ]),
      card('mix', t('الدمج والانتقال', 'Mix & transitions'), [
        SwitchListTile(
          title: Text(t('تشغيل بلا فجوات', 'Gapless playback')),
          subtitle: Text(t('يقطع الصمت الحقيقي فقط في آخر الأغنية وأول التالية، ولا يمس اللحن. يعمل مع التلاشي أو بدونه',
              'Cuts only real silence at the end of a song and the start of the next, never the melody. Works with or without the crossfade')),
          value: store.get('gapless', false),
          onChanged: (v) => store.set('gapless', v),
        ),
        SwitchListTile(
          title: Text(t('تخفيت تدريجي بين الأغاني (Fade)', 'Fade between songs')),
          subtitle: Text(t('الصوت ينزل بالتدريج في آخر الأغنية ويعلى بالتدريج في أول التالية. يعمل لما الدمج مقفول',
              'The volume sinks at the end of a song and rises at the start of the next. Works when mixing is off')),
          value: store.get('fadeOn', false),
          onChanged: (v) => store.set('fadeOn', v),
        ),
        SwitchListTile(
          title: Text(t('تلاشي (Mix)', 'Crossfade (Mix)')),
          subtitle: Text(t('الأغنية تتلاشى في آخرها وتدخل التالية معها. التطبيق يسمع الأغنيتين ويختار مكان ومدة التلاشي بنفسه. لا يحتاج إنترنت',
              'Listens to the end and the next start, picks when and how long to blend, and shows it under the bar')),
          value: store.get('mixOn', true),
          onChanged: (v) => store.set('mixOn', v),
        ),
        SwitchListTile(
          title: Text(t('مدة الدمج تلقائية', 'Automatic mix length')),
          subtitle: Text(t('التطبيق يختار أنسب عدد ثواني لكل أغنية', 'The app picks the best number of seconds for each song')),
          value: store.get('mixAuto', true),
          onChanged: store.get('mixOn', true) ? (v) => store.set('mixAuto', v) : null,
        ),
        if (store.get('mixOn', true) && !store.get('mixAuto', true)) ...[
          label(t('أقصى مدة للدمج (قد يختار التطبيق أقل منها)', 'Longest mix (the app may pick shorter)')),
          chips('mixSecs', store.get('mixSecs', 12), {for (final s in [3, 5, 8, 12, 15, 20, 25, 30]) s: '$s ${t('ث', 's')}'}),
        ],
        SwitchListTile(
          title: Text(t('إظهار وقت الدمج', 'Show the mix time')),
          subtitle: Text(t('يكتب دقيقة الدمج بجانب كلمة Mix تحت الشريط', 'Shows the minute of the mix next to the word Mix')),
          value: store.get('mixOn', true) && store.get('mixTime', false),
          onChanged: store.get('mixOn', true) ? (v) => store.set('mixTime', v) : null,
        ),
      ]),
      card('sound', t('الصوت والإشعار', 'Sound & notification'), [
        SwitchListTile(
          title: Text(t('التشغيل مع التطبيقات الأخرى', 'Play together with other apps')),
          subtitle: Text(t('لا يتوقف الصوت عند تشغيل تطبيق آخر', 'Keeps playing when another app makes sound')),
          value: store.get('mix', false),
          onChanged: (v) {
            store.set('mix', v);
            pc.sync();
          },
        ),
        SwitchListTile(
          title: Text(t('الكلمات في الإشعار', 'Lyrics in the notification')),
          subtitle: Text(t('السطر الذي يُغنّى الآن يظهر مكان اسم الأغنية في الإشعار، متزامناً مع الصوت',
              'The line being sung replaces the song name in the notification, in sync')),
          value: store.get('lyricNotif', true),
          onChanged: (v) {
            store.set('lyricNotif', v);
            pc.sync();
          },
        ),
      ]),
      card('tools', t('الأدوات', 'Tools'), [
        ListTile(
          leading: const Icon(Icons.audiotrack_rounded),
          title: Text(t('تحويل الفيديو إلى صوت', 'Video to audio')),
          subtitle: Text(t('سريع حتى مع الفيديوهات الكبيرة', 'Fast even for big videos')),
          onTap: () => Navigator.push(context, lightRoute(const ConvertPage())),
        ),
        ListTile(
          leading: const Icon(Icons.swap_horiz_rounded),
          title: Text(t('نقل الملفات بين هاتفين', 'Transfer files between phones')),
          subtitle: Text(t('واي فاي أو هوت سبوت، بدون بيانات', 'Wi-Fi or hotspot, no mobile data')),
          onTap: () => Navigator.push(context, lightRoute(const TransferPage())),
        ),
        ListTile(
          leading: const Icon(Icons.people_alt_rounded),
          title: Text(t('اسمع مع صديقك في نفس الثانية', 'Listen with a friend at the same second')),
          subtitle: Text(t('واي فاي أو هوت سبوت أو بلوتوث، بدون إنترنت', 'Wi-Fi, hotspot or Bluetooth, no internet')),
          trailing: together.role == 0 ? null : const Icon(Icons.circle, size: 12, color: Colors.green),
          onTap: () => Navigator.push(context, lightRoute(const TogetherPage())),
        ),
        ListTile(
          leading: const Icon(Icons.widgets_rounded),
          title: Text(t('إضافة ودجت وتغيير شكلها', 'Add and style widgets')),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const WidgetsPage())),
        ),
      ]),
      card('files', t('الملفات', 'Files'), [
        ListTile(
          leading: const Icon(Icons.folder_off_outlined),
          title: Text(t('فولدرات قائمة الأغاني', 'Folders in the songs list')),
          onTap: foldersSheet,
        ),
        SwitchListTile(
          title: Text(t('إظهار الفيديوهات الغنائية ضمن الأغاني', 'Show music videos in Songs')),
          subtitle: Text(t('مفعّل: الفيديو الذي عليه اسم مغني أو ألبوم، أو الذي اخترته بنفسك، يظهر في قائمة الأغاني مع الفيديوهات. مقفول: قائمة الأغاني ملفات صوت فقط',
              'On: a video with a singer or album tag, or one you chose, also appears in Songs. Off: Songs holds audio files only')),
          value: store.get('songVideos', true),
          onChanged: (v) {
            store.set('songVideos', v);
            lib.notifyListeners();
          },
        ),
        SwitchListTile(
          title: Text(t('فحص عميق', 'Deep scan')),
          subtitle: Text(t('يظهر كل الصيغ والملفات المخفية بالنظام، ويحتاج إذن إدارة الملفات',
              'Finds every format and system-hidden files; needs file management access')),
          value: store.get('deep', false),
          onChanged: (v) async {
            store.set('deep', v);
            if (!v || await native.invokeMethod<bool>('allFiles', {'request': true}) == true) await lib.load();
          },
        ),
        SwitchListTile(
          title: Text(t('إخفاء المقاطع الصوتية الأقل من 30 ثانية', 'Hide audio shorter than 30 seconds')),
          value: store.get('hideShort', true),
          onChanged: (v) {
            store.set('hideShort', v);
            lib.refresh();
          },
        ),
        ListTile(
          leading: const Icon(Icons.password),
          title: Text(t('رمز الملفات المخفية', 'Hidden files PIN')),
          subtitle: Text(store.get('pin', '').isEmpty ? t('بدون رمز', 'No PIN') : '••••'),
          onTap: () async {
            final old = store.get('pin', '');
            if (old.isNotEmpty && await askText(t('الرمز الحالي', 'Current PIN'), secret: true) != old) {
              toast(t('رمز خاطئ', 'Wrong PIN'));
              return;
            }
            final next = await askText(t('الرمز الجديد (فارغ للإلغاء)', 'New PIN (empty to remove)'), secret: true);
            if (next != null) store.set('pin', next);
          },
        ),
        ListTile(
          leading: const Icon(Icons.refresh),
          title: Text(t('إعادة فحص الملفات', 'Rescan files')),
          onTap: () async {
            await lib.load();
            toast('${lib.all.length} ${t('ملف', 'files')}');
          },
        ),
      ]),
      card('perf', t('الأداء والبطارية', 'Performance & battery'), [
        SwitchListTile(
          title: Text(t('وضع الأجهزة الضعيفة', 'Weak phone mode')),
          subtitle: Text(t('للأجهزة الضعيفة: يلغي التمويه والتوهج والحركات الثقيلة ويخفف الذاكرة وتشغيل الفيديو',
              'For slow phones: no blur, glow or heavy motion; less memory and lighter video decoding')),
          value: store.reduce,
          onChanged: (v) {
            store.set('reduce', v);
            pc.applyPerformance();
          },
        ),
        SwitchListTile(
          title: Text(t('وضع توفير الطاقة', 'Power saving mode')),
          subtitle: Text(t('خلفية سوداء، إضاءة أقل، وبدون تأثيرات', 'Black background, dimmer screen, no effects')),
          value: store.saver,
          onChanged: (v) {
            store.set('saver', v);
            applyBrightness();
          },
        ),
      ]),
      card('time', t('وقت التشغيل', 'Listening time'), [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.play_circle_outline_rounded, size: 34, color: Theme.of(context).colorScheme.onSurfaceVariant),
            const SizedBox(height: 10),
            Text(t('وقت التشغيل الإجمالي', 'Total listening time'),
                style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            const SizedBox(height: 4),
            Directionality(
              textDirection: TextDirection.ltr,
              child: Text(_hm(audio + video), style: const TextStyle(fontSize: 36, fontWeight: FontWeight.w800)),
            ),
            const SizedBox(height: 18),
            Row(children: [
              for (final (icon, name, seconds) in [
                (Icons.headphones_rounded, t('وقت تشغيل الموسيقى', 'Music time'), audio),
                (Icons.smart_display_rounded, t('وقت تشغيل الفيديو', 'Video time'), video),
              ])
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(icon, size: 28, color: Theme.of(context).colorScheme.onSurfaceVariant),
                    const SizedBox(height: 4),
                    Text(name, style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                    Directionality(
                      textDirection: TextDirection.ltr,
                      child: Text(_hm(seconds), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                    ),
                  ]),
                ),
            ]),
          ]),
        ),
      ]),
      card('about', t('عن التطبيق', 'About'), [
        ListTile(
          leading: const Icon(Icons.play_circle_fill),
          title: Text('Playerze ${currentVersion.value}'),
          subtitle: Text(t('تطوير Ziad Elmasri', 'By Ziad Elmasri')),
        ),
        const Center(child: InstagramButton()),
        ListTile(
          leading: const Icon(Icons.auto_awesome_rounded),
          title: Text(t('عرض شاشات البداية مرة أخرى', 'Show the welcome screens again')),
          onTap: () {
            store.set('onboarded', false);
            Navigator.popUntil(context, (route) => route.isFirst);
          },
        ),
        ListTile(
          leading: const Icon(Icons.bug_report_outlined),
          title: Text(t('تقرير الأعطال', 'Crash report')),
          subtitle: Text(t('لو التطبيق قفل فجأة، انسخه وأرسله للمطور', 'If the app closed, copy it to the developer')),
          onTap: () async {
            final report = await native.invokeMethod<String>('crashReport') ?? '';
            if (!context.mounted) return;
            showDialog<void>(
              context: context,
              builder: (context) => AlertDialog(
                title: Text(t('تقرير الأعطال', 'Crash report')),
                content: SingleChildScrollView(child: SelectableText(report, textDirection: TextDirection.ltr)),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(context), child: Text(t('إغلاق', 'Close'))),
                  FilledButton(
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: report));
                      if (context.mounted) Navigator.pop(context);
                      toast(t('تم النسخ', 'Copied'));
                    },
                    child: Text(t('نسخ', 'Copy')),
                  ),
                ],
              ),
            );
          },
        ),
      ]),
    ];
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        for (final c in cards)
          if ('${(c.key! as ValueKey<String>).value}'.startsWith('$id/')) c,
      ],
    );
  }
}

/// Page swiping that needs a clearly sideways, deliberate flick: slow or slanted drags (scrolling
/// a list) settle back instead of changing the tab.
class _FirmPagePhysics extends PageScrollPhysics {
  const _FirmPagePhysics({super.parent});

  @override
  _FirmPagePhysics applyTo(ScrollPhysics? ancestor) => _FirmPagePhysics(parent: buildParent(ancestor));

  @override
  double get minFlingVelocity => 700;

  // Settles quickly, so a touch right after changing list goes to the new list's own scrolling.
  @override
  SpringDescription get spring => SpringDescription.withDampingRatio(mass: 0.5, stiffness: 420, ratio: 1.0);
}

/// Sideways swiping between the lists needs a longer, clearly horizontal drag to begin,
/// so scrolling a list up and down never turns into a change of list.
class _SteadyPages extends StatelessWidget {
  const _SteadyPages({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final data = MediaQuery.of(context);
    return MediaQuery(
      data: data.copyWith(gestureSettings: DeviceGestureSettings(touchSlop: 48)),
      child: child,
    );
  }
}

/// Puts the normal touch settings back inside a page, so its own lists scroll as usual.
class _PageOwnTouch extends StatelessWidget {
  const _PageOwnTouch({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(gestureSettings: DeviceGestureSettings.fromView(View.of(context))),
        child: child,
      );
}
