import 'package:flutter/material.dart';

import 'core.dart';
import 'ui.dart';

/// One optional player button. The user decides whether it sits on the player or inside ⋮.
class PlayerAction {
  const PlayerAction(this.id, this.icon, this.label, this.run, {this.on = false});
  final String id, label;
  final IconData icon;
  final VoidCallback run;
  final bool on;
}

/// Which buttons are on the player, in their left to right order.
class ActionBar {
  const ActionBar(this.key, this.defaults, this.max);
  final String key;
  final List<String> defaults;
  final int max;

  List<String> get ids => (store.data[key] as List?)?.cast<String>().toList() ?? List.of(defaults);

  List<PlayerAction> shown(List<PlayerAction> all) => [
        for (final id in ids)
          for (final a in all)
            if (a.id == id) a,
      ];

  List<PlayerAction> hidden(List<PlayerAction> all) {
    final used = ids.toSet();
    return all.where((a) => !used.contains(a.id)).toList();
  }
}

const audioBar = ActionBar('audioBar', ['queue', 'equalizer', 'lyrics'], 5);
const videoBar = ActionBar('videoBar', ['lock', 'rotate', 'aspect', 'speed', 'pip'], 6);

/// The ⋮ menu: everything that is not on the player, plus the pencil that rearranges buttons.
void moreSheet(
  ActionBar bar,
  List<PlayerAction> Function() actions, {
  required VoidCallback onChanged,
  required VoidCallback fileOptions,
}) {
  sheet((context) => ListenableBuilder(
        listenable: Listenable.merge([pc, store]),
        builder: (context, _) {
          final rest = bar.hidden(actions());
          final scheme = Theme.of(context).colorScheme;
          return ListView(shrinkWrap: true, children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(children: [
                Expanded(child: Text(t('المزيد', 'More'), style: Theme.of(context).textTheme.titleLarge)),
                IconButton.filledTonal(
                  tooltip: t('ترتيب أزرار المشغل', 'Arrange player buttons'),
                  onPressed: () {
                    Navigator.pop(context);
                    editBarSheet(bar, actions, onChanged);
                  },
                  icon: const Icon(Icons.edit_rounded),
                ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.all(8),
              child: LayoutBuilder(
                builder: (context, box) => Wrap(children: [
                  for (final a in rest)
                    SizedBox(
                      width: box.maxWidth / (box.maxWidth > 500 ? 6 : 4),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () {
                          Navigator.pop(context);
                          a.run();
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Column(children: [
                            CircleAvatar(
                              radius: 24,
                              backgroundColor: a.on ? scheme.primary : scheme.primaryContainer.withValues(alpha: 0.6),
                              child: Icon(a.icon, color: a.on ? scheme.onPrimary : scheme.onPrimaryContainer),
                            ),
                            const SizedBox(height: 6),
                            Text(a.label,
                                textAlign: TextAlign.center,
                                maxLines: 2,
                                style: Theme.of(context).textTheme.labelMedium),
                          ]),
                        ),
                      ),
                    ),
                ]),
              ),
            ),
            option(context, Icons.audio_file_outlined, t('خيارات الملف', 'File options'), fileOptions),
          ]);
        },
      ));
}

/// Pencil screen: pick a button, move it left or right, or tuck it away.
void editBarSheet(ActionBar bar, List<PlayerAction> Function() actions, VoidCallback onChanged) {
  String? picked;
  sheet((context) => StatefulBuilder(builder: (context, setState) {
        final all = actions();
        final ids = bar.shown(all).map((a) => a.id).toList();
        final scheme = Theme.of(context).colorScheme;

        void save() {
          // Buttons that do not apply to this file (like "show video") keep their place.
          final absent = bar.ids.where((id) => !all.any((a) => a.id == id));
          store.set(bar.key, <String>[...ids, ...absent]);
          onChanged();
          setState(() {});
        }

        void move(int by) {
          final from = ids.indexOf(picked!);
          final to = from + by;
          if (from < 0 || to < 0 || to >= ids.length) return;
          ids.insert(to, ids.removeAt(from));
          save();
        }

        Widget chip(PlayerAction a, bool shown) => Tooltip(
              message: a.label,
              child: ChoiceChip(
                avatar: Icon(a.icon, size: 18),
                label: Text(a.label),
                showCheckmark: false,
                selected: picked == a.id,
                onSelected: (_) {
                  if (shown) {
                    setState(() => picked = a.id);
                  } else if (ids.length >= bar.max) {
                    toast(t('المكان ممتلئ، انقل زراً إلى ⋮ أولاً', 'The bar is full; move a button into ⋮ first'));
                  } else {
                    ids.add(a.id);
                    picked = a.id;
                    save();
                  }
                },
              ),
            );

        return ListView(shrinkWrap: true, padding: const EdgeInsets.symmetric(horizontal: 16), children: [
          Text(t('ترتيب الأزرار', 'Arrange buttons'), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 12),
          Text('${t('على المشغل', 'On the player')} (${ids.length}/${bar.max})'),
          const SizedBox(height: 8),
          Directionality(
            textDirection: TextDirection.ltr,
            child: Glass(
              blur: false,
              radius: 18,
              padding: const EdgeInsets.all(8),
              child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                for (final a in bar.shown(all))
                  IconButton(
                    tooltip: a.label,
                    style: IconButton.styleFrom(
                        backgroundColor: picked == a.id ? scheme.primaryContainer : Colors.transparent),
                    onPressed: () => setState(() => picked = a.id),
                    icon: Icon(a.icon),
                  ),
              ]),
            ),
          ),
          const SizedBox(height: 8),
          if (picked != null && ids.contains(picked))
            Directionality(
              textDirection: TextDirection.ltr,
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                IconButton.filledTonal(onPressed: () => move(-1), icon: const Icon(Icons.arrow_back_rounded)),
                const SizedBox(width: 8),
                FilledButton.tonal(
                  onPressed: () {
                    ids.remove(picked);
                    picked = null;
                    save();
                  },
                  child: Text(t('نقل إلى ⋮', 'Move into ⋮'),
                      textDirection: store.lang == 'ar' ? TextDirection.rtl : TextDirection.ltr),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(onPressed: () => move(1), icon: const Icon(Icons.arrow_forward_rounded)),
              ]),
            )
          else
            Text(t('اضغط على زر لتحريكه يميناً أو يساراً', 'Tap a button to move it left or right'),
                textAlign: TextAlign.center),
          const Divider(),
          Text(t('داخل ⋮ (اضغط لإظهاره)', 'Inside ⋮ (tap to show it)')),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 4, children: [for (final a in all) if (!ids.contains(a.id)) chip(a, false)]),
          TextButton.icon(
            onPressed: () {
              store.data.remove(bar.key);
              store.changed();
              picked = null;
              onChanged();
              setState(() {});
            },
            icon: const Icon(Icons.restore),
            label: Text(t('الترتيب الافتراضي', 'Reset to default')),
          ),
        ]);
      }));
}
