import 'dart:async';

import 'package:flutter/foundation.dart';

/// 防抖：高频写入在停止后统一落盘。
class Debouncer {
  Debouncer({this.duration = const Duration(milliseconds: 400)});

  final Duration duration;
  Timer? _timer;

  void run(VoidCallback action) {
    _timer?.cancel();
    _timer = Timer(duration, action);
  }

  /// 立即执行待触发动作（离页时调用）。
  void flush(VoidCallback action) {
    _timer?.cancel();
    _timer = null;
    action();
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
  }

  void dispose() => cancel();
}

/// 节流：丢弃过快到达的调用，用于滚动时的进度保存。
class Throttler {
  Throttler({this.interval = const Duration(milliseconds: 800)});

  final Duration interval;
  DateTime? _last;
  Timer? _tail;

  void run(VoidCallback action) {
    final DateTime now = DateTime.now();
    if (_last == null || now.difference(_last!) >= interval) {
      _last = now;
      action();
      return;
    }
    _tail?.cancel();
    _tail = Timer(interval, () {
      _last = DateTime.now();
      action();
    });
  }

  void dispose() {
    _tail?.cancel();
    _tail = null;
  }
}
