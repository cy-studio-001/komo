import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../utils/errors.dart';
import 'rule_types.dart';

/// legado ruleXPath 子集求值器；不支持的结构抛出 RuleException。
class XPathEngine {
  const XPathEngine();

  List<RuleNode> select(String expression, RuleNode root, {String? ruleName}) {
    final String source = root.html ?? root.text;
    if (source.trim().isEmpty) return const <RuleNode>[];
    dom.Document doc;
    try {
      doc = html_parser.parse(source);
    } catch (e) {
      throw RuleException('XPath 规则解析失败：DOM 结构无效',
          ruleName: ruleName, detail: '$e', code: 'xpath_invalid');
    }
    final List<_Step> steps = _parse(expression, ruleName);
    if (steps.isEmpty) return const <RuleNode>[];
    final List<_Item> items = _evaluate(doc, steps, ruleName);
    return items.map(_toNode).toList();
  }

  // ---- parsing ----------------------------------------------------------

  List<_Step> _parse(String expression, String? ruleName) {
    final String expr = expression.trim();
    if (expr.isEmpty) return const <_Step>[];
    final List<_RawSeg> raw = _tokenize(expr);
    final List<_Step> steps = <_Step>[];
    for (final _RawSeg seg in raw) {
      steps.add(_parseSegment(seg, ruleName));
    }
    return steps;
  }

  List<_RawSeg> _tokenize(String expr) {
    final List<_RawSeg> out = <_RawSeg>[];
    final StringBuffer buf = StringBuffer();
    int i = 0;
    String sep;
    bool absolute;
    if (expr.startsWith('//')) {
      sep = '//';
      i += 2;
      absolute = true;
    } else if (expr.startsWith('/')) {
      sep = '/';
      i += 1;
      absolute = true;
    } else if (expr.startsWith('.//')) {
      sep = '//';
      i += 3;
      absolute = false;
    } else if (expr.startsWith('./')) {
      sep = '/';
      i += 2;
      absolute = false;
    } else {
      sep = '//';
      absolute = false;
    }
    int depth = 0;
    String? quote;
    for (; i < expr.length; i++) {
      final String c = expr[i];
      if (quote != null) {
        buf.write(c);
        if (c == quote) quote = null;
        continue;
      }
      if (c == "'" || c == '"') {
        quote = c;
        buf.write(c);
        continue;
      }
      if (c == '[' || c == '(') {
        depth++;
        buf.write(c);
        continue;
      }
      if (c == ']' || c == ')') {
        depth--;
        buf.write(c);
        continue;
      }
      if (c == '/' && depth == 0) {
        final String text = buf.toString().trim();
        if (text.isNotEmpty) {
          out.add(_RawSeg(sep, text, absolute && out.isEmpty));
        }
        buf.clear();
        if (i + 1 < expr.length && expr[i + 1] == '/') {
          sep = '//';
          i++;
        } else {
          sep = '/';
        }
        absolute = false;
        continue;
      }
      buf.write(c);
    }
    final String text = buf.toString().trim();
    if (text.isNotEmpty) {
      out.add(_RawSeg(sep, text, absolute && out.isEmpty));
    }
    return out;
  }

  _Step _parseSegment(_RawSeg seg, String? ruleName) {
    final String text = seg.text;
    final List<String> predicates = <String>[];
    String head = text;
    final int firstBracket = _firstTopLevelChar(text, '[');
    if (firstBracket >= 0) {
      head = text.substring(0, firstBracket).trim();
      int i = firstBracket;
      while (i < text.length) {
        if (text[i] != '[') {
          i++;
          continue;
        }
        final int close = _matchingBracket(text, i);
        if (close < 0) {
          throw RuleException('XPath 谓词括号不匹配：$text',
              ruleName: ruleName, code: 'xpath_invalid');
        }
        predicates.add(text.substring(i + 1, close).trim());
        i = close + 1;
      }
    }

    _Axis axis;
    String test;
    if (seg.absolute && seg.sep == '/') {
      axis = _Axis.child;
    } else if (seg.absolute && seg.sep == '//') {
      axis = _Axis.descendant;
    } else if (seg.sep == '//') {
      axis = _Axis.descendant;
    } else {
      axis = _Axis.child;
    }

    final String h = head.trim();
    if (h == '.') {
      axis = _Axis.self;
      test = '';
    } else if (h == '..') {
      axis = _Axis.parent;
      test = '';
    } else if (h.startsWith('@')) {
      axis = _Axis.attribute;
      test = h.substring(1).trim();
    } else if (h.contains('::')) {
      final int pos = h.indexOf('::');
      final String name = h.substring(0, pos).toLowerCase();
      test = h.substring(pos + 2).trim();
      axis = _axisFromName(name) ?? axis;
      if (axis == _Axis.attribute && test.startsWith('@')) {
        test = test.substring(1);
      }
    } else {
      test = h;
    }

    if (test == 'text()') {
      axis = axis == _Axis.attribute ? _Axis.attribute : axis;
    }
    return _Step(axis, test, predicates, seg.absolute);
  }

  static _Axis? _axisFromName(String name) {
    switch (name) {
      case 'child':
        return _Axis.child;
      case 'descendant':
        return _Axis.descendant;
      case 'descendant-or-self':
        return _Axis.descendant;
      case 'self':
        return _Axis.self;
      case 'parent':
        return _Axis.parent;
      case 'ancestor':
      case 'ancestor-or-self':
        return _Axis.ancestor;
      case 'attribute':
        return _Axis.attribute;
      case 'following-sibling':
      case 'preceding-sibling':
        return _Axis.sibling;
      default:
        return null;
    }
  }

  static int _firstTopLevelChar(String text, String ch) {
    int depth = 0;
    String? quote;
    for (int i = 0; i < text.length; i++) {
      final String c = text[i];
      if (quote != null) {
        if (c == quote) quote = null;
        continue;
      }
      if (c == "'" || c == '"') {
        quote = c;
        continue;
      }
      if (c == ch && depth == 0) return i;
      if (c == '(' || c == '[') depth++;
      if (c == ')' || c == ']') depth--;
    }
    return -1;
  }

  static int _matchingBracket(String text, int open) {
    int depth = 0;
    String? quote;
    for (int i = open; i < text.length; i++) {
      final String c = text[i];
      if (quote != null) {
        if (c == quote) quote = null;
        continue;
      }
      if (c == "'" || c == '"') {
        quote = c;
        continue;
      }
      if (c == '[') depth++;
      if (c == ']') {
        depth--;
        if (depth == 0) return i;
      }
    }
    return -1;
  }

  // ---- evaluation -------------------------------------------------------

  List<_Item> _evaluate(dom.Document doc, List<_Step> steps, String? ruleName) {
    List<_Item> current = <_Item>[_Item.element(doc)];
    for (final _Step step in steps) {
      final List<_Item> next = <_Item>[];
      for (final _Item item in current) {
        next.addAll(_applyStep(step, item, ruleName));
      }
      current = next;
      if (current.isEmpty) break;
    }
    return current;
  }

  List<_Item> _applyStep(_Step step, _Item item, String? ruleName) {
    final dom.Node? node = item.node;
    if (node == null) return const <_Item>[];
    List<_Item> candidates = <_Item>[];

    switch (step.axis) {
      case _Axis.self:
        candidates = <_Item>[item];
        break;
      case _Axis.parent:
        final dom.Node? p = node.parent;
        candidates = p == null ? <_Item>[] : <_Item>[_Item.element(p)];
        break;
      case _Axis.ancestor:
        dom.Node? p = node.parent;
        while (p != null) {
          candidates.add(_Item.element(p));
          p = p.parent;
        }
        break;
      case _Axis.child:
        if (step.test == 'text()') {
          for (final dom.Text t in _textChildren(node)) {
            candidates.add(_Item.text(t));
          }
        } else {
          for (final dom.Node c in _childNodes(node)) {
            candidates.add(_Item.element(c));
          }
        }
        break;
      case _Axis.descendant:
        if (step.test == 'text()') {
          candidates = _descendantTexts(node)
              .map((dom.Text t) => _Item.text(t))
              .toList();
        } else {
          candidates = <_Item>[item];
          candidates.addAll(_descendantElements(node)
              .map((dom.Element e) => _Item.element(e)));
        }
        break;
      case _Axis.attribute:
        if (node is dom.Element) {
          if (step.test.isEmpty || step.test == '*') {
            node.attributes.forEach((Object? k, String v) {
              candidates.add(_Item.attribute('$k', v, node));
            });
          } else {
            final String? v = _attr(node, step.test);
            if (v != null) {
              candidates.add(_Item.attribute(step.test, v, node));
            }
          }
        }
        break;
      case _Axis.sibling:
        final dom.Node? p = node.parent;
        if (p != null) {
          for (final dom.Node sib in _childNodes(p)) {
            if (sib == node) continue;
            candidates.add(_Item.element(sib));
          }
        }
        break;
    }

    if (step.axis != _Axis.attribute && step.test.isNotEmpty) {
      candidates = candidates.where((_Item c) {
        final dom.Node? n = c.node;
        if (n == null) return false;
        if (step.test == '*') return n is dom.Element;
        if (step.test == 'text()') return n is dom.Text;
        if (step.test == 'node()') return true;
        return n is dom.Element &&
            (n.localName ?? '').toLowerCase() == step.test.toLowerCase();
      }).toList();
    }

    for (final String pred in step.predicates) {
      final List<_Item> filtered = <_Item>[];
      for (int i = 0; i < candidates.length; i++) {
        if (_matchPredicate(
            pred, candidates[i], i + 1, candidates.length, ruleName)) {
          filtered.add(candidates[i]);
        }
      }
      candidates = filtered;
      if (candidates.isEmpty) break;
    }
    return candidates;
  }

  static List<dom.Node> _childNodes(dom.Node node) {
    if (node is dom.Document) {
      final dom.Element? e = node.documentElement;
      return e == null ? const <dom.Node>[] : <dom.Node>[e];
    }
    return node.nodes.whereType<dom.Element>().toList();
  }

  static List<dom.Element> _descendantElements(dom.Node node) {
    final List<dom.Element> out = <dom.Element>[];
    void walk(dom.Node parent) {
      for (final dom.Node c in parent.nodes) {
        if (c is dom.Element) {
          out.add(c);
          walk(c);
        }
      }
    }

    walk(node);
    return out;
  }

  static List<dom.Text> _textChildren(dom.Node node) =>
      node.nodes.whereType<dom.Text>().toList();

  static List<dom.Text> _descendantTexts(dom.Node node) {
    final List<dom.Text> out = <dom.Text>[];
    void walk(dom.Node parent) {
      for (final dom.Node c in parent.nodes) {
        if (c is dom.Text) {
          out.add(c);
        } else {
          walk(c);
        }
      }
    }

    walk(node);
    return out;
  }

  static String? _attr(dom.Element el, String name) {
    final String? direct = el.attributes[name];
    if (direct != null) return direct;
    for (final Object? k in el.attributes.keys) {
      final String key = '$k';
      if (key.contains(':') && key.split(':').last == name) {
        return el.attributes[k];
      }
    }
    return null;
  }

  // ---- predicates -------------------------------------------------------

  bool _matchPredicate(
      String raw, _Item item, int pos, int size, String? ruleName) {
    String p = raw.trim();
    if (p.isEmpty) return true;
    final List<String> orParts = _splitTopLevel(p, 'or');
    if (orParts.length > 1) {
      return orParts.any(
          (String part) => _matchPredicate(part, item, pos, size, ruleName));
    }
    final List<String> andParts = _splitTopLevel(p, 'and');
    if (andParts.length > 1) {
      return andParts.every(
          (String part) => _matchPredicate(part, item, pos, size, ruleName));
    }
    if (p.startsWith('not(') && p.endsWith(')')) {
      return !_matchPredicate(
          p.substring(4, p.length - 1), item, pos, size, ruleName);
    }

    final MapEntry<String, List<String>>? fn = _parseFunction(p);
    if (fn != null) {
      final List<String> a = fn.value;
      if (a.length < 2) return false;
      final String left = _value(a[0], item, ruleName);
      final String right = _value(a[1], item, ruleName);
      switch (fn.key) {
        case 'contains':
          return left.contains(right);
        case 'starts-with':
          return left.startsWith(right);
        case 'ends-with':
          return left.endsWith(right);
      }
    }

    if (p == 'last()') return pos == size;
    final RegExpMatch? posFn =
        RegExp(r'^position\(\)\s*(>=|<=|!=|=|>|<)\s*(-?\d+)$').firstMatch(p);
    if (posFn != null) {
      final int target = int.parse(posFn.group(2)!);
      switch (posFn.group(1)) {
        case '=':
          return pos == target;
        case '!=':
          return pos != target;
        case '>':
          return pos > target;
        case '<':
          return pos < target;
        case '>=':
          return pos >= target;
        case '<=':
          return pos <= target;
      }
    }
    final RegExpMatch? lastExpr =
        RegExp(r'^last\(\)\s*([+-])\s*(\d+)$').firstMatch(p);
    if (lastExpr != null) {
      final int delta = int.parse(lastExpr.group(2)!);
      return pos == (lastExpr.group(1) == '-' ? size - delta : size + delta);
    }
    final int? index = int.tryParse(p);
    if (index != null) return pos == index;

    for (final String op in <String>['!=', '>=', '<=', '=', '>', '<']) {
      final int idx = _topLevelOperator(p, op);
      if (idx >= 0) {
        final String left = _value(p.substring(0, idx), item, ruleName);
        final String right =
            _value(p.substring(idx + op.length), item, ruleName);
        switch (op) {
          case '=':
            return left == right;
          case '!=':
            return left != right;
          case '>':
            return _compare(left, right) > 0;
          case '<':
            return _compare(left, right) < 0;
          case '>=':
            return _compare(left, right) >= 0;
          case '<=':
            return _compare(left, right) <= 0;
        }
      }
    }

    return _value(p, item, ruleName).isNotEmpty;
  }

  static List<String> _splitTopLevel(String text, String keyword) {
    final List<String> out = <String>[];
    final StringBuffer buf = StringBuffer();
    int depth = 0;
    String? quote;
    int i = 0;
    while (i < text.length) {
      final String c = text[i];
      if (quote != null) {
        buf.write(c);
        if (c == quote) quote = null;
        i++;
        continue;
      }
      if (c == "'" || c == '"') {
        quote = c;
        buf.write(c);
        i++;
        continue;
      }
      if (c == '(' || c == '[') depth++;
      if (c == ')' || c == ']') depth--;
      if (depth == 0 &&
          text.length - i >= keyword.length &&
          text.substring(i, i + keyword.length).toLowerCase() == keyword &&
          (i == 0 || !_isWordChar(text[i - 1])) &&
          (i + keyword.length == text.length ||
              !_isWordChar(text[i + keyword.length]))) {
        out.add(buf.toString());
        buf.clear();
        i += keyword.length;
        continue;
      }
      buf.write(c);
      i++;
    }
    out.add(buf.toString());
    return out.map((String s) => s.trim()).toList();
  }

  static bool _isWordChar(String c) =>
      c.codeUnitAt(0) > 127 ||
      (c.codeUnitAt(0) >= 48 && c.codeUnitAt(0) <= 57) ||
      (c.codeUnitAt(0) >= 65 && c.codeUnitAt(0) <= 90) ||
      (c.codeUnitAt(0) >= 97 && c.codeUnitAt(0) <= 122) ||
      c == '_';

  static int _topLevelOperator(String text, String op) {
    int depth = 0;
    String? quote;
    for (int i = 0; i < text.length; i++) {
      final String c = text[i];
      if (quote != null) {
        if (c == quote) quote = null;
        continue;
      }
      if (c == "'" || c == '"') {
        quote = c;
        continue;
      }
      if (c == '(' || c == '[') depth++;
      if (c == ')' || c == ']') depth--;
      if (depth == 0 && text.startsWith(op, i)) return i;
    }
    return -1;
  }

  static MapEntry<String, List<String>>? _parseFunction(String text) {
    final RegExpMatch? m = RegExp(r'^([a-zA-Z\-]+)\((.*)\)$', dotAll: true)
        .firstMatch(text.trim());
    if (m == null) return null;
    final String name = m.group(1)!.toLowerCase();
    final String args = m.group(2)!.trim();
    if (args.isEmpty)
      return const MapEntry<String, List<String>>('', <String>[]);
    return MapEntry<String, List<String>>(name, _splitArgs(args));
  }

  static List<String> _splitArgs(String text) {
    final List<String> out = <String>[];
    final StringBuffer buf = StringBuffer();
    int depth = 0;
    String? quote;
    for (int i = 0; i < text.length; i++) {
      final String c = text[i];
      if (quote != null) {
        buf.write(c);
        if (c == quote) quote = null;
        continue;
      }
      if (c == "'" || c == '"') {
        quote = c;
        buf.write(c);
        continue;
      }
      if (c == '(' || c == '[') depth++;
      if (c == ')' || c == ']') depth--;
      if (c == ',' && depth == 0) {
        out.add(buf.toString().trim());
        buf.clear();
        continue;
      }
      buf.write(c);
    }
    out.add(buf.toString().trim());
    return out;
  }

  String _value(String expr, _Item item, String? ruleName) {
    String e = expr.trim();
    if (e.isEmpty) return '';
    if ((e.startsWith("'") && e.endsWith("'")) ||
        (e.startsWith('"') && e.endsWith('"'))) {
      return e.substring(1, e.length - 1);
    }
    if (e.startsWith('normalize-space(') && e.endsWith(')')) {
      final String inner = e.substring(16, e.length - 1);
      return _value(inner, item, ruleName)
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
    }
    if (e.startsWith('string(') && e.endsWith(')')) {
      return _value(e.substring(7, e.length - 1), item, ruleName);
    }
    if (e == '.') return item.text;
    if (e == 'text()') return item.text;
    if (e.startsWith('@')) {
      final String name = e.substring(1).trim();
      if (item.attrName != null && (name == '*' || name == item.attrName)) {
        return item.attrValue ?? '';
      }
      final dom.Element? el = item.element;
      return el == null ? '' : _attr(el, name) ?? '';
    }
    if (e.contains('/') || e.contains('::')) {
      final dom.Element? el = item.element;
      if (el == null) return '';
      final dom.Node context = el;
      final List<_Step> steps = _parse(e, ruleName);
      List<_Item> current = <_Item>[_Item.element(context)];
      for (final _Step step in steps) {
        final List<_Item> next = <_Item>[];
        for (final _Item it in current) {
          next.addAll(_applyStep(step, it, ruleName));
        }
        current = next;
        if (current.isEmpty) break;
      }
      return current.map((_Item i) => i.text).join(' ').trim();
    }
    final dom.Element? el = item.element;
    if (el != null && RegExp(r'^[A-Za-z][\w\-]*$').hasMatch(e)) {
      final dom.Element? child;
      try {
        child = el.querySelector(e);
      } on FormatException {
        return e;
      }
      if (child != null) return child.text.trim();
    }
    return e;
  }

  static int _compare(String a, String b) {
    final double? na = double.tryParse(a.trim());
    final double? nb = double.tryParse(b.trim());
    if (na != null && nb != null) return na.compareTo(nb);
    return a.compareTo(b);
  }

  // ---- conversion -------------------------------------------------------

  static RuleNode _toNode(_Item item) {
    if (item.attrName != null) {
      return RuleNode(
        text: (item.attrValue ?? '').trim(),
        attrs: <String, String>{item.attrName!: item.attrValue ?? ''},
      );
    }
    final dom.Node? node = item.node;
    if (node is dom.Text) {
      return RuleNode(text: node.text.trim());
    }
    if (node is dom.Element) {
      final Map<String, String> attrs = <String, String>{};
      node.attributes.forEach((Object? k, String v) {
        final String name = '$k';
        attrs[name.contains(':') ? name.split(':').last : name] = v;
      });
      return RuleNode(
        text: _cleanText(node.text),
        html: node.outerHtml,
        attrs: attrs,
        url: attrs['href'] ?? attrs['src'],
        ownText: _ownText(node),
      );
    }
    return const RuleNode(text: '');
  }

  static String _cleanText(String raw) => raw
      .replaceAll('\u00A0', ' ')
      .replaceAll(RegExp(r'[ \t]+'), ' ')
      .replaceAll(RegExp(r'\n{2,}'), '\n')
      .trim();

  static String _ownText(dom.Element el) {
    final StringBuffer sb = StringBuffer();
    for (final dom.Node node in el.nodes) {
      if (node is dom.Text) sb.write(node.text);
    }
    return sb.toString().trim();
  }
}

class _RawSeg {
  const _RawSeg(this.sep, this.text, this.absolute);

  final String sep;
  final String text;
  final bool absolute;
}

enum _Axis { child, descendant, self, parent, ancestor, attribute, sibling }

class _Step {
  const _Step(this.axis, this.test, this.predicates, this.absolute);

  final _Axis axis;
  final String test;
  final List<String> predicates;
  final bool absolute;
}

class _Item {
  const _Item._(this.node, this.attrName, this.attrValue);

  factory _Item.element(dom.Node node) => _Item._(node, null, null);
  factory _Item.text(dom.Text node) => _Item._(node, null, null);
  factory _Item.attribute(String name, String value, dom.Element owner) =>
      _Item._(owner, name, value);

  final dom.Node? node;
  final String? attrName;
  final String? attrValue;

  dom.Element? get element => node is dom.Element ? node as dom.Element : null;

  String get text {
    if (attrValue != null) return attrValue!;
    if (node is dom.Text) return (node as dom.Text).text.trim();
    if (node is dom.Element) return (node as dom.Element).text.trim();
    return '';
  }
}
