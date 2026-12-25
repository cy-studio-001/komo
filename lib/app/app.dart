import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:window_manager/window_manager.dart';

import '../core/storage/repositories/providers.dart';
import '../core/theme/app_theme.dart';
import '../features/reader/presentation/reader_controller.dart';
import '../features/settings/domain/app_settings.dart';
import '../features/settings/domain/settings_keys.dart';
import '../features/settings/presentation/settings_controller.dart';
import '../features/source/data/source_service.dart';
import '../shared/models/book.dart';
import 'router.dart';

Brightness resolveBrightness(AppSettings settings, Brightness platform) {
  switch (settings.tone) {
    case ToneMode.light:
      return Brightness.light;
    case ToneMode.dark:
      return Brightness.dark;
    case ToneMode.system:
      return platform;
    case ToneMode.auto:
      final DateTime now = DateTime.now();
      final int minute = now.hour * 60 + now.minute;
      final int start = settings.autoStartMinute;
      final int end = settings.autoEndMinute;
      final bool day = start <= end
          ? minute >= start && minute < end
          : minute >= start || minute < end;
      return day ? Brightness.light : Brightness.dark;
  }
}

class KomoApp extends ConsumerStatefulWidget {
  const KomoApp({super.key});

  @override
  ConsumerState<KomoApp> createState() => _KomoAppState();
}

class _KomoAppState extends ConsumerState<KomoApp>
    with WindowListener, WidgetsBindingObserver {
  Timer? _autoToneTimer;
  late final AppLifecycleListener _lifecycle;
  bool _desktop = false;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _autoToneTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted) return;
      if (ref.read(settingsProvider).tone == ToneMode.auto) setState(() {});
    });
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (mounted) setState(() {});
      },
      onPause: () {
        ref.read(settingsProvider.notifier).flush();
        final GoRouter router = ref.read(routerProvider);
        final String location =
            router.routerDelegate.currentConfiguration.uri.toString();
        if (location.startsWith('/book/')) {
          final List<String> segments = location.split('/');
          if (segments.length > 2) {
            final String bookId = segments[2].split('?').first;
            unawaited(
              ref.read(readerControllerProvider(bookId).notifier).onAppPaused(),
            );
          }
        }
      },
    );
    if (!kIsWeb && Platform.isWindows) {
      _desktop = true;
      windowManager.addListener(this);
      WidgetsBinding.instance.addPostFrameCallback((_) => _restoreBounds());
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _applyStartupRoute());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _autoToneTimer?.cancel();
    _lifecycle.dispose();
    if (_desktop) windowManager.removeListener(this);
    super.dispose();
  }

  String? _normalizeKomoLink(String raw) {
    final Uri? uri = Uri.tryParse(raw);
    if (uri == null || uri.scheme != 'komo' || uri.host.isEmpty) return null;
    final String path = '${uri.host}${uri.path}';
    if (path.startsWith('book/') && path.length > 'book/'.length) {
      return '/$path';
    }
    if (path == 'settings') return '/settings';
    return null;
  }

  @override
  Future<bool> didPushRouteInformation(RouteInformation information) async {
    final String? path = _normalizeKomoLink(information.uri.toString());
    if (path == null) return super.didPushRouteInformation(information);
    ref.read(routerProvider).go(path);
    return true;
  }

  Future<void> _restoreBounds() async {
    final String raw =
        ref.read(settingsProvider).str(SettingsKeys.windowBounds);
    if (raw.isEmpty) return;
    final List<String> parts = raw.split(',');
    if (parts.length != 4) return;
    final List<double> values =
        parts.map((String p) => double.tryParse(p) ?? 0).toList();
    if (values[2] < 720 || values[3] < 520) return;
    final Rect target =
        Rect.fromLTWH(values[0], values[1], values[2], values[3]);
    final bool sane = values[0] > -target.width &&
        values[1] > -target.height &&
        values[0] < 8000 &&
        values[1] < 8000;
    if (!sane) {
      await windowManager.center();
      return;
    }
    await windowManager.setBounds(target);
  }

  Future<void> _applyStartupRoute() async {
    final GoRouter router = ref.read(routerProvider);
    final String initial =
        WidgetsBinding.instance.platformDispatcher.defaultRouteName;
    final String? deepLink = _normalizeKomoLink(initial);
    if (deepLink != null) {
      router.go(deepLink);
      return;
    }
    final AppSettings settings = ref.read(settingsProvider);
    if (settings.startupPage != 'last') return;
    final Book? book = await ref.read(bookRepositoryProvider).lastRead();
    if (book == null || !mounted) return;
    if (book.missing) return;
    router.go('/book/${book.id}');
  }

  Future<void> _saveBounds() async {
    if (!_desktop) return;
    try {
      final Rect bounds = await windowManager.getBounds();
      ref.read(settingsProvider.notifier).set(
            SettingsKeys.windowBounds,
            '${bounds.left},${bounds.top},${bounds.width},${bounds.height}',
          );
      await ref.read(settingsProvider.notifier).flush();
    } catch (_) {}
  }

  @override
  void onWindowClose() async {
    if (_closing) return;
    _closing = true;
    try {
      await windowManager.setPreventClose(false).timeout(
            const Duration(milliseconds: 300),
            onTimeout: () {},
          );
    } catch (_) {}
    try {
      await _saveBounds().timeout(
        const Duration(milliseconds: 1500),
        onTimeout: () {},
      );
      await ref.read(settingsProvider.notifier).flush().timeout(
            const Duration(milliseconds: 1500),
            onTimeout: () {},
          );
    } catch (_) {}
    final String? readerBookId = _currentReaderBookId();
    if (readerBookId != null) {
      try {
        await ref
            .read(readerControllerProvider(readerBookId).notifier)
            .onAppPaused()
            .timeout(const Duration(milliseconds: 1500), onTimeout: () {});
      } catch (_) {}
    }
    exit(0);
  }

  String? _currentReaderBookId() {
    try {
      final GoRouter router = ref.read(routerProvider);
      final String location =
          router.routerDelegate.currentConfiguration.uri.toString();
      if (!location.startsWith('/book/')) return null;
      final List<String> segments = location.split('/');
      if (segments.length <= 2) return null;
      return segments[2].split('?').first;
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppSettings settings = ref.watch(settingsProvider);
    ref.read(sourceServiceProvider).applyResourceSettings(
          searchTimeout: settings.searchTimeout,
          networkTimeout: settings.networkTimeout,
          retry: settings.retryCount,
          intervalMs: settings.requestInterval,
        );
    final GoRouter router = ref.watch(routerProvider);
    final Brightness brightness = resolveBrightness(
      settings,
      MediaQuery.platformBrightnessOf(context),
    );

    return MaterialApp.router(
      title: 'KOMO',
      debugShowCheckedModeBanner: false,
      routerConfig: router,
      theme: buildKomoTheme(
        brightness: brightness,
        paper: settings.paper,
        followBrand: settings.followBrand,
      ),
      locale: Locale(settings.str(SettingsKeys.language)),
      supportedLocales: const <Locale>[Locale('zh'), Locale('en')],
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (BuildContext context, Widget? child) {
        final MediaQueryData media = MediaQuery.of(context);
        return MediaQuery(
          data: media.copyWith(
            textScaler: media.textScaler.clamp(
              minScaleFactor: 0.9,
              maxScaleFactor: 1.3,
            ),
          ),
          child: child ?? const SizedBox.shrink(),
        );
      },
    );
  }
}

Future<void> configureDesktopWindow() async {
  if (kIsWeb || !Platform.isWindows) return;
  await windowManager.ensureInitialized();
  const WindowOptions options = WindowOptions(
    minimumSize: Size(720, 520),
    size: Size(1180, 800),
    center: true,
    title: 'KOMO',
    titleBarStyle: TitleBarStyle.normal,
  );
  await windowManager.waitUntilReadyToShow(options, () async {
    await windowManager.show();
    await windowManager.focus();
  });
  await windowManager.setPreventClose(true);
}
