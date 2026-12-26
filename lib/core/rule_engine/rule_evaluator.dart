import '../js_runtime/js_sandbox.dart';
import '../utils/errors.dart';
import '../utils/logger.dart';
import 'css_engine.dart';
import 'jsonpath_engine.dart';
import 'regex_isolate.dart';
import 'rule_syntax.dart';
import 'rule_types.dart';
import 'xpath_engine.dart';

/// 将 legado 规则表达式分派到对应引擎；不支持的结构抛出 RuleException。
class RuleEvaluator {
  RuleEvaluator({JsSandbox? js, Duration? regexTimeout})
      : _js = js,
        _regexTimeout = regexTimeout ?? kRegexTimeout;

  final JsSandbox? _js;
  final Duration _regexTimeout;
  static const CssEngine _css = CssEngine();
  static const JsonPathEngine _json = JsonPathEngine();
  static const XPathEngine _xpath = XPathEngine();

  /// 对 [root] 求值 [rule]，支持 ||、&&、##replace##、{{var}} 与 @attr。
  Future<List<RuleNode>> select(
    String? rule,
    RuleNode root,
    RuleEnv env,
  ) async {
    if (rule == null || rule.trim().isEmpty) {
      return <RuleNode>[root];
    }
    final String expanded = expandTemplate(rule, env);
    final List<String> orParts = RuleSyntax.splitTopLevel(expanded, '||');
    if (orParts.length > 1) {
      for (final String part in orParts) {
        final List<RuleNode> result = await select(part, root, env);
        if (_hasContent(result)) return result;
      }
      return const <RuleNode>[];
    }
    final List<String> andParts = RuleSyntax.splitTopLevel(expanded, '&&');
    if (andParts.length > 1) {
      List<RuleNode> current = <RuleNode>[root];
      for (final String part in andParts) {
        final List<RuleNode> next = <RuleNode>[];
        for (final RuleNode node in current) {
          next.addAll(await select(part, node, env));
        }
        current = next;
        if (current.isEmpty) break;
      }
      return current;
    }
    return _evaluateSingle(expanded, root, env);
  }

  Future<String?> text(String? rule, RuleNode root, RuleEnv env) async {
    final List<RuleNode> nodes = await select(rule, root, env);
    if (nodes.isEmpty) return null;
    final String value = nodes.first.text.trim();
    return value.isEmpty ? null : value;
  }

  Future<List<String>> strings(String? rule, RuleNode root, RuleEnv env) async {
    final List<RuleNode> nodes = await select(rule, root, env);
    return nodes
        .map((RuleNode n) => n.text.trim())
        .where((String s) => s.isNotEmpty)
        .toList();
  }

  Future<List<RuleNode>> _evaluateSingle(
    String rule,
    RuleNode root,
    RuleEnv env,
  ) async {
    final RuleSpec spec = RuleSyntax.parse(rule);

    if (spec.preJsExpression != null && spec.jsScript != null) {
      final List<RuleNode> base = await select(
        spec.preJsExpression!,
        root,
        env.child(ruleName: env.ruleName),
      );
      final List<RuleNode> patched = <RuleNode>[];
      for (final RuleNode node in base) {
        patched.addAll(await _runJs(spec.jsScript!, node, env));
      }
      return patched;
    }

    List<RuleNode> nodes;

    switch (spec.engine) {
      case RuleEngine.css:
        nodes = _css.select(spec.selector, root, ruleName: env.ruleName);
      case RuleEngine.json:
        final Object? decoded = root.json ??
            JsonPathEngine.decode(root.text, ruleName: env.ruleName);
        final List<Object?> values =
            _json.query(spec.selector, decoded, ruleName: env.ruleName);
        nodes = <RuleNode>[];
        for (final Object? value in values) {
          if (value is List) {
            nodes.addAll(value.map(RuleNode.fromJson));
          } else {
            nodes.add(RuleNode.fromJson(value));
          }
        }
      case RuleEngine.regex:
        nodes = await _regex(spec.selector, root.text, env.ruleName);
      case RuleEngine.xpath:
        nodes = _xpath.select(spec.selector, root, ruleName: env.ruleName);
        break;
      case RuleEngine.js:
        nodes = await _runJs(spec.jsScript ?? spec.selector, root, env);
      case RuleEngine.text:
        nodes = _literal(spec.selector, root);
    }

    if (spec.attribute != null) {
      nodes = nodes
          .map((RuleNode n) => _applyAttribute(n, spec.attribute!, env))
          .toList();
    }

    if (spec.removePattern != null && nodes.isNotEmpty) {
      final List<String> inputs =
          nodes.map((RuleNode n) => n.text).toList(growable: false);
      List<String> replaced;
      try {
        replaced = await regexReplaceManyInIsolate(
          spec.removePattern!,
          inputs,
          spec.replacement,
          timeout: _regexTimeout,
        );
      } on RegexPatternException {
        replaced = inputs;
      } on RegexTimeoutException {
        throw RuleException('正则匹配超时', ruleName: env.ruleName);
      }
      nodes = <RuleNode>[
        for (int i = 0; i < nodes.length; i++)
          nodes[i].withText(replaced[i]),
      ];
    }

    if (spec.index != null) {
      final int i = spec.index!;
      if (nodes.isEmpty) return const <RuleNode>[];
      final int real = i < 0 ? nodes.length + i : i;
      if (real < 0 || real >= nodes.length) return const <RuleNode>[];
      return <RuleNode>[nodes[real]];
    }
    return nodes;
  }

  RuleNode _applyAttribute(RuleNode node, String attribute, RuleEnv env) {
    switch (attribute) {
      case 'text':
        return node;
      case 'content':
        final String? content = node.attrs['content'];
        return content == null ? node : node.withText(content);
      case 'ownText':
        return node.ownText == null ? node : node.withText(node.ownText!);
      case 'html':
        return node.html == null ? node : node.withText(node.html!);
      case 'href':
      case 'src':
      case 'url':
      case 'value':
        final String? raw = node.attrs[attribute] ??
            (attribute == 'url' ? node.url : null) ??
            (node.json is String ? node.text : null);
        if (raw == null) return const RuleNode(text: '');
        return node.withText(resolveUrl(env.baseUrl, raw));
      case 'title':
      case 'alt':
        return node.withText(node.attrs[attribute] ?? '');
      default:
        final String? raw = node.attrs[attribute];
        return node.withText(raw ?? '');
    }
  }

  Future<List<RuleNode>> _regex(
      String pattern, String input, String? ruleName) async {
    if (input.isEmpty) return const <RuleNode>[];
    final List<String?>? groups;
    try {
      groups = await regexFirstMatchInIsolate(
        pattern,
        input,
        timeout: _regexTimeout,
      );
    } on RegexPatternException catch (e) {
      throw RuleException('正则表达式无效：$pattern',
          ruleName: ruleName, detail: e.message);
    } on RegexTimeoutException {
      throw RuleException('正则匹配超时', ruleName: ruleName);
    }
    if (groups == null || groups.isEmpty) return const <RuleNode>[];
    final List<RuleNode> captured = <RuleNode>[];
    for (int i = 1; i < groups.length; i++) {
      final String? g = groups[i];
      if (g != null && g.isNotEmpty) captured.add(RuleNode(text: g.trim()));
    }
    if (captured.isNotEmpty) return captured;
    return <RuleNode>[RuleNode(text: groups.first ?? '')];
  }

  List<RuleNode> _literal(String literal, RuleNode root) {
    final String input = root.text;
    if (input.isEmpty) return const <RuleNode>[];
    if (input.contains(literal)) return <RuleNode>[root];
    return const <RuleNode>[];
  }

  Future<List<RuleNode>> _runJs(
      String script, RuleNode root, RuleEnv env) async {
    final JsSandbox? js = _js;
    if (js == null) {
      throw RuleException(
        'JS 引擎未初始化，无法执行脚本规则',
        ruleName: env.ruleName,
        code: 'js_unavailable',
      );
    }
    final Object? result = await js.evaluate(
      script: script,
      bindings: <String, Object?>{
        'result': root.json ?? root.text,
        'baseUrl': env.baseUrl,
        'key': env.key,
        'page': env.page,
        'searchPage': env.searchPage,
        if (env.book != null) 'book': env.book,
        if (env.chapter != null) 'chapter': env.chapter,
        if (env.source != null) 'source': env.source,
        ...env.vars,
      },
      variables: env.variables,
      timeout: const Duration(seconds: 5),
    );
    if (result == null) return const <RuleNode>[];
    if (result is List) {
      return result
          .map((Object? e) => RuleNode.fromJson(e))
          .where((RuleNode n) => n.text.isNotEmpty)
          .toList();
    }
    final RuleNode node = RuleNode.fromJson(result);
    return node.text.isEmpty ? const <RuleNode>[] : <RuleNode>[node];
  }

  /// 替换 `{{key}}`、`{{page}}`、`{{baseUrl}}` 变量。
  static String expandTemplate(String input, RuleEnv env) {
    return input.replaceAllMapped(RegExp(r'\{\{\s*([\w.]+)\s*\}\}'), (Match m) {
      final String? value = env.resolve(m.group(1)!);
      if (value == null) {
        log.d('rule', '模板变量未解析：${m.group(0)}');
      }
      return value ?? m.group(0)!;
    });
  }

  /// 将相对地址基于页面 URL 解析；非法输入回退原文本。
  static String resolveUrl(String baseUrl, String href) {
    final String trimmed = href.trim();
    if (trimmed.isEmpty) return '';
    final Uri? base = Uri.tryParse(baseUrl);
    if (base == null) return trimmed;
    try {
      final Uri? target = Uri.tryParse(trimmed);
      if (target != null && target.hasScheme) return trimmed;
      if (trimmed.startsWith('//')) {
        return '${base.scheme}:$trimmed';
      }
      return base.resolve(trimmed).toString();
    } on FormatException {
      return trimmed;
    }
  }

  bool _hasContent(List<RuleNode> nodes) =>
      nodes.any((RuleNode n) => n.text.trim().isNotEmpty || n.json != null);
}
