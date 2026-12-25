import 'dart:math';

const String _alphabet = '0123456789abcdefghijklmnopqrstuvwxyz';

/// 时间前缀 + 随机数的短 ID。
String newId([String prefix = '']) {
  final int now = DateTime.now().microsecondsSinceEpoch;
  final Random rnd = Random();
  final StringBuffer tail = StringBuffer();
  for (int i = 0; i < 6; i++) {
    tail.write(_alphabet[rnd.nextInt(_alphabet.length)]);
  }
  return '$prefix${now.toRadixString(36)}${tail.toString()}';
}

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  const List<String> units = <String>['KB', 'MB', 'GB', 'TB'];
  double value = bytes / 1024;
  int unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${value.toStringAsFixed(value >= 10 ? 0 : 1)} ${units[unit]}';
}

String formatReadingSpan(int seconds) {
  if (seconds <= 0) return '0 分钟';
  if (seconds < 60) return '$seconds 秒';
  final int h = seconds ~/ 3600;
  final int m = (seconds % 3600) ~/ 60;
  if (h == 0) return '$m 分钟';
  return m == 0 ? '$h 小时' : '$h 小时 $m 分';
}

String formatCount(int n) {
  if (n >= 100000000) return '${(n / 100000000).toStringAsFixed(1)} 亿';
  if (n >= 10000) return '${(n / 10000).toStringAsFixed(1)} 万';
  return '$n';
}

String relativeTime(DateTime t) {
  final Duration diff = DateTime.now().difference(t);
  if (diff.inSeconds < 60) return '刚刚';
  if (diff.inMinutes < 60) return '${diff.inMinutes} 分钟前';
  if (diff.inHours < 24) return '${diff.inHours} 小时前';
  if (diff.inDays < 7) return '${diff.inDays} 天前';
  return '${t.year}/${t.month.toString().padLeft(2, '0')}/${t.day.toString().padLeft(2, '0')}';
}

String formatPercent(double v) =>
    '${(v.clamp(0, 1) * 100).toStringAsFixed(v >= 0.995 ? 0 : 1)}%';
