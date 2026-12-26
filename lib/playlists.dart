import 'dart:io';

import 'package:flutter/material.dart';

import 'core.dart';
import 'ui.dart';

String _count(List<Item> items) => '${items.length} ${t('أغنية', 'songs')}';

String _length(List<Item> items) {
  final total = items.fold<int>(0, (sum, i) => sum + i.duration);
  return total == 0 ? '' : fmt(total);
}

void _push(BuildContext context, Widget page) => Navigator.push(context, MaterialPageRoute(builder: (_) => page));

/// A playlist picture: the chosen one, else the first song's cover, else the theme colors.
class _Cover extends StatelessWidget {
  const _Cover(this.items, {this.custom, this.icon = Icons.queue_music_rounded, this.radius = 22});
  final List<Item> items;
  final String? custom;
  final IconData icon;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final empty = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: accent, begin: Alignment.topLeft, end: Alignment.bottomRight),
      ),
      child: LayoutBuilder(
        builder: (_, box) => Icon(icon, color: Colors.white, size: box.biggest.shortestSide * 0.45),
      ),
    );
    final path = custom;
    return AspectRatio(
      aspectRatio: 1,
      child: path != null
          ? ClipRRect(
              borderRadius: BorderRadius.circular(radius),
              child: Image.file(File(path), fit: BoxFit.cover, cacheWidth: 480, errorBuilder: (_, __, ___) => empty),
            )
          : items.isEmpty
              ? ClipRRect(borderRadius: BorderRadius.circular(radius), child: empty)
              : Art(items.first, radius: radius),
    );
  }
}

/// Big picture, name, details and the two play buttons.
class _Header extends StatelessWidget {
  const _Header(this.title, this.items, {this.cover, this.icon, this.onRename, this.onCover, this.tools});
  final String title;
  final List<Item> items;
  final String? cover;
  final IconData? icon;
  final VoidCallback? onRename, onCover;
  final Widget? tools;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final size = MediaQuery.sizeOf(context);
    final side = (size.shortestSide * 0.52).clamp(120.0, 240.0);
    final details = [
      _count(items),
      _length(items),
      if (items.isNotEmpty) fmtSize(items.fold<int>(0, (sum, i) => sum + i.size)),
    ].where((s) => s.isNotEmpty).join('  •  ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Column(children: [
        GestureDetector(
          onTap: onCover,
          child: Container(
            width: side,
            height: side,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(28),
              boxShadow: store.reduce
                  ? null
                  : [BoxShadow(color: tint[0].withValues(alpha: 0.4), blurRadius: 32, offset: const Offset(0, 10))],
            ),
            child: _Cover(items, custom: cover, icon: icon ?? Icons.queue_music_rounded, radius: 28),
          ),
        ),
        const SizedBox(height: 14),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Flexible(
            child: Text(title,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600)),
          ),
          if (onRename != null)
            IconButton(
              tooltip: t('إعادة تسمية', 'Rename'),
              onPressed: onRename,
              icon: const Icon(Icons.edit_rounded, size: 20),
            ),
        ]),
        Text(details, style: theme.textTheme.bodySmall),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: items.isEmpty ? null : () => play(items, 0, shuffled: false),
              icon: const Icon(Icons.play_arrow_rounded),
              label: Text(t('تشغيل', 'Play')),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: FilledButton.tonalIcon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: items.isEmpty ? null : () => play(items, 0, shuffled: true),
              icon: const Icon(Icons.shuffle_rounded),
              label: Text(t('تشغيل عشوائي', 'Shuffle')),
            ),
          ),
        ]),
        if (tools != null) tools!,
      ]),
    );
  }
}

Widget _page(Widget Function(BuildContext) body, {List<Widget>? actions, bool glass = false}) => Scaffold(
      extendBody: true,
      body: Backdrop(
        child: SafeArea(
          bottom: false,
          child: Column(children: [
            AppBar(
              primary: false,
              backgroundColor: Colors.transparent,
              leadingWidth: glass ? 72 : null,
              // A round glass pad behind the back arrow.
              leading: glass
                  ? const Padding(
                      padding: EdgeInsetsDirectional.only(start: 12, top: 4, bottom: 4),
                      child: Glass(radius: 26, child: Center(child: BackButton())),
                    )
                  : null,
              actions: actions,
            ),
            Expanded(
              child: ListenableBuilder(listenable: Listenable.merge([lib, store]), builder: (c, _) => body(c)),
            ),
          ]),
        ),
      ),
      bottomNavigationBar: const SafeArea(child: MiniPlayer()),
    );

/// A folder, artist, album or automatic list.
class CollectionPage extends StatelessWidget {
  const CollectionPage(this.title, this.source,
      {super.key, this.playlist, this.showPlays = false, this.icon = Icons.library_music_rounded});
  final bool showPlays;
  final String title;
  final List<Item> Function() source;
  final String? playlist;
  final IconData icon;

  @override
  Widget build(BuildContext context) => _page((context) {
        final items = source();
        return ItemList(items,
            playlist: playlist, showPlays: showPlays, header: _Header(title, items, icon: icon));
      });
}

/// Hidden files split into sound and video, and into voice messages, recordings and the rest.
class HiddenPage extends StatefulWidget {
  const HiddenPage({super.key});
  @override
  State<HiddenPage> createState() => _HiddenPageState();
}

class _HiddenPageState extends State<HiddenPage> {
  int tab = 0;
  int cat = 0;

  static final _voice = RegExp(r'whatsapp|telegram|voice|ptt|signal|messenger|viber|speech');
  static final _record = RegExp(r'record|recorder|call|rec_|dictaphone|memo');

  /// 1 voice message, 2 recording, 3 other.
  int _kind(Item i) {
    final p = i.path.toLowerCase();
    if (_voice.hasMatch(p)) return 1;
    if (_record.hasMatch(p)) return 2;
    return 3;
  }

  @override
  Widget build(BuildContext context) => _page((context) {
        final all = lib.hidden;
        final sound = all.where((i) => !i.video).toList();
        final video = all.where((i) => i.video).toList();
        final base = tab == 0 ? sound : video;
        final items = cat == 0 ? base : base.where((i) => _kind(i) == cat).toList();
        final scheme = Theme.of(context).colorScheme;
        Widget pill(int n, IconData icon, String label, int count) => Expanded(
              child: GestureDetector(
                onTap: () => setState(() {
                  tab = n;
                  cat = 0;
                }),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  decoration: BoxDecoration(
                    color: tab == n ? scheme.primary : scheme.surfaceContainerHighest.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(30),
                  ),
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Icon(icon, size: 20, color: tab == n ? scheme.onPrimary : null),
                    const SizedBox(width: 8),
                    Text('$label  $count', style: TextStyle(color: tab == n ? scheme.onPrimary : null, fontWeight: FontWeight.w600)),
                  ]),
                ),
              ),
            );
        final names = [
          t('الكل', 'All'),
          t('الرسائل الصوتية', 'Voice messages'),
          t('التسجيلات', 'Recordings'),
          t('أخرى', 'Other'),
        ];
        return ItemList(items,
            empty: t('لا توجد ملفات هنا', 'Nothing here'),
            header: _Header(
              t('الملفات المخفية', 'Hidden files'),
              items,
              icon: Icons.visibility_off_rounded,
              tools: Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Column(children: [
                  Row(children: [
                    pill(0, Icons.headphones_rounded, t('صوت', 'Sound'), sound.length),
                    const SizedBox(width: 8),
                    pill(1, Icons.play_circle_outline_rounded, t('فيديو', 'Video'), video.length),
                  ]),
                  const SizedBox(height: 10),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(children: [
                      for (var n = 0; n < names.length; n++)
                        Padding(
                          padding: const EdgeInsetsDirectional.only(end: 8),
                          child: ChoiceChip(
                            label: Text(names[n]),
                            selected: cat == n,
                            onSelected: (_) => setState(() => cat = n),
                          ),
                        ),
                    ]),
                  ),
                ]),
              ),
            ));
      });
}

final _tabScroll = ScrollController();

class PlaylistsTab extends StatelessWidget {
  const PlaylistsTab({super.key});

  Future<void> _openHidden(BuildContext context) async {
    final pin = store.get('pin', '');
    if (pin.isNotEmpty) {
      final typed = await askText(t('أدخل الرمز السري', 'Enter PIN'), secret: true);
      if (typed != pin) {
        if (typed != null) toast(t('رمز خاطئ', 'Wrong PIN'));
        return;
      }
    }
    if (!context.mounted) return;
    _push(context, const HiddenPage());
  }

  Future<void> _create(BuildContext context) async {
    final name = await askText(t('اسم القائمة', 'Playlist name'));
    if (name == null || name.isEmpty) return;
    store.addToPlaylist(name, []);
    if (!context.mounted) return;
    // A new list starts by choosing its songs; with none chosen it is not created.
    await Navigator.push(context, MaterialPageRoute(builder: (_) => _AddPage(name, first: true)));
    final added = (store.playlists[name] as List?) ?? [];
    if (added.isEmpty) {
      store.playlists.remove(name);
      store.changed();
      return;
    }
    if (context.mounted) _push(context, PlaylistPage(name));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final names = store.playlists.keys.toList();

    Widget smart(IconData icon, String title, String subtitle, Color color, VoidCallback onTap) => InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: onTap,
          child: Glass(
            blur: false,
            radius: 22,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(children: [
              CircleAvatar(backgroundColor: color.withValues(alpha: 0.2), child: Icon(icon, color: color)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                      Text(subtitle, maxLines: 1, style: theme.textTheme.bodySmall),
                    ]),
              ),
            ]),
          ),
        );

    void open(String title, List<Item> Function() source, IconData icon, {bool plays = false}) =>
        _push(context, CollectionPage(title, source, showPlays: plays, icon: icon));

    final favorites = t('المفضلة', 'Favorites');
    final recent = t('المشغّلة حديثاً', 'Recently played');
    final most = t('الأكثر استماعاً', 'Most listened');

    return GlassScroll(
      controller: _tabScroll,
      child: CustomScrollView(controller: _tabScroll, slivers: [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
        sliver: SliverGrid.count(
          crossAxisCount: MediaQuery.sizeOf(context).width > 600 ? 4 : 2,
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 2.3,
          children: [
            smart(Icons.favorite_rounded, favorites, '${lib.favorites.length}', const Color(0xFFF0409E),
                () => open(favorites, () => lib.favorites, Icons.favorite_rounded)),
            smart(Icons.history_rounded, recent, '${lib.recent.length}', const Color(0xFF29C5F6),
                () => open(recent, () => lib.recent, Icons.history_rounded)),
            smart(Icons.local_fire_department_rounded, most, '${lib.mostPlayed.length}', const Color(0xFFFF9F1C),
                () => open(most, () => lib.mostPlayed, Icons.local_fire_department_rounded, plays: true)),
            smart(Icons.visibility_off_rounded, t('المخفية', 'Hidden'), t('خاصة', 'Private'),
                const Color(0xFF8D99AE), () => _openHidden(context)),
          ],
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(18, 18, 12, 10),
        sliver: SliverToBoxAdapter(
          child: Row(children: [
            Expanded(
              child: Text('${t('قوائمي', 'My playlists')} (${names.length})', style: theme.textTheme.titleMedium),
            ),
            FilledButton.tonalIcon(
              onPressed: () => _create(context),
              icon: const Icon(Icons.add_rounded),
              label: Text(t('قائمة جديدة', 'New playlist')),
            ),
          ]),
        ),
      ),
      if (names.isEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(t('لم تنشئ أي قائمة تشغيل بعد', 'You have no playlists yet'), textAlign: TextAlign.center),
          ),
        ),
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 180),
        sliver: SliverLayoutBuilder(builder: (context, constraints) {
          const gap = 12.0;
          final columns = (constraints.crossAxisExtent / 190).ceil().clamp(2, 6);
          final width = (constraints.crossAxisExtent - gap * (columns - 1)) / columns;
          return SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisSpacing: gap,
              crossAxisSpacing: gap,
              mainAxisExtent: width + MediaQuery.textScalerOf(context).scale(48),
            ),
            itemCount: names.length,
            itemBuilder: (context, i) {
              final name = names[i];
              final items = lib.fromPaths(store.playlists[name] as List);
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _push(context, PlaylistPage(name)),
                onLongPress: () => sheet((context) => ListView(shrinkWrap: true, children: [
                      option(context, Icons.edit_rounded, t('إعادة تسمية', 'Rename'), () => _rename(name)),
                      option(context, Icons.delete_outline_rounded, t('حذف قائمة التشغيل', 'Delete playlist'),
                          () => _delete(name)),
                    ])),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _Cover(items, custom: store.map('plCover')[name] as String?),
                  const SizedBox(height: 6),
                  Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                  Text([_count(items), _length(items)].where((s) => s.isNotEmpty).join('  •  '),
                      maxLines: 1, style: theme.textTheme.bodySmall),
                ]),
              );
            },
          );
        }),
      ),
    ]));
  }
}

/// Returns the new name, or null when nothing changed.
Future<String?> _rename(String name) async {
  final next = await askText(t('الاسم الجديد', 'New name'), initial: name);
  if (next == null || next.isEmpty || next == name) return null;
  if (store.playlists.containsKey(next)) {
    toast(t('يوجد قائمة بنفس الاسم', 'A playlist with this name already exists'));
    return null;
  }
  // Rebuilt in place so the playlist keeps its position.
  final entries = store.playlists.entries.toList();
  store.playlists.clear();
  for (final e in entries) {
    store.playlists[e.key == name ? next : e.key] = e.value;
  }
  for (final key in ['plCover', 'plSort']) {
    final value = store.map(key).remove(name);
    if (value != null) store.map(key)[next] = value;
  }
  store.changed();
  return next;
}

Future<bool> _delete(String name) async {
  if (!await confirm(t('حذف قائمة التشغيل "$name"؟', 'Delete playlist "$name"?'))) return false;
  store.playlists.remove(name);
  store.map('plCover').remove(name);
  store.map('plSort').remove(name);
  store.changed();
  return true;
}

class PlaylistPage extends StatefulWidget {
  const PlaylistPage(this.name, {super.key});
  final String name;
  @override
  State<PlaylistPage> createState() => _PlaylistPageState();
}

class _PlaylistPageState extends State<PlaylistPage> {
  late String name = widget.name;

  List<String> get _sorts => [
        t('ترتيب يدوي', 'Manual order'),
        t('الاسم', 'Name'),
        t('المغني', 'Artist'),
        t('الأحدث', 'Newest'),
        t('المدة', 'Duration'),
      ];

  int get _sort => (store.map('plSort')[name] as int?) ?? 0;

  bool get _reversed => store.map('plRev')[name] == true;

  List<Item> _sorted(List<Item> items) {
    final by = _sort;
    var out = items;
    if (by != 0) {
      out = List.of(items)
        ..sort((a, b) => switch (by) {
              1 => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
              2 => a.singer.toLowerCase().compareTo(b.singer.toLowerCase()),
              3 => b.added.compareTo(a.added),
              _ => a.duration.compareTo(b.duration),
            });
    }
    return _reversed ? out.reversed.toList() : out;
  }

  void _sortSheet() => sheet((context) => ListView(shrinkWrap: true, children: [
        for (final (i, label) in _sorts.indexed)
          option(context, i == 0 ? Icons.reorder_rounded : Icons.sort_rounded, label, () {
            store.map('plSort')[name] = i;
            store.changed();
            // Manual order opens its own screen to arrange the songs.
            if (i == 0) _push(this.context, _ManagePage(name, manual: true));
          }, selected: _sort == i),
        option(context, Icons.swap_vert_rounded, t('عكس الترتيب', 'Reverse order'), () {
          store.map('plRev')[name] = !_reversed;
          store.changed();
        }, selected: _reversed),
      ]));

  Future<void> _changeCover() async {
    final path = await pickFile('image/*');
    if (path == null) return;
    store.map('plCover')[name] = path;
    store.changed();
  }

  Future<void> _renameThis() async {
    final next = await _rename(name);
    if (next != null && mounted) setState(() => name = next);
  }

  /// The pencil: the name and the picture of the list, together.
  void _editThis() => sheet((context) => ListView(shrinkWrap: true, children: [
        option(context, Icons.edit_rounded, t('تغيير الاسم', 'Rename'), _renameThis),
        option(context, Icons.image_rounded, t('تغيير صورة القائمة', 'Change playlist picture'), _changeCover),
        if (store.map('plCover')[name] != null)
          option(context, Icons.hide_image_outlined, t('إزالة الصورة', 'Remove picture'), () {
            store.map('plCover').remove(name);
            store.changed();
          }),
      ]));

  void _addSongs() => _push(context, _AddPage(name));

  void _manageOpen() => _push(context, SelectPage(lib.fromPaths((store.playlists[name] as List?) ?? []), playlist: name));

  void _menu() => sheet((context) => ListView(shrinkWrap: true, children: [
        option(context, Icons.playlist_add_rounded, t('إضافة أغاني', 'Add songs'), _addSongs),
        option(context, Icons.tune_rounded, t('إدارة', 'Manage'), _manageOpen),
        option(context, Icons.delete_outline_rounded, t('حذف قائمة التشغيل', 'Delete playlist'), () async {
          if (await _delete(name) && mounted) Navigator.pop(this.context);
        }, color: Theme.of(context).colorScheme.error),
      ]));

  @override
  Widget build(BuildContext context) => _page(
        glass: true,
        // Sort and the menu share one round glass pad at the top.
        actions: [
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 12, top: 4, bottom: 4),
            child: Glass(
              radius: 26,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(tooltip: t('ترتيب', 'Sort'), onPressed: _sortSheet, icon: const Icon(Icons.swap_vert_rounded)),
                IconButton(tooltip: t('المزيد', 'More'), onPressed: _menu, icon: const Icon(Icons.more_vert)),
              ]),
            ),
          ),
        ],
        (context) {
          final paths = (store.playlists[name] as List?) ?? [];
          final items = lib.fromPaths(paths);
          final shown = _sorted(items);
          final own = store.playlists[name] is List;
          return ItemList(
            shown,
            playlist: name,
            empty: t('القائمة فارغة', 'The list is empty'),
            header: _Header(
              name,
              shown,
              cover: store.map('plCover')[name] as String?,
              onRename: _editThis,
              onCover: _changeCover,
            ),
            // The row that adds songs is always the last row, under the songs.
            footer: own
                ? ListTile(
                      contentPadding: const EdgeInsetsDirectional.only(start: 14, end: 2),
                      leading: Container(
                        width: 50,
                        height: 50,
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: const Icon(Icons.add_rounded, size: 28),
                      ),
                      title: Text(t('إضافة أغاني', 'Add songs'),
                          style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                    onTap: _addSongs,
                  )
                : null,
          );
        },
      );
}

/// Arrange (and, in manage mode, remove) the songs of a playlist, on a page of its own.
class _ManagePage extends StatelessWidget {
  const _ManagePage(this.name, {this.manual = false});
  final String name;
  final bool manual;

  @override
  Widget build(BuildContext context) => _page(
        glass: true,
        actions: [
          if (!manual)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 12, top: 4, bottom: 4),
              child: Glass(
                radius: 26,
                child: IconButton(
                  tooltip: t('حذف قائمة التشغيل', 'Delete playlist'),
                  icon: Icon(Icons.delete_outline_rounded, color: Theme.of(context).colorScheme.error),
                  onPressed: () async {
                    final nav = Navigator.of(context);
                    if (await _delete(name)) nav.popUntil((r) => r.isFirst);
                  },
                ),
              ),
            ),
        ],
        (context) {
          final paths = (store.playlists[name] as List?) ?? [];
          final items = lib.fromPaths(paths);
          void keep(List<String> order) {
            // Entries whose files are unavailable right now are not lost.
            final known = items.map((i) => i.path).toSet();
            store.playlists[name] = <dynamic>[...order, ...paths.where((p) => !known.contains(p))];
            if (manual) store.map('plSort').remove(name);
            store.changed();
          }

          return Column(children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(children: [
                Expanded(
                  child: Text(
                    manual ? t('ترتيب يدوي: اسحب من ☰', 'Manual order: drag ☰') : t('إدارة: اسحب من ☰ أو أزل', 'Manage: drag ☰ or remove'),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                FilledButton.icon(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.check_rounded),
                  label: Text(t('تم', 'Done')),
                ),
              ]),
            ),
            Expanded(
              child: ReorderableListView.builder(
                padding: const EdgeInsets.only(bottom: 180),
                itemExtent: 68,
                buildDefaultDragHandles: false,
                proxyDecorator: dragProxy,
                itemCount: items.length,
                onReorder: (from, to) {
                  if (to > from) to--;
                  final order = items.map((i) => i.path).toList();
                  order.insert(to, order.removeAt(from));
                  keep(order);
                },
                itemBuilder: (_, i) => ReorderableDelayedDragStartListener(
                  key: ValueKey(items[i].path),
                  index: i,
                  child: ListTile(
                    contentPadding: const EdgeInsetsDirectional.only(start: 12, end: 4),
                    leading: Art(items[i], size: 44),
                    title: Name(items[i].name),
                    subtitle: Text(items[i].subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      IconButton(
                          tooltip: t('إزالة', 'Remove'),
                          icon: const Icon(Icons.remove_circle_outline_rounded),
                          onPressed: () {
                            paths.remove(items[i].path);
                            store.changed();
                          },
                        ),
                      dragHandle(i),
                    ]),
                  ),
                ),
              ),
            ),
          ]);
        },
      );
}

/// Search and tick files to add to a playlist.
class _AddPage extends StatefulWidget {
  const _AddPage(this.name, {this.first = false});
  final String name;
  final bool first;
  @override
  State<_AddPage> createState() => _AddPageState();
}

class _AddPageState extends State<_AddPage> {
  final chosen = <String>{};
  String query = '';
  bool video = false;

  @override
  Widget build(BuildContext context) {
    final inside = ((store.playlists[widget.name] as List?) ?? []).toSet();
    final q = query.trim().toLowerCase();
    final items = (video ? lib.videos : lib.songs)
        .where((i) => !inside.contains(i.path) && (q.isEmpty || '${i.name} ${i.singer}'.toLowerCase().contains(q)))
        .toList();
    final all = items.isNotEmpty && items.every((i) => chosen.contains(i.path));
    return Scaffold(
      body: Backdrop(
        child: SafeArea(
          child: Column(children: [
            AppBar(
              primary: false,
              title: TextField(
                decoration: InputDecoration(hintText: t('ابحث...', 'Search...'), border: InputBorder.none),
                onChanged: (v) => setState(() => query = v),
              ),
              actions: [
                IconButton(
                  tooltip: t('تحديد الكل', 'Select all'),
                  isSelected: all,
                  icon: const Icon(Icons.select_all_rounded),
                  onPressed: () => setState(() {
                    for (final i in items) {
                      all ? chosen.remove(i.path) : chosen.add(i.path);
                    }
                  }),
                ),
              ],
            ),
            if (widget.first)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(t('اختر أغنية واحدة على الأقل لإنشاء القائمة', 'Pick at least one song to create the list'),
                    style: Theme.of(context).textTheme.bodySmall),
              ),
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(value: false, label: Text(t('موسيقى', 'Music'))),
                ButtonSegment(value: true, label: Text(t('فيديو', 'Video'))),
              ],
              selected: {video},
              onSelectionChanged: (s) => setState(() => video = s.first),
            ),
            Expanded(
              child: ListView.builder(
                itemExtent: 68,
                itemCount: items.length,
                itemBuilder: (_, i) {
                  final item = items[i];
                  return CheckboxListTile(
                    value: chosen.contains(item.path),
                    onChanged: (v) => setState(() => v == true ? chosen.add(item.path) : chosen.remove(item.path)),
                    secondary: Art(item, size: 48),
                    title: Name(item.name),
                    subtitle: Text(item.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                onPressed: chosen.isEmpty
                    ? null
                    : () {
                        store.addToPlaylist(widget.name, lib.fromPaths(chosen));
                        Navigator.pop(context);
                      },
                icon: const Icon(Icons.check_rounded),
                label: Text('${t('إضافة', 'Add')} (${chosen.length})'),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
