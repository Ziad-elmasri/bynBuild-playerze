import 'dart:math';

import 'package:flutter/foundation.dart';

import 'core.dart';

/// How one song hands over to the next.
class MixPlan {
  const MixPlan(this.at, this.secs, this.nextStart, [this.rate = 1.0]);

  /// How much faster (or slower) the next song plays so its tempo matches; 1 when not beat-matched.
  final double rate;

  /// Where in the playing song the blend starts.
  final Duration at;

  /// How long the blend lasts, in seconds.
  final double secs;

  /// Where the next song begins, skipping a silent start.
  final Duration nextStart;
}

/// Listens to the end of a song and the start of the next one, then picks the blend that suits them.
class Mixer {
  final _profiles = <String, Map<dynamic, dynamic>?>{};
  final _pending = <String>{};
  final _plans = <String, MixPlan?>{};

  Future<void> prepare(Item item) async {
    if (_profiles.containsKey(item.path) || !_pending.add(item.path)) return;
    try {
      final r = await native.invokeMapMethod<String, dynamic>('mixProfile', {'path': item.path});
      _profiles[item.path] = r != null && r['ok'] == true ? r : null;
    } catch (e) {
      debugPrint('mix analysis: $e');
      _profiles[item.path] = null;
    } finally {
      _pending.remove(item.path);
      if (_profiles.length > 10) _profiles.remove(_profiles.keys.first);
    }
  }

  /// Null while the songs are still being analysed or cannot be.
  MixPlan? plan(Item from, Item to, double maxSecs, double speed) {
    final key = '${from.path}>${to.path}|$maxSecs|$speed';
    if (_plans.containsKey(key)) return _plans[key];
    final a = _profiles[from.path], b = _profiles[to.path];
    if (a == null || b == null) return null;
    MixPlan? made;
    try {
      made = _build(a, b, maxSecs, speed);
    } catch (e) {
      debugPrint('mix plan: $e');
    }
    if (_plans.length > 10) _plans.remove(_plans.keys.first);
    return _plans[key] = made;
  }

  static List<double> _levels(Object? raw) => [for (final v in raw as List) (v as num).toDouble()];

  static List<double> _smooth(List<double> v) => [
        for (var i = 0; i < v.length; i++)
          (v[max(0, i - 1)] + v[i] + v[min(v.length - 1, i + 1)]) / 3,
      ];

  static double _percentile(List<double> v, double p) {
    final sorted = List<double>.of(v)..sort();
    return sorted[((sorted.length - 1) * p).round()];
  }

  MixPlan? _build(Map<dynamic, dynamic> a, Map<dynamic, dynamic> b, double maxSecs, double speed) {
    final dur = (a['dur'] as num).toInt();
    final tail = _smooth(_levels(a['tail']));
    final head = _smooth(_levels(b['head']));
    if (tail.length < 60 || head.length < 20) return null;
    final tailStart = (a['tailStart'] as num).toInt();
    final headStart = (b['headStart'] as num).toInt();

    // The end of the music: after this only silence, noise or applause remains.
    final loud = _percentile(tail, 0.8);
    var end = tail.length - 1;
    while (end > 0 && tail[end] < loud - 32) {
      end--;
    }
    if (end < tail.length * 0.3) return null;

    // Gapless only: cut the silence at the end of this song and at the start of the next one.
    if (maxSecs < 1) {
      // A stricter threshold than for mixing: only real near-silence goes, never a soft melody.
      var gEnd = tail.length - 1;
      while (gEnd > 0 && tail[gEnd] < loud - 45) {
        gEnd--;
      }
      final body = _percentile(head, 0.8);
      var first = 0;
      while (first < head.length - 1 && head[first] < body - 45) {
        first++;
      }
      final endMs = tailStart + (gEnd + 2) * 100;
      final at = endMs - (1200 * speed).round();
      if (at < 10000 || at > dur) return null;
      final start = max(0, headStart + first * 100 - 60).clamp(0, 8000).toInt();
      return MixPlan(Duration(milliseconds: at), maxSecs, Duration(milliseconds: start));
    }

    // The outro: the stretch before that point which is clearly quieter than the song itself.
    var outro = end;
    while (outro > 0 && tail[outro - 1] < loud - 7) {
      outro--;
    }
    final fade = (end - outro) / 10;
    final natural = fade >= 2.0;

    // The next song: skip silence at its start, and see whether it begins gently or with a bang.
    final body = _percentile(head, 0.8);
    var first = 0;
    while (first < head.length - 1 && head[first] < body - 30) {
      first++;
    }
    final bang = head[min(first + 3, head.length - 1)] > body - 6;

    // A long fade-out blends for as long as it lasts; a sudden ending gets a short, tidy blend.
    var secs = natural ? min(fade, min(maxSecs, 12.0)) : (bang ? 4.0 : 5.5);
    secs = max(secs, 3.0);

    final endMs = tailStart + end * 100;
    final at = endMs - (secs * 1000 * speed).round();
    if (at < 10000 || at > dur) return null;
    final start = max(0, headStart + first * 100 - 120).clamp(0, 8000).toInt();

    return MixPlan(Duration(milliseconds: at), secs, Duration(milliseconds: start));
  }
}
