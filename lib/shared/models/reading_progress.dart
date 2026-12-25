/// 阅读位置：翻页时节流持久化，生命周期变化时立即保存。
class ReadingProgress {
  const ReadingProgress({
    required this.bookId,
    required this.chapterIndex,
    required this.chapterId,
    required this.charOffset,
    required this.pageIndex,
    required this.percent,
    required this.updatedAt,
    this.chapterTitle,
    this.volumeTitle,
    this.scrollOffset = 0,
  });

  final String bookId;
  final int chapterIndex;
  final int chapterId;

  /// 章内字符偏移，不受字号/字体变化影响。
  final int charOffset;
  final int pageIndex;

  /// 全书进度，范围 0..1。
  final double percent;
  final DateTime updatedAt;
  final String? chapterTitle;
  final String? volumeTitle;
  final double scrollOffset;

  static ReadingProgress empty(String bookId) => ReadingProgress(
        bookId: bookId,
        chapterIndex: 0,
        chapterId: 0,
        charOffset: 0,
        pageIndex: 0,
        percent: 0,
        updatedAt: DateTime.now(),
      );

  ReadingProgress copyWith({
    int? chapterIndex,
    int? chapterId,
    int? charOffset,
    int? pageIndex,
    double? percent,
    String? chapterTitle,
    String? volumeTitle,
    double? scrollOffset,
    DateTime? updatedAt,
  }) =>
      ReadingProgress(
        bookId: bookId,
        chapterIndex: chapterIndex ?? this.chapterIndex,
        chapterId: chapterId ?? this.chapterId,
        charOffset: charOffset ?? this.charOffset,
        pageIndex: pageIndex ?? this.pageIndex,
        percent: percent ?? this.percent,
        chapterTitle: chapterTitle ?? this.chapterTitle,
        volumeTitle: volumeTitle ?? this.volumeTitle,
        scrollOffset: scrollOffset ?? this.scrollOffset,
        updatedAt: updatedAt ?? DateTime.now(),
      );

  Map<String, Object?> toMap() => <String, Object?>{
        'bookId': bookId,
        'chapterIndex': chapterIndex,
        'chapterId': chapterId,
        'charOffset': charOffset,
        'pageIndex': pageIndex,
        'percent': percent,
        'updatedAt': updatedAt.millisecondsSinceEpoch,
        'chapterTitle': chapterTitle,
        'volumeTitle': volumeTitle,
        'scrollOffset': scrollOffset,
      };

  factory ReadingProgress.fromMap(Map<String, Object?> m) => ReadingProgress(
        bookId: m['bookId'] as String,
        chapterIndex: (m['chapterIndex'] as int?) ?? 0,
        chapterId: (m['chapterId'] as int?) ?? 0,
        charOffset: (m['charOffset'] as int?) ?? 0,
        pageIndex: (m['pageIndex'] as int?) ?? 0,
        percent: (m['percent'] as num?)?.toDouble() ?? 0,
        updatedAt: DateTime.fromMillisecondsSinceEpoch(
          (m['updatedAt'] as int?) ?? 0,
        ),
        chapterTitle: m['chapterTitle'] as String?,
        volumeTitle: m['volumeTitle'] as String?,
        scrollOffset: (m['scrollOffset'] as num?)?.toDouble() ?? 0,
      );
}

class ReadingStats {
  const ReadingStats({
    this.todaySeconds = 0,
    this.totalSeconds = 0,
    this.totalChars = 0,
    this.days = 0,
    this.streak = 0,
  });

  final int todaySeconds;
  final int totalSeconds;
  final int totalChars;
  final int days;
  final int streak;
}
