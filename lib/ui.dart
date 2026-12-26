import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import 'audio_page.dart';
import 'core.dart';
import 'theme.dart';
import 'trim_page.dart';
import 'video_page.dart';

export 'theme.dart';

/// A one line name written in its own direction, so the "…" of an English title falls at its end.
class Name extends StatelessWidget {
  const Name(this.text, {super.key, this.style});
  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final first = RegExp('[A-Za-z\u0590-\u08FF]').firstMatch(text)?.group(0);
    final latin = first != null && first.codeUnitAt(0) < 0x0590;
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
      textDirection: latin ? TextDirection.ltr : TextDirection.rtl,
      textAlign: Directionality.of(context) == TextDirection.rtl ? TextAlign.right : TextAlign.left,
    );
  }
}

class Art extends StatelessWidget {
  const Art(this.item, {super.key, this.size, this.radius = 14, this.hero = false});
  final Item item;
  final double? size;
  final double radius;

  /// Hero copies decode at one size so the flying picture never blinks.
  final bool hero;

  @override
  Widget build(BuildContext context) {
    final placeholder = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: accent, begin: Alignment.topLeft, end: Alignment.bottomRight),
      ),
      child: LayoutBuilder(
        builder: (_, c) => Center(
          child: Icon(
            item.video ? Icons.movie_rounded : Icons.music_note_rounded,
            color: Colors.white,
            size: c.biggest.shortestSide.isFinite ? c.biggest.shortestSide * 0.45 : 32,
          ),
        ),
      ),
    );
    final fraction = _watched();
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: size,
        height: size,
        child: fraction == null
            ? _picture(placeholder)
            : Stack(fit: StackFit.expand, children: [
                _picture(placeholder),
                Align(alignment: Alignment.bottomCenter, child: WatchBar(fraction, thick: size == null || size! >= 90)),
              ]),
      ),
    );
  }

  /// How much of this video was watched: null when never started, 1 when watched to the end.
  double? _watched() {
    if (!item.video || !store.get('watchBar', true)) return null;
    final saved = store.map('resume')[item.path];
    if (saved is num && item.duration > 0) return (saved / item.duration).clamp(0.03, 0.97).toDouble();
    if (store.map('watched')[item.path] == true) return 1.0;
    return null;
  }

  Widget _picture(Widget placeholder) => FutureBuilder<String?>(
          key: ValueKey('${item.path}|${item.cover}'),
          // An already known thumbnail is shown on the very first frame.
          initialData: lib.thumbNow(item),
          future: lib.thumb(item),
          builder: (_, snap) => snap.data == null
              ? placeholder
              : Image.file(
                  File(snap.data!),
                  fit: BoxFit.cover,
                  width: double.infinity,
                  height: double.infinity,
                  gaplessPlayback: true,
                  cacheWidth: !hero && size != null && size! < 100 ? (store.reduce ? 112 : 160) : (store.reduce ? 320 : 480),
                  errorBuilder: (_, __, ___) => placeholder,
                ),
        );
}

/// Thin progress strip at the bottom of a video picture: how far the video was watched.
class WatchBar extends StatelessWidget {
  const WatchBar(this.value, {super.key, this.thick = false});
  final double value;
  final bool thick;

  @override
  Widget build(BuildContext context) {
    final style = store.get('watchStyle', 0) as int;
    final h = (thick ? 4.0 : 3.0) + (style == 2 ? 2 : 0);
    final fill = switch (style) {
      1 => const Color(0xFFFF0033),
      2 => Colors.white,
      _ => Theme.of(context).colorScheme.primary,
    };
    final done = value >= 1;
    return SizedBox(
      height: h + (style == 3 ? 2 : 0),
      child: Stack(children: [
        ColoredBox(color: Colors.black.withValues(alpha: 0.45), child: const SizedBox.expand()),
        FractionallySizedBox(
          widthFactor: value,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: done && style != 3 ? const Color(0xFF3DDC84) : fill,
              borderRadius: style == 3 ? BorderRadius.circular(4) : null,
            ),
            child: const SizedBox.expand(),
          ),
        ),
      ]),
    );
  }
}

void openPlayer() {
  final item = pc.current;
  if (item == null) return;
  navKey.currentState?.push(MaterialPageRoute(
    builder: (_) => item.video && !pc.audioOnly ? const VideoPage() : const AudioPage(),
  ));
}

void play(List<Item> items, int index, {bool? shuffled, bool audio = false}) {
  if (items.isEmpty) return;
  // Tapping what is already playing opens the player without restarting it.
  if (shuffled == null && pc.current?.path == items[index].path) {
    pc.adopt(items, index);
  } else {
    pc.playList(items, index, shuffled: shuffled);
  }
  // A video chosen from the songs list plays as a song, with a button to go back to the picture.
  if (audio && items[index].video) pc.setAudioOnly(true);
  openPlayer();
}

class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([pc, lib]),
      builder: (context, _) {
        final item = pc.current;
        return AnimatedSize(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic,
          child: item == null
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
                  child: Dismissible(
                    key: const ValueKey('mini'),
                    confirmDismiss: (d) async {
                      d == DismissDirection.startToEnd ? pc.previous() : pc.next();
                      return false;
                    },
                    child: Glass(
                      radius: store.get('layout', 'bar') == 'pills' ? 30 : 20,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: store.get('layout', 'bar') == 'pills' && !store.saver
                              ? LinearGradient(colors: [
                                  tint[0].withValues(alpha: 0.42),
                                  tint[1].withValues(alpha: 0.3),
                                ])
                              : null,
                        ),
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                        ListTile(
                          contentPadding: const EdgeInsetsDirectional.only(start: 8),
                          onTap: openPlayer,
                          leading: Hero(tag: 'art', child: Art(item, size: 46, hero: true)),
                          title: Name(item.name),
                          subtitle: Text(item.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
                          trailing: Directionality(
                            textDirection: TextDirection.ltr,
                            child: Row(mainAxisSize: MainAxisSize.min, children: [
                              IconButton(onPressed: pc.previous, icon: const Icon(Icons.skip_previous_rounded)),
                              IconButton(
                                onPressed: pc.toggle,
                                icon: Icon(pc.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 32),
                              ),
                              IconButton(onPressed: pc.next, icon: const Icon(Icons.skip_next_rounded)),
                              IconButton(onPressed: pc.stop, icon: const Icon(Icons.close_rounded, size: 18)),
                            ]),
                          ),
                        ),
                        StreamBuilder<Duration>(
                          // Whole seconds are enough here; fewer repaints save battery.
                          stream: pc.player.stream.position.map((d) => Duration(seconds: d.inSeconds)).distinct(),
                          builder: (_, s) {
                            final total = pc.player.state.duration.inMilliseconds;
                            final pos = (s.data ?? pc.player.state.position).inMilliseconds;
                            return LinearProgressIndicator(
                              minHeight: 2,
                              backgroundColor: Colors.transparent,
                              value: total > 0 ? (pos / total).clamp(0.0, 1.0) : 0,
                            );
                          },
                        ),
                      ]),
                      ),
                    ),
                  ),
                ),
        );
      },
    );
  }
}

/// The row being dragged lifts off the list.
Widget dragProxy(Widget child, int index, Animation<double> animation) => Builder(
      builder: (context) => Material(
        elevation: 8,
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(18),
        child: child,
      ),
    );

/// A grip that starts dragging as soon as it is touched.
Widget dragHandle(int index) => ReorderableDragStartListener(
      index: index,
      child: const SizedBox(width: 48, height: 56, child: Icon(Icons.drag_handle_rounded, size: 28)),
    );

Future<T?> sheet<T>(Widget Function(BuildContext) builder, {bool draggable = true}) => showModalBottomSheet<T>(
      context: navKey.currentContext!,
      enableDrag: draggable,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      useSafeArea: true,
      builder: (context) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.8),
                borderRadius: BorderRadius.circular(28),
              ),
              child: Glass(radius: 28, padding: const EdgeInsets.symmetric(vertical: 12), child: builder(context)),
            ),
          ),
        ),
      ),
    );

Widget option(BuildContext context, IconData icon, String label, VoidCallback onTap,
        {bool selected = false, Color? color}) =>
    ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
      leading: Icon(icon, color: color),
      title: Text(label, style: color == null ? null : TextStyle(color: color)),
      selected: selected,
      trailing: selected ? const Icon(Icons.check_rounded) : null,
      onTap: () {
        Navigator.pop(context);
        onTap();
      },
    );

Future<String?> askText(String title, {String initial = '', bool secret = false}) {
  final controller = TextEditingController(text: initial);
  return showDialog<String>(
    context: navKey.currentContext!,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: controller,
        autofocus: true,
        obscureText: secret,
        keyboardType: secret ? TextInputType.number : TextInputType.text,
        onSubmitted: (v) => Navigator.pop(context, v.trim()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(t('إلغاء', 'Cancel'))),
        FilledButton(
          onPressed: () => Navigator.pop(context, controller.text.trim()),
          child: Text(t('تم', 'OK')),
        ),
      ],
    ),
  );
}

Future<bool> confirm(String message) async =>
    await showDialog<bool>(
      context: navKey.currentContext!,
      builder: (context) => AlertDialog(
        content: Text(message),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(t('إلغاء', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(t('تأكيد', 'Confirm'))),
        ],
      ),
    ) ==
    true;

Future<String?> pickFile(String type) => native.invokeMethod<String>('pick', {'type': type});

void addToPlaylistSheet(List<Item> items) {
  sheet((context) => ListView(shrinkWrap: true, children: [
        option(context, Icons.add_rounded, t('قائمة جديدة', 'New playlist'), () async {
          final name = await askText(t('اسم القائمة', 'Playlist name'));
          if (name != null && name.isNotEmpty) store.addToPlaylist(name, items);
        }),
        for (final name in store.playlists.keys)
          option(context, Icons.queue_music_rounded, name, () {
            store.addToPlaylist(name, items);
            toast(t('تمت الإضافة', 'Added'));
          }),
      ]));
}

void editSheet(Item item) {
  final title = TextEditingController(text: item.name);
  final artist = TextEditingController(text: item.singer);
  final album = TextEditingController(text: item.albumName);
  var cover = item.cover;
  sheet((context) => StatefulBuilder(
        builder: (context, setState) => ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          children: [
            Text(t('تعديل البيانات', 'Edit info'), style: Theme.of(context).textTheme.titleLarge),
            Text(
              t('التعديل يظهر داخل Playerze ولا يغيّر وسوم الملف', 'Shown inside Playerze; file tags are not changed'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            for (final f in [
              (title, t('الاسم', 'Title')),
              (artist, t('المغني', 'Artist')),
              (album, t('الألبوم', 'Album')),
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: TextField(
                  controller: f.$1,
                  decoration: InputDecoration(labelText: f.$2, border: const OutlineInputBorder()),
                ),
              ),
            Wrap(spacing: 8, children: [
              OutlinedButton.icon(
                icon: const Icon(Icons.image_rounded),
                label: Text(cover == null ? t('تغيير الصورة', 'Change cover') : t('تم اختيار صورة', 'Cover selected')),
                onPressed: () async {
                  final path = await pickFile('image/*');
                  if (path != null) setState(() => cover = path);
                },
              ),
              if (cover != null)
                TextButton(onPressed: () => setState(() => cover = null), child: Text(t('إزالة', 'Remove'))),
            ]),
            FilledButton(
              onPressed: () {
                store.editMeta(item.path, {
                  'title': title.text.trim(),
                  'artist': artist.text.trim(),
                  'album': album.text.trim(),
                  'cover': cover,
                });
                lib.refresh();
                pc.refresh();
                pc.sync();
                Navigator.pop(context);
              },
              child: Text(t('حفظ', 'Save')),
            ),
          ],
        ),
      ));
}

Future<void> shareItem(Item item) async {
  final ok = await native.invokeMethod<bool>('share', {'path': item.path, 'video': item.video});
  if (ok != true) toast(t('تعذّرت مشاركة هذا الملف', 'This file cannot be shared'));
}

void itemMenu(Item item, {String? playlist, bool manage = false}) {
  final hidden = store.list('hidden').contains(item.path);
  final local = !item.path.startsWith('content:');
  sheet((context) {
    final theme = Theme.of(context);

    Widget quick(IconData icon, String label, VoidCallback onTap) => Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () {
              Navigator.pop(context);
              onTap();
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
              child: Column(children: [
                CircleAvatar(
                  radius: 24,
                  backgroundColor: theme.colorScheme.primaryContainer,
                  child: Icon(icon, color: theme.colorScheme.onPrimaryContainer),
                ),
                const SizedBox(height: 6),
                Text(label, textAlign: TextAlign.center, maxLines: 2, style: theme.textTheme.labelMedium),
              ]),
            ),
          ),
        );

    Widget section(String title, List<Widget> children) => children.isEmpty
        ? const SizedBox.shrink()
        : Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 8, bottom: 4),
              child: Text(title, style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.primary)),
            ),
            Glass(blur: false, radius: 18, child: Column(children: children)),
          ]),
        );

    return ListView(shrinkWrap: true, children: [
      ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 20),
        leading: Art(item, size: 56),
        title: Text(item.name, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          [item.subtitle, if (item.duration > 0) fmt(item.duration), if (item.video) item.quality]
              .where((s) => s.isNotEmpty)
              .join(' • '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (!manage) quick(Icons.playlist_play_rounded, t('تشغيل التالي', 'Play next'), () => pc.enqueue([item], next: true)),
          quick(Icons.add_to_queue_rounded, t('للانتظار', 'To queue'), () => pc.enqueue([item])),
          quick(store.isFav(item.path) ? Icons.favorite : Icons.favorite_border, t('المفضلة', 'Favorite'), () {
            store.toggleFav(item.path);
            lib.refresh();
          }),
          if (!manage) quick(Icons.share_rounded, t('مشاركة', 'Share'), () => shareItem(item)),
        ]),
      ),
      section(t('التشغيل والقوائم', 'Playback & playlists'), [
        if (!manage)
          option(context, Icons.playlist_add_rounded, t('إضافة إلى قائمة تشغيل', 'Add to playlist'),
              () => addToPlaylistSheet([item])),
        if (playlist != null && !manage)
          option(context, Icons.playlist_remove_rounded, t('إزالة من هذه القائمة', 'Remove from this playlist'), () {
            (store.playlists[playlist] as List).remove(item.path);
            store.changed();
            lib.refresh();
          }),
        if (item.video)
          option(context, Icons.headphones_rounded, t('تشغيل كصوت فقط', 'Play as audio only'), () {
            pc.playList([item], 0);
            pc.setAudioOnly(true);
            openPlayer();
          }),
        if (item.video)
          option(
              context,
              Icons.library_music_rounded,
              item.asSong ? t('إخفاء من الأغاني', 'Hide from Songs') : t('عرض ضمن الأغاني', 'Show in Songs'),
              () {
            lib.setAsSong(item, !item.asSong);
            toast(item.asSong ? t('يظهر الآن ضمن الأغاني', 'Now shown in Songs') : t('بقي في الفيديوهات فقط', 'Only in Videos now'));
          }),
      ]),
      section(t('التعديل', 'Edit'), [
        option(context, Icons.edit_rounded, t('الاسم والمغني والصورة', 'Title, artist, cover'), () => editSheet(item)),
        option(context, Icons.content_cut_rounded, t('قص المقطع وعمل رنة', 'Trim & make ringtone'), () {
          navKey.currentState?.push(MaterialPageRoute(builder: (_) => TrimPage(item)));
        }),
        if (local)
          option(context, Icons.drive_file_rename_outline_rounded, t('إعادة تسمية الملف', 'Rename file'), () async {
            final dot = item.fileName.lastIndexOf('.');
            final name = await askText(t('اسم الملف', 'File name'),
                initial: dot > 0 ? item.fileName.substring(0, dot) : item.fileName);
            if (name != null) await lib.renameFile(item, name);
          }),
      ]),
      section(t('الملف', 'File'), [
        if (!item.systemHidden && !manage)
          option(context, hidden ? Icons.visibility_rounded : Icons.visibility_off_rounded,
              hidden ? t('إظهار', 'Unhide') : t('إخفاء', 'Hide'), () {
            hidden ? store.list('hidden').remove(item.path) : store.list('hidden').add(item.path);
            store.changed();
            lib.refresh();
          }),
        option(context, Icons.info_outline_rounded, t('التفاصيل', 'Details'), () {
          showDialog<void>(
            context: navKey.currentContext!,
            builder: (_) => AlertDialog(
              title: Text(item.name),
              content: SelectableText([
                item.path,
                '${t('المدة', 'Duration')}: ${fmt(item.duration)}',
                '${t('الحجم', 'Size')}: ${fmtSize(item.size)}',
                if (item.video) '${t('الجودة', 'Quality')}: ${item.quality} (${item.width}×${item.height})',
              ].join('\n\n')),
            ),
          );
        }),
        if (local)
          option(context, Icons.delete_outline_rounded, t('حذف من الجهاز', 'Delete from device'), () async {
            if (await confirm(t('حذف "${item.name}" نهائياً؟', 'Permanently delete "${item.name}"?'))) {
              await lib.deleteFile(item);
            }
          }, color: theme.colorScheme.error),
      ]),
    ]);
  });
}

/// Songs as a list, videos as a grid, with long-press multi selection.
class ItemList extends StatefulWidget {
  const ItemList(this.items, {super.key, this.playlist, this.empty, this.showPlays = false, this.header, this.songs = false, this.onReorder, this.footer, this.onLongItem});

  /// When given, each row gets a handle and can be dragged to a new place.
  final void Function(int from, int to)? onReorder;

  /// Shown after the last row, like a row of its own.
  final Widget? footer;
  final void Function(Item item)? onLongItem;

  /// The list is a songs list: videos in it play as songs.
  final bool songs;
  final bool showPlays;

  /// Scrolls away together with the list.
  final Widget? header;
  final List<Item> items;
  final String? playlist;
  final String? empty;

  @override
  State<ItemList> createState() => _ItemListState();
}

class _ItemListState extends State<ItemList> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  final selected = <String>{};

  void _tap(int i) {
    final path = widget.items[i].path;
    if (selected.isEmpty) {
      play(widget.items, i, audio: widget.songs);
    } else {
      setState(() => selected.contains(path) ? selected.remove(path) : selected.add(path));
    }
  }

  void _select(Item item) {
    final hook = widget.onLongItem;
    if (hook != null) {
      hook(item);
      return;
    }
    // Holding a song opens the manage page with it already ticked.
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => SelectPage(widget.items, first: item.path, playlist: widget.playlist)),
    );
  }

  List<Item> get _chosen => widget.items.where((i) => selected.contains(i.path)).toList();

  Future<void> _bulk(String key, String label) async {
    final items = _chosen;
    final value = await askText(label);
    if (value == null || value.isEmpty) return;
    for (final i in items) {
      store.editMeta(i.path, {key: value});
    }
    lib.refresh();
    if (mounted) setState(selected.clear);
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    final header = widget.header;
    final grid = !widget.showPlays && items.isNotEmpty && items.every((i) => i.video);
    final Widget content;
    if (items.isEmpty && widget.footer != null) {
      content = SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Text(widget.empty ?? '', textAlign: TextAlign.center),
        ),
      );
    } else if (items.isEmpty) {
      content = SliverFillRemaining(
        hasScrollBody: false,
        child: Padding(
          padding: const EdgeInsets.only(top: 24, bottom: 180),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            const Icon(Icons.library_music_outlined, size: 64),
            const SizedBox(height: 8),
            Text(widget.empty ?? t('لا يوجد شيء هنا بعد', 'Nothing here yet'), textAlign: TextAlign.center),
          ]),
        ),
      );
    } else if (!grid && !widget.showPlays && store.get('listStyle', 1) == 2) {
      // Large: two columns of big covers.
      content = SliverPadding(
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 180),
        sliver: SliverGrid.builder(
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            childAspectRatio: 0.82,
            mainAxisSpacing: 14,
            crossAxisSpacing: 14,
          ),
          itemCount: items.length,
          itemBuilder: (_, i) => _bigSong(items[i], i),
        ),
      );
    } else if (grid) {
      content = SliverPadding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 180),
        sliver: SliverGrid.builder(
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 230,
            childAspectRatio: 1.08,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
          ),
          itemCount: items.length,
          itemBuilder: (_, i) => _card(items[i], i),
        ),
      );
    } else if (widget.onReorder != null && selected.isEmpty) {
      content = SliverReorderableList(
        itemExtent: _small ? 58 : 68,
        itemCount: items.length,
        onReorder: widget.onReorder!,
        proxyDecorator: dragProxy,
        itemBuilder: (_, i) => Material(
          key: ValueKey(items[i].path),
          color: Colors.transparent,
          child: _tile(items[i], i, handle: dragHandle(i)),
        ),
      );
    } else {
      content = SliverPadding(
        padding: EdgeInsets.only(bottom: widget.footer == null ? 180 : 0),
        sliver: SliverFixedExtentList.builder(
          itemExtent: _small ? 58 : 68,
          itemCount: items.length,
          itemBuilder: (_, i) => _tile(items[i], i),
        ),
      );
    }
    final body = GlassScroll(
      controller: _scroll,
      child: CustomScrollView(
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        if (header != null) SliverToBoxAdapter(child: header),
        content,
        if (widget.footer != null) SliverToBoxAdapter(child: widget.footer),
        if (widget.footer != null || widget.onReorder != null) const SliverToBoxAdapter(child: SizedBox(height: 180)),
      ],
    ));
    return Column(children: [
      if (selected.isNotEmpty)
        Glass(
          blur: false,
          child: Row(children: [
            IconButton(onPressed: () => setState(selected.clear), icon: const Icon(Icons.close)),
            Text('${selected.length}'),
            const Spacer(),
            IconButton(
              tooltip: t('تحديد الكل', 'Select all'),
              onPressed: () => setState(() => selected.addAll(items.map((i) => i.path))),
              icon: const Icon(Icons.select_all),
            ),
            IconButton(
              tooltip: t('إضافة لقائمة', 'Add to playlist'),
              onPressed: () => addToPlaylistSheet(_chosen),
              icon: const Icon(Icons.playlist_add),
            ),
            IconButton(
              tooltip: t('قائمة الانتظار', 'Queue'),
              onPressed: () => pc.enqueue(_chosen),
              icon: const Icon(Icons.add_to_queue),
            ),
            IconButton(
              tooltip: t('ضم إلى ألبوم', 'Set album'),
              onPressed: () => _bulk('album', t('اسم الألبوم', 'Album name')),
              icon: const Icon(Icons.album_outlined),
            ),
            IconButton(
              tooltip: t('تعيين المغني', 'Set artist'),
              onPressed: () => _bulk('artist', t('اسم المغني', 'Artist name')),
              icon: const Icon(Icons.person_outline),
            ),
            IconButton(
              tooltip: t('إخفاء', 'Hide'),
              onPressed: () {
                for (final i in _chosen) {
                  if (!store.list('hidden').contains(i.path)) store.list('hidden').add(i.path);
                }
                store.changed();
                lib.refresh();
                setState(selected.clear);
              },
              icon: const Icon(Icons.visibility_off_outlined),
            ),
          ]),
        ),
      Expanded(child: body),
    ]);
  }

  bool get _small => store.get('listStyle', 1) == 0;

  Widget _bigSong(Item item, int i) => ListenableBuilder(
        listenable: pc,
        builder: (context, _) {
          final active = pc.current?.path == item.path;
          final scheme = Theme.of(context).colorScheme;
          return GestureDetector(
            onTap: () => _tap(i),
            onLongPress: () => _select(item),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Stack(fit: StackFit.expand, children: [
                  ClipRRect(borderRadius: BorderRadius.circular(18), child: Art(item)),
                  if (active)
                    PositionedDirectional(
                      top: 8,
                      end: 8,
                      child: CircleAvatar(
                          radius: 14,
                          backgroundColor: scheme.primary,
                          child: Icon(Icons.equalizer_rounded, size: 17, color: scheme.onPrimary)),
                    ),
                  if (selected.contains(item.path))
                    const ColoredBox(color: Colors.black45, child: Icon(Icons.check_circle, color: Colors.white, size: 40)),
                ]),
              ),
              const SizedBox(height: 6),
              Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(item.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontWeight: FontWeight.w600, color: active ? scheme.primary : null)),
                    Text(item.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall),
                  ]),
                ),
              ]),
            ]),
          );
        },
      );

  Widget _tile(Item item, int i, {Widget? handle}) => ListenableBuilder(
        listenable: pc,
        builder: (context, _) {
          final active = pc.current?.path == item.path;
          final scheme = Theme.of(context).colorScheme;
          final plays = (store.map('plays')[item.path] as Map?)?['n'] as int? ?? 0;
          return ListTile(
            contentPadding: const EdgeInsetsDirectional.only(start: 14, end: 2),
            selected: active || selected.contains(item.path),
            selectedTileColor: scheme.primary.withValues(alpha: 0.12),
            leading: selected.contains(item.path)
                ? SizedBox(width: _small ? 42 : 50, child: const Icon(Icons.check_circle))
                : Art(item, size: _small ? 42 : 50),
            title: Name(item.name),
            subtitle: Row(children: [
              if (lib.hasLyrics(item))
                Container(
                  margin: const EdgeInsetsDirectional.only(end: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(t('الكلمات', 'Lyrics'),
                      style: TextStyle(fontSize: 10.5, height: 1.5, color: scheme.primary)),
                ),
              Expanded(
                child: Text(
                  widget.showPlays
                      ? t('استمعت لها $plays مرة', 'Played $plays times')
                      : '${item.subtitle} • ${fmt(item.duration)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ]),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              if (active) const Icon(Icons.equalizer_rounded),
              if (handle != null) handle,
            ]),
            onTap: () => _tap(i),
            onLongPress: () => _select(item),
          );
        },
      );

  Widget _card(Item item, int i) {
    final resume = store.map('resume')[item.path] as int?;
    Widget badge(String text) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(8)),
          child: Text(text,
              textDirection: TextDirection.ltr, style: const TextStyle(color: Colors.white, fontSize: 11)),
        );
    return GestureDetector(
      onTap: () => _tap(i),
      onLongPress: () => _select(item),
      child: Glass(
        blur: false,
        radius: 18,
        padding: const EdgeInsets.all(6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Stack(fit: StackFit.expand, children: [
              Art(item),
              if (item.quality.isNotEmpty) PositionedDirectional(top: 6, start: 6, child: badge(item.quality)),
              if (item.duration > 0) PositionedDirectional(bottom: 6, end: 6, child: badge(fmt(item.duration))),
              if (resume != null && item.duration > 0)
                Positioned(
                  left: 8,
                  right: 8,
                  bottom: 0,
                  child: LinearProgressIndicator(value: (resume / item.duration).clamp(0.0, 1.0), minHeight: 3),
                ),
              if (selected.contains(item.path))
                const ColoredBox(color: Colors.black45, child: Icon(Icons.check_circle, color: Colors.white, size: 40)),
            ]),
          ),
          Row(children: [
            Expanded(child: Text(item.name, maxLines: 2, overflow: TextOverflow.ellipsis)),
          ]),
        ]),
      ),
    );
  }
}

/// A round glass handle on the edge of a long list: drag it to run through the list quickly.
class GlassScroll extends StatefulWidget {
  const GlassScroll({super.key, required this.controller, required this.child});
  final ScrollController controller;
  final Widget child;

  @override
  State<GlassScroll> createState() => _GlassScrollState();
}

class _GlassScrollState extends State<GlassScroll> {
  bool shown = false, dragging = false;
  Timer? _hide;

  /// 'none' (default), 'handle' (the glass handle) or 'bar' (a thin pill).
  String get _style => store.get('scrollStyle', 'none');

  void _show() {
    _hide?.cancel();
    if (!shown && mounted) setState(() => shown = true);
    _hide = Timer(const Duration(seconds: 2), () {
      if (mounted && !dragging) setState(() => shown = false);
    });
  }

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (_style != 'none' && n.depth == 0 && n.metrics.maxScrollExtent > 800) {
            _show();
            if (mounted) setState(() {});
          }
          return false;
        },
        child: Stack(children: [
          widget.child,
          Positioned.fill(
            child: LayoutBuilder(builder: (context, box) {
              final c = widget.controller;
              final style = _style;
              if (style == 'none' || !c.hasClients || !c.position.hasContentDimensions) return const SizedBox.shrink();
              final max = c.position.maxScrollExtent;
              if (max <= 0) return const SizedBox.shrink();
              // The handle stops above the bottom bar and the mini player, wherever they are.
              final reserve = MediaQuery.paddingOf(context).bottom;
              final thumb = style == 'bar' ? 90.0 : 64.0;
              final track = box.maxHeight - reserve - thumb - 16;
              final top = 8 + (c.offset / max).clamp(0.0, 1.0) * track;
              final ink = Theme.of(context).colorScheme.onSurface;
              return Stack(children: [
                Positioned(
                  left: 4,
                  top: top,
                  width: 32,
                  height: thumb,
                  // Fades away slowly when left alone, and does not take touches while invisible.
                  child: IgnorePointer(
                    ignoring: !shown,
                    child: AnimatedOpacity(
                      opacity: shown ? 1 : 0,
                      duration: Duration(milliseconds: shown ? 150 : 900),
                      curve: Curves.easeInOut,
                      child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onVerticalDragStart: (_) {
                      dragging = true;
                      _show();
                    },
                    onVerticalDragCancel: () {
                      dragging = false;
                      _show();
                    },
                    onVerticalDragEnd: (_) {
                      dragging = false;
                      _show();
                    },
                    onVerticalDragUpdate: (d) {
                      if (track <= 0) return;
                      c.jumpTo((c.offset + d.delta.dy / track * max).clamp(0.0, max));
                      _show();
                      setState(() {});
                    },
                    // Glass look drawn with a gradient and a light edge: no blur layer, so nothing
                    // outside the handle can ever be tinted.
                    child: style == 'bar'
                        ? Align(
                            alignment: Alignment.centerLeft,
                            child: Container(
                              width: 6,
                              margin: const EdgeInsets.only(left: 2),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(3),
                                color: ink.withValues(alpha: 0.55),
                              ),
                            ),
                          )
                        : DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [ink.withValues(alpha: 0.30), ink.withValues(alpha: 0.10)],
                        ),
                        border: Border.all(color: ink.withValues(alpha: 0.28)),
                      ),
                      child: Icon(Icons.drag_handle_rounded, size: 20, color: ink.withValues(alpha: 0.8)),
                    ),
                  ),
                    ),
                  ),
                ),
              ]);
            }),
          ),
        ]),
      );
}

/// "Manage": tick songs (or videos) on a page of its own, then act on all of them at once.
/// Opens from holding any item in any list, and from the playlist menu.
class SelectPage extends StatefulWidget {
  const SelectPage(this.items, {super.key, this.first, this.playlist});
  final List<Item> items;
  final String? first;
  final String? playlist;

  @override
  State<SelectPage> createState() => _SelectPageState();
}

class _SelectPageState extends State<SelectPage> {
  late List<Item> items = List.of(widget.items);
  late final Set<String> chosen = {if (widget.first != null) widget.first!};

  List<Item> get _picked => items.where((i) => chosen.contains(i.path)).toList();

  void _done() => setState(chosen.clear);

  Future<void> _bulk(String key, String label) async {
    final picked = _picked;
    final value = await askText(label);
    if (value == null || value.isEmpty) return;
    for (final i in picked) {
      store.editMeta(i.path, {key: value});
    }
    lib.refresh();
    toast(t('تم', 'Done'));
  }

  void _hide() {
    for (final i in _picked) {
      if (!store.list('hidden').contains(i.path)) store.list('hidden').add(i.path);
    }
    store.changed();
    lib.refresh();
    setState(() {
      items.removeWhere((i) => chosen.contains(i.path));
      chosen.clear();
    });
  }

  void _remove() {
    final list = store.playlists[widget.playlist];
    if (list is! List) return;
    list.removeWhere((p) => chosen.contains(p));
    store.changed();
    setState(() {
      items.removeWhere((i) => chosen.contains(i.path));
      chosen.clear();
    });
  }

  void _more() {
    final picked = _picked;
    // One item: everything its own menu offers (edit, ringtone, delete...).
    if (picked.length == 1) {
      itemMenu(picked.first, playlist: widget.playlist, manage: true);
      return;
    }
    _bulkSheet();
  }

  void _bulkSheet() => sheet((context) => ListView(shrinkWrap: true, children: [
        option(context, Icons.add_to_queue_rounded, t('إضافة للانتظار', 'Add to queue'), () {
          pc.enqueue(_picked);
          toast(t('تمت الإضافة', 'Added'));
        }),
        option(context, Icons.favorite_border_rounded, t('إضافة إلى المفضلة', 'Add to favorites'), () {
          for (final i in _picked) {
            if (!store.isFav(i.path)) store.list('favs').add(i.path);
          }
          store.changed();
          lib.refresh();
        }),
        option(context, Icons.person_outline_rounded, t('تعيين المغني', 'Set artist'),
            () => _bulk('artist', t('اسم المغني', 'Artist name'))),
        option(context, Icons.album_outlined, t('ضم إلى ألبوم', 'Set album'),
            () => _bulk('album', t('اسم الألبوم', 'Album name'))),
      ]));

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final picked = _picked;
    final all = items.isNotEmpty && picked.length == items.length;
    final own = widget.playlist != null && store.playlists[widget.playlist] is List;

    Widget action(IconData icon, String label, VoidCallback onTap, {Color? color}) => Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: picked.isEmpty ? null : onTap,
            child: Opacity(
              opacity: picked.isEmpty ? 0.4 : 1,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(icon, size: 24, color: color),
                  const SizedBox(height: 4),
                  Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: color ?? scheme.onSurfaceVariant)),
                ]),
              ),
            ),
          ),
        );

    return Scaffold(
      body: Backdrop(
        child: SafeArea(
          child: Column(children: [
            // Header: back, count, select all.
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
              child: Row(children: [
                const Glass(radius: 26, child: SizedBox(width: 48, height: 48, child: Center(child: BackButton()))),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    picked.isEmpty ? t('إدارة', 'Manage') : '${picked.length} ${t('محددة', 'selected')}',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed: () => setState(() {
                    chosen.clear();
                    if (!all) chosen.addAll(items.map((i) => i.path));
                  }),
                  icon: Icon(all ? Icons.deselect_rounded : Icons.select_all_rounded, size: 20),
                  label: Text(all ? t('إلغاء التحديد', 'Clear') : t('تحديد الكل', 'Select all')),
                ),
              ]),
            ),
            Expanded(
              child: Stack(children: [
                Positioned.fill(
                  child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 120),
                itemExtent: 70,
                itemCount: items.length,
                itemBuilder: (_, i) {
                  final item = items[i];
                  final on = chosen.contains(item.path);
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Material(
                      color: on ? scheme.primary.withValues(alpha: 0.16) : scheme.onSurface.withValues(alpha: 0.05),
                      borderRadius: BorderRadius.circular(18),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(18),
                        onTap: () => setState(() => on ? chosen.remove(item.path) : chosen.add(item.path)),
                        child: Padding(
                          padding: const EdgeInsetsDirectional.only(start: 12, end: 10),
                          child: Row(children: [
                            Art(item, size: 48),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Name(item.name),
                                Text(item.subtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context).textTheme.bodySmall),
                              ]),
                            ),
                            const SizedBox(width: 10),
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 160),
                              width: 26,
                              height: 26,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: on ? scheme.primary : Colors.transparent,
                                border: Border.all(color: on ? scheme.primary : scheme.outline, width: 2),
                              ),
                              child: on ? Icon(Icons.check_rounded, size: 18, color: scheme.onPrimary) : null,
                            ),
                          ]),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),

            Positioned(
              left: 12,
              right: 12,
              bottom: 12,
              child: Glass(
                radius: 28,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Row(children: [
                  action(Icons.playlist_add_rounded, t('إضافة إلى', 'Add to'), () => addToPlaylistSheet(picked)),
                  action(Icons.queue_play_next_rounded, t('تشغيل تالياً', 'Play next'), () {
                    pc.enqueue(picked, next: true);
                    toast(t('تمت الإضافة', 'Added'));
                  }),
                  action(Icons.share_rounded, t('مشاركة', 'Share'), () {
                    if (picked.length == 1) {
                      shareItem(picked.first);
                    } else {
                      toast(t('اختر عنصراً واحداً للمشاركة', 'Pick one item to share'));
                    }
                  }),
                  action(Icons.visibility_off_outlined, t('إخفاء', 'Hide'), _hide),
                  if (own) action(Icons.remove_circle_outline_rounded, t('إزالة', 'Remove'), _remove, color: scheme.error),
                  action(Icons.more_horiz_rounded, t('المزيد', 'More'), _more),
                ]),
              ),
            ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// A page route with a plain slide and fade: it never takes a picture of the page behind it,
/// so it opens right away with its animation even when that page is heavy.
Route<T> lightRoute<T>(Widget page) => PageRouteBuilder<T>(
      transitionDuration: const Duration(milliseconds: 260),
      reverseTransitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (_, __, ___) => page,
      transitionsBuilder: (_, animation, __, child) {
        final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween(begin: const Offset(0.06, 0), end: Offset.zero).animate(curved),
            child: child,
          ),
        );
      },
    );
