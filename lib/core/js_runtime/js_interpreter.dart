import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';

import 'js_parser.dart';

class JsUndefined {
  const JsUndefined();
  @override
  String toString() => 'undefined';
}

const JsUndefined undefined = JsUndefined();

class JsNull {
  const JsNull();
}

class JsRegExp {
  JsRegExp(this.source, this.flags)
      : _re = RegExp(
          source,
          caseSensitive: !flags.contains('i'),
          multiLine: flags.contains('m'),
          dotAll: flags.contains('s'),
        );

  final String source;
  final String flags;
  final RegExp _re;

  bool test(String input) => _re.hasMatch(input);

  Object? exec(String input) {
    final RegExpMatch? m = _re.firstMatch(input);
    if (m == null) return null;
    return _matchToMap(m, input);
  }

  static Map<String, Object?> _matchToMap(RegExpMatch m, String input) {
    final List<Object?> groups = <Object?>[m.group(0)];
    for (int i = 1; i <= m.groupCount; i++) {
      groups.add(m.group(i));
    }
    final Map<String, Object?> result = <String, Object?>{
      '0': m.group(0),
      'length': groups.length,
      'index': m.start,
      'input': input,
    };
    for (int i = 0; i < groups.length; i++) {
      result['$i'] = groups[i];
    }
    return result;
  }
}

class JsDate {
  JsDate(this.value);
  final DateTime value;
}

class JsFunction {
  JsFunction({
    this.params = const <String>[],
    this.body,
    this.closure,
    this.name,
    this.native,
    this.arrow = false,
  });

  final List<String> params;
  final List<Stmt>? body;
  final JsEnv? closure;
  final String? name;
  final Object? Function(List<Object?> args, Object? thisArg)? native;
  final bool arrow;

  bool get isNative => native != null;

  Object? call(List<Object?> args, Object? thisArg) {
    if (native != null) return native!(args, thisArg);
    return null;
  }
}

class JsEnv {
  JsEnv(this.parent, {Map<String, Object?>? vars})
      : vars = vars ?? <String, Object?>{};

  final JsEnv? parent;
  final Map<String, Object?> vars;

  bool has(String name) {
    JsEnv? env = this;
    while (env != null) {
      if (env.vars.containsKey(name)) return true;
      env = env.parent;
    }
    return false;
  }

  Object? get(String name) {
    JsEnv? env = this;
    while (env != null) {
      if (env.vars.containsKey(name)) return env.vars[name];
      env = env.parent;
    }
    throw JsException('ReferenceError: $name is not defined');
  }

  void declare(String name, [Object? value]) {
    vars[name] = value;
  }

  void set(String name, Object? value) {
    JsEnv? env = this;
    while (env != null) {
      if (env.vars.containsKey(name)) {
        env.vars[name] = value;
        return;
      }
      env = env.parent;
    }
    vars[name] = value;
  }
}

/// 跨步骤变量包的绑定键，脚本不可见。
const String komoVariableBagBinding = '__komo_variable_bag__';

class _ReturnSignal {
  _ReturnSignal(this.value);
  final Object? value;
}

class _BreakSignal {}

class _ContinueSignal {}

class JsInterpreter {
  JsInterpreter({this.stepBudget = 2000000});

  final int stepBudget;
  int _steps = 0;
  late JsEnv _global;

  late Map<String, Object?> _variableBag;

  JsEnv get global => _global;

  /// 执行后的变量包，回传宿主持久化。
  Map<String, Object?> get variableBag => _variableBag;

  Object? run(List<Stmt> program, {Map<String, Object?>? bindings}) {
    _global = JsEnv(null);
    _installBuiltins(_global);
    _variableBag = <String, Object?>{};
    if (bindings != null) {
      bindings.forEach((String key, Object? value) {
        if (key == komoVariableBagBinding) {
          if (value is Map<String, Object?>) {
            _variableBag = value;
          }
          return; // 不向脚本暴露变量包绑定
        }
        _global.declare(key, value);
      });
    }
    _installLegadoHostObjects(_global);
    _hoist(program, _global);
    Object? last;
    try {
      for (final Stmt s in program) {
        last = exec(s, _global);
      }
    } on _ReturnSignal catch (r) {
      return r.value;
    }
    return last;
  }

  void _tick() {
    if (++_steps > stepBudget) throw const JsBudgetExceeded();
  }

  void _hoist(List<Stmt> body, JsEnv env) {
    for (final Stmt s in body) {
      if (s is FuncDecl) {
        env.declare(
          s.fn.name ?? 'anonymous',
          JsFunction(
            params: s.fn.params,
            body: s.fn.body,
            closure: env,
            name: s.fn.name,
          ),
        );
      }
    }
  }

  Object? exec(Stmt stmt, JsEnv env) {
    _tick();
    if (stmt is ExprStmt) return eval(stmt.expr, env);
    if (stmt is VarDecl) {
      final Object? value =
          stmt.init == null ? undefined : eval(stmt.init!, env);
      if (stmt.kind == 'var') {
        JsEnv? scope = env;
        while (scope!.parent != null && scope.parent != _global) {
          scope = scope.parent;
        }
        if (!scope.vars.containsKey(stmt.name)) scope.declare(stmt.name, value);
        scope.set(stmt.name, value);
      } else {
        env.declare(stmt.name, value);
      }
      return value;
    }
    if (stmt is Block) {
      final JsEnv scope = JsEnv(env);
      _hoist(stmt.body, scope);
      Object? last;
      for (final Stmt s in stmt.body) {
        last = exec(s, scope);
      }
      return last;
    }
    if (stmt is IfStmt) {
      if (_truthy(eval(stmt.test, env))) {
        return exec(stmt.then, env);
      } else if (stmt.otherwise != null) {
        return exec(stmt.otherwise!, env);
      }
      return null;
    }
    if (stmt is ForStmt) {
      final JsEnv scope = JsEnv(env);
      if (stmt.init != null) exec(stmt.init!, scope);
      int guard = 0;
      while (stmt.test == null || _truthy(eval(stmt.test!, scope))) {
        _tick();
        if (++guard > 500000) throw const JsBudgetExceeded();
        try {
          exec(stmt.body, scope);
        } on _BreakSignal {
          break;
        } on _ContinueSignal {
          // 进入下一轮迭代。
        }
        if (stmt.update != null) eval(stmt.update!, scope);
      }
      return null;
    }
    if (stmt is ForInStmt) {
      final Object? iterable = eval(stmt.iterable, env);
      final List<Object?> keys = <Object?>[];
      if (stmt.isOf) {
        if (iterable is List) {
          keys.addAll(iterable);
        } else if (iterable is String) {
          keys.addAll(iterable.split(''));
        }
      } else {
        if (iterable is Map) {
          keys.addAll(iterable.keys);
        } else if (iterable is List) {
          for (int i = 0; i < iterable.length; i++) {
            keys.add(i);
          }
        }
      }
      for (final Object? key in keys) {
        _tick();
        if (stmt.decl is VarDecl) {
          exec(VarDecl((stmt.decl as VarDecl).name, null), env);
          env.set((stmt.decl as VarDecl).name, key);
        } else if (stmt.decl is ExprStmt) {
          _assignTo((stmt.decl as ExprStmt).expr, key, env);
        }
        try {
          exec(stmt.body, env);
        } on _BreakSignal {
          break;
        } on _ContinueSignal {
          continue;
        }
      }
      return null;
    }
    if (stmt is WhileStmt) {
      int guard = 0;
      while (_truthy(eval(stmt.test, env))) {
        _tick();
        if (++guard > 500000) throw const JsBudgetExceeded();
        try {
          exec(stmt.body, env);
        } on _BreakSignal {
          break;
        } on _ContinueSignal {
          continue;
        }
      }
      return null;
    }
    if (stmt is DoWhileStmt) {
      do {
        try {
          exec(stmt.body, env);
        } on _BreakSignal {
          break;
        } on _ContinueSignal {
          continue;
        }
      } while (_truthy(eval(stmt.test, env)));
      return null;
    }
    if (stmt is ReturnStmt) {
      throw _ReturnSignal(stmt.value == null ? null : eval(stmt.value!, env));
    }
    if (stmt is BreakStmt) throw _BreakSignal();
    if (stmt is ContinueStmt) throw _ContinueSignal();
    if (stmt is ThrowStmt) {
      final Object? value = eval(stmt.value, env);
      throw JsException(_toDisplay(value));
    }
    if (stmt is TryStmt) {
      try {
        exec(stmt.body, env);
      } on JsException catch (e) {
        if (stmt.catcher == null) rethrow;
        final JsEnv scope = JsEnv(env);
        if (stmt.catchName != null) scope.declare(stmt.catchName!, e.message);
        exec(stmt.catcher!, scope);
      } finally {
        if (stmt.finallyBody != null) exec(stmt.finallyBody!, env);
      }
      return null;
    }
    if (stmt is FuncDecl) {
      env.declare(
        stmt.fn.name ?? 'anonymous',
        JsFunction(
          params: stmt.fn.params,
          body: stmt.fn.body,
          closure: env,
          name: stmt.fn.name,
        ),
      );
      return null;
    }
    return null;
  }

  void _assignTo(Node target, Object? value, JsEnv env) {
    if (target is Ident) {
      env.set(target.name, value);
      return;
    }
    if (target is Member) {
      final Object? obj = eval(target.object, env);
      final Object? key = target.computed
          ? eval(target.property, env)
          : (target.property as StrLit).value;
      _setMember(obj, key, value);
    }
  }

  Object? eval(Node node, JsEnv env) {
    _tick();
    if (node is NumLit) return node.value;
    if (node is StrLit) return node.value;
    if (node is BoolLit) return node.value;
    if (node is NullLit) return null;
    if (node is UndefinedLit) return undefined;
    if (node is ThisExpr) return env.has('this') ? env.get('this') : undefined;
    if (node is Ident) return env.get(node.name);
    if (node is TemplateLit) {
      final StringBuffer sb = StringBuffer();
      for (final Object part in node.parts) {
        if (part is String) {
          sb.write(part);
        } else if (part is Node) {
          sb.write(_toDisplay(eval(part, env)));
        }
      }
      return sb.toString();
    }
    if (node is ArrayLit) {
      return node.items.map((Node n) => eval(n, env)).toList();
    }
    if (node is ObjectLit) {
      final Map<String, Object?> map = <String, Object?>{};
      for (final MapEntry<String, Node> e in node.entries) {
        if (e.key == '...') {
          final Object? spread = eval(e.value, env);
          if (spread is Map) {
            spread.forEach((Object? k, Object? v) => map['$k'] = v);
          }
          continue;
        }
        map[e.key] = eval(e.value, env);
      }
      return map;
    }
    if (node is SeqExpr) {
      Object? last;
      for (final Node n in node.items) {
        last = eval(n, env);
      }
      return last;
    }
    if (node is Unary) return _unary(node, env);
    if (node is Update) return _update(node, env);
    if (node is Binary)
      return _binary(
          node.op, eval(node.left, env), eval(node.right, env), node, env);
    if (node is Logical) {
      final Object? left = eval(node.left, env);
      if (node.op == '&&') return _truthy(left) ? eval(node.right, env) : left;
      return _truthy(left) ? left : eval(node.right, env);
    }
    if (node is Conditional) {
      return _truthy(eval(node.test, env))
          ? eval(node.consequent, env)
          : eval(node.alternate, env);
    }
    if (node is Assign) {
      final Object? value = eval(node.value, env);
      if (node.target is Ident) {
        final String name = (node.target as Ident).name;
        Object? newValue = value;
        if (node.op != '=') {
          newValue = _binary(node.op.substring(0, node.op.length - 1),
              env.get(name), value, node, env);
        }
        env.set(name, newValue);
        return newValue;
      }
      if (node.target is Member) {
        final Member m = node.target as Member;
        final Object? obj = eval(m.object, env);
        final Object? key =
            m.computed ? eval(m.property, env) : (m.property as StrLit).value;
        Object? newValue = value;
        if (node.op != '=') {
          newValue = _binary(
            node.op.substring(0, node.op.length - 1),
            _getMember(obj, key),
            value,
            node,
            env,
          );
        }
        _setMember(obj, key, newValue);
        return newValue;
      }
      throw JsException('赋值目标无效');
    }
    if (node is Member) {
      final Object? obj = eval(node.object, env);
      final Object? key = node.computed
          ? eval(node.property, env)
          : (node.property as StrLit).value;
      return _getMember(obj, key);
    }
    if (node is CallExpr) return _call(node, env);
    if (node is NewExpr) return _new(node, env);
    if (node is FuncExpr) {
      final JsFunction fn = JsFunction(
        params: node.params,
        body: node.body,
        closure: env,
        name: node.name,
        arrow: node.arrow,
      );
      if (node.name != null) env.declare(node.name!, fn);
      return fn;
    }
    return undefined;
  }

  Object? _unary(Unary node, JsEnv env) {
    if (node.op == 'typeof') {
      if (node.operand is Ident && !env.has((node.operand as Ident).name)) {
        return 'undefined';
      }
      final Object? v = eval(node.operand, env);
      if (v is num) return 'number';
      if (v is String) return 'string';
      if (v is bool) return 'boolean';
      if (v is JsFunction) return 'function';
      if (v == null || v is JsUndefined) return 'object';
      return 'object';
    }
    if (node.op == 'delete') {
      if (node.operand is Member) {
        final Member m = node.operand as Member;
        final Object? obj = eval(m.object, env);
        final Object? key =
            m.computed ? eval(m.property, env) : (m.property as StrLit).value;
        if (obj is Map) obj.remove('$key');
      }
      return true;
    }
    final Object? v = eval(node.operand, env);
    switch (node.op) {
      case '!':
        return !_truthy(v);
      case '-':
        return -_toNumber(v);
      case '+':
        return _toNumber(v);
      case '~':
        return ~_toNumber(v).toInt();
      case 'void':
        return undefined;
      default:
        return v;
    }
  }

  Object? _update(Update node, JsEnv env) {
    final int delta = node.op == '++' ? 1 : -1;
    if (node.target is Ident) {
      final String name = (node.target as Ident).name;
      final num old = _toNumber(env.get(name));
      final num next = old + delta;
      env.set(name, next);
      return node.prefix ? next : old;
    }
    if (node.target is Member) {
      final Member m = node.target as Member;
      final Object? obj = eval(m.object, env);
      final Object? key =
          m.computed ? eval(m.property, env) : (m.property as StrLit).value;
      final num old = _toNumber(_getMember(obj, key));
      final num next = old + delta;
      _setMember(obj, key, next);
      return node.prefix ? next : old;
    }
    return undefined;
  }

  Object? _binary(String op, Object? l, Object? r, Node node, JsEnv env) {
    switch (op) {
      case '+':
        if (l is String || r is String) return _toDisplay(l) + _toDisplay(r);
        if (l is List || r is List || l is Map || r is Map) {
          return _toDisplay(l) + _toDisplay(r);
        }
        return _toNumber(l) + _toNumber(r);
      case '-':
        return _toNumber(l) - _toNumber(r);
      case '*':
        return _toNumber(l) * _toNumber(r);
      case '/':
        final num d = _toNumber(r);
        if (d == 0) return double.nan;
        return _toNumber(l) / d;
      case '%':
        final num d = _toNumber(r);
        if (d == 0) return double.nan;
        return _toNumber(l) % d;
      case '**':
        return math.pow(_toNumber(l), _toNumber(r));
      case '==':
        return _looseEquals(l, r);
      case '!=':
        return !_looseEquals(l, r);
      case '===':
        return _strictEquals(l, r);
      case '!==':
        return !_strictEquals(l, r);
      case '<':
        return _compare(l, r) < 0;
      case '>':
        return _compare(l, r) > 0;
      case '<=':
        return _compare(l, r) <= 0;
      case '>=':
        return _compare(l, r) >= 0;
      case '&':
        return _toNumber(l).toInt() & _toNumber(r).toInt();
      case '|':
        return _toNumber(l).toInt() | _toNumber(r).toInt();
      case '^':
        return _toNumber(l).toInt() ^ _toNumber(r).toInt();
      case '<<':
        return (_toNumber(l).toInt() << (_toNumber(r).toInt() & 31));
      case '>>':
        return (_toNumber(l).toInt() >> (_toNumber(r).toInt() & 31));
      case 'in':
        if (r is Map) return r.containsKey('$l');
        if (r is List) {
          final int? i = int.tryParse('$l');
          return i != null && i >= 0 && i < r.length;
        }
        return false;
      case 'instanceof':
        if (r is JsFunction) return r.name == 'RegExp' && l is JsRegExp;
        return false;
      default:
        return undefined;
    }
  }

  Object? _call(CallExpr node, JsEnv env) {
    Object? thisArg;
    JsFunction? fn;
    if (node.callee is Member) {
      final Member m = node.callee as Member;
      thisArg = eval(m.object, env);
      final Object? key =
          m.computed ? eval(m.property, env) : (m.property as StrLit).value;
      final Object? candidate = _getMember(thisArg, key);
      if (candidate is JsFunction) {
        fn = candidate;
      } else {
        throw JsException('TypeError: ${_toDisplay(key)} is not a function');
      }
    } else {
      final Object? candidate = eval(node.callee, env);
      if (candidate is JsFunction) {
        fn = candidate;
      } else {
        throw JsException('TypeError: expression is not a function');
      }
    }
    final List<Object?> args = node.args.map((Node a) => eval(a, env)).toList();
    return _invoke(fn, args, thisArg);
  }

  Object? _invoke(JsFunction fn, List<Object?> args, Object? thisArg) {
    if (fn.isNative) return fn.native!(args, thisArg);
    final JsEnv scope = JsEnv(fn.closure);
    scope.declare('this', thisArg);
    int index = 0;
    for (final String param in fn.params) {
      if (param.startsWith('...')) {
        scope.declare(
            param.substring(3), args.sublist(math.min(index, args.length)));
        index = args.length;
        break;
      }
      scope.declare(param, index < args.length ? args[index] : undefined);
      index++;
    }
    scope.declare('arguments', args);
    _hoist(fn.body ?? const <Stmt>[], scope);
    try {
      for (final Stmt s in fn.body ?? const <Stmt>[]) {
        exec(s, scope);
      }
    } on _ReturnSignal catch (r) {
      return r.value;
    }
    return undefined;
  }

  Object? _new(NewExpr node, JsEnv env) {
    final Object? callee = eval(node.callee, env);
    final List<Object?> args = node.args.map((Node a) => eval(a, env)).toList();
    if (callee is JsFunction && callee.name == 'RegExp') {
      final String source = args.isEmpty ? '' : _toDisplay(args[0]);
      final String flags = args.length > 1 ? _toDisplay(args[1]) : '';
      return JsRegExp(source, flags);
    }
    if (callee is JsFunction && callee.native != null) {
      try {
        final Object? result = callee.native!(args, null);
        if (result != null) return result;
      } on JsException {
        rethrow;
      }
      return <String, Object?>{};
    }
    if (callee is JsFunction) {
      _invoke(callee, args, <String, Object?>{});
      return <String, Object?>{};
    }
    return <String, Object?>{};
  }

  // ---- member access ------------------------------------------------------

  Object? _getMember(Object? obj, Object? key) {
    if (obj == null || obj is JsUndefined) {
      throw JsException(
          'TypeError: 无法读取 ${_toDisplay(key)} of ${obj == null ? "null" : "undefined"}');
    }
    final String k = _toDisplay(key);
    if (obj is String) return _stringMember(obj, k);
    if (obj is List) return _arrayMember(obj, k);
    if (obj is Map) {
      if (obj.containsKey(k)) return obj[k];
      if (k == 'hasOwnProperty') {
        return JsFunction(
            native: (List<Object?> a, Object? t) =>
                obj.containsKey(_toDisplay(a.first)));
      }
      return undefined;
    }
    if (obj is num) {
      if (k == 'toFixed') {
        return JsFunction(native: (List<Object?> a, Object? t) {
          final int digits = a.isEmpty ? 0 : _toNumber(a.first).toInt();
          return obj.toStringAsFixed(digits.clamp(0, 20));
        });
      }
      if (k == 'toString') {
        return JsFunction(
            native: (List<Object?> a, Object? t) => _numberToString(obj));
      }
    }
    if (obj is JsRegExp) {
      if (k == 'test') {
        return JsFunction(
            native: (List<Object?> a, Object? t) =>
                obj.test(_toDisplay(a.first)));
      }
      if (k == 'exec') {
        return JsFunction(
            native: (List<Object?> a, Object? t) =>
                obj.exec(_toDisplay(a.first)));
      }
      if (k == 'source') return obj.source;
      if (k == 'global') return obj.flags.contains('g');
    }
    if (obj is JsDate) {
      return _dateMember(obj, k);
    }
    if (obj is JsFunction) {
      if (k == 'call') {
        return JsFunction(native: (List<Object?> a, Object? t) {
          final Object? thisValue = a.isEmpty ? undefined : a.first;
          return _invoke(
              obj, a.length > 1 ? a.sublist(1) : const <Object?>[], thisValue);
        });
      }
      if (k == 'apply') {
        return JsFunction(native: (List<Object?> a, Object? t) {
          final Object? thisValue = a.isEmpty ? undefined : a.first;
          final List<Object?> args = a.length > 1 && a[1] is List
              ? (a[1] as List).cast<Object?>()
              : <Object?>[];
          return _invoke(obj, args, thisValue);
        });
      }
      if (k == 'length') return obj.params.length;
    }
    return undefined;
  }

  void _setMember(Object? obj, Object? key, Object? value) {
    final String k = _toDisplay(key);
    if (obj is Map) {
      obj[k] = value;
      return;
    }
    if (obj is List) {
      final int? i = int.tryParse(k);
      if (i != null) {
        while (obj.length <= i) {
          obj.add(undefined);
        }
        obj[i] = value;
      }
      return;
    }
    throw JsException('TypeError: 无法写入属性 $k');
  }

  Object? _stringMember(String s, String k) {
    switch (k) {
      case 'length':
        return s.length;
      case 'charAt':
        return JsFunction(native: (List<Object?> a, Object? t) {
          final int i = a.isEmpty ? 0 : _toNumber(a.first).toInt();
          return i >= 0 && i < s.length ? s[i] : '';
        });
      case 'charCodeAt':
        return JsFunction(native: (List<Object?> a, Object? t) {
          final int i = a.isEmpty ? 0 : _toNumber(a.first).toInt();
          return i >= 0 && i < s.length ? s.codeUnitAt(i) : double.nan;
        });
      case 'indexOf':
        return JsFunction(
            native: (List<Object?> a, Object? t) => a.isEmpty
                ? -1
                : s.indexOf(_toDisplay(a[0]),
                    a.length > 1 ? _toNumber(a[1]).toInt() : 0));
      case 'lastIndexOf':
        return JsFunction(
            native: (List<Object?> a, Object? t) =>
                a.isEmpty ? -1 : s.lastIndexOf(_toDisplay(a[0])));
      case 'includes':
        return JsFunction(
            native: (List<Object?> a, Object? t) =>
                a.isNotEmpty && s.contains(_toDisplay(a[0])));
      case 'startsWith':
        return JsFunction(
            native: (List<Object?> a, Object? t) =>
                a.isNotEmpty && s.startsWith(_toDisplay(a[0])));
      case 'endsWith':
        return JsFunction(
            native: (List<Object?> a, Object? t) =>
                a.isNotEmpty && s.endsWith(_toDisplay(a[0])));
      case 'slice':
        return JsFunction(native: (List<Object?> a, Object? t) {
          final int start =
              a.isEmpty ? 0 : _clampIndex(_toNumber(a[0]).toInt(), s.length);
          final int end = a.length > 1 && a[1] != undefined
              ? _clampIndex(_toNumber(a[1]).toInt(), s.length)
              : s.length;
          if (start >= end) return '';
          return s.substring(start, end);
        });
      case 'substring':
        return JsFunction(native: (List<Object?> a, Object? t) {
          int start =
              a.isEmpty ? 0 : _toNumber(a[0]).toInt().clamp(0, s.length);
          int end = a.length > 1 && a[1] != undefined
              ? _toNumber(a[1]).toInt().clamp(0, s.length)
              : s.length;
          if (start > end) {
            final int tmp = start;
            start = end;
            end = tmp;
          }
          return s.substring(start, end);
        });
      case 'substr':
        return JsFunction(native: (List<Object?> a, Object? t) {
          int start = a.isEmpty ? 0 : _toNumber(a[0]).toInt();
          if (start < 0) start = math.max(0, s.length + start);
          final int len = a.length > 1 && a[1] != undefined
              ? _toNumber(a[1]).toInt()
              : s.length;
          if (start >= s.length) return '';
          return s.substring(start, math.min(s.length, start + len));
        });
      case 'split':
        return JsFunction(native: (List<Object?> a, Object? t) {
          if (a.isEmpty || a[0] == undefined) return <Object?>[s];
          if (a[0] is JsRegExp) {
            final JsRegExp re = a[0] as JsRegExp;
            return s
                .split(
                    RegExp(re.source, caseSensitive: !re.flags.contains('i')))
                .cast<Object?>();
          }
          final String sep = _toDisplay(a[0]);
          if (sep.isEmpty) return s.split('').cast<Object?>();
          return s.split(sep).cast<Object?>();
        });
      case 'replace':
        return JsFunction(native: (List<Object?> a, Object? t) {
          if (a.length < 2) return s;
          final String replacement = a[1] is JsFunction
              ? ''
              : _toDisplay(a[1]).replaceAllMapped(
                  RegExp(r'\$(\d)'), (Match m) => '\u0001${m.group(1)}\u0001');
          if (a[0] is JsRegExp) {
            final JsRegExp re = a[0] as JsRegExp;
            final RegExp dartRe =
                RegExp(re.source, caseSensitive: !re.flags.contains('i'));
            return s.replaceFirstMapped(dartRe, (Match m) {
              if (a[1] is JsFunction) {
                final List<Object?> args = <Object?>[m.group(0)];
                for (int i = 1; i <= m.groupCount; i++) {
                  args.add(m.group(i));
                }
                return _toDisplay(_invoke(a[1] as JsFunction, args, undefined));
              }
              return _expandReplacement(replacement, m);
            });
          }
          final String needle = _toDisplay(a[0]);
          final int idx = s.indexOf(needle);
          if (idx < 0) return s;
          if (a[1] is JsFunction) {
            final String rep = _toDisplay(
              _invoke(a[1] as JsFunction, <Object?>[needle, idx, s], undefined),
            );
            return s.replaceRange(idx, idx + needle.length, rep);
          }
          return s.replaceFirst(
              needle,
              replacement.replaceAllMapped(
                RegExp('\u0001(\\d)\u0001'),
                (Match m) => needle,
              ));
        });
      case 'replaceAll':
        return JsFunction(native: (List<Object?> a, Object? t) {
          if (a.length < 2) return s;
          final String needle = _toDisplay(a[0]);
          return s.replaceAll(needle, _toDisplay(a[1]));
        });
      case 'trim':
        return JsFunction(native: (List<Object?> a, Object? t) => s.trim());
      case 'trimStart':
        return JsFunction(
            native: (List<Object?> a, Object? t) =>
                s.replaceFirst(RegExp(r'^\s+'), ''));
      case 'trimEnd':
        return JsFunction(
            native: (List<Object?> a, Object? t) =>
                s.replaceFirst(RegExp(r'\s+$'), ''));
      case 'toUpperCase':
        return JsFunction(
            native: (List<Object?> a, Object? t) => s.toUpperCase());
      case 'toLowerCase':
        return JsFunction(
            native: (List<Object?> a, Object? t) => s.toLowerCase());
      case 'concat':
        return JsFunction(
            native: (List<Object?> a, Object? t) =>
                s + a.map(_toDisplay).join());
      case 'match':
        return JsFunction(native: (List<Object?> a, Object? t) {
          if (a.isEmpty) return null;
          final RegExp re = a[0] is JsRegExp
              ? RegExp((a[0] as JsRegExp).source,
                  caseSensitive: !(a[0] as JsRegExp).flags.contains('i'))
              : RegExp(_toDisplay(a[0]));
          final List<RegExpMatch> all = re.allMatches(s).toList();
          if (all.isEmpty) return null;
          if (a[0] is JsRegExp && (a[0] as JsRegExp).flags.contains('g')) {
            return all
                .map((RegExpMatch m) => m.group(0))
                .cast<Object?>()
                .toList();
          }
          return JsRegExp._matchToMap(all.first, s);
        });
      case 'padStart':
        return JsFunction(native: (List<Object?> a, Object? t) {
          final int len = a.isEmpty ? 0 : _toNumber(a[0]).toInt();
          final String pad = a.length > 1 ? _toDisplay(a[1]) : ' ';
          return s.padLeft(len, pad.isEmpty ? ' ' : pad[0]);
        });
      case 'padEnd':
        return JsFunction(native: (List<Object?> a, Object? t) {
          final int len = a.isEmpty ? 0 : _toNumber(a[0]).toInt();
          final String pad = a.length > 1 ? _toDisplay(a[1]) : ' ';
          return s.padRight(len, pad.isEmpty ? ' ' : pad[0]);
        });
      case 'repeat':
        return JsFunction(
            native: (List<Object?> a, Object? t) =>
                s * (a.isEmpty ? 0 : _toNumber(a[0]).toInt().clamp(0, 1000)));
      case 'toString':
      case 'valueOf':
        return JsFunction(native: (List<Object?> a, Object? t) => s);
      default:
        final int? index = int.tryParse(k);
        if (index != null && index >= 0 && index < s.length) return s[index];
        return undefined;
    }
  }

  String _expandReplacement(String replacement, Match m) {
    return replacement.replaceAllMapped(RegExp('\u0001(\\d)\u0001'), (Match g) {
      final int i = int.parse(g.group(1)!);
      return m.group(i) ?? '';
    });
  }

  int _clampIndex(int i, int length) {
    if (i < 0) return math.max(0, length + i);
    return math.min(i, length);
  }

  Object? _arrayMember(List<Object?> list, String k) {
    if (k == 'length') return list.length;
    final int? index = int.tryParse(k);
    if (index != null) {
      if (index >= 0 && index < list.length) return list[index];
      return undefined;
    }
    switch (k) {
      case 'push':
        return JsFunction(native: (List<Object?> a, Object? t) {
          list.addAll(a);
          return list.length;
        });
      case 'pop':
        return JsFunction(
            native: (List<Object?> a, Object? t) =>
                list.isEmpty ? undefined : list.removeLast());
      case 'shift':
        return JsFunction(
            native: (List<Object?> a, Object? t) =>
                list.isEmpty ? undefined : list.removeAt(0));
      case 'unshift':
        return JsFunction(native: (List<Object?> a, Object? t) {
          list.insertAll(0, a);
          return list.length;
        });
      case 'join':
        return JsFunction(
            native: (List<Object?> a, Object? t) =>
                list.map(_toDisplay).join(a.isEmpty ? ',' : _toDisplay(a[0])));
      case 'slice':
        return JsFunction(native: (List<Object?> a, Object? t) {
          final int start =
              a.isEmpty ? 0 : _clampIndex(_toNumber(a[0]).toInt(), list.length);
          final int end = a.length > 1 && a[1] != undefined
              ? _clampIndex(_toNumber(a[1]).toInt(), list.length)
              : list.length;
          if (start >= end) return <Object?>[];
          return list.sublist(start, end);
        });
      case 'indexOf':
        return JsFunction(native: (List<Object?> a, Object? t) {
          if (a.isEmpty) return -1;
          for (int i = 0; i < list.length; i++) {
            if (_strictEquals(list[i], a[0])) return i;
          }
          return -1;
        });
      case 'includes':
        return JsFunction(
            native: (List<Object?> a, Object? t) =>
                a.isNotEmpty &&
                list.any((Object? e) => _strictEquals(e, a[0])));
      case 'map':
        return JsFunction(native: (List<Object?> a, Object? t) {
          if (a.isEmpty || a[0] is! JsFunction) return <Object?>[];
          return <Object?>[
            for (int i = 0; i < list.length; i++)
              _invoke(
                  a[0] as JsFunction, <Object?>[list[i], i, list], undefined),
          ];
        });
      case 'filter':
        return JsFunction(native: (List<Object?> a, Object? t) {
          if (a.isEmpty || a[0] is! JsFunction) return <Object?>[];
          return <Object?>[
            for (int i = 0; i < list.length; i++)
              if (_truthy(_invoke(
                  a[0] as JsFunction, <Object?>[list[i], i, list], undefined)))
                list[i],
          ];
        });
      case 'forEach':
        return JsFunction(native: (List<Object?> a, Object? t) {
          if (a.isEmpty || a[0] is! JsFunction) return undefined;
          for (int i = 0; i < list.length; i++) {
            _invoke(a[0] as JsFunction, <Object?>[list[i], i, list], undefined);
          }
          return undefined;
        });
      case 'reduce':
        return JsFunction(native: (List<Object?> a, Object? t) {
          if (a.isEmpty || a[0] is! JsFunction) return undefined;
          Object? acc;
          int start = 0;
          if (a.length > 1) {
            acc = a[1];
          } else if (list.isNotEmpty) {
            acc = list[0];
            start = 1;
          }
          for (int i = start; i < list.length; i++) {
            acc = _invoke(a[0] as JsFunction, <Object?>[acc, list[i], i, list],
                undefined);
          }
          return acc;
        });
      case 'sort':
        return JsFunction(native: (List<Object?> a, Object? t) {
          if (a.isNotEmpty && a[0] is JsFunction) {
            final JsFunction cmp = a[0] as JsFunction;
            list.sort((Object? x, Object? y) =>
                _toNumber(_invoke(cmp, <Object?>[x, y], undefined)).toInt());
          } else {
            list.sort((Object? x, Object? y) =>
                _toDisplay(x).compareTo(_toDisplay(y)));
          }
          return list;
        });
      case 'reverse':
        return JsFunction(
            native: (List<Object?> a, Object? t) => list.reversed.toList());
      case 'concat':
        return JsFunction(native: (List<Object?> a, Object? t) {
          final List<Object?> out = List<Object?>.from(list);
          for (final Object? item in a) {
            if (item is List) {
              out.addAll(item);
            } else {
              out.add(item);
            }
          }
          return out;
        });
      case 'toString':
        return JsFunction(
            native: (List<Object?> a, Object? t) =>
                list.map(_toDisplay).join(','));
      default:
        return undefined;
    }
  }

  Object? _dateMember(JsDate date, String k) {
    switch (k) {
      case 'getFullYear':
        return _fn(() => date.value.year);
      case 'getMonth':
        return _fn(() => date.value.month - 1);
      case 'getDate':
        return _fn(() => date.value.day);
      case 'getHours':
        return _fn(() => date.value.hour);
      case 'getMinutes':
        return _fn(() => date.value.minute);
      case 'getSeconds':
        return _fn(() => date.value.second);
      case 'getTime':
        return _fn(() => date.value.millisecondsSinceEpoch);
      case 'toISOString':
        return _fn(() => date.value.toIso8601String());
      case 'toString':
        return _fn(() => date.value.toString());
      default:
        return undefined;
    }
  }

  JsFunction _fn(Object? Function() body) =>
      JsFunction(native: (List<Object?> a, Object? t) => body());

  // ---- coercion -----------------------------------------------------------

  bool _truthy(Object? v) {
    if (v == null || v is JsUndefined) return false;
    if (v is bool) return v;
    if (v is num) return v != 0 && !v.isNaN;
    if (v is String) return v.isNotEmpty;
    return true;
  }

  num _toNumber(Object? v) {
    if (v == null) return 0;
    if (v is num) return v;
    if (v is bool) return v ? 1 : 0;
    if (v is String) {
      if (v.trim().isEmpty) return 0;
      return num.tryParse(v.trim()) ?? double.nan;
    }
    if (v is List) {
      if (v.isEmpty) return 0;
      if (v.length == 1) return _toNumber(v.first);
    }
    return double.nan;
  }

  String _numberToString(num n) {
    if (n.isNaN) return 'NaN';
    if (n.isInfinite) return n > 0 ? 'Infinity' : '-Infinity';
    if (n == n.roundToDouble() && n.abs() < 1e21) return n.toInt().toString();
    return n.toString();
  }

  String _toDisplay(Object? v) {
    if (v == null) return 'null';
    if (v is JsUndefined) return 'undefined';
    if (v is String) return v;
    if (v is num) return _numberToString(v);
    if (v is bool) return v ? 'true' : 'false';
    if (v is List) return v.map(_toDisplay).join(',');
    if (v is Map) return '[object Object]';
    if (v is JsRegExp) return '/${v.source}/${v.flags}';
    if (v is JsFunction) return 'function ${v.name ?? ""}() {}';
    if (v is JsDate) return v.value.toString();
    return v.toString();
  }

  bool _strictEquals(Object? a, Object? b) {
    if (a is JsUndefined) return b is JsUndefined;
    if (a == null) return b == null;
    if (a is num && b is num) return a == b;
    if (a is String && b is String) return a == b;
    if (a is bool && b is bool) return a == b;
    if (a is List && b is List) return identical(a, b);
    if (a is Map && b is Map) return identical(a, b);
    return identical(a, b);
  }

  bool _looseEquals(Object? a, Object? b) {
    if ((a == null || a is JsUndefined) && (b == null || b is JsUndefined))
      return true;
    if (a is num && b is String) return a == _toNumber(b);
    if (a is String && b is num) return _toNumber(a) == b;
    return _strictEquals(a, b);
  }

  int _compare(Object? a, Object? b) {
    if (a is String && b is String) return a.compareTo(b);
    return _toNumber(a).compareTo(_toNumber(b));
  }

  // ---- builtins -----------------------------------------------------------

  void _installBuiltins(JsEnv env) {
    env.declare('undefined', undefined);
    env.declare('NaN', double.nan);
    env.declare('Infinity', double.infinity);
    env.declare('Math', _mathObject());
    env.declare('JSON', _jsonObject());
    env.declare('console', <String, Object?>{
      'log': JsFunction(native: (List<Object?> a, Object? t) {
        return undefined;
      }),
    });
    env.declare(
        'String',
        JsFunction(
            name: 'String',
            native: (List<Object?> a, Object? t) =>
                a.isEmpty ? '' : _toDisplay(a[0])));
    env.declare(
        'Number',
        JsFunction(
            name: 'Number',
            native: (List<Object?> a, Object? t) =>
                a.isEmpty ? 0 : _toNumber(a[0])));
    env.declare(
        'Boolean',
        JsFunction(
            name: 'Boolean',
            native: (List<Object?> a, Object? t) =>
                a.isNotEmpty && _truthy(a[0])));
    env.declare('parseInt', JsFunction(native: (List<Object?> a, Object? t) {
      if (a.isEmpty) return double.nan;
      final String s = _toDisplay(a[0]).trim();
      final int radix = a.length > 1 ? _toNumber(a[1]).toInt() : 10;
      final Match? m = RegExp(r'^[+-]?(0x[0-9a-fA-F]+|\d+)').firstMatch(s);
      if (m == null) return double.nan;
      final String text = m.group(0)!;
      return int.tryParse(text,
              radix: radix == 10 && text.contains('0x') ? 16 : radix) ??
          int.tryParse(text) ??
          double.nan;
    }));
    env.declare('parseFloat', JsFunction(native: (List<Object?> a, Object? t) {
      if (a.isEmpty) return double.nan;
      final Match? m = RegExp(r'^[+-]?\d*\.?\d+([eE][+-]?\d+)?')
          .firstMatch(_toDisplay(a[0]).trim());
      return m == null
          ? double.nan
          : double.tryParse(m.group(0)!) ?? double.nan;
    }));
    env.declare(
        'isNaN',
        JsFunction(
            native: (List<Object?> a, Object? t) =>
                a.isEmpty || _toNumber(a[0]).isNaN));
    env.declare(
        'encodeURIComponent',
        JsFunction(
            native: (List<Object?> a, Object? t) =>
                a.isEmpty ? '' : Uri.encodeComponent(_toDisplay(a[0]))));
    env.declare(
        'decodeURIComponent',
        JsFunction(
            native: (List<Object?> a, Object? t) =>
                a.isEmpty ? '' : Uri.decodeComponent(_toDisplay(a[0]))));
    env.declare(
        'encodeURI',
        JsFunction(
            native: (List<Object?> a, Object? t) =>
                a.isEmpty ? '' : Uri.encodeFull(_toDisplay(a[0]))));
    env.declare(
        'decodeURI',
        JsFunction(
            native: (List<Object?> a, Object? t) =>
                a.isEmpty ? '' : Uri.decodeFull(_toDisplay(a[0]))));
    env.declare(
        'RegExp',
        JsFunction(
            name: 'RegExp',
            native: (List<Object?> a, Object? t) {
              final String source = a.isEmpty ? '' : _toDisplay(a[0]);
              final String flags = a.length > 1 ? _toDisplay(a[1]) : '';
              return JsRegExp(source, flags);
            }));
    env.declare(
        'Date',
        JsFunction(
            name: 'Date',
            native: (List<Object?> a, Object? t) {
              if (a.isEmpty) return JsDate(DateTime.now());
              final Object? first = a[0];
              if (first is num)
                return JsDate(
                    DateTime.fromMillisecondsSinceEpoch(first.toInt()));
              final DateTime? parsed = DateTime.tryParse(_toDisplay(first));
              return JsDate(parsed ?? DateTime.now());
            }));
    env.declare(
        'Array',
        JsFunction(
            name: 'Array',
            native: (List<Object?> a, Object? t) {
              if (a.length == 1 && a[0] is num) {
                return List<Object?>.filled((a[0] as num).toInt(), undefined);
              }
              return List<Object?>.from(a);
            }));
    env.declare('Object', <String, Object?>{
      'keys': JsFunction(native: (List<Object?> a, Object? t) {
        if (a.isEmpty || a[0] is! Map) return <Object?>[];
        return (a[0] as Map)
            .keys
            .map((Object? k) => '$k')
            .cast<Object?>()
            .toList();
      }),
      'values': JsFunction(native: (List<Object?> a, Object? t) {
        if (a.isEmpty || a[0] is! Map) return <Object?>[];
        return (a[0] as Map).values.toList();
      }),
      'assign': JsFunction(native: (List<Object?> a, Object? t) {
        final Map<String, Object?> out = <String, Object?>{};
        for (final Object? item in a) {
          if (item is Map) {
            item.forEach((Object? k, Object? v) => out['$k'] = v);
          }
        }
        return out;
      }),
    });
    env.declare('java', <String, Object?>{
      'base64Encode': JsFunction(
          native: (List<Object?> a, Object? t) =>
              a.isEmpty ? '' : base64Encode(utf8.encode(_toDisplay(a[0])))),
      'base64Decode': JsFunction(native: (List<Object?> a, Object? t) {
        try {
          return a.isEmpty ? '' : utf8.decode(base64Decode(_toDisplay(a[0])));
        } catch (_) {
          return '';
        }
      }),
      'md5Encode': JsFunction(
          native: (List<Object?> a, Object? t) => a.isEmpty
              ? ''
              : md5.convert(utf8.encode(_toDisplay(a[0]))).toString()),
      'md5': _md5,
      'timeFormat': JsFunction(native: (List<Object?> a, Object? t) {
        if (a.isEmpty) return '';
        final Object? time = a[0];
        DateTime dt;
        if (time is num) {
          dt = DateTime.fromMillisecondsSinceEpoch(time.toInt());
        } else {
          dt = DateTime.tryParse(_toDisplay(time)) ?? DateTime.now();
        }
        final String pattern =
            a.length > 1 ? _toDisplay(a[1]) : 'yyyy/MM/dd HH:mm';
        return _formatDate(dt, pattern);
      }),
      'log': JsFunction(native: (List<Object?> a, Object? t) => undefined),
      'ajax': JsFunction(native: (List<Object?> a, Object? t) {
        throw JsException(
          'java.ajax 需要异步宿主，KOMO 沙箱不支持；请在书源中改用规则引擎完成该请求',
        );
      }),
      'getString': JsFunction(native: (List<Object?> a, Object? t) {
        if (a.isEmpty) return '';
        final Object? v = _variableBag[_toDisplay(a[0])];
        return v == null ? '' : _toDisplay(v);
      }),
      'get': JsFunction(native: (List<Object?> a, Object? t) {
        if (a.isEmpty) return '';
        return _variableBag[_toDisplay(a[0])] ?? '';
      }),
      'put': JsFunction(native: (List<Object?> a, Object? t) {
        if (a.isEmpty) return undefined;
        final String key = _toDisplay(a[0]);
        _variableBag[key] = a.length > 1 ? a[1] : '';
        return undefined;
      }),
      'getInt': JsFunction(native: (List<Object?> a, Object? t) {
        if (a.isEmpty) return 0;
        final Object? v = _variableBag[_toDisplay(a[0])];
        return v is num ? v : num.tryParse(_toDisplay(v)) ?? 0;
      }),
      'putInt': JsFunction(native: (List<Object?> a, Object? t) {
        if (a.isEmpty) return undefined;
        _variableBag[_toDisplay(a[0])] =
            a.length > 1 ? _toNumber(a[1]).toInt() : 0;
        return undefined;
      }),
    });
  }

  void _installLegadoHostObjects(JsEnv env) {
    final Map<String, Object?> variableHost = <String, Object?>{
      'getVariable': JsFunction(native: (List<Object?> a, Object? t) {
        if (a.isEmpty) return null;
        return _variableBag[_toDisplay(a[0])];
      }),
      'putVariable': JsFunction(native: (List<Object?> a, Object? t) {
        if (a.isEmpty) return undefined;
        _variableBag[_toDisplay(a[0])] = a.length > 1 ? a[1] : '';
        return undefined;
      }),
    };
    for (final String name in <String>['source', 'book', 'chapter']) {
      final Object? existing = env.vars[name];
      if (existing is Map) {
        final Map<String, Object?> merged = <String, Object?>{
          ...variableHost,
          ...existing,
        };
        env.declare(name, merged);
      } else if (existing == null) {
        env.declare(name, Map<String, Object?>.from(variableHost));
      }
    }
  }

  static final JsFunction _md5 = JsFunction(
    native: (List<Object?> a, Object? t) => a.isEmpty
        ? ''
        : md5.convert(utf8.encode(_toDisplayStatic(a[0]))).toString(),
  );

  static String _toDisplayStatic(Object? v) => v == null ? 'null' : '$v';

  String _formatDate(DateTime t, String pattern) {
    String two(int v) => v.toString().padLeft(2, '0');
    return pattern
        .replaceAll('yyyy', '${t.year}')
        .replaceAll('MM', two(t.month))
        .replaceAll('dd', two(t.day))
        .replaceAll('HH', two(t.hour))
        .replaceAll('mm', two(t.minute))
        .replaceAll('ss', two(t.second));
  }

  Map<String, Object?> _mathObject() => <String, Object?>{
        'PI': math.pi,
        'E': math.e,
        'floor': _num1((num v) => v.floorToDouble()),
        'ceil': _num1((num v) => v.ceilToDouble()),
        'round': _num1((num v) => v.roundToDouble()),
        'abs': _num1((num v) => v.abs()),
        'sqrt': _num1((num v) => math.sqrt(v)),
        'trunc': _num1((num v) => v.truncateToDouble()),
        'log': _num1((num v) => math.log(v)),
        'pow': JsFunction(
            native: (List<Object?> a, Object? t) => a.length < 2
                ? double.nan
                : math.pow(_toNumberStatic(a[0]), _toNumberStatic(a[1]))),
        'max': JsFunction(
            native: (List<Object?> a, Object? t) => a.isEmpty
                ? double.negativeInfinity
                : a.map(_toNumberStatic).reduce(math.max)),
        'min': JsFunction(
            native: (List<Object?> a, Object? t) => a.isEmpty
                ? double.infinity
                : a.map(_toNumberStatic).reduce(math.min)),
        'random': JsFunction(
            native: (List<Object?> a, Object? t) => math.Random().nextDouble()),
      };

  static num _toNumberStatic(Object? v) {
    if (v is num) return v;
    if (v is bool) return v ? 1 : 0;
    if (v is String) return num.tryParse(v.trim()) ?? double.nan;
    return double.nan;
  }

  JsFunction _num1(num Function(num) f) => JsFunction(
      native: (List<Object?> a, Object? t) =>
          a.isEmpty ? double.nan : f(_toNumberStatic(a[0])));

  Map<String, Object?> _jsonObject() => <String, Object?>{
        'parse': JsFunction(native: (List<Object?> a, Object? t) {
          if (a.isEmpty) return undefined;
          return jsonDecode(_toDisplayStatic(a[0]));
        }),
        'stringify': JsFunction(native: (List<Object?> a, Object? t) {
          if (a.isEmpty) return undefined;
          return jsonEncode(_plain(a[0]));
        }),
      };

  Object? _plain(Object? v) {
    if (v is JsUndefined) return null;
    if (v is List) return v.map(_plain).toList();
    if (v is Map) {
      final Map<String, Object?> out = <String, Object?>{};
      v.forEach((Object? k, Object? val) {
        if (val is JsFunction) return;
        out['$k'] = _plain(val);
      });
      return out;
    }
    return v;
  }
}
