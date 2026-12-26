import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core.dart';
import 'ui.dart';

/// Cuts a part of a song (or a video's sound) and saves it or sets it as a ringtone.
class TrimPage extends StatefulWidget {
  const TrimPage(this.item, {super.key});
  final Item item;
  @override
  State<TrimPage> createState() => _TrimPageState();
}

class _TrimPageState extends State<TrimPage> {
  late final name = TextEditingController(text: '${widget.item.name} (${t('مقطع', 'clip')})');
  StreamSubscription<Duration>? sub;
  double total = 0;
  RangeValues range = const RangeValues(0, 1);
  bool busy = false;

  @override
  void initState() {
    super.initState();
    _setTotal(widget.item.duration.toDouble());
    sub = pc.player.stream.duration.listen((d) {
      if (total == 0 && pc.current?.path == widget.item.path) _setTotal(d.inMilliseconds.toDouble());
    });
    if (pc.current?.path == widget.item.path && total == 0) {
      _setTotal(pc.player.state.duration.inMilliseconds.toDouble());
    }
  }

  void _setTotal(double ms) {
    if (ms <= 0) return;
    total = ms;
    range = RangeValues(0, ms < 30000 ? ms : 30000);
    if (mounted) setState(() {});
  }

  PlaySnapshot? _before;
  bool _borrowed = false;

  @override
  void dispose() {
    sub?.cancel();
    name.dispose();
    pc.loopA = pc.loopB = null;
    // Leaving after a preview: the song that was playing before comes back where it was.
    final back = _before;
    if (_borrowed) {
      if (back != null) {
        pc.restore(back);
      } else {
        pc.pause();
      }
    }
    super.dispose();
  }

  Future<void> _preview() async {
    if (pc.current?.path != widget.item.path) {
      // The song that is playing stays untouched until the preview is asked for.
      if (!_borrowed) _before = pc.snapshot();
      _borrowed = true;
      pc.playList([widget.item], 0, shuffled: false);
      pc.setAudioOnly(true);
      try {
        await pc.player.stream.duration.firstWhere((d) => d > Duration.zero).timeout(const Duration(seconds: 4));
      } catch (_) {}
      if (total == 0) _setTotal(pc.player.state.duration.inMilliseconds.toDouble());
    }
    pc.loopA = Duration(milliseconds: range.start.round());
    pc.loopB = Duration(milliseconds: range.end.round());
    await pc.seek(pc.loopA!);
    await pc.player.play();
  }

  Future<void> _save(String use) async {
    if (range.end - range.start < 1000) {
      toast(t('المقطع قصير جداً', 'The clip is too short'));
      return;
    }
    setState(() => busy = true);
    try {
      final result = await native.invokeMethod<String>('trim', {
        'path': widget.item.path,
        'start': range.start.round(),
        'end': range.end.round(),
        'name': name.text.trim().isEmpty ? 'clip' : name.text.trim(),
        'use': use,
      });
      if (result == 'permission') {
        toast(t('اسمح بتعديل إعدادات النظام ثم أعد المحاولة', 'Allow changing system settings, then try again'));
      } else {
        toast(use == 'clip' ? t('تم حفظ المقطع', 'Clip saved') : t('تم الحفظ وتعيين النغمة', 'Saved and set as tone'));
        await lib.load();
      }
    } on PlatformException catch (e) {
      toast('${t('تعذّر قص هذا الملف', 'Could not trim this file')}: ${e.message}');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _saveVideo() async {
    if (range.end - range.start < 1000) {
      toast(t('المقطع قصير جداً', 'The clip is too short'));
      return;
    }
    setState(() => busy = true);
    try {
      await native.invokeMethod<String>('cutVideo', {
        'path': widget.item.path,
        'start': range.start.round(),
        'end': range.end.round(),
        'name': name.text.trim().isEmpty ? 'clip' : name.text.trim(),
      });
      toast(t('تم حفظ الفيديو في Movies/Playerze', 'Video saved in Movies/Playerze'));
      await lib.load();
    } on PlatformException catch (e) {
      toast('${t('تعذّر قص هذا الفيديو', 'Could not cut this video')}: ${e.message}');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget _edge(String label, double value, ValueChanged<double> onSet) => Column(children: [
        Text(label),
        Directionality(
          textDirection: TextDirection.ltr,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(onPressed: () => onSet(value - 500), icon: const Icon(Icons.remove)),
            Text('${fmt(value.round())}.${(value.round() % 1000) ~/ 100}'),
            IconButton(onPressed: () => onSet(value + 500), icon: const Icon(Icons.add)),
          ]),
        ),
      ]);

  @override
  Widget build(BuildContext context) {
    final max = total > 0 ? total : 1.0;
    return Scaffold(
      body: Backdrop(
        child: SafeArea(
          child: Column(children: [
            AppBar(primary: false, title: Text(t('قص ورنات', 'Trim & ringtone'))),
            Expanded(
              child: ListView(padding: const EdgeInsets.all(18), children: [
                Center(child: Art(widget.item, size: 150, radius: 28)),
                const SizedBox(height: 12),
                Text(widget.item.name, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 18),
                Glass(
                  blur: false,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Column(children: [
                    Directionality(
                      textDirection: TextDirection.ltr,
                      child: RangeSlider(
                        values: range,
                        max: max < range.end ? range.end : max,
                        onChanged: total > 0 ? (v) => setState(() => range = v) : null,
                      ),
                    ),
                    Wrap(alignment: WrapAlignment.spaceEvenly, spacing: 24, children: [
                      _edge(t('البداية', 'Start'), range.start,
                          (v) => setState(() => range = RangeValues(v.clamp(0, range.end), range.end))),
                      _edge(t('النهاية', 'End'), range.end,
                          (v) => setState(() => range = RangeValues(range.start, v.clamp(range.start, max)))),
                    ]),
                    Text('${t('طول المقطع', 'Length')}: ${fmt((range.end - range.start).round())}'),
                    TextButton.icon(
                      onPressed: total > 0 ? _preview : null,
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: Text(t('معاينة المقطع', 'Preview')),
                    ),
                  ]),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: name,
                  decoration: InputDecoration(labelText: t('اسم المقطع', 'Clip name'), border: const OutlineInputBorder()),
                ),
                const SizedBox(height: 14),
                if (busy)
                  const Center(child: CircularProgressIndicator())
                else ...[
                  if (widget.item.video)
                    FilledButton.icon(
                      onPressed: total > 0 ? _saveVideo : null,
                      icon: const Icon(Icons.movie_creation_outlined),
                      label: Text(t('حفظ المقطع كفيديو', 'Save the clip as video')),
                    ),
                  FilledButton.icon(
                    onPressed: total > 0 ? () => _save('ringtone') : null,
                    icon: const Icon(Icons.ring_volume),
                    label: Text(t('تعيين كرنة هاتف', 'Set as phone ringtone')),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: total > 0 ? () => _save('notification') : null,
                    icon: const Icon(Icons.notifications_active_outlined),
                    label: Text(t('تعيين كنغمة إشعارات', 'Set as notification sound')),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: total > 0 ? () => _save('alarm') : null,
                    icon: const Icon(Icons.alarm),
                    label: Text(t('تعيين كنغمة منبّه', 'Set as alarm sound')),
                  ),
                  OutlinedButton.icon(
                    onPressed: total > 0 ? () => _save('clip') : null,
                    icon: const Icon(Icons.save_alt),
                    label: Text(t('حفظ المقطع فقط', 'Save the clip only')),
                  ),
                ],
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
