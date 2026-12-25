import 'dart:async';
import 'dart:collection';
import 'dart:developer' as developer;

enum LogLevel { debug, info, warn, error }

class LogEntry {
  LogEntry(this.level, this.tag, this.message, {this.detail, DateTime? at})
      : at = at ?? DateTime.now();

  final LogLevel level;
  final String tag;
  final String message;
  final String? detail;
  final DateTime at;

  String get line =>
      '${at.toIso8601String()} [${level.name.toUpperCase()}] $tag · $message'
      '${detail == null ? '' : '\n    $detail'}';
}

/// 内存日志环形缓冲；仅在用户导出时落盘。
class AppLogger {
  AppLogger._();

  static final AppLogger instance = AppLogger._();

  static const int _capacity = 500;
  final ListQueue<LogEntry> _entries = ListQueue<LogEntry>();
  final StreamController<LogEntry> _controller =
      StreamController<LogEntry>.broadcast();

  LogLevel minLevel = LogLevel.debug;

  Stream<LogEntry> get stream => _controller.stream;

  List<LogEntry> get entries => List<LogEntry>.unmodifiable(_entries);

  void log(LogLevel level, String tag, Object message, {Object? detail}) {
    if (level.index < minLevel.index) return;
    final LogEntry entry = LogEntry(
      level,
      tag,
      '$message',
      detail: detail?.toString(),
    );
    _entries.addLast(entry);
    while (_entries.length > _capacity) {
      _entries.removeFirst();
    }
    if (level == LogLevel.error) {
      developer.log(entry.line, name: 'KOMO/$tag');
    }
    _emit(entry);
  }

  void _emit(LogEntry entry) {
    if (_controller.isClosed) return;
    runZonedGuarded(
      () => _controller.add(entry),
      (Object error, StackTrace stack) =>
          developer.log('日志监听器异常：$error', name: 'KOMO/logger'),
    );
  }

  void d(String tag, Object msg, {Object? detail}) =>
      log(LogLevel.debug, tag, msg, detail: detail);
  void i(String tag, Object msg, {Object? detail}) =>
      log(LogLevel.info, tag, msg, detail: detail);
  void w(String tag, Object msg, {Object? detail}) =>
      log(LogLevel.warn, tag, msg, detail: detail);
  void e(String tag, Object msg, {Object? detail}) =>
      log(LogLevel.error, tag, msg, detail: detail);

  String export() => _entries.map((LogEntry e) => e.line).join('\n');

  void clear() {
    _entries.clear();
  }
}

final AppLogger log = AppLogger.instance;
