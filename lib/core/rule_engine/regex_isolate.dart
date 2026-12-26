import 'dart:async';
import 'dart:isolate';

import '../utils/logger.dart';

/// 正则求值超时。
class RegexTimeoutException implements Exception {
  const RegexTimeoutException();

  @override
  String toString() => '正则求值超时';
}

/// 正则表达式无效。
class RegexPatternException implements Exception {
  const RegexPatternException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 单次正则求值的默认超时；超时后立即终止求值 isolate。
const Duration kRegexTimeout = Duration(seconds: 5);

/// 累计启动的求值 isolate 数量（测试用）。
int debugRegexIsolateSpawnCount = 0;

/// 在独立 isolate 中执行首次匹配，返回 `[group0, group1, ...]`；无匹配返回 null。
Future<List<String?>?> regexFirstMatchInIsolate(
  String pattern,
  String input, {
  Duration timeout = kRegexTimeout,
}) async {
  final Object? value = await _runRegexJob(<String, Object?>{
    'op': 'match',
    'pattern': pattern,
    'input': input,
  }, timeout);
  return value as List<String?>?;
}

/// 在独立 isolate 中执行 `##pattern##replacement##` 替换。
Future<String> regexReplaceInIsolate(
  String pattern,
  String input,
  String? replacement, {
  Duration timeout = kRegexTimeout,
}) async {
  final Object? value = await _runRegexJob(<String, Object?>{
    'op': 'replace',
    'pattern': pattern,
    'input': input,
    'replacement': replacement,
  }, timeout);
  return value as String;
}

/// 在同一个 isolate 中依次替换多条文本；超时按整批计算。
Future<List<String>> regexReplaceManyInIsolate(
  String pattern,
  List<String> inputs,
  String? replacement, {
  Duration timeout = kRegexTimeout,
}) async {
  if (inputs.isEmpty) return const <String>[];
  final Object? value = await _runRegexJob(<String, Object?>{
    'op': 'replaceMany',
    'pattern': pattern,
    'inputs': inputs,
    'replacement': replacement,
  }, timeout);
  return (value as List<Object?>).cast<String>();
}

/// 在同一个 isolate 中按顺序应用 `##pattern##replacement##...` 规则链；无效正则跳过该组。
Future<String> regexReplaceChainInIsolate(
  String rule,
  String input, {
  Duration timeout = kRegexTimeout,
}) async {
  final Object? value = await _runRegexJob(<String, Object?>{
    'op': 'replaceChain',
    'rule': rule,
    'input': input,
  }, timeout);
  final Map<Object?, Object?> data = value! as Map<Object?, Object?>;
  final List<Object?> invalid = data['invalid']! as List<Object?>;
  for (int i = 0; i + 1 < invalid.length; i += 2) {
    log.w('source', '替换规则无效，已跳过：${invalid[i]}',
        detail: '${invalid[i + 1]}');
  }
  return data['text']! as String;
}

Future<Object?> _runRegexJob(
  Map<String, Object?> job,
  Duration timeout,
) async {
  final ReceivePort port = ReceivePort();
  final Completer<Object?> completer = Completer<Object?>();
  Isolate? isolate;
  Timer? timer;
  StreamSubscription<Object?>? subscription;
  try {
    debugRegexIsolateSpawnCount++;
    isolate = await Isolate.spawn<List<Object?>>(
      _regexEntry,
      <Object?>[port.sendPort, job],
      onError: port.sendPort,
    );
    timer = Timer(timeout, () {
      if (completer.isCompleted) return;
      isolate?.kill(priority: Isolate.immediate);
      completer.completeError(const RegexTimeoutException());
    });
    subscription = port.listen((Object? message) {
      if (completer.isCompleted) return;
      if (message is Map) {
        if (message['ok'] == true) {
          completer.complete(message['value']);
        } else {
          completer.completeError(RegexPatternException('${message['error']}'));
        }
        return;
      }
      if (message is List && message.isNotEmpty) {
        completer.completeError(RegexPatternException('${message.first}'));
      }
    });
    return await completer.future;
  } finally {
    timer?.cancel();
    await subscription?.cancel();
    port.close();
  }
}

void _regexEntry(List<Object?> args) {
  final SendPort port = args[0] as SendPort;
  final Map<Object?, Object?> job = args[1] as Map<Object?, Object?>;
  final String op = job['op'] as String;
  try {
    if (op == 'match') {
      final String pattern = job['pattern'] as String;
      final String input = job['input'] as String;
      final RegExp re = RegExp(pattern, multiLine: true);
      final RegExpMatch? match = re.firstMatch(input);
      final List<String?>? groups = match == null
          ? null
          : <String?>[
              match.group(0),
              for (int i = 1; i <= match.groupCount; i++) match.group(i),
            ];
      port.send(<String, Object?>{'ok': true, 'value': groups});
    } else if (op == 'replaceMany') {
      final String pattern = job['pattern'] as String;
      final List<String> inputs = (job['inputs'] as List<Object?>)
          .map((Object? e) => e as String)
          .toList();
      final String? replacement = job['replacement'] as String?;
      final RegExp re = RegExp(pattern, multiLine: true, dotAll: true);
      final List<String> out = <String>[
        for (final String input in inputs) _replaceText(re, input, replacement),
      ];
      port.send(<String, Object?>{'ok': true, 'value': out});
    } else if (op == 'replaceChain') {
      final String rule = job['rule'] as String;
      final String input = job['input'] as String;
      String out = input;
      final List<Object?> invalid = <Object?>[];
      final List<String> parts = rule.split('##');
      for (int i = 1; i < parts.length; i += 2) {
        final String pattern = parts[i];
        if (pattern.isEmpty) continue;
        final String replacement = i + 1 < parts.length ? parts[i + 1] : '';
        try {
          final RegExp re = RegExp(pattern, multiLine: true, dotAll: true);
          out = _replaceText(re, out, replacement.isEmpty ? null : replacement);
        } catch (e) {
          invalid.add(pattern);
          invalid.add('$e');
        }
      }
      port.send(<String, Object?>{
        'ok': true,
        'value': <String, Object?>{'text': out, 'invalid': invalid},
      });
    } else {
      final String pattern = job['pattern'] as String;
      final String input = job['input'] as String;
      final String? replacement = job['replacement'] as String?;
      final RegExp re = RegExp(pattern, multiLine: true, dotAll: true);
      port.send(<String, Object?>{
        'ok': true,
        'value': _replaceText(re, input, replacement),
      });
    }
  } on FormatException catch (e) {
    port.send(<String, Object?>{'ok': false, 'error': e.message});
  } catch (e) {
    port.send(<String, Object?>{'ok': false, 'error': '$e'});
  }
}

String _replaceText(RegExp re, String input, String? replacement) {
  if (replacement == null || replacement.isEmpty) {
    return input.replaceAll(re, '');
  }
  return input.replaceAllMapped(re, (Match m) {
    String rep = replacement;
    for (int i = m.groupCount; i >= 0; i--) {
      final String? g = m.group(i);
      rep = rep.replaceAll('\$$i', g ?? '');
    }
    return rep;
  });
}
