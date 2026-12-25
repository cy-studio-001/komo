import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../utils/errors.dart';
import 'rule_types.dart';

/// CSS 选择器引擎：html + csslib，并为 csslib 未实现的 of-type 伪类提供回退求值。
class CssEngine {
  const CssEngine();

  /// DOM 解析缓存：按 HTML 原文命中，仅缓存小文档。
  static final Map<String, dom.Document> _docCache = <String, dom.Document>{};
  static const int _cacheLimit = 4;
  static const int _cacheMaxChars = 1024 * 1024;

  List<RuleNode> select(String selector, RuleNode root, {String? ruleName}) {
    final String source = root.html ?? root.text;
    if (source.trim().isEmpty) return const <RuleNode>[];
    dom.Document doc;
    try {
      doc = _documentFor(source);
    } catch (e) {
      throw RuleException(
        'CSS 规则解析失败：DOM 结构无效',
        ruleName: ruleName,
        detail: '$e',
      );
    }
    List<dom.Element> elements;
    try {
      elements = doc.querySelectorAll(selector);
    } on UnimplementedError catch (e) {
      elements = _selectFallback(selector, doc, ruleName: ruleName, cause: e);
    } catch (e) {
      elements = _selectFallback(selector, doc, ruleName: ruleName, cause: e);
    }
    return elements.map(_toNode).toList();
  }

  // ---- fallback evaluator ------------------------------------------------

  static List<dom.Element> _selectFallback(
    String selector,
    dom.Document doc, {
    String? ruleName,
    Object? cause,
  }) {
    final List<dom.Element> out = <dom.Element>[];
    final Set<dom.Element> seen = <dom.Element>{};
    for (final String group in _splitTopLevel(selector, ',')) {
      final String trimmed = group.trim();
      if (trimmed.isEmpty) continue;
      final List<dom.Element> found;
      try {
        found = _evalGroup(trimmed, doc);
      } catch (e) {
        throw RuleException(
          'CSS 选择器无法解析：$selector',
          ruleName: ruleName,
          detail: '$e',
          code: 'css_invalid',
        );
      }
      for (final dom.Element el in found) {
        if (seen.add(el)) out.add(el);
      }
    }
    if (out.isEmpty && cause is UnimplementedError) {
      throw RuleException(
        'CSS 选择器包含不支持的伪类：$selector',
        ruleName: ruleName,
        detail: '$cause',
        code: 'css_unsupported',
      );
    }
    return out;
  }

  static List<dom.Element> _evalGroup(String group, dom.Document doc) {
    final List<_Segment> segments = _segment(group);
    if (segments.isEmpty) return const <dom.Element>[];
    List<dom.Element> ctx = <dom.Element>[];
    final dom.Element? rootEl = doc.documentElement;
    if (rootEl != null) ctx.add(rootEl);
    for (int i = 0; i < segments.length; i++) {
      final _Segment seg = segments[i];
      final bool childOnly = seg.combinator == _Combinator.child;
      final List<dom.Element> next = <dom.Element>[];
      if (i == 0 && ctx.isEmpty) {
        next.addAll(
            _query(doc as dom.Node, seg, childOnly: false, origin: null));
      } else {
        for (final dom.Element base in ctx) {
          next.addAll(_query(base, seg, childOnly: childOnly, origin: base));
        }
      }
      ctx = next;
      if (ctx.isEmpty) break;
    }
    return ctx;
  }

  static List<dom.Element> _query(
    dom.Node scope,
    _Segment seg, {
    required bool childOnly,
    dom.Element? origin,
  }) {
    final _Compound compound = _parseCompound(seg.text);
    final String base = compound.base.isEmpty ? '*' : compound.base;

    final Set<dom.Element> candidates = <dom.Element>{};
    if (childOnly && origin != null) {
      for (final dom.Element child in origin.children) {
        if (_matches(child, base)) candidates.add(child);
      }
    } else if (scope is dom.Document) {
      candidates.addAll(scope.querySelectorAll(base));
    } else if (scope is dom.Element) {
      if (base == '*') {
        candidates.addAll(scope.querySelectorAll('*'));
      } else {
        candidates.addAll(scope.querySelectorAll(base));
      }
    } else if (scope is dom.DocumentFragment) {
      candidates.addAll(scope.querySelectorAll(base));
    }

    if (compound.pseudos.isEmpty) return candidates.toList();

    final List<dom.Element> filtered = <dom.Element>[];
    for (final dom.Element el in candidates) {
      bool ok = true;
      for (final _TypePseudo p in compound.pseudos) {
        if (!_typePseudoMatches(el, p)) {
          ok = false;
          break;
        }
      }
      if (ok) filtered.add(el);
    }
    return filtered;
  }

  static bool _matches(dom.Element el, String base) {
    if (base == '*') return true;
    final dom.Element? parent = el.parent;
    if (parent == null) return false;
    try {
      return parent.querySelectorAll(base).contains(el);
    } catch (_) {
      return false;
    }
  }

  static _Compound _parseCompound(String text) {
    final StringBuffer base = StringBuffer();
    final List<_TypePseudo> pseudos = <_TypePseudo>[];
    int i = 0;
    while (i < text.length) {
      if (text[i] != ':') {
        base.write(text[i]);
        i++;
        continue;
      }
      final String rest = text.substring(i);
      final RegExpMatch? nth =
          RegExp(r'^:nth-of-type\(\s*([^)]*)\s*\)', caseSensitive: false)
              .firstMatch(rest);
      if (nth != null) {
        pseudos.add(_TypePseudo.nth(nth.group(1)!.trim()));
        i += nth.group(0)!.length;
        continue;
      }
      if (rest.toLowerCase().startsWith(':first-of-type')) {
        pseudos.add(const _TypePseudo.first());
        i += ':first-of-type'.length;
        continue;
      }
      if (rest.toLowerCase().startsWith(':last-of-type')) {
        pseudos.add(const _TypePseudo.last());
        i += ':last-of-type'.length;
        continue;
      }
      base.write(text[i]);
      i++;
    }
    return _Compound(base.toString().trim(), pseudos);
  }

  static bool _typePseudoMatches(dom.Element el, _TypePseudo pseudo) {
    final int index = _typeIndex(el, fromEnd: false);
    switch (pseudo.kind) {
      case _TypePseudoKind.nth:
        return _nthMatches(index, pseudo.expression!);
      case _TypePseudoKind.first:
        return index == 1;
      case _TypePseudoKind.last:
        return _typeIndex(el, fromEnd: true) == 1;
    }
  }

  static int _typeIndex(dom.Element el, {required bool fromEnd}) {
    final dom.Node? parent = el.parent;
    if (parent == null) return 1;
    final List<dom.Element> same = <dom.Element>[];
    for (final dom.Node node in parent.nodes) {
      if (node is dom.Element && node.localName == el.localName) {
        same.add(node);
      }
    }
    final int idx = same.indexOf(el);
    if (idx < 0) return 1;
    return fromEnd ? same.length - idx : idx + 1;
  }

  static bool _nthMatches(int index, String expression) {
    final String e = expression.replaceAll(' ', '').toLowerCase();
    if (e == 'odd') return index.isOdd;
    if (e == 'even') return index.isEven;
    final RegExpMatch? m = RegExp(r'^([+-]?\d*)n([+-]\d+)?$').firstMatch(e);
    if (m != null) {
      final String aRaw = m.group(1) ?? '';
      final int a = aRaw.isEmpty || aRaw == '+'
          ? 1
          : (aRaw == '-' ? -1 : int.parse(aRaw));
      final int b = m.group(2) == null ? 0 : int.parse(m.group(2)!);
      if (a == 0) return index == b;
      final int diff = index - b;
      return diff % a == 0 && diff ~/ a >= 0;
    }
    final int? exact = int.tryParse(e);
    return exact != null && index == exact;
  }

  static List<_Segment> _segment(String group) {
    final List<_Segment> out = <_Segment>[];
    final StringBuffer buf = StringBuffer();
    int depth = 0;
    _Combinator pending = _Combinator.descendant;
    bool first = true;
    void flush() {
      final String text = buf.toString().trim();
      buf.clear();
      if (text.isEmpty) return;
      out.add(_Segment(text, first ? _Combinator.descendant : pending));
      first = false;
      pending = _Combinator.descendant;
    }

    for (int i = 0; i < group.length; i++) {
      final String ch = group[i];
      if (ch == '(' || ch == '[') depth++;
      if (ch == ')' || ch == ']') depth--;
      if (depth == 0 && ch == '>') {
        flush();
        pending = _Combinator.child;
        while (i + 1 < group.length && group[i + 1].trim().isEmpty) {
          i++;
        }
        continue;
      }
      if (depth == 0 && ch.trim().isEmpty) {
        flush();
        while (i + 1 < group.length && group[i + 1].trim().isEmpty) {
          i++;
        }
        continue;
      }
      buf.write(ch);
    }
    flush();
    return out;
  }

  static List<String> _splitTopLevel(String input, String separator) {
    final List<String> out = <String>[];
    final StringBuffer buf = StringBuffer();
    int depth = 0;
    String? quote;
    for (int i = 0; i < input.length; i++) {
      final String ch = input[i];
      if (quote != null) {
        buf.write(ch);
        if (ch == quote) quote = null;
        continue;
      }
      if (ch == '"' || ch == "'") {
        quote = ch;
        buf.write(ch);
        continue;
      }
      if (ch == '(' || ch == '[') depth++;
      if (ch == ')' || ch == ']') depth--;
      if (depth == 0 && ch == separator) {
        out.add(buf.toString());
        buf.clear();
        continue;
      }
      buf.write(ch);
    }
    out.add(buf.toString());
    return out;
  }

  static dom.Document _documentFor(String source) {
    final dom.Document? cached = _docCache[source];
    if (cached != null) return cached;
    final dom.Document doc = html_parser.parse(source);
    if (source.length <= _cacheMaxChars) {
      if (_docCache.length >= _cacheLimit) {
        _docCache.remove(_docCache.keys.first);
      }
      _docCache[source] = doc;
    }
    return doc;
  }

  RuleNode _toNode(dom.Element el) {
    final Map<String, String> attrs = <String, String>{};
    el.attributes.forEach((Object? key, String value) {
      final String name = '$key';
      attrs[name.contains(':') ? name.split(':').last : name] = value;
    });
    return RuleNode(
      text: _textOf(el),
      html: el.outerHtml,
      attrs: attrs,
      url: attrs['href'] ?? attrs['src'],
      ownText: ownText(el),
    );
  }

  String _textOf(dom.Element el) {
    final String raw = el.text;
    return raw
        .replaceAll('\u00A0', ' ')
        .replaceAll(RegExp(r'[ \t]+'), ' ')
        .replaceAll(RegExp(r'\n{2,}'), '\n')
        .trim();
  }

  /// `@ownText`：仅直接文本子节点。
  static String ownText(dom.Element el) {
    final StringBuffer sb = StringBuffer();
    for (final dom.Node node in el.nodes) {
      if (node is dom.Text) sb.write(node.text);
    }
    return sb.toString().trim();
  }
}

enum _Combinator { descendant, child }

class _Segment {
  const _Segment(this.text, this.combinator);
  final String text;
  final _Combinator combinator;
}

class _Compound {
  const _Compound(this.base, this.pseudos);
  final String base;
  final List<_TypePseudo> pseudos;
}

enum _TypePseudoKind { nth, first, last }

class _TypePseudo {
  const _TypePseudo.nth(this.expression) : kind = _TypePseudoKind.nth;
  const _TypePseudo.first()
      : kind = _TypePseudoKind.first,
        expression = null;
  const _TypePseudo.last()
      : kind = _TypePseudoKind.last,
        expression = null;

  final _TypePseudoKind kind;
  final String? expression;
}
