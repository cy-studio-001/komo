import 'rule_types.dart';

/// 单条 legado 规则表达式的解析结果。
class RuleSpec {
  RuleSpec({
    required this.engine,
    required this.selector,
    this.attribute,
    this.index,
    this.explicit = false,
    this.replacement,
    this.removePattern,
    this.jsScript,
    this.preJsExpression,
  });

  final RuleEngine engine;
  final String selector;
  final String? attribute;
  final int? index;

  final bool explicit;

  final String? removePattern;
  final String? replacement;
  final String? jsScript;

  /// 当规则写成 `选择器 + <js>` 时保存选择器部分；脚本对它的结果做后处理。
  final String? preJsExpression;
}

abstract final class RuleSyntax {
  static const Set<String> _attributes = <String>{
    'text',
    'href',
    'src',
    'html',
    'content',
    'ownText',
    'url',
    'value',
    'title',
    'alt',
  };

  /// 在顶层按 `||` / `&&` 切分，忽略括号与引号内的分隔符。
  static List<String> splitTopLevel(String input, String separator) {
    final List<String> out = <String>[];
    final StringBuffer current = StringBuffer();
    int depth = 0;
    bool inQuote = false;
    String? quote;
    bool inReplace = false;
    for (int i = 0; i < input.length; i++) {
      final String ch = input[i];
      if (inQuote) {
        if (ch == quote) inQuote = false;
        current.write(ch);
        continue;
      }
      if (inReplace) {
        current.write(ch);
        if (ch == '#' && i + 1 < input.length && input[i + 1] == '#') {
          current.write('#');
          i++;
          inReplace = false;
        }
        continue;
      }
      if (ch == '"' || ch == "'") {
        inQuote = true;
        quote = ch;
        current.write(ch);
        continue;
      }
      if (ch == '#' && i + 1 < input.length && input[i + 1] == '#') {
        inReplace = true;
        current.write('##');
        i++;
        continue;
      }
      if (ch == '[' || ch == '(' || ch == '{') depth++;
      if (ch == ']' || ch == ')' || ch == '}') depth--;
      if (depth == 0 && input.startsWith(separator, i)) {
        out.add(current.toString());
        current.clear();
        i += separator.length - 1;
        continue;
      }
      current.write(ch);
    }
    out.add(current.toString());
    return out
        .map((String s) => s.trim())
        .where((String s) => s.isNotEmpty)
        .toList();
  }

  static RuleSpec parse(String raw) {
    String expression = raw.trim();

    RuleEngine? engine;
    bool explicit = false;
    for (final MapEntry<String, RuleEngine> entry in <String, RuleEngine>{
      '@css:': RuleEngine.css,
      '@json:': RuleEngine.json,
      '@jsonpath:': RuleEngine.json,
      '@xpath:': RuleEngine.xpath,
      '@js:': RuleEngine.js,
      '@regex:': RuleEngine.regex,
      '@text:': RuleEngine.text,
    }.entries) {
      if (expression.toLowerCase().startsWith(entry.key)) {
        engine = entry.value;
        explicit = true;
        expression = expression.substring(entry.key.length).trim();
        break;
      }
    }

    String? js;
    String? preJsExpression;
    final RegExp jsBlock = RegExp(r'<js>([\s\S]*?)</js>', caseSensitive: false);
    final RegExpMatch? jsMatch = jsBlock.firstMatch(expression);
    if (jsMatch != null) {
      js = jsMatch.group(1);
      final String remaining = expression.replaceAll(jsBlock, '').trim();
      if (remaining.isNotEmpty) {
        preJsExpression = remaining;
        engine ??= detectEngine(remaining);
        expression = remaining;
      } else {
        engine ??= RuleEngine.js;
        expression = '';
      }
    }

    String? removePattern;
    String? replacement;
    final RegExp replacePattern = RegExp(r'##(.*?)##(.*?)##', dotAll: true);
    final RegExpMatch? replaceMatch = replacePattern.firstMatch(expression);
    if (replaceMatch != null) {
      removePattern = replaceMatch.group(1);
      replacement = replaceMatch.group(2);
      expression = expression.replaceFirst(replacePattern, '').trim();
    } else {
      final RegExp removeOnly = RegExp(r'##(.*?)##$', dotAll: true);
      final RegExpMatch? removeMatch = removeOnly.firstMatch(expression);
      if (removeMatch != null) {
        removePattern = removeMatch.group(1);
        expression = expression.replaceFirst(removeOnly, '').trim();
      }
    }

    String? attribute;
    int? index;
    final int at = _lastTopLevelAt(expression);
    if (at >= 0) {
      String tail = expression.substring(at + 1).trim();
      final int hash = tail.indexOf('#');
      if (hash > 0) tail = tail.substring(0, hash).trim();
      if (_attributes.contains(tail) ||
          tail.startsWith('data-') ||
          tail.startsWith('aria-')) {
        attribute = tail;
        expression = expression.substring(0, at).trim();
      } else if (_isTagSelector(tail)) {
        expression = '${expression.substring(0, at).trim()} $tail';
      }
    }

    final RegExp trailingIndex = RegExp(r'(?:\.|\[)(-?\d+)\]?$');
    final RegExpMatch? indexMatch = trailingIndex.firstMatch(expression);
    if (indexMatch != null) {
      final String candidate = indexMatch.group(1)!;
      final int cut = expression.length - indexMatch.group(0)!.length;
      final bool followsSelector =
          cut > 0 && !RegExp(r'\d').hasMatch(expression[cut - 1]);
      if (followsSelector) {
        index = int.tryParse(candidate);
        expression = expression.substring(0, cut);
      }
    }

    String selector = expression;
    if (engine == null) {
      engine = detectEngine(expression);
      if (engine == RuleEngine.css) {
        selector = normalizeLegadoCss(expression);
      }
    } else if (engine == RuleEngine.css) {
      selector = normalizeLegadoCss(expression);
    }

    return RuleSpec(
      engine: engine,
      selector: selector,
      attribute: attribute,
      index: index,
      explicit: explicit,
      removePattern: removePattern,
      replacement: replacement,
      jsScript: js,
      preJsExpression: preJsExpression,
    );
  }

  /// 常见的 HTML 标签名：单标签规则（`a`、`div`、`li`…）是选择器，不是文本。
  static const Set<String> _htmlTags = <String>{
    'a',
    'abbr',
    'article',
    'aside',
    'b',
    'blockquote',
    'body',
    'br',
    'button',
    'caption',
    'dd',
    'div',
    'dl',
    'dt',
    'em',
    'font',
    'footer',
    'form',
    'h1',
    'h2',
    'h3',
    'h4',
    'h5',
    'h6',
    'head',
    'header',
    'hr',
    'html',
    'i',
    'img',
    'input',
    'label',
    'li',
    'main',
    'meta',
    'nav',
    'ol',
    'option',
    'p',
    'pre',
    'script',
    'section',
    'select',
    'small',
    'span',
    'strong',
    'table',
    'tbody',
    'td',
    'textarea',
    'tfoot',
    'th',
    'thead',
    'title',
    'tr',
    'u',
    'ul',
    'center',
  };

  /// 按规则写法推断引擎：结果确定且可记录。
  static RuleEngine detectEngine(String expression) {
    final String e = expression.trim();
    if (e.isEmpty) return RuleEngine.text;
    final String lower = e.toLowerCase();
    if (lower.startsWith('@css:')) return RuleEngine.css;
    if (lower.startsWith('@json:')) return RuleEngine.json;
    if (lower.startsWith('@jsonpath:')) return RuleEngine.json;
    if (lower.startsWith('@xpath:')) return RuleEngine.xpath;
    if (lower.startsWith('@js:')) return RuleEngine.js;
    if (lower.startsWith('@regex:')) return RuleEngine.regex;
    if (lower.startsWith('@text:')) return RuleEngine.text;
    if (e.startsWith('<js>')) return RuleEngine.js;
    if (RegExp(r'^\$[\.\[]').hasMatch(e) || e == r'$') return RuleEngine.json;
    if (e.startsWith(r'$..')) return RuleEngine.json;
    if (e.startsWith('//') || e.startsWith('/html') || e.startsWith('/body')) {
      return RuleEngine.xpath;
    }
    if (RegExp(r'^(class|id|tag|text|children)\.').hasMatch(e)) {
      return RuleEngine.css;
    }
    if (RegExp(r'^[.#\w\-\*\[:>]').hasMatch(e) &&
        (e.contains('.') ||
            e.contains('#') ||
            e.contains('>') ||
            e.contains('[') ||
            e.contains(':') ||
            RegExp(r'^[a-zA-Z][\w-]*$').hasMatch(e))) {
      if (RegExp(r'^[a-zA-Z][\w-]*$').hasMatch(e)) {
        if (_htmlTags.contains(e.toLowerCase())) return RuleEngine.css;
        return RuleEngine.text;
      }
      return RuleEngine.css;
    }
    if (RegExp(r'[\\^$*+?()|\[\]{}]').hasMatch(e)) return RuleEngine.regex;
    return RuleEngine.text;
  }

  /// 将 legado 的点号选择器写法转换为标准 CSS。
  static String normalizeLegadoCss(String selector) {
    String s = selector.trim();
    final RegExpMatch? m =
        RegExp(r'^(class|id|tag|text|children)\.(.+)$').firstMatch(s);
    if (m != null) {
      final String kind = m.group(1)!;
      final String rest = m.group(2)!;
      switch (kind) {
        case 'class':
          s = rest
              .split(RegExp(r'\s+'))
              .map((String token) =>
                  token.split('.').map((String part) => '.$part').join())
              .join();
          break;
        case 'id':
          s = '#$rest';
          break;
        case 'tag':
          s = rest;
          break;
        default:
          s = rest;
      }
    }
    return s.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static bool _isTagSelector(String tail) {
    final String first =
        tail.split(RegExp(r'[.\[:\s#]')).first.toLowerCase().trim();
    return first.isNotEmpty && _htmlTags.contains(first);
  }

  static int _lastTopLevelAt(String expression) {
    int depth = 0;
    for (int i = expression.length - 1; i >= 0; i--) {
      final String ch = expression[i];
      if (ch == ']' || ch == ')' || ch == '}') depth++;
      if (ch == '[' || ch == '(' || ch == '{') depth--;
      if (ch == '@' && depth == 0) return i;
    }
    return -1;
  }
}
