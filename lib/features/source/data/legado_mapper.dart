import 'dart:convert';

import '../../../shared/models/book_source.dart';

/// legado 原始 JSON 映射入口；其他模块只接触 KomoBookSource。
class LegadoBookSourceMapper {
  const LegadoBookSourceMapper();

  KomoBookSource fromJson(Map<String, Object?> json) {
    final String url = _str(json['bookSourceUrl']);
    return KomoBookSource(
      url: url,
      name: _str(json['bookSourceName']),
      group: _str(json['bookSourceGroup'], fallback: '默认'),
      type: _int(json['bookSourceType'], fallback: 1),
      comment: _nullable(json['bookSourceComment']),
      enabled: _bool(json['enabled'], fallback: true),
      enabledExplore: _bool(json['enabledExplore'], fallback: false),
      header: _header(json['header']),
      cookie: _str(json['cookie']),
      loginUrl: _nullable(json['loginUrl']),
      loginUi: _nullable(json['loginUi']),
      loginCheckJs: _nullable(json['loginCheckJs']),
      searchUrl: _nullable(json['searchUrl']),
      search: SearchRule.fromJson(_map(json['ruleSearch'])),
      exploreUrl: _nullable(json['exploreUrl']),
      explore: ExploreRule.fromJson(_map(json['ruleExplore'])),
      bookInfo: BookInfoRule.fromJson(_map(json['ruleBookInfo'])),
      toc: TocRule.fromJson(_map(json['ruleToc'])),
      content: ContentRule.fromJson(_map(json['ruleContent'])),
      weight: _int(json['weight'], fallback: 0),
      customOrder: _int(json['customOrder'], fallback: 0),
      addedAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );
  }

  /// 批量转换；无 URL 的条目跳过。
  List<KomoBookSource> fromJsonList(Object? decoded) {
    final List<KomoBookSource> out = <KomoBookSource>[];
    for (final Object? item in _asList(decoded)) {
      if (item is Map) {
        final Map<String, Object?> map = item.map(
          (Object? k, Object? v) => MapEntry<String, Object?>('$k', v),
        );
        if (_str(map['bookSourceUrl']).isEmpty) continue;
        out.add(fromJson(map));
      }
    }
    return out;
  }

  Map<String, Object?> toJson(KomoBookSource source) => <String, Object?>{
        'bookSourceUrl': source.url,
        'bookSourceName': source.name,
        'bookSourceGroup': source.group,
        'bookSourceType': source.type,
        'bookSourceComment': source.comment,
        'enabled': source.enabled,
        'enabledExplore': source.enabledExplore,
        'header': jsonEncode(source.header),
        'cookie': source.cookie,
        'loginUrl': source.loginUrl,
        'loginUi': source.loginUi,
        'loginCheckJs': source.loginCheckJs,
        'searchUrl': source.searchUrl,
        'ruleSearch': source.search.toJson(),
        'exploreUrl': source.exploreUrl,
        'ruleExplore': source.explore.toJson(),
        'ruleBookInfo': source.bookInfo.toJson(),
        'ruleToc': source.toc.toJson(),
        'ruleContent': source.content.toJson(),
        'weight': source.weight,
        'customOrder': source.customOrder,
        'lastUpdateTime': source.updatedAt.millisecondsSinceEpoch,
      };

  static List<Object?> _asList(Object? decoded) {
    if (decoded is List) return decoded;
    if (decoded is Map) {
      for (final String key in <String>[
        'data',
        'sources',
        'bookSources',
        'items'
      ]) {
        final Object? value = decoded[key];
        if (value is List) return value;
      }
      return <Object?>[decoded];
    }
    return const <Object?>[];
  }

  static Map<String, Object?>? _map(Object? value) {
    if (value is Map) {
      return value
          .map((Object? k, Object? v) => MapEntry<String, Object?>('$k', v));
    }
    if (value is String && value.trim().startsWith('{')) {
      try {
        final Object? decoded = jsonDecode(value);
        if (decoded is Map) {
          return decoded.map(
              (Object? k, Object? v) => MapEntry<String, Object?>('$k', v));
        }
      } catch (_) {}
    }
    return null;
  }

  static String _str(Object? value, {String fallback = ''}) {
    if (value == null) return fallback;
    final String s = '$value'.trim();
    return s.isEmpty ? fallback : s;
  }

  static String? _nullable(Object? value) {
    if (value == null) return null;
    final String s = '$value'.trim();
    return s.isEmpty ? null : s;
  }

  static int _int(Object? value, {required int fallback}) {
    if (value is num) return value.toInt();
    return int.tryParse('$value') ?? fallback;
  }

  static bool _bool(Object? value, {required bool fallback}) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    if (value is String) return value.toLowerCase() == 'true' || value == '1';
    return fallback;
  }

  static Map<String, String> _header(Object? value) {
    final Object? decoded =
        value is String ? _tryDecode(value) ?? value : value;
    if (decoded is Map) {
      return decoded.map(
        (Object? k, Object? v) => MapEntry<String, String>('$k', '$v'),
      );
    }
    if (value is String && value.trim().isNotEmpty) {
      final Map<String, String> out = <String, String>{};
      for (final String line in value.split(RegExp(r'[\n,;]'))) {
        final int idx = line.indexOf(':');
        if (idx <= 0) continue;
        out[line.substring(0, idx).trim()] = line.substring(idx + 1).trim();
      }
      return out;
    }
    return const <String, String>{};
  }

  static Object? _tryDecode(String value) {
    try {
      return jsonDecode(value);
    } catch (_) {
      return null;
    }
  }
}
