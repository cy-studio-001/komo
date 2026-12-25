import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/app.dart';
import 'core/storage/database.dart';
import 'core/storage/repositories/library_repository.dart';
import 'core/theme/app_theme.dart';
import 'core/utils/formatters.dart';
import 'core/utils/logger.dart';
import 'features/settings/domain/settings_keys.dart';
import 'features/settings/presentation/settings_controller.dart';
import 'shared/models/library.dart';

Future<void> main() async {
  runZonedGuarded(
    () async {
      WidgetsFlutterBinding.ensureInitialized();

      FlutterError.onError = (FlutterErrorDetails details) {
        log.e('flutter', details.exceptionAsString(), detail: details.stack);
        if (kDebugMode) FlutterError.presentError(details);
      };
      ErrorWidget.builder =
          (FlutterErrorDetails details) => _SafeErrorWidget(details);

      try {
        await AppDatabase.instance.open();
      } catch (error, stack) {
        log.e('boot', '数据库初始化失败', detail: '$error\n$stack');
        runApp(_FatalBootError(error: error));
        return;
      }
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      log.minLevel = _levelFor(prefs.getString(SettingsKeys.logLevel));
      await _ensureDefaultLibraries();

      if (!kIsWeb && Platform.isWindows) {
        await configureDesktopWindow();
      }

      runApp(
        ProviderScope(
          overrides: <Override>[prefsProvider.overrideWithValue(prefs)],
          child: const KomoApp(),
        ),
      );
    },
    (Object error, StackTrace stack) {
      log.e('zone', '未捕获异常', detail: '$error\n$stack');
    },
  );
}

LogLevel _levelFor(String? value) {
  switch (value) {
    case 'debug':
      return LogLevel.debug;
    case 'warn':
      return LogLevel.warn;
    case 'error':
      return LogLevel.error;
    default:
      return LogLevel.info;
  }
}

Future<void> _ensureDefaultLibraries() async {
  final LibraryRepository repo = LibraryRepository(AppDatabase.instance);
  final List<Library> existing = await repo.all();
  if (existing.isEmpty) {
    await repo.insert(
      Library(
        id: newId('lib_'),
        name: '本地书库',
        type: LibraryType.local,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
        isDefault: true,
      ),
    );
    log.i('boot', '首次启动：已创建默认书库');
  }
  final Library cloud = await repo.ensureCloudLibrary();
  final int moved = await repo.moveSourceBooksTo(cloud);
  if (moved > 0) {
    log.i('boot', '已将 $moved 本书源书籍归入「${cloud.name}」');
  }
}

class _FatalBootError extends StatelessWidget {
  const _FatalBootError({required this.error});

  final Object error;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Directionality(
        textDirection: TextDirection.ltr,
        child: ColoredBox(
          color: BrandColor.surfaceDark,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(Space.xxl),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const Icon(Icons.error_outline,
                      color: BrandColor.errorDark, size: 40),
                  const SizedBox(height: Space.l),
                  const Text(
                    '应用启动失败',
                    style: TextStyle(color: BrandColor.inkOnDark, fontSize: 17),
                  ),
                  const SizedBox(height: Space.s),
                  const Text(
                    '本地数据库无法打开，阅读数据未受影响。请尝试重启应用；'
                    '若反复出现，可删除数据目录中的 komo.db 后重试。',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: BrandColor.inkMutedDark,
                      fontSize: 13,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: Space.l),
                  Text(
                    '$error',
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: BrandColor.inkMutedDark,
                      fontSize: 11,
                      fontFamily: 'monospace',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SafeErrorWidget extends StatelessWidget {
  const _SafeErrorWidget(this.details);

  final FlutterErrorDetails details;

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: BrandColor.surfaceDark,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(Space.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Icon(Icons.bug_report_outlined,
                    color: BrandColor.onPrimary, size: 28),
                const SizedBox(height: Space.m),
                const Text(
                  '界面渲染出错',
                  style: TextStyle(color: BrandColor.onPrimary, fontSize: 15),
                ),
                const SizedBox(height: Space.xs),
                Text(
                  details.exceptionAsString(),
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: BrandColor.onPrimary.withOpacity(0.7),
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
