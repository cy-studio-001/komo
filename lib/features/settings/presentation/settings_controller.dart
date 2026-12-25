import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/utils/debouncer.dart';
import '../../../../core/utils/logger.dart';
import '../data/settings_repository.dart';
import '../domain/app_settings.dart';
import '../domain/settings_keys.dart';

/// 启动时以解析后的实例覆盖。
final Provider<SharedPreferences> prefsProvider = Provider<SharedPreferences>(
  (Ref ref) => throw UnimplementedError('prefsProvider 必须在启动时覆盖'),
);

final Provider<SettingsRepository> settingsRepositoryProvider =
    Provider<SettingsRepository>(
  (Ref ref) => SettingsRepository(ref.watch(prefsProvider)),
);

final NotifierProvider<SettingsNotifier, AppSettings> settingsProvider =
    NotifierProvider<SettingsNotifier, AppSettings>(SettingsNotifier.new);

class SettingsNotifier extends Notifier<AppSettings> {
  final Map<String, Object?> _pending = <String, Object?>{};
  final Debouncer _debouncer =
      Debouncer(duration: const Duration(milliseconds: 350));

  @override
  AppSettings build() {
    final SettingsRepository repo = ref.watch(settingsRepositoryProvider);
    log.minLevel = _levelFrom(repo.loadAll()[SettingsKeys.logLevel]);
    return AppSettings.fromMap(repo.loadAll());
  }

  LogLevel _levelFrom(Object? value) {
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

  /// 高频写入立即更新内存，磁盘最多每 350ms 写一次。
  void set(String key, Object? value) {
    if (state.raw[key] == value) return;
    state = AppSettings.fromMap(state.patch(<String, Object?>{key: value}));
    _pending[key] = value;
    _debouncer.run(_flush);
    if (key == SettingsKeys.logLevel) log.minLevel = _levelFrom(value);
  }

  void setMany(Map<String, Object?> values) {
    state = AppSettings.fromMap(state.patch(values));
    _pending.addAll(values);
    _debouncer.run(_flush);
  }

  Future<void> _flush() async {
    if (_pending.isEmpty) return;
    // 先写盘、成功后再清队列：写盘失败时待写项保留，下次防抖周期重试，
    // 避免磁盘瞬时故障导致设置静默丢失。
    final Map<String, Object?> payload = Map<String, Object?>.from(_pending);
    try {
      await ref.read(settingsRepositoryProvider).write(payload);
      _pending.removeWhere((String k, _) => payload.containsKey(k));
    } catch (e, st) {
      _debouncer.run(_flush);
      log.e('settings', '设置写盘失败，已保留待重试', detail: '$e\n$st');
    }
  }

  /// 立即落盘；应用进入后台或退出阅读页时调用。
  Future<void> flush() => _flush();

  Future<void> resetSection(String prefix) async {
    final Map<String, Object?> defaults = <String, Object?>{};
    for (final String key in kSettingsDefaults.keys) {
      if (key.startsWith(prefix)) defaults[key] = kSettingsDefaults[key];
    }
    setMany(defaults);
    await _flush();
  }

  Future<void> resetAll() async {
    state = AppSettings.defaults();
    _pending.clear();
    await ref.read(settingsRepositoryProvider).clearAll();
  }
}

/// 阅读器设置为同一存储的投影，只暴露影响排版的字段。
final Provider<AppSettings> readerSettingsProvider =
    Provider<AppSettings>((Ref ref) => ref.watch(settingsProvider));
