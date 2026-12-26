import 'dart:async';
import 'dart:isolate';

import '../utils/logger.dart';
import 'chapter_rule.dart';
import 'encoding.dart';
import 'txt_parser.dart';

class _ParseRequest {
  _ParseRequest({
    required this.path,
    required this.encoding,
    required this.rule,
    required this.fallbackChunkChars,
    required this.reply,
    required this.cancelPort,
  });

  final String path;
  final TextEncoding? encoding;
  final ChapterRule rule;
  final int fallbackChunkChars;
  final SendPort reply;
  final SendPort cancelPort;
}

class _Progress {
  const _Progress(this.read, this.total);
  final int read;
  final int total;
}

class _Failure {
  const _Failure(this.message, this.detail, this.cancelled);
  final String message;
  final String? detail;
  final bool cancelled;
}

/// TXT 解析整体超时的默认值。
const Duration kTxtParseTimeout = Duration(seconds: 60);

/// 解析超时：isolate 已被强制终止。
class TxtParseTimeoutException implements Exception {
  const TxtParseTimeoutException(this.timeout);

  final Duration timeout;

  @override
  String toString() => timeout.inSeconds >= 1
      ? '解析超时（超过 ${timeout.inSeconds} 秒），已终止'
      : '解析超时（超过 ${timeout.inMilliseconds} 毫秒），已终止';
}

/// 在专用 isolate 中解析 TXT 并流式回传进度。
class TxtParseIsolate {
  static Future<TxtParseResult> run({
    required String path,
    TextEncoding? encoding,
    ChapterRule rule = const ChapterRule(),
    int fallbackChunkChars = TxtParser.defaultFallbackChunkChars,
    void Function(int read, int total)? onProgress,
    CancelToken? cancelToken,
    Duration timeout = kTxtParseTimeout,
  }) async {
    final ReceivePort receive = ReceivePort();
    final ReceivePort cancelReceive = ReceivePort();

    final Completer<TxtParseResult> completer = Completer<TxtParseResult>();
    StreamSubscription<dynamic>? subscription;

    subscription = receive.listen((dynamic message) {
      if (message is _Progress) {
        onProgress?.call(message.read, message.total);
        return;
      }
      if (message is TxtParseResult) {
        if (!completer.isCompleted) completer.complete(message);
        return;
      }
      if (message is _Failure) {
        if (!completer.isCompleted) {
          completer.completeError(
            message.cancelled
                ? const ParseCancelled()
                : StateError(message.detail ?? message.message),
          );
        }
        return;
      }
      if (message is List && message.isNotEmpty) {
        if (!completer.isCompleted) {
          completer.completeError(StateError('解析 isolate 异常：${message.first}'));
        }
      }
    });

    SendPort? isolateControl;
    final StreamSubscription<dynamic> cancelSub =
        cancelReceive.listen((dynamic message) {
      if (message is SendPort) {
        isolateControl = message;
        if (cancelToken?.isCancelled ?? false) message.send('cancel');
        return;
      }
      if (message == 'cancel') {
        cancelToken?._markCancelled();
        isolateControl?.send('cancel');
      }
    });

    cancelToken?._bind(() {
      cancelReceive.sendPort.send('cancel');
    });

    Isolate? isolate;
    Timer? timer;
    try {
      isolate = await Isolate.spawn<_ParseRequest>(
        _entry,
        _ParseRequest(
          path: path,
          encoding: encoding,
          rule: rule,
          fallbackChunkChars: fallbackChunkChars,
          reply: receive.sendPort,
          cancelPort: cancelReceive.sendPort,
        ),
        debugName: 'komo-txt-parse',
        errorsAreFatal: true,
        onError: receive.sendPort,
      );
      timer = Timer(timeout, () {
        if (completer.isCompleted) return;
        isolate?.kill(priority: Isolate.immediate);
        completer.completeError(TxtParseTimeoutException(timeout));
      });
      return await completer.future;
    } finally {
      timer?.cancel();
      await subscription.cancel();
      await cancelSub.cancel();
      receive.close();
      cancelReceive.close();
    }
  }

  static void _entry(_ParseRequest request) {
    bool cancelled = false;
    final ReceivePort control = ReceivePort();
    control.listen((dynamic message) {
      if (message == 'cancel') cancelled = true;
    });
    request.cancelPort.send(control.sendPort);

    () async {
      try {
        final TxtParser parser = TxtParser();
        final TxtParseResult result = await parser.parse(
          path: request.path,
          encodingOverride: request.encoding,
          rule: request.rule,
          fallbackChunkChars: request.fallbackChunkChars,
          onProgress: (int read, int total) {
            request.reply.send(_Progress(read, total));
          },
          isCancelled: () => cancelled,
        );
        request.reply.send(result);
      } on ParseCancelled {
        request.reply.send(const _Failure('解析已取消', null, true));
      } catch (e, st) {
        log.e('txt', '解析失败：${request.path}', detail: '$e\n$st');
        request.reply.send(_Failure('$e', st.toString(), false));
      } finally {
        control.close();
      }
    }();
  }
}

/// UI 与 isolate 共享的协作式取消。
class CancelToken {
  CancelToken();

  bool _cancelled = false;
  void Function()? _onCancel;

  bool get isCancelled => _cancelled;

  void _bind(void Function() action) => _onCancel = action;

  void _markCancelled() => _cancelled = true;

  void cancel() {
    _cancelled = true;
    _onCancel?.call();
  }
}
