import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/utils/logger.dart';
import '../domain/settings_keys.dart';

/// 仅访问设置键的 SharedPreferences 封装。
class SettingsRepository {
  SettingsRepository(this._prefs);

  final SharedPreferences _prefs;

  Map<String, Object> loadAll() {
    final Map<String, Object> values = <String, Object>{};
    for (final String key in kSettingsDefaults.keys) {
      if (!_prefs.containsKey(key)) continue;
      final Object? value = _prefs.get(key);
      if (value != null) values[key] = value;
    }
    return values;
  }

  Future<void> write(Map<String, Object?> values) async {
    for (final MapEntry<String, Object?> entry in values.entries) {
      final Object? value = entry.value;
      if (value == null) {
        await _prefs.remove(entry.key);
      } else if (value is bool) {
        await _prefs.setBool(entry.key, value);
      } else if (value is int) {
        await _prefs.setInt(entry.key, value);
      } else if (value is double) {
        await _prefs.setDouble(entry.key, value);
      } else {
        await _prefs.setString(entry.key, '$value');
      }
    }
  }

  Future<void> remove(Iterable<String> keys) async {
    for (final String key in keys) {
      await _prefs.remove(key);
    }
  }

  Future<void> clearAll() async {
    for (final String key in kSettingsDefaults.keys) {
      await _prefs.remove(key);
    }
    log.i('settings', '已恢复默认设置');
  }
}
