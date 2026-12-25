import 'dart:convert';

enum RuleEngine { css, json, regex, js, xpath, text }

/// 规则求值环境，对应 legado 的隐式变量（{{key}}、{{page}} 等）。
class RuleEnv {
  const RuleEnv({
    required this.baseUrl,
    this.key,
    this.page = 1,
    this.searchPage = 1,
    this.vars = const <String, String>{},
    this.sourceName,
    this.ruleName,
    this.variables,
    this.book,
    this.chapter,
    this.source,
  });

  final String baseUrl;
  final String? key;
  final int page;
  final int searchPage;
  final Map<String, String> vars;
  final String? sourceName;
  final String? ruleName;

  /// legado 跨步骤变量表（`java.getString` / `source.getVariable`）。
  final Map<String, Object?>? variables;

  /// 注入 JS 规则的 legado 隐式对象。
  final Map<String, Object?>? book;
  final Map<String, Object?>? chapter;
  final Map<String, Object?>? source;

  String? resolve(String name) {
    switch (name) {
      case 'key':
      case 'searchKey':
        return key;
      case 'page':
        return '$page';
      case 'searchPage':
        return '$searchPage';
      case 'baseUrl':
      case 'baseURI':
        return baseUrl;
      case 'sourceName':
        return sourceName;
      default:
        return vars[name];
    }
  }

  RuleEnv child({String? baseUrl, int? page, String? ruleName}) => RuleEnv(
        baseUrl: baseUrl ?? this.baseUrl,
        key: key,
        page: page ?? this.page,
        searchPage: searchPage,
        vars: vars,
        sourceName: sourceName,
        ruleName: ruleName ?? this.ruleName,
        variables: variables,
        book: book,
        chapter: chapter,
        source: source,
      );
}

/// 规则节点：同时保留 HTML、JSON 与属性视图，支持跨引擎链式规则。
class RuleNode {
  const RuleNode({
    required this.text,
    this.html,
    this.json,
    this.attrs = const <String, String>{},
    this.url,
    this.ownText,
  });

  final String text;
  final String? html;
  final Object? json;
  final Map<String, String> attrs;
  final String? url;

  /// `@ownText` 语义：仅直接文本子节点的内容（不含后代元素文本）。
  final String? ownText;

  static RuleNode empty() => const RuleNode(text: '');

  factory RuleNode.fromJson(Object? value) {
    if (value is String) return RuleNode(text: value, json: value);
    if (value is num || value is bool) {
      return RuleNode(text: '$value', json: value);
    }
    if (value is Map) {
      final Object? text = value['text'] ?? value['name'] ?? value['title'];
      return RuleNode(
        text: text?.toString() ?? jsonEncode(value),
        json: value,
      );
    }
    if (value is List) {
      return RuleNode(text: jsonEncode(value), json: value);
    }
    return RuleNode(text: '', json: value);
  }

  RuleNode withText(String value) => RuleNode(
        text: value,
        html: html,
        json: json,
        attrs: attrs,
        url: url,
        ownText: ownText,
      );
}
