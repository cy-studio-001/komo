import 'dart:async';
import 'dart:isolate';

import '../utils/errors.dart';
import '../utils/logger.dart';
import 'js_interpreter.dart';
import 'js_parser.dart';

class _JsRequest {
  _JsRequest(this.script, this.bindings, this.port, this.stepBudget);
  final String script;
  final Map<String, Object?> bindings;
  final SendPort port;
  final int stepBudget;
}

class _JsResponse {
  _JsResponse.ok(this.value, {this.variables})
      : error = null,
        stack = null,
        timedOut = false;
  _JsResponse.error(this.error, this.stack)
      : value = null,
        timedOut = false,
        variables = null;
  _JsResponse.timeout()
      : value = null,
        error = '脚本执行超时',
        stack = null,
        timedOut = true,
        variables = null;

  final Object? value;
  final String? error;
  final String? stack;
  final bool timedOut;

  /// 执行后的变量包，回传宿主持久化。
  final Map<String, Object?>? variables;
}

/// 在一次性 isolate 中执行书源 JS：硬超时、指令预算、无 IO。
class JsSandbox {
  JsSandbox(
      {this.defaultTimeout = const Duration(seconds: 5),
      this.stepBudget = 400000});

  final Duration defaultTimeout;
  final int stepBudget;

  /// 跨步骤变量包；执行后把变更写回调用方 map。
  Future<Object?> evaluate({
    required String script,
    Map<String, Object?> bindings = const <String, Object?>{},
    Duration? timeout,
    Map<String, Object?>? variables,
  }) async {
    final String trimmed = script.trim();
    if (trimmed.isEmpty) return null;
    final Map<String, Object?> requestBindings = <String, Object?>{
      ...bindings,
      if (variables != null)
        komoVariableBagBinding: Map<String, Object?>.from(variables),
    };
    final ReceivePort receive = ReceivePort();
    Isolate? isolate;
    try {
      isolate = await Isolate.spawn<_JsRequest>(
        _jsIsolateMain,
        _JsRequest(trimmed, requestBindings, receive.sendPort, stepBudget),
        errorsAreFatal: true,
        debugName: 'komo-js',
      );
      final _JsResponse response = await receive.first.timeout(
        timeout ?? defaultTimeout,
        onTimeout: () => _JsResponse.timeout(),
      );
      if (response.timedOut) {
        isolate.kill(priority: Isolate.immediate);
        log.w('js', '脚本执行超时，已终止 isolate');
        throw JsSandboxException(
          '书源脚本执行超时（${(timeout ?? defaultTimeout).inSeconds}s），已终止',
          timedOut: true,
        );
      }
      if (response.error != null) {
        throw JsSandboxException(
          '书源脚本错误：${response.error}',
          stack: response.stack,
        );
      }
      if (variables != null && response.variables != null) {
        variables
          ..clear()
          ..addAll(response.variables!);
      }
      return response.value;
    } on JsSandboxException {
      rethrow;
    } on TimeoutException {
      isolate?.kill(priority: Isolate.immediate);
      throw JsSandboxException('书源脚本执行超时，已终止', timedOut: true);
    } catch (e, st) {
      throw JsSandboxException('书源脚本执行失败', detail: '$e\n$st');
    } finally {
      receive.close();
      isolate?.kill(priority: Isolate.immediate);
    }
  }

  /// 快捷执行脚本并强制返回字符串。
  Future<String?> evaluateString({
    required String script,
    Map<String, Object?> bindings = const <String, Object?>{},
  }) async {
    final Object? result = await evaluate(script: script, bindings: bindings);
    if (result == null) return null;
    return '$result';
  }
}

void _jsIsolateMain(_JsRequest request) {
  Object? payload;
  try {
    final List<Token> tokens = Lexer(request.script).tokenize();
    final List<Stmt> program = Parser(tokens).parseProgram();
    final JsInterpreter interpreter =
        JsInterpreter(stepBudget: request.stepBudget);
    final bool hasBag = request.bindings.containsKey(komoVariableBagBinding);
    final Object? raw = interpreter.run(program, bindings: request.bindings);
    payload = _sanitize(raw);
    request.port.send(
      _JsResponse.ok(
        payload,
        // 变量包必须与 payload 一样经过 sanitize，否则 isolate 边界会抛异常。
        variables: hasBag
            ? (_sanitize(interpreter.variableBag) as Map<String, Object?>?) ??
                <String, Object?>{}
            : null,
      ),
    );
  } on JsBudgetExceeded {
    request.port.send(
      _JsResponse.error('脚本执行超出指令预算（可能存在死循环）', null),
    );
  } on JsException catch (e) {
    request.port.send(_JsResponse.error(e.message, e.stack));
  } on FormatException catch (e) {
    request.port.send(_JsResponse.error('脚本语法错误：${e.message}', null));
  } catch (e, st) {
    request.port.send(_JsResponse.error('$e', st.toString()));
  }
}

Object? _sanitize(Object? value) {
  if (value == null) return null;
  if (value is num || value is String || value is bool) return value;
  if (value is List) return value.map(_sanitize).toList();
  if (value is Map) {
    final Map<String, Object?> out = <String, Object?>{};
    value.forEach((Object? k, Object? v) {
      out['$k'] = _sanitize(v);
    });
    return out;
  }
  if (value is JsUndefined) return null;
  return '$value';
}
