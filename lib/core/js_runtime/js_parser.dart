/// 紧凑的 JavaScript ES5 子集解释器；不支持 class/async/生成器/解构/Proxy 等语法。
library;

import 'dart:math' as math;

class JsException implements Exception {
  JsException(this.message, {this.stack});
  final String message;
  final String? stack;
  @override
  String toString() => 'JsException: $message';
}

class JsBudgetExceeded implements Exception {
  const JsBudgetExceeded();
  @override
  String toString() => 'JS 执行超出指令预算';
}

// ---------------------------------------------------------------------------
// 词法
// ---------------------------------------------------------------------------

enum TokKind { num, str, name, keyword, punct, regex, eof }

class Token {
  Token(this.kind, this.value, this.pos, {this.regexFlags = ''});
  final TokKind kind;
  final String value;
  final int pos;
  final String regexFlags;
  @override
  String toString() => '${kind.name}($value)';
}

class Lexer {
  Lexer(this.src);
  final String src;
  int i = 0;
  final List<Token> out = <Token>[];
  Token? prev;

  static const Set<String> keywords = <String>{
    'var',
    'let',
    'const',
    'function',
    'return',
    'if',
    'else',
    'for',
    'while',
    'do',
    'break',
    'continue',
    'new',
    'typeof',
    'instanceof',
    'in',
    'of',
    'true',
    'false',
    'null',
    'undefined',
    'this',
    'try',
    'catch',
    'finally',
    'throw',
    'delete',
    'void',
    'switch',
    'case',
    'default',
    'class',
    'extends',
    'super',
    'async',
    'await',
    'yield',
    'export',
    'import',
  };

  List<Token> tokenize() {
    while (i < src.length) {
      final String c = src[i];
      if (c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\uFEFF') {
        i++;
        continue;
      }
      if (c == '/' && _peek(1) == '/') {
        while (i < src.length && src[i] != '\n') {
          i++;
        }
        continue;
      }
      if (c == '/' && _peek(1) == '*') {
        i += 2;
        while (i < src.length && !(src[i] == '*' && _peek(1) == '/')) {
          i++;
        }
        i += 2;
        continue;
      }
      if (c == '/' && _regexAllowed()) {
        _readRegex();
        continue;
      }
      if (_isDigit(c) || (c == '.' && _isDigit(_peek(1)))) {
        _readNumber();
        continue;
      }
      if (c == '"' || c == "'") {
        _readString(c);
        continue;
      }
      if (c == '`') {
        _readTemplate();
        continue;
      }
      if (_isIdentStart(c)) {
        _readName();
        continue;
      }
      _readPunct();
    }
    out.add(Token(TokKind.eof, '', i));
    return out;
  }

  String _peek(int n) => i + n < src.length ? src[i + n] : '';

  bool _isDigit(String c) => c.codeUnitAt(0) >= 48 && c.codeUnitAt(0) <= 57;
  bool _isIdentStart(String c) {
    final int code = c.codeUnitAt(0);
    return (code >= 65 && code <= 90) ||
        (code >= 97 && code <= 122) ||
        c == '_' ||
        c == r'$' ||
        code > 127;
  }

  bool _isIdentPart(String c) => _isIdentStart(c) || _isDigit(c);

  void _readNumber() {
    final int start = i;
    if (src[i] == '0' && (_peek(1) == 'x' || _peek(1) == 'X')) {
      i += 2;
      while (i < src.length && RegExp(r'[0-9a-fA-F]').hasMatch(src[i])) {
        i++;
      }
      out.add(Token(TokKind.num, src.substring(start, i), start));
      return;
    }
    while (i < src.length && (_isDigit(src[i]) || src[i] == '.')) {
      i++;
    }
    if (i < src.length && (src[i] == 'e' || src[i] == 'E')) {
      i++;
      if (i < src.length && (src[i] == '+' || src[i] == '-')) i++;
      while (i < src.length && _isDigit(src[i])) {
        i++;
      }
    }
    out.add(Token(TokKind.num, src.substring(start, i), start));
  }

  void _readString(String quote) {
    final int start = i;
    i++;
    final StringBuffer sb = StringBuffer();
    while (i < src.length && src[i] != quote) {
      if (src[i] == r'\') {
        i++;
        sb.write(_escape());
        continue;
      }
      sb.write(src[i]);
      i++;
    }
    i++;
    out.add(Token(TokKind.str, sb.toString(), start));
  }

  String _escape() {
    if (i >= src.length) return '';
    final String c = src[i];
    i++;
    switch (c) {
      case 'n':
        return '\n';
      case 't':
        return '\t';
      case 'r':
        return '\r';
      case 'b':
        return '\b';
      case 'f':
        return '\f';
      case 'v':
        return '\v';
      case '0':
        return '\u0000';
      case 'u':
        if (i < src.length && src[i] == '{') {
          final int end = src.indexOf('}', i);
          final String hex = src.substring(i + 1, end);
          i = end + 1;
          return String.fromCharCode(int.parse(hex, radix: 16));
        }
        final String hex = src.substring(i, math.min(i + 4, src.length));
        i += hex.length;
        return String.fromCharCode(int.parse(hex, radix: 16));
      case 'x':
        final String hex = src.substring(i, math.min(i + 2, src.length));
        i += hex.length;
        return String.fromCharCode(int.parse(hex, radix: 16));
      default:
        return c;
    }
  }

  void _readTemplate() {
    final int start = i;
    i++;
    final StringBuffer sb = StringBuffer();
    int depth = 0;
    while (i < src.length) {
      final String c = src[i];
      if (c == r'\') {
        i++;
        sb.write(_escape());
        continue;
      }
      if (c == '`' && depth == 0) {
        i++;
        break;
      }
      if (c == r'$' && _peek(1) == '{') {
        depth++;
        sb.write(r'${');
        i += 2;
        continue;
      }
      if (c == '}' && depth > 0) {
        depth--;
      }
      sb.write(c);
      i++;
    }
    out.add(Token(TokKind.str, sb.toString(), start));
  }

  void _readRegex() {
    final int start = i;
    i++;
    final StringBuffer sb = StringBuffer();
    bool inClass = false;
    while (i < src.length) {
      final String c = src[i];
      if (c == r'\') {
        sb.write(c);
        i++;
        if (i < src.length) sb.write(src[i]);
        i++;
        continue;
      }
      if (c == '[') inClass = true;
      if (c == ']') inClass = false;
      if (c == '/' && !inClass) {
        i++;
        break;
      }
      sb.write(c);
      i++;
    }
    final int flagStart = i;
    while (i < src.length && RegExp(r'[a-z]').hasMatch(src[i])) {
      i++;
    }
    out.add(Token(
      TokKind.regex,
      sb.toString(),
      start,
      regexFlags: src.substring(flagStart, i),
    ));
  }

  bool _regexAllowed() {
    final Token? p = prev;
    if (p == null) return true;
    if (p.kind == TokKind.num ||
        p.kind == TokKind.str ||
        p.kind == TokKind.regex) {
      return false;
    }
    if (p.kind == TokKind.name) {
      return <String>{'return', 'typeof', 'case', 'in', 'of', 'do', 'else'}
          .contains(p.value);
    }
    if (p.kind == TokKind.keyword) {
      return !<String>{'this', 'true', 'false', 'null', 'undefined'}
          .contains(p.value);
    }
    return !<String>{')', ']', '}'}.contains(p.value);
  }

  void _readName() {
    final int start = i;
    while (i < src.length && _isIdentPart(src[i])) {
      i++;
    }
    final String word = src.substring(start, i);
    final TokKind kind =
        keywords.contains(word) ? TokKind.keyword : TokKind.name;
    final Token t = Token(kind, word, start);
    out.add(t);
    prev = t;
  }

  void _readPunct() {
    const List<String> multi = <String>[
      '>>>=',
      '===',
      '!==',
      '>>>',
      '<<=',
      '>>=',
      '**=',
      '...',
      '=>',
      '==',
      '!=',
      '<=',
      '>=',
      '&&',
      '||',
      '++',
      '--',
      '+=',
      '-=',
      '*=',
      '/=',
      '%=',
      '&=',
      '|=',
      '^=',
      '<<',
      '>>',
      '**',
      '?.',
    ];
    for (final String m in multi) {
      if (src.startsWith(m, i)) {
        final Token t = Token(TokKind.punct, m, i);
        out.add(t);
        prev = t;
        i += m.length;
        return;
      }
    }
    final Token t = Token(TokKind.punct, src[i], i);
    out.add(t);
    prev = t;
    i++;
  }
}

// ---------------------------------------------------------------------------
// 语法树
// ---------------------------------------------------------------------------

abstract class Node {
  const Node();
}

class NumLit extends Node {
  const NumLit(this.value);
  final num value;
}

class StrLit extends Node {
  const StrLit(this.value);
  final String value;
}

class BoolLit extends Node {
  const BoolLit(this.value);
  final bool value;
}

class NullLit extends Node {
  const NullLit();
}

class UndefinedLit extends Node {
  const UndefinedLit();
}

class TemplateLit extends Node {
  const TemplateLit(this.parts);
  final List<Object> parts;
}

class Ident extends Node {
  const Ident(this.name);
  final String name;
}

class ThisExpr extends Node {
  const ThisExpr();
}

class ArrayLit extends Node {
  const ArrayLit(this.items);
  final List<Node> items;
}

class ObjectLit extends Node {
  const ObjectLit(this.entries);
  final List<MapEntry<String, Node>> entries;
}

class Unary extends Node {
  const Unary(this.op, this.operand);
  final String op;
  final Node operand;
}

class Update extends Node {
  const Update(this.op, this.target, {required this.prefix});
  final String op;
  final Node target;
  final bool prefix;
}

class Binary extends Node {
  const Binary(this.op, this.left, this.right);
  final String op;
  final Node left;
  final Node right;
}

class Logical extends Node {
  const Logical(this.op, this.left, this.right);
  final String op;
  final Node left;
  final Node right;
}

class Conditional extends Node {
  const Conditional(this.test, this.consequent, this.alternate);
  final Node test;
  final Node consequent;
  final Node alternate;
}

class Assign extends Node {
  const Assign(this.op, this.target, this.value);
  final String op;
  final Node target;
  final Node value;
}

class Member extends Node {
  const Member(this.object, this.property, {required this.computed});
  final Node object;
  final Node property;
  final bool computed;
}

class CallExpr extends Node {
  const CallExpr(this.callee, this.args);
  final Node callee;
  final List<Node> args;
}

class NewExpr extends Node {
  const NewExpr(this.callee, this.args);
  final Node callee;
  final List<Node> args;
}

class FuncExpr extends Node {
  const FuncExpr(this.params, this.body, {this.name, this.arrow = false});
  final List<String> params;
  final List<Stmt> body;
  final String? name;
  final bool arrow;
}

class SeqExpr extends Node {
  const SeqExpr(this.items);
  final List<Node> items;
}

// 语句
abstract class Stmt extends Node {
  const Stmt();
}

class ExprStmt extends Stmt {
  const ExprStmt(this.expr);
  final Node expr;
}

class VarDecl extends Stmt {
  const VarDecl(this.name, this.init, {this.kind = 'var'});
  final String name;
  final Node? init;
  final String kind;
}

class FuncDecl extends Stmt {
  const FuncDecl(this.fn);
  final FuncExpr fn;
}

class Block extends Stmt {
  const Block(this.body);
  final List<Stmt> body;
}

class IfStmt extends Stmt {
  const IfStmt(this.test, this.then, this.otherwise);
  final Node test;
  final Stmt then;
  final Stmt? otherwise;
}

class ForStmt extends Stmt {
  const ForStmt(this.init, this.test, this.update, this.body);
  final Stmt? init;
  final Node? test;
  final Node? update;
  final Stmt body;
}

class ForInStmt extends Stmt {
  const ForInStmt(this.decl, this.iterable, this.body, {required this.isOf});
  final Stmt decl;
  final Node iterable;
  final Stmt body;
  final bool isOf;
}

class WhileStmt extends Stmt {
  const WhileStmt(this.test, this.body);
  final Node test;
  final Stmt body;
}

class DoWhileStmt extends Stmt {
  const DoWhileStmt(this.body, this.test);
  final Stmt body;
  final Node test;
}

class ReturnStmt extends Stmt {
  const ReturnStmt(this.value);
  final Node? value;
}

class BreakStmt extends Stmt {
  const BreakStmt();
}

class ContinueStmt extends Stmt {
  const ContinueStmt();
}

class ThrowStmt extends Stmt {
  const ThrowStmt(this.value);
  final Node value;
}

class TryStmt extends Stmt {
  const TryStmt(this.body, this.catchName, this.catcher, this.finallyBody);
  final Stmt body;
  final String? catchName;
  final Stmt? catcher;
  final Stmt? finallyBody;
}

class EmptyStmt extends Stmt {
  const EmptyStmt();
}

// ---------------------------------------------------------------------------
// 解析器
// ---------------------------------------------------------------------------

class Parser {
  Parser(this.tokens);
  final List<Token> tokens;
  int p = 0;

  Token get current => tokens[p];
  bool get atEnd => current.kind == TokKind.eof;

  Token advance() => tokens[p++];

  /// 忽略字面量的值比较，避免字符串 "-" 被当成减号。
  bool check(String value) =>
      current.value == value &&
      current.kind != TokKind.str &&
      current.kind != TokKind.num &&
      current.kind != TokKind.regex;
  bool checkKeyword(String value) =>
      current.kind == TokKind.keyword && current.value == value;

  bool match(String value) {
    if (check(value)) {
      p++;
      return true;
    }
    return false;
  }

  Token expect(String value) {
    if (check(value)) return advance();
    throw JsException(
        '语法错误：期望 "$value"，实际 "${current.value}" (${current.pos})');
  }

  List<Stmt> parseProgram() {
    final List<Stmt> body = <Stmt>[];
    while (!atEnd) {
      body.add(parseStatement());
    }
    return body;
  }

  Stmt parseStatement() {
    if (match(';')) return const EmptyStmt();
    if (check('{')) return parseBlock();
    if (checkKeyword('var') || checkKeyword('let') || checkKeyword('const')) {
      final Stmt decl = parseVarDecl();
      match(';');
      return decl;
    }
    if (checkKeyword('function')) return parseFunctionDecl();
    if (checkKeyword('if')) return parseIf();
    if (checkKeyword('for')) return parseFor();
    if (checkKeyword('while')) return parseWhile();
    if (checkKeyword('do')) return parseDoWhile();
    if (checkKeyword('return')) {
      advance();
      Node? value;
      if (!check(';') && !check('}') && !atEnd) value = parseExpression();
      match(';');
      return ReturnStmt(value);
    }
    if (checkKeyword('break')) {
      advance();
      match(';');
      return const BreakStmt();
    }
    if (checkKeyword('continue')) {
      advance();
      match(';');
      return const ContinueStmt();
    }
    if (checkKeyword('throw')) {
      advance();
      final Node value = parseExpression();
      match(';');
      return ThrowStmt(value);
    }
    if (checkKeyword('try')) return parseTry();
    if (checkKeyword('switch')) return parseSwitch();
    if (match(';')) return const EmptyStmt();
    final Node expr = parseExpression();
    match(';');
    return ExprStmt(expr);
  }

  Stmt parseSwitch() {
    advance();
    expect('(');
    final Node subject = parseExpression();
    expect(')');
    expect('{');
    final List<MapEntry<Node?, List<Stmt>>> cases =
        <MapEntry<Node?, List<Stmt>>>[];
    while (!check('}') && !atEnd) {
      Node? test;
      if (checkKeyword('case')) {
        advance();
        test = parseExpression();
        expect(':');
      } else if (checkKeyword('default')) {
        advance();
        expect(':');
      } else {
        break;
      }
      final List<Stmt> body = <Stmt>[];
      while (!checkKeyword('case') &&
          !checkKeyword('default') &&
          !check('}') &&
          !atEnd) {
        body.add(parseStatement());
      }
      cases.add(MapEntry<Node?, List<Stmt>>(test, body));
    }
    expect('}');
    Stmt? result;
    for (int i = cases.length - 1; i >= 0; i--) {
      final List<Stmt> merged = <Stmt>[];
      for (int j = i; j < cases.length; j++) {
        merged.addAll(cases[j].value);
      }
      final Node? test = cases[i].key;
      if (test == null) {
        result = Block(merged);
      } else {
        result = IfStmt(
          Binary('===', subject, test),
          Block(merged),
          result,
        );
      }
    }
    return result ?? const EmptyStmt();
  }

  Stmt parseTry() {
    advance();
    final Stmt body = parseBlock();
    String? catchName;
    Stmt? catcher;
    Stmt? finallyBody;
    if (checkKeyword('catch')) {
      advance();
      if (match('(')) {
        catchName = advance().value;
        expect(')');
      }
      catcher = parseBlock();
    }
    if (checkKeyword('finally')) {
      advance();
      finallyBody = parseBlock();
    }
    return TryStmt(body, catchName, catcher, finallyBody);
  }

  Block parseBlock() {
    expect('{');
    final List<Stmt> body = <Stmt>[];
    while (!check('}') && !atEnd) {
      body.add(parseStatement());
    }
    expect('}');
    return Block(body);
  }

  Stmt parseVarDecl() {
    final String kind = advance().value;
    final String name = advance().value;
    Node? init;
    if (match('=')) init = parseExpression();
    return VarDecl(name, init, kind: kind);
  }

  Stmt parseFunctionDecl() {
    advance();
    String? name;
    if (current.kind == TokKind.name || current.kind == TokKind.keyword) {
      name = advance().value;
    }
    final List<String> params = _parseParams();
    final Block body = parseBlock();
    return FuncDecl(FuncExpr(params, body.body, name: name));
  }

  List<String> _parseParams() {
    expect('(');
    final List<String> params = <String>[];
    while (!check(')') && !atEnd) {
      if (check('...')) {
        advance();
        params.add('...${advance().value}');
      } else {
        params.add(advance().value);
      }
      if (!match(',')) break;
    }
    expect(')');
    return params;
  }

  Stmt parseIf() {
    advance();
    expect('(');
    final Node test = parseExpression();
    expect(')');
    final Stmt then = parseStatement();
    Stmt? otherwise;
    if (checkKeyword('else')) {
      advance();
      otherwise = parseStatement();
    }
    return IfStmt(test, then, otherwise);
  }

  Stmt parseFor() {
    advance();
    expect('(');
    Stmt? init;
    if (!check(';')) {
      if (checkKeyword('var') || checkKeyword('let') || checkKeyword('const')) {
        init = parseVarDecl();
        if (checkKeyword('in') || checkKeyword('of')) {
          final bool isOf = checkKeyword('of');
          advance();
          final Node iterable = parseExpression();
          expect(')');
          return ForInStmt(init, iterable, parseStatement(), isOf: isOf);
        }
      } else {
        final Node expr = parseExpression();
        if (checkKeyword('in') || checkKeyword('of')) {
          final bool isOf = checkKeyword('of');
          advance();
          final Node iterable = parseExpression();
          expect(')');
          return ForInStmt(ExprStmt(expr), iterable, parseStatement(),
              isOf: isOf);
        }
        init = ExprStmt(expr);
      }
    }
    expect(';');
    Node? test;
    if (!check(';')) test = parseExpression();
    expect(';');
    Node? update;
    if (!check(')')) update = parseExpression();
    expect(')');
    final Stmt body = parseStatement();
    return ForStmt(init, test, update, body);
  }

  Stmt parseWhile() {
    advance();
    expect('(');
    final Node test = parseExpression();
    expect(')');
    return WhileStmt(test, parseStatement());
  }

  Stmt parseDoWhile() {
    advance();
    final Stmt body = parseStatement();
    expect('while');
    expect('(');
    final Node test = parseExpression();
    expect(')');
    match(';');
    return DoWhileStmt(body, test);
  }

  Node parseExpression() {
    final Node first = parseAssignment();
    if (check(',')) {
      final List<Node> items = <Node>[first];
      while (match(',')) {
        items.add(parseAssignment());
      }
      return SeqExpr(items);
    }
    return first;
  }

  Node parseAssignment() {
    final Node left = parseConditional();
    if (check('=') ||
        check('+=') ||
        check('-=') ||
        check('*=') ||
        check('/=') ||
        check('%=') ||
        check('**=')) {
      final String op = advance().value;
      final Node value = parseAssignment();
      return Assign(op, left, value);
    }
    return left;
  }

  Node parseConditional() {
    final Node test = parseBinary(0);
    if (match('?')) {
      final Node consequent = parseAssignment();
      expect(':');
      final Node alternate = parseAssignment();
      return Conditional(test, consequent, alternate);
    }
    return test;
  }

  static const List<List<String>> _precedence = <List<String>>[
    <String>['||'],
    <String>['&&'],
    <String>['|'],
    <String>['^'],
    <String>['&'],
    <String>['==', '!=', '===', '!=='],
    <String>['<', '>', '<=', '>=', 'instanceof', 'in'],
    <String>['<<', '>>', '>>>'],
    <String>['+', '-'],
    <String>['*', '/', '%'],
    <String>['**'],
  ];

  Node parseBinary(int level) {
    if (level >= _precedence.length) return parseUnary();
    Node left = parseBinary(level + 1);
    while (_precedence[level].contains(current.value) &&
        (current.kind == TokKind.punct || current.kind == TokKind.keyword)) {
      final String op = advance().value;
      final Node right = parseBinary(level + 1);
      if (op == '&&' || op == '||') {
        left = Logical(op, left, right);
      } else {
        left = Binary(op, left, right);
      }
    }
    return left;
  }

  Node parseUnary() {
    if (check('!') || check('-') || check('+') || check('~')) {
      final String op = advance().value;
      return Unary(op, parseUnary());
    }
    if (checkKeyword('typeof') ||
        checkKeyword('void') ||
        checkKeyword('delete')) {
      final String op = advance().value;
      return Unary(op, parseUnary());
    }
    if (check('++') || check('--')) {
      final String op = advance().value;
      return Update(op, parseUnary(), prefix: true);
    }
    return parsePostfix();
  }

  Node parsePostfix() {
    Node expr = parseCallMember();
    if ((check('++') || check('--')) && !check('\n')) {
      final String op = advance().value;
      expr = Update(op, expr, prefix: false);
    }
    return expr;
  }

  Node parseCallMember() {
    Node expr = checkKeyword('new') ? parseNew() : parsePrimary();
    while (true) {
      if (match('.')) {
        final String name = advance().value;
        expr = Member(expr, StrLit(name), computed: false);
      } else if (match('?.')) {
        final String name = advance().value;
        expr = Member(expr, StrLit(name), computed: false);
      } else if (match('[')) {
        final Node prop = parseExpression();
        expect(']');
        expr = Member(expr, prop, computed: true);
      } else if (match('(')) {
        final List<Node> args = <Node>[];
        while (!check(')') && !atEnd) {
          args.add(parseAssignment());
          if (!match(',')) break;
        }
        expect(')');
        expr = CallExpr(expr, args);
      } else {
        break;
      }
    }
    return expr;
  }

  Node parseNew() {
    advance();
    Node callee = parsePrimary();
    while (match('.')) {
      final String name = advance().value;
      callee = Member(callee, StrLit(name), computed: false);
    }
    final List<Node> args = <Node>[];
    if (match('(')) {
      while (!check(')') && !atEnd) {
        args.add(parseAssignment());
        if (!match(',')) break;
      }
      expect(')');
    }
    return NewExpr(callee, args);
  }

  Node parsePrimary() {
    final Token t = current;
    switch (t.kind) {
      case TokKind.num:
        advance();
        if (t.value.startsWith('0x') || t.value.startsWith('0X')) {
          return NumLit(int.parse(t.value.substring(2), radix: 16));
        }
        return NumLit(num.parse(t.value));
      case TokKind.str:
        advance();
        if (t.value.contains(r'${')) {
          return parseTemplateToken(t.value);
        }
        return StrLit(t.value);
      case TokKind.regex:
        advance();
        return NewExpr(
          const Ident('RegExp'),
          <Node>[StrLit(t.value), StrLit(t.regexFlags)],
        );
      case TokKind.keyword:
        advance();
        switch (t.value) {
          case 'true':
            return const BoolLit(true);
          case 'false':
            return const BoolLit(false);
          case 'null':
            return const NullLit();
          case 'undefined':
            return const UndefinedLit();
          case 'this':
            return const ThisExpr();
          case 'function':
            String? name;
            if (current.kind == TokKind.name) name = advance().value;
            final List<String> params = _parseParams();
            final Block body = parseBlock();
            return FuncExpr(params, body.body, name: name);
          case 'class':
            throw JsException('不支持 class 语法');
          case 'async':
            return parsePrimary();
          default:
            return Ident(t.value);
        }
      case TokKind.name:
        advance();
        return Ident(t.value);
      case TokKind.punct:
        if (t.value == '(') {
          advance();
          if (_looksLikeArrow()) {
            final List<String> params = <String>[];
            while (!check(')') && !atEnd) {
              if (check('...')) {
                advance();
                params.add('...${advance().value}');
              } else {
                params.add(advance().value);
              }
              if (!match(',')) break;
            }
            expect(')');
            expect('=>');
            return _parseArrowBody(params);
          }
          final Node inner = parseExpression();
          expect(')');
          return inner;
        }
        if (t.value == '[') {
          advance();
          final List<Node> items = <Node>[];
          while (!check(']') && !atEnd) {
            if (check(',')) {
              advance();
              items.add(const UndefinedLit());
              continue;
            }
            items.add(parseAssignment());
            if (!match(',')) break;
          }
          expect(']');
          return ArrayLit(items);
        }
        if (t.value == '{') {
          advance();
          final List<MapEntry<String, Node>> entries =
              <MapEntry<String, Node>>[];
          while (!check('}') && !atEnd) {
            String key;
            if (check('...')) {
              advance();
              final Node value = parseAssignment();
              entries.add(MapEntry<String, Node>('...', value));
            } else {
              if (current.kind == TokKind.str ||
                  current.kind == TokKind.name ||
                  current.kind == TokKind.keyword) {
                key = advance().value;
              } else if (current.kind == TokKind.num) {
                key = advance().value;
              } else {
                throw JsException('对象字面量键无效：${current.value}');
              }
              if (match(':')) {
                entries.add(MapEntry<String, Node>(key, parseAssignment()));
              } else {
                entries.add(MapEntry<String, Node>(key, Ident(key)));
              }
            }
            if (!match(',')) break;
          }
          expect('}');
          return ObjectLit(entries);
        }
        throw JsException('意外的符号 "${t.value}"');
      case TokKind.eof:
        return const UndefinedLit();
    }
  }

  bool _looksLikeArrow() {
    int depth = 1;
    for (int i = p; i < tokens.length; i++) {
      final Token t = tokens[i];
      if (t.value == '(') depth++;
      if (t.value == ')') {
        depth--;
        if (depth == 0) {
          return i + 1 < tokens.length && tokens[i + 1].value == '=>';
        }
      }
    }
    return false;
  }

  Node _parseArrowBody(List<String> params) {
    if (check('{')) {
      final Block body = parseBlock();
      return FuncExpr(params, body.body, arrow: true);
    }
    final Node expr = parseAssignment();
    return FuncExpr(params, <Stmt>[ReturnStmt(expr)], arrow: true);
  }

  Node parseTemplateToken(String raw) {
    final List<Object> parts = <Object>[];
    final StringBuffer literal = StringBuffer();
    int i = 0;
    while (i < raw.length) {
      if (raw.startsWith(r'${', i)) {
        if (literal.isNotEmpty) {
          parts.add(literal.toString());
          literal.clear();
        }
        int depth = 1;
        int j = i + 2;
        while (j < raw.length && depth > 0) {
          if (raw[j] == '{') depth++;
          if (raw[j] == '}') depth--;
          if (depth == 0) break;
          j++;
        }
        final String exprSrc = raw.substring(i + 2, j);
        parts.add(_subParse(exprSrc));
        i = j + 1;
        continue;
      }
      literal.write(raw[i]);
      i++;
    }
    if (literal.isNotEmpty) parts.add(literal.toString());
    return TemplateLit(parts);
  }

  Node _subParse(String source) {
    final Parser sub = Parser(Lexer(source).tokenize());
    return sub.parseExpression();
  }
}
