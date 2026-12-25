import '../../core/txt_parser/txt_parser.dart';

/// 目录项。
class Chapter {
  const Chapter({
    required this.id,
    required this.bookId,
    required this.index,
    required this.title,
    required this.rawTitle,
    required this.startByte,
    required this.endByte,
    required this.charStart,
    required this.charCount,
    this.volumeTitle,
    this.isEmpty = false,
    this.sourceUrl,
  });

  final int id;
  final String bookId;
  final int index;
  final String title;
  final String rawTitle;
  final int startByte;
  final int endByte;
  final int charStart;
  final int charCount;
  final String? volumeTitle;
  final bool isEmpty;

  /// 书源章节的绝对地址。
  final String? sourceUrl;

  Chapter copyWith({String? title, int? startByte, int? charStart}) => Chapter(
        id: id,
        bookId: bookId,
        index: index,
        title: title ?? this.title,
        rawTitle: rawTitle,
        startByte: startByte ?? this.startByte,
        endByte: endByte,
        charStart: charStart ?? this.charStart,
        charCount: charCount,
        volumeTitle: volumeTitle,
        isEmpty: isEmpty,
        sourceUrl: sourceUrl,
      );

  Map<String, Object?> toMap() => <String, Object?>{
        'id': id == 0 ? null : id,
        'bookId': bookId,
        'idx': index,
        'title': title,
        'rawTitle': rawTitle,
        'startByte': startByte,
        'endByte': endByte,
        'charStart': charStart,
        'charCount': charCount,
        'volumeTitle': volumeTitle,
        'sourceUrl': sourceUrl,
        'isEmpty': isEmpty ? 1 : 0,
      };

  factory Chapter.fromMap(Map<String, Object?> m) => Chapter(
        id: (m['id'] as int?) ?? 0,
        bookId: m['bookId'] as String,
        index: (m['idx'] as int?) ?? 0,
        title: (m['title'] as String?) ?? '',
        rawTitle: (m['rawTitle'] as String?) ?? '',
        startByte: (m['startByte'] as int?) ?? 0,
        endByte: (m['endByte'] as int?) ?? 0,
        charStart: (m['charStart'] as int?) ?? 0,
        charCount: (m['charCount'] as int?) ?? 0,
        volumeTitle: m['volumeTitle'] as String?,
        sourceUrl: m['sourceUrl'] as String?,
        isEmpty: (m['isEmpty'] as int?) == 1,
      );

  static Chapter fromParsed(String bookId, ParsedChapter c) => Chapter(
        id: 0,
        bookId: bookId,
        index: c.index,
        title: c.title,
        rawTitle: c.rawTitle,
        startByte: c.startByte,
        endByte: c.endByte,
        charStart: c.charStart,
        charCount: c.charCount,
        volumeTitle: c.volumeTitle,
        isEmpty: c.isEmpty,
      );
}
