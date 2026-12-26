import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'chapter_rule.dart';
import 'encoding.dart';

/// 章节预览默认读取的字节数。
const int kChapterPreviewMaxBytes = 262144;

/// 章节预览默认超时。
const Duration kChapterPreviewTimeout = Duration(seconds: 5);

/// 测试用：当前存活的预览任务数与历史峰值。
int debugChapterPreviewActiveCount = 0;
int debugChapterPreviewMaxActive = 0;

/// 章节预览超时：扫描 isolate 已被强制终止。
class ChapterPreviewTimeoutException implements Exception {
  const ChapterPreviewTimeoutException();

  @override
  String toString() => '预览超时（正则过于复杂），已终止';
}

/// 章节预览已被更新的请求取消。
class ChapterPreviewCancelledException implements Exception {
  const ChapterPreviewCancelledException();

  @override
  String toString() => '预览已取消';
}

/// 预览任务句柄：可取消正在运行的扫描 isolate。
class ChapterPreviewSession {
  ChapterPreviewSession._(this.result, this._cancel);

  final Future<ChapterPreviewResult> result;
  final void Function() _cancel;
  bool _cancelled = false;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _cancel();
  }
}

/// 章节预览扫描结果。
class ChapterPreviewResult {
  const ChapterPreviewResult({
    required this.hits,
    required this.count,
    required this.isCustomInvalid,
  });

  final List<String> hits;
  final int count;
  final bool isCustomInvalid;
}

class _PreviewRequest {
  const _PreviewRequest({
    required this.path,
    required this.encodingId,
    required this.customPattern,
    required this.customFlags,
    required this.maxBytes,
    required this.reply,
  });

  final String path;
  final String encodingId;
  final String? customPattern;
  final List<String> customFlags;
  final int maxBytes;
  final SendPort reply;
}

class _PreviewFailure implements Exception {
  const _PreviewFailure(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 在独立 isolate 中扫描 TXT 开头部分，返回可取消的任务句柄。
Future<ChapterPreviewSession> startChapterPreviewInIsolate({
  required String path,
  required String encodingId,
  required String? customPattern,
  required List<String> customFlags,
  required int maxBytes,
  Duration timeout = kChapterPreviewTimeout,
}) async {
  final ReceivePort receive = ReceivePort();
  final Completer<ChapterPreviewResult> completer =
      Completer<ChapterPreviewResult>();
  Isolate? isolate;
  Timer? timer;
  StreamSubscription<dynamic>? subscription;
  bool finished = false;
  bool counted = false;

  void releaseActive() {
    if (!counted) return;
    counted = false;
    if (debugChapterPreviewActiveCount > 0) debugChapterPreviewActiveCount--;
  }

  void cancel() {
    if (finished) return;
    finished = true;
    timer?.cancel();
    isolate?.kill(priority: Isolate.immediate);
    releaseActive();
    if (!completer.isCompleted) {
      completer.completeError(const ChapterPreviewCancelledException());
    }
  }

  final ChapterPreviewSession session =
      ChapterPreviewSession._(completer.future, cancel);

  subscription = receive.listen((dynamic message) {
    if (finished || completer.isCompleted) return;
    if (message is ChapterPreviewResult) {
      finished = true;
      timer?.cancel();
      completer.complete(message);
      return;
    }
    if (message is _PreviewFailure) {
      finished = true;
      timer?.cancel();
      completer.completeError(StateError(message.message));
      return;
    }
    if (message is List && message.isNotEmpty) {
      finished = true;
      timer?.cancel();
      completer.completeError(StateError('预览 isolate 异常：${message.first}'));
    }
  });

  unawaited(completer.future
      .then<void>((_) {}, onError: (Object _) {})
      .whenComplete(() async {
    timer?.cancel();
    releaseActive();
    await subscription?.cancel();
    receive.close();
  }));

  try {
    isolate = await Isolate.spawn<_PreviewRequest>(
      _previewEntry,
      _PreviewRequest(
        path: path,
        encodingId: encodingId,
        customPattern: customPattern,
        customFlags: customFlags,
        maxBytes: maxBytes,
        reply: receive.sendPort,
      ),
      debugName: 'komo-chapter-preview',
      errorsAreFatal: true,
      onError: receive.sendPort,
    );
  } catch (e) {
    finished = true;
    await subscription.cancel();
    receive.close();
    rethrow;
  }
  if (!finished) {
    counted = true;
    debugChapterPreviewActiveCount++;
    if (debugChapterPreviewActiveCount > debugChapterPreviewMaxActive) {
      debugChapterPreviewMaxActive = debugChapterPreviewActiveCount;
    }
    timer = Timer(timeout, () {
      if (finished || completer.isCompleted) return;
      finished = true;
      isolate?.kill(priority: Isolate.immediate);
      releaseActive();
      completer.completeError(const ChapterPreviewTimeoutException());
    });
  }
  return session;
}

/// 在独立 isolate 中扫描 TXT 开头部分，返回预览命中的章节标题。
Future<ChapterPreviewResult> runChapterPreviewInIsolate({
  required String path,
  required String encodingId,
  required String? customPattern,
  required List<String> customFlags,
  required int maxBytes,
  Duration timeout = kChapterPreviewTimeout,
}) async {
  final ChapterPreviewSession session = await startChapterPreviewInIsolate(
    path: path,
    encodingId: encodingId,
    customPattern: customPattern,
    customFlags: customFlags,
    maxBytes: maxBytes,
    timeout: timeout,
  );
  return session.result;
}

void _previewEntry(_PreviewRequest request) {
  try {
    final TextEncoding encoding = TextEncoding.fromId(request.encodingId);
    final File file = File(request.path);
    if (!file.existsSync()) {
      throw FileSystemException('文件不存在', request.path);
    }
    final Uint8List bytes;
    final RandomAccessFile raf = file.openSync(mode: FileMode.read);
    try {
      final int length = raf.lengthSync();
      final int readLength =
          length < request.maxBytes ? length : request.maxBytes;
      bytes = raf.readSync(readLength < 0 ? 0 : readLength);
    } finally {
      raf.closeSync();
    }
    final String text = EncodingDetector.decodeFragment(bytes, encoding);
    final ChapterRule rule = ChapterRule(
      customPattern: request.customPattern,
      customFlags: request.customFlags,
    );
    final List<String> hits = <String>[];
    int count = 0;
    for (final String line in text.split(RegExp(r'\r\n|\r|\n'))) {
      final ChapterLineMatch? match = rule.match(line);
      if (match == null) continue;
      count++;
      if (hits.length < 12) {
        hits.add(
            '${match.kind == ChapterLineKind.volume ? '卷' : '章'} · ${match.title}');
      }
    }
    request.reply.send(ChapterPreviewResult(
      hits: hits,
      count: count,
      isCustomInvalid: rule.isCustomInvalid,
    ));
  } catch (e) {
    request.reply.send(_PreviewFailure('$e'));
  }
}
