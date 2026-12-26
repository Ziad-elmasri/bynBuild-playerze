import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core.dart';
import 'theme.dart';

/// Set by the build: the GitHub repository that publishes the APK, and this build's number.
const updateRepo = String.fromEnvironment('REPO');
const updateBuild = int.fromEnvironment('BUILD');

/// "2.1.0", read from the installed app.
final currentVersion = ValueNotifier<String>('');

/// What Android answered about the install.
final installStatus = ValueNotifier<Map<Object?, Object?>?>(null);

class Release {
  const Release(this.build, this.version, this.url, this.size, this.notes);
  final int build, size;
  final String version, url, notes;
}

Future<void> initUpdates() async {
  try {
    final info = await native.invokeMapMethod<String, dynamic>('appVersion');
    currentVersion.value = '${info?['name'] ?? ''}';
  } catch (_) {}
  await scheduleUpdates();
}

/// The background check, every 12 hours when there is a connection.
Future<void> scheduleUpdates() async {
  try {
    await native.invokeMethod<void>('updateSchedule', {
      'repo': updateRepo,
      'build': updateBuild,
      'enabled': store.get('autoUpdate', true),
      'arabic': store.lang == 'ar',
    });
  } catch (e) {
    debugPrint('schedule: $e');
  }
}

/// The latest release when it is newer than this build, null when up to date. Throws when it cannot ask.
Future<Release?> fetchUpdate() async {
  if (updateRepo.isEmpty) throw const FormatException('no repository');
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final req = await client.getUrl(Uri.parse('https://api.github.com/repos/$updateRepo/releases/latest'));
    req.headers.set('Accept', 'application/vnd.github+json');
    req.headers.set('User-Agent', 'Playerze');
    final res = await req.close().timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) {
      await res.drain<void>();
      throw HttpException('HTTP ${res.statusCode}');
    }
    final data = jsonDecode(await utf8.decodeStream(res).timeout(const Duration(seconds: 12))) as Map<String, dynamic>;
    final build = int.tryParse('${data['tag_name']}'.split('-').last) ?? 0;
    if (build <= updateBuild) return null;
    for (final a in (data['assets'] as List?) ?? const []) {
      final url = '${(a as Map)['browser_download_url']}';
      if (url.toLowerCase().endsWith('.apk')) {
        final name = '${data['name'] ?? ''}';
        final at = name.lastIndexOf(' v');
        return Release(build, at < 0 ? '$build' : name.substring(at + 2), url, (a['size'] as num?)?.toInt() ?? 0,
            '${data['body'] ?? ''}'.trim());
      }
    }
    return null;
  } finally {
    client.close(force: true);
  }
}

bool _showing = false;

/// The quiet check when the app opens: any failure is ignored.
Future<void> checkUpdate() async {
  if (updateRepo.isEmpty || !store.get('autoUpdate', true)) return;
  try {
    final release = await fetchUpdate();
    if (release != null) await showUpdate(release);
  } catch (e) {
    debugPrint('update check: $e');
  }
}

Future<void> showUpdate(Release release) async {
  final context = navKey.currentContext;
  if (context == null || _showing) return;
  _showing = true;
  try {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: Colors.transparent,
      builder: (_) => _UpdateSheet(release),
    );
  } finally {
    _showing = false;
  }
}

String _mb(int bytes) => (bytes / (1 << 20)).toStringAsFixed(1);

enum _Step { info, downloading, installing, permission, failed }

class _UpdateSheet extends StatefulWidget {
  const _UpdateSheet(this.release);
  final Release release;
  @override
  State<_UpdateSheet> createState() => _UpdateSheetState();
}

class _UpdateSheetState extends State<_UpdateSheet> with WidgetsBindingObserver {
  _Step step = _Step.info;
  String error = '';
  int got = 0, total = 0;
  String? apk;
  HttpClient? client;
  int run = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    installStatus.value = null;
    installStatus.addListener(_answer);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    installStatus.removeListener(_answer);
    run++;
    client?.close(force: true);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from the "unknown apps" page: carry on with the install.
    if (state == AppLifecycleState.resumed && step == _Step.permission) _install();
  }

  void _fail(String why) {
    if (mounted) {
      setState(() {
        step = _Step.failed;
        error = why;
      });
    }
  }

  Future<void> _download() async {
    setState(() {
      step = _Step.downloading;
      got = 0;
      total = widget.release.size;
    });
    final mine = ++run;
    final http = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    client = http;
    File? part;
    IOSink? sink;
    try {
      final dir = (await native.invokeMethod<String>('updateDir'))!;
      // Old downloads are not needed any more.
      for (final old in Directory(dir).listSync()) {
        try {
          old.deleteSync();
        } catch (_) {}
      }
      part = File('$dir/update$mine.part');
      final req = await http.getUrl(Uri.parse(widget.release.url));
      req.headers.set('User-Agent', 'Playerze');
      final res = await req.close().timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
      if (res.contentLength > 0) total = res.contentLength;
      sink = part.openWrite();
      var tick = DateTime.now();
      await for (final chunk in res.timeout(const Duration(seconds: 30))) {
        sink.add(chunk);
        got += chunk.length;
        if (DateTime.now().difference(tick).inMilliseconds > 200) {
          tick = DateTime.now();
          if (mounted) setState(() {});
        }
      }
      await sink.close();
      sink = null;
      if (mine != run) return;
      if (total > 0 && got != total) throw const HttpException('incomplete');
      apk = (await part.rename('$dir/update.apk')).path;
      await _install();
    } catch (e) {
      try {
        await sink?.close();
      } catch (_) {}
      try {
        part?.deleteSync();
      } catch (_) {}
      if (mine == run) {
        _fail('${t('فشل التحميل. تأكد من الاتصال بالإنترنت', 'Download failed. Check your connection')}\n$e');
      }
    } finally {
      http.close(force: true);
    }
  }

  Future<void> _install() async {
    if (apk == null || !mounted) return;
    setState(() => step = _Step.installing);
    try {
      final answer = await native.invokeMethod<String>('installApk', {'path': apk});
      switch (answer) {
        case 'permission':
          if (mounted) setState(() => step = _Step.permission);
        case 'broken':
          apk = null;
          _fail(t('الملف الذي تم تحميله تالف. أعد المحاولة', 'The downloaded file is damaged. Try again'));
        case 'package':
          _fail(t('الملف لتطبيق مختلف', 'The file is for a different app'));
        case 'older':
          _fail(t('النسخة المحمّلة أقدم من المثبّتة', 'The downloaded version is older than the installed one'));
      }
    } on PlatformException catch (e) {
      _fail('${t('تعذّر التثبيت', 'Could not install')}: ${e.message}');
    }
  }

  void _answer() {
    final a = installStatus.value;
    if (a == null) return;
    final status = (a['status'] as num?)?.toInt() ?? 1;
    if (status == 0) return;
    final why = switch (status) {
      2 => t('الهاتف منع التثبيت (حماية أو قيود)', 'The phone blocked the install'),
      3 => t('تم إلغاء التثبيت', 'The install was cancelled'),
      4 => t('ملف التثبيت غير صالح', 'The install file is invalid'),
      5 => t('تعارض: النسخة المثبّتة موقّعة بمفتاح مختلف. احذف التطبيق ثم ثبّت من جديد',
          'Conflict: the installed app has a different signature. Uninstall it, then install again'),
      6 => t('لا توجد مساحة كافية', 'Not enough storage'),
      7 => t('النسخة غير متوافقة مع هذا الهاتف', 'Not compatible with this phone'),
      _ => t('تعذّر التثبيت', 'Could not install'),
    };
    final detail = '${a['message'] ?? ''}';
    _fail(detail.isEmpty ? why : '$why\n$detail');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = accent;
    final base = theme.scaffoldBackgroundColor;
    final r = widget.release;
    const font = 'AppFont';
    final soft = TextStyle(fontFamily: font, fontSize: 13, color: scheme.onSurfaceVariant);

    Widget primary(String label, IconData icon, VoidCallback onTap) => SizedBox(
          width: double.infinity,
          child: DecoratedBox(
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), gradient: LinearGradient(colors: colors)),
            child: TextButton.icon(
              onPressed: onTap,
              style: TextButton.styleFrom(
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 15),
                textStyle: const TextStyle(fontFamily: font, fontSize: 16, fontWeight: FontWeight.w600),
              ),
              icon: Icon(icon),
              label: Text(label),
            ),
          ),
        );

    Widget secondary(String label, VoidCallback onTap) => SizedBox(
          width: double.infinity,
          child: TextButton(
            onPressed: onTap,
            child: Text(label, style: const TextStyle(fontFamily: font, fontSize: 15)),
          ),
        );

    void later() => Navigator.pop(context);

    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
      decoration: BoxDecoration(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.alphaBlend(colors[0].withValues(alpha: 0.18), base),
            base,
            Color.alphaBlend(colors[1].withValues(alpha: 0.14), base),
          ],
        ),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.3), blurRadius: 24, offset: const Offset(0, -4))],
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 12),
          child: DefaultTextStyle.merge(
            style: const TextStyle(fontFamily: font),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 68,
                height: 68,
                decoration: BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(colors: colors)),
                child: const Icon(Icons.system_update_rounded, color: Colors.white, size: 34),
              ),
              const SizedBox(height: 14),
              Text(t('تحديث جديد متاح', 'New update available'),
                  style: TextStyle(fontFamily: font, fontSize: 21, fontWeight: FontWeight.w600, color: scheme.onSurface)),
              const SizedBox(height: 8),
              Directionality(
                textDirection: TextDirection.ltr,
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  // Reads from the right in Arabic: current on the right, new on the left.
                  Text('v${store.lang == 'ar' ? r.version : currentVersion.value}', style: soft),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Icon(store.lang == 'ar' ? Icons.arrow_back_rounded : Icons.arrow_forward_rounded,
                        size: 18, color: colors[0]),
                  ),
                  Text('v${store.lang == 'ar' ? currentVersion.value : r.version}', style: soft),
                ]),
              ),
              if (r.size > 0) Text('${t('حجم الملف', 'File size')}: ${_mb(r.size)} MB', style: soft),
              const SizedBox(height: 16),
              if (step == _Step.info) ...[
                if (r.notes.isNotEmpty)
                  Container(
                    width: double.infinity,
                    constraints: const BoxConstraints(maxHeight: 190),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: scheme.onSurface.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: SingleChildScrollView(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(t('ما الجديد', 'What\'s new'),
                            style: TextStyle(fontFamily: font, fontWeight: FontWeight.w600, color: scheme.onSurface)),
                        const SizedBox(height: 6),
                        Text(r.notes, style: soft),
                      ]),
                    ),
                  ),
                const SizedBox(height: 16),
                primary(t('تحميل وتثبيت', 'Download and install'), Icons.download_rounded, _download),
                secondary(t('لاحقاً', 'Later'), later),
              ],
              if (step == _Step.downloading) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: LinearProgressIndicator(value: total > 0 ? got / total : null, minHeight: 10),
                ),
                const SizedBox(height: 10),
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                    Text(total > 0 ? '${(got * 100 ~/ total).clamp(0, 100)}%' : '', style: soft),
                    Text(total > 0 ? '${_mb(got)} / ${_mb(total)} MB' : '${_mb(got)} MB', style: soft),
                  ]),
                ),
                const SizedBox(height: 8),
                secondary(t('إلغاء', 'Cancel'), () {
                  run++;
                  client?.close(force: true);
                  setState(() => step = _Step.info);
                }),
              ],
              if (step == _Step.installing) ...[
                const CircularProgressIndicator(),
                const SizedBox(height: 12),
                Text(t('وافق على التثبيت في نافذة أندرويد', 'Confirm the install in Android\'s window'), style: soft),
                const SizedBox(height: 8),
                primary(t('إعادة فتح شاشة التثبيت', 'Open the install screen again'), Icons.refresh_rounded, _install),
                secondary(t('إغلاق', 'Close'), later),
              ],
              if (step == _Step.permission) ...[
                Text(
                    t('أندرويد يحتاج إذنك ليثبّت التطبيق تحديثه. في الصفحة التالية فعّل "السماح من هذا المصدر" ثم ارجع هنا.',
                        'Android needs your permission for the app to install its update. On the next page turn on "Allow from this source", then come back.'),
                    textAlign: TextAlign.center,
                    style: soft),
                const SizedBox(height: 14),
                primary(t('فتح الإعدادات', 'Open settings'), Icons.settings_rounded,
                    () => native.invokeMethod<void>('installSettings')),
                secondary(t('لاحقاً', 'Later'), later),
              ],
              if (step == _Step.failed) ...[
                Text(error, textAlign: TextAlign.center, style: TextStyle(fontFamily: font, color: scheme.error)),
                const SizedBox(height: 14),
                primary(t('إعادة المحاولة', 'Try again'), Icons.refresh_rounded, apk == null ? _download : _install),
                secondary(t('لاحقاً', 'Later'), later),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

enum _Check { idle, checking, latest, found, failed }

/// The "check for updates" row in Settings, with the installed version under it.
class UpdateTile extends StatefulWidget {
  const UpdateTile({super.key});
  @override
  State<UpdateTile> createState() => _UpdateTileState();
}

class _UpdateTileState extends State<UpdateTile> {
  _Check state = _Check.idle;
  Release? release;

  Future<void> _check() async {
    if (state == _Check.checking) return;
    if (state == _Check.found && release != null) {
      await showUpdate(release!);
      return;
    }
    setState(() => state = _Check.checking);
    try {
      release = await fetchUpdate();
      if (!mounted) return;
      setState(() => state = release == null ? _Check.latest : _Check.found);
      if (release != null) await showUpdate(release!);
    } catch (e) {
      debugPrint('update check: $e');
      if (mounted) setState(() => state = _Check.failed);
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
        valueListenable: currentVersion,
        builder: (context, version, _) {
          final status = switch (state) {
            _Check.idle => '',
            _Check.checking => t('جاري الفحص...', 'Checking...'),
            _Check.latest => t('أنت على آخر إصدار', 'You are on the latest version'),
            _Check.found => t('فيه تحديث جديد، اضغط للتفاصيل', 'A new update is ready, tap for details'),
            _Check.failed => t('تعذّر الفحص، تأكد من الاتصال', 'Could not check, check your connection'),
          };
          final line = '${t('النسخة الحالية', 'Current version')} $version';
          return ListTile(
            leading: state == _Check.checking
                ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5))
                : Icon(state == _Check.found ? Icons.new_releases_rounded : Icons.system_update_rounded,
                    color: state == _Check.found ? Theme.of(context).colorScheme.primary : null),
            title: Text(t('التحقق من التحديثات', 'Check for updates')),
            subtitle: Text(status.isEmpty ? line : '$line\n$status'),
            onTap: _check,
          );
        },
      );
}
