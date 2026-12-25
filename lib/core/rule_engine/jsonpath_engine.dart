import 'dart:convert';

import '../utils/errors.dart';

/// JSONPath 求值器：支持常用路径、通配、索引、递归与简单过滤。
class JsonPathEngine {
  const JsonPathEngine();

  List<Object?> query(String path, Object? root, {String? ruleName}) {
    if (path.trim() == r'$') return <Object?>[root];
    final List<_Step> steps = _parse(path, ruleName: ruleName);
    List<Object?> current = <Object?>[root];
    for (final _Step step in steps) {
      final List<Object?> next = <Object?>[];
      for (final Object? node in current) {
        switch (step.kind) {
          case _StepKind.field:
            if (node is Map && node.containsKey(step.key)) {
              next.add(node[step.key]);
            }
          case _StepKind.recursive:
            _collectRecursive(node, step.key, next);
          case _StepKind.at:
            if (node is List) {
              final int i = step.index!;
              final int real = i < 0 ? node.length + i : i;
              if (real >= 0 && real < node.length) next.add(node[real]);
            }
          case _StepKind.wildcard:
            if (node is List) {
              next.addAll(node);
            } else if (node is Map) {
              next.addAll(node.values);
            }
          case _StepKind.indices:
            if (node is List) {
              for (int i in step.indices) {
                final int real = i < 0 ? node.length + i : i;
                if (real >= 0 && real < node.length) next.add(node[real]);
              }
            }
          case _StepKind.filter:
            if (node is List) {
              for (final Object? item in node) {
                if (step.matches(item)) next.add(item);
              }
            }
        }
      }
      current = next;
      if (current.isEmpty) break;
    }
    return current;
  }

  void _collectRecursive(Object? node, String key, List<Object?> out) {
    if (node is Map) {
      if (node.containsKey(key)) out.add(node[key]);
      for (final Object? v in node.values) {
        _collectRecursive(v, key, out);
      }
    } else if (node is List) {
      for (final Object? v in node) {
        _collectRecursive(v, key, out);
      }
    }
  }

  List<_Step> _parse(String path, {String? ruleName}) {
    final List<_Step> steps = <_Step>[];
    String p = path.trim();
    if (p.startsWith(r'$')) p = p.substring(1);
    int i = 0;
    while (i < p.length) {
      if (p[i] == '.') {
        if (i + 1 < p.length && p[i + 1] == '.') {
          i += 2;
          final int start = i;
          while (i < p.length && p[i] != '.' && p[i] != '[') {
            i++;
          }
          steps.add(_Step.recursive(p.substring(start, i)));
          continue;
        }
        i++;
        final int start = i;
        while (i < p.length && p[i] != '.' && p[i] != '[') {
          i++;
        }
        final String name = p.substring(start, i);
        if (name.isNotEmpty) steps.add(_Step.field(name));
        continue;
      }
      if (p[i] == '[') {
        final int close = _matchingBracket(p, i);
        if (close < 0) {
          throw RuleException('JSONPath 括号不匹配：$path', ruleName: ruleName);
        }
        final String inner = p.substring(i + 1, close).trim();
        i = close + 1;
        if (inner == '*') {
          steps.add(_Step.wildcard());
        } else if (inner.startsWith('?')) {
          steps.add(_Step.filter(_Filter.parse(inner.substring(1))));
        } else if (inner.startsWith("'") || inner.startsWith('"')) {
          steps.add(_Step.field(inner.substring(1, inner.length - 1)));
        } else if (inner.contains(',')) {
          final List<int> indices = <int>[];
          for (final String part in inner.split(',')) {
            final int? v = int.tryParse(part.trim());
            if (v == null) {
              throw RuleException('JSONPath 索引无效：[$inner]', ruleName: ruleName);
            }
            indices.add(v);
          }
          steps.add(_Step.indices(indices));
        } else {
          final int? index = int.tryParse(inner);
          if (index == null) {
            throw RuleException('JSONPath 索引无效：[$inner]', ruleName: ruleName);
          }
          steps.add(_Step.atIndex(index));
        }
        continue;
      }
      final int start = i;
      while (i < p.length && p[i] != '.' && p[i] != '[') {
        i++;
      }
      final String name = p.substring(start, i);
      if (name.isNotEmpty) steps.add(_Step.field(name));
    }
    return steps;
  }

  int _matchingBracket(String s, int open) {
    int depth = 0;
    String? quote;
    for (int i = open; i < s.length; i++) {
      final String ch = s[i];
      if (quote != null) {
        if (ch == quote) quote = null;
        continue;
      }
      if (ch == "'" || ch == '"') {
        quote = ch;
        continue;
      }
      if (ch == '[') depth++;
      if (ch == ']') {
        depth--;
        if (depth == 0) return i;
      }
    }
    return -1;
  }

  /// 解码 JSON 响应，失败时抛出可读错误。
  static Object? decode(String body, {String? ruleName}) {
    try {
      return jsonDecode(body);
    } on FormatException catch (e) {
      throw RuleException(
        '响应不是合法 JSON，无法用 JSONPath 解析',
        ruleName: ruleName,
        detail: e.message,
        code: 'json_invalid',
      );
    }
  }
}

enum _StepKind { field, recursive, at, indices, wildcard, filter }

class _Step {
  _Step._(this.kind,
      {this.key = '', this.index, this.indices = const <int>[], this.filter});

  factory _Step.field(String key) => _Step._(_StepKind.field, key: key);
  factory _Step.recursive(String key) => _Step._(_StepKind.recursive, key: key);
  factory _Step.atIndex(int index) => _Step._(_StepKind.at, index: index);
  factory _Step.indices(List<int> indices) =>
      _Step._(_StepKind.indices, indices: indices);
  factory _Step.wildcard() => _Step._(_StepKind.wildcard);
  factory _Step.filter(_Filter filter) =>
      _Step._(_StepKind.filter, filter: filter);

  final _StepKind kind;
  final String key;
  final int? index;
  final List<int> indices;
  final _Filter? filter;

  bool matches(Object? item) => filter?.matches(item) ?? false;
}

class _Filter {
  _Filter(this.field, this.expected,
      {this.operator = '==', this.existsOnly = false});

  final String field;
  final String? expected;

  /// 比较运算符按数值或字符串语义求值。
  final String operator;
  final bool existsOnly;

  static _Filter parse(String raw) {
    String s = raw.trim();
    if (s.startsWith('(') && s.endsWith(')')) {
      s = s.substring(1, s.length - 1).trim();
    }
    if (s.startsWith('@.')) s = s.substring(2);
    final RegExpMatch? m = RegExp(
      r"""^([\w]+)\s*(==|!=|>=|<=|>|<|=)\s*['"]?([^'"]*)['"]?$""",
    ).firstMatch(s);
    if (m == null) return _Filter(s, null, existsOnly: true);
    return _Filter(m.group(1)!, m.group(3), operator: m.group(2)!);
  }

  bool matches(Object? item) {
    if (item is! Map) return false;
    final Object? value = item[field];
    if (existsOnly) return value != null;
    if (value == null) return operator == '!=';
    final double? a =
        value is num ? value.toDouble() : double.tryParse('$value');
    final double? b = expected == null ? null : double.tryParse(expected!);
    final bool numeric = a != null && b != null;
    switch (operator) {
      case '==':
      case '=':
        return numeric ? a == b : '$value' == expected;
      case '!=':
        return numeric ? a != b : '$value' != expected;
      case '>':
        return numeric ? a > b : '$value'.compareTo(expected ?? '') > 0;
      case '>=':
        return numeric ? a >= b : '$value'.compareTo(expected ?? '') >= 0;
      case '<':
        return numeric ? a < b : '$value'.compareTo(expected ?? '') < 0;
      case '<=':
        return numeric ? a <= b : '$value'.compareTo(expected ?? '') <= 0;
      default:
        return '$value' == expected;
    }
  }
}
