import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:media_kit/media_kit.dart';

import 'core.dart';
import 'lyrics.dart';
import 'onboarding.dart';
import 'screens.dart';
import 'update.dart';
import 'ui.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  await store.load();
  pc.init();
  pc.addListener(ambience.update);
  applyBrightness();
  unawaited(pushWidgetStyle());
  native.setMethodCallHandler((call) async {
    if (call.method == 'play' || call.method == 'pause') pc.trail('system asked: ${call.method}');
    switch (call.method) {
      case 'play':
        if (!pc.playing) await pc.toggle();
      case 'pause':
        await pc.pause();
      case 'shutdown':
        // The window was closed while nothing plays: release the sound engine cleanly
        // before the screen engine goes, so nothing calls into code that no longer exists.
        try {
          pc.saveResume();
          await pc.player.dispose();
        } catch (_) {}
      case 'fav':
        final c = pc.current;
        if (c != null) store.toggleFav(c.path);
      case 'focusLog':
        pc.trail('${call.arguments}');
      case 'reloadAudio':
        break; // the sound is no longer reopened on focus changes; it caused hiccups
      case 'next':
        pc.next();
      case 'prev':
        pc.previous();
      case 'stop':
        await pc.stop();
      case 'seek':
        await pc.seek(Duration(milliseconds: (call.arguments as num).toInt()));
      case 'pipChanged':
        pc.inPip = call.arguments == true;
        pc.refresh();
      case 'open':
        openExternal(call.arguments as Map);
      case 'installStatus':
        installStatus.value = Map<Object?, Object?>.from(call.arguments as Map);
    }
  });
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  runApp(const PlayerzeApp());
}

void openExternal(Map data) {
  if (data['update'] == true) {
    unawaited(checkUpdate());
    return;
  }
  final shared = data['text'];
  if (shared != null) {
    offerLyrics('$shared', shared: true);
    return;
  }
  final item = Item(path: '${data['path']}', title: '${data['title']}', video: data['video'] == true);
  navKey.currentState?.popUntil((r) => r.isFirst);
  pc.playList([lib.byPath[item.path] ?? item], 0, shuffled: false);
  openPlayer();
}

/// Page changes, written to the crash report: they show where "back" went.
class _PageTrail extends NavigatorObserver {
  static int depth = 0;

  String _name(Route<dynamic>? r) => r?.settings.name ?? '${r?.runtimeType}';

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    depth++;
    pc.trail('page open depth=$depth ${_name(route)}');
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    depth--;
    pc.trail('page back depth=$depth');
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    depth--;
    pc.trail('page removed depth=$depth');
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    pc.trail('page replaced depth=$depth');
  }
}

class PlayerzeApp extends StatefulWidget {
  const PlayerzeApp({super.key});
  @override
  State<PlayerzeApp> createState() => _PlayerzeAppState();
}

class _PlayerzeAppState extends State<PlayerzeApp> with WidgetsBindingObserver {
  bool _wasDeep = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // On the very first start the welcome screens ask for the permission at the right moment.
    final welcomed = store.get('onboarded', false);
    final loaded = welcomed ? lib.load() : Future<void>.value();
    unawaited(initUpdates());
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // Shortly after the start, so it never slows opening the app.
      if (welcomed) Future<void>.delayed(const Duration(seconds: 2), checkUpdate);
      final data = await native.invokeMapMethod<String, dynamic>('initial');
      if (data == null) return;
      // Shared lyrics need the library first.
      if (data['text'] != null) await loaded;
      openExternal(data);
    });
  }

  @override
  Future<bool> didPopRoute() async {
    pc.trail('back pressed (app) depth=${_PageTrail.depth} canPop=${navKey.currentState?.canPop()}');
    return false;
  }

  @override
  void didHaveMemoryPressure() {
    // Give pictures back to a phone that is running out of memory.
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) async {
    if (state == AppLifecycleState.paused) {
      pc.saveResume();
      store.flush();
    } else if (state == AppLifecycleState.resumed) {
      // A window opened again on a running app must be told again whether Back goes to the previous
      // page, otherwise Back inside the player closes the whole app.
      pc.trail('app resumed depth=${_PageTrail.depth} canPop=${navKey.currentState?.canPop()}');
      unawaited(SystemNavigator.setFrameworkHandlesBack(navKey.currentState?.canPop() ?? false));
      lib.refresh();
      pc.resync();
      ambience.update();
      WidgetsBinding.instance.scheduleForcedFrame();
      if (store.data['pendingLyrics'] != null) {
        // The clipboard can only be read once the window has focus again.
        Future.delayed(const Duration(milliseconds: 600), () async => offerLyrics(await clipboardText()));
      }
      // Rescan after the user grants a permission in system settings.
      final deep = store.get('deep', false) &&
          await native.invokeMethod<bool>('allFiles', {'request': false}) == true;
      if (store.get('onboarded', false) && (lib.denied || (deep && !_wasDeep))) lib.load();
      _wasDeep = deep;
    }
  }

  ThemeData _theme(Brightness b) {
    final dark = b == Brightness.dark;
    final seed = tint[0];
    final scheme = ColorScheme.fromSeed(seedColor: seed, brightness: b);
    final base = dark ? const Color(0xFF0B1019) : const Color(0xFFF5F7FB);
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      // Used when a font file is placed in the project's font folder; ignored otherwise.
      fontFamily: 'AppFont',
      scaffoldBackgroundColor: store.saver || store.plainTheme == 2
          ? Colors.black
          : store.plainTheme == 1
              ? Colors.white
              : Color.alphaBlend(seed.withValues(alpha: 0.05), base),
      pageTransitionsTheme: PageTransitionsTheme(
        builders: {
          TargetPlatform.android:
              store.reduce ? const _LightTransition() : const FadeForwardsPageTransitionsBuilder(),
        },
      ),
      appBarTheme: const AppBarTheme(backgroundColor: Colors.transparent, scrolledUnderElevation: 0),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([store, ambience]),
      builder: (context, _) => MaterialApp(
        title: 'Playerze',
        debugShowCheckedModeBanner: false,
        navigatorKey: navKey,
        navigatorObservers: [_PageTrail()],
        scaffoldMessengerKey: messengerKey,
        theme: _theme(Brightness.light),
        darkTheme: _theme(Brightness.dark),
        themeMode: store.saver || store.plainTheme == 2
            ? ThemeMode.dark
            : store.plainTheme == 1
                ? ThemeMode.light
                : ThemeMode.values[(store.get('theme', 0) as int).clamp(0, 2)],
        locale: Locale(store.lang),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: ListenableBuilder(
          listenable: store,
          builder: (_, __) => store.get('onboarded', false) ? const HomePage() : const OnboardingPage(),
        ),
      ),
    );
  }
}

/// A plain fade: the cheapest page change, for performance mode.
class _LightTransition extends PageTransitionsBuilder {
  const _LightTransition();

  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> animation,
          Animation<double> secondaryAnimation, Widget child) =>
      FadeTransition(opacity: animation, child: child);
}
