import 'dart:convert';

import 'reading_progress.dart';

enum BookOrigin {
  local('local', '本地'),
  source('source', '书源');

  const BookOrigin(this.id, this.label);
  final String id;
  final String label;

  static BookOrigin fromId(String? id) => BookOrigin.values.firstWhere(
        (BookOrigin o) => o.id == id,
        orElse: () => BookOrigin.local,
      );
}

enum ReadingStatus {
  none('none', '未标记'),
  reading('reading', '在读'),
  finished('finished', '已读'),
  wanted('wanted', '想读');

  const ReadingStatus(this.id, this.label);
  final String id;
  final String label;

  static ReadingStatus fromId(String? id) => ReadingStatus.values.firstWhere(
        (ReadingStatus s) => s.id == id,
        orElse: () => ReadingStatus.none,
      );
}

class Book {
  const Book({
    required this.id,
    required this.libraryId,
    required this.title,
    required this.author,
    required this.origin,
    required this.format,
    required this.encoding,
    required this.addedAt,
    required this.updatedAt,
    this.coverPath,
    this.description,
    this.tags = const <String>[],
    this.series,
    this.status = ReadingStatus.none,
    this.pinned = false,
    this.sortWeight = 0,
    this.localPath,
    this.sourceFilePath,
    this.fileSize = 0,
    this.fileHash,
    this.originUrl,
    this.originSourceId,
    this.tocUrl,
    this.metadataDirty = const <String>{},
    this.missing = false,
    this.lastOpenedAt,
    this.chapterCount = 0,
    this.totalChars = 0,
    this.parseWarning,
    this.parsedAt,
    this.progress,
  });

  final String id;
  final String libraryId;
  final String title;
  final String author;

  /// 书源书首次获取前为空。
  final String? coverPath;
  final String? description;
  final List<String> tags;
  final String? series;

  final ReadingStatus status;
  final bool pinned;
  final int sortWeight;

  final BookOrigin origin;
  final String format;
  final String encoding;

  /// 阅读路径：原始 TXT 或 EPUB 规范化文本缓存。
  final String? localPath;

  /// EPUB 源文件路径（用于重新定位）。
  final String? sourceFilePath;

  final int fileSize;
  final String? fileHash;

  final String? originUrl;
  final String? originSourceId;
  final String? tocUrl;

  /// 用户手动编辑过的字段名列表（JSON）。
  final Set<String> metadataDirty;

  /// 文件已丢失，但保留元数据与进度。
  final bool missing;

  final DateTime addedAt;
  final DateTime updatedAt;
  final DateTime? lastOpenedAt;
  final DateTime? parsedAt;

  final int chapterCount;
  final int totalChars;

  /// 非致命解析提示，如“未识别到章节，已按字数切分”。
  final String? parseWarning;

  /// 关联的阅读进度（不在本表持久化）。
  final ReadingProgress? progress;

  bool get isLocal => origin == BookOrigin.local;

  /// 有进度：离开过第 1 章，或第 1 章内已读一段。
  bool get hasProgress =>
      progress != null &&
      (progress!.chapterIndex > 0 || progress!.charOffset > 0);
  bool get isPinned => pinned;

  double get percent => progress?.percent ?? 0;

  String? get volumeLabel => progress?.volumeTitle;

  Book copyWith({
    String? libraryId,
    String? title,
    String? author,
    String? coverPath,
    String? description,
    List<String>? tags,
    String? series,
    ReadingStatus? status,
    bool? pinned,
    int? sortWeight,
    String? localPath,
    String? sourceFilePath,
    int? fileSize,
    String? fileHash,
    String? originUrl,
    String? originSourceId,
    String? tocUrl,
    Set<String>? metadataDirty,
    bool? missing,
    DateTime? lastOpenedAt,
    DateTime? updatedAt,
    int? chapterCount,
    int? totalChars,
    String? parseWarning,
    DateTime? parsedAt,
    ReadingProgress? progress,
    String? encoding,
  }) {
    return Book(
      id: id,
      libraryId: libraryId ?? this.libraryId,
      title: title ?? this.title,
      author: author ?? this.author,
      coverPath: coverPath ?? this.coverPath,
      description: description ?? this.description,
      tags: tags ?? this.tags,
      series: series ?? this.series,
      status: status ?? this.status,
      pinned: pinned ?? this.pinned,
      sortWeight: sortWeight ?? this.sortWeight,
      origin: origin,
      format: format,
      encoding: encoding ?? this.encoding,
      localPath: localPath ?? this.localPath,
      sourceFilePath: sourceFilePath ?? this.sourceFilePath,
      fileSize: fileSize ?? this.fileSize,
      fileHash: fileHash ?? this.fileHash,
      originUrl: originUrl ?? this.originUrl,
      originSourceId: originSourceId ?? this.originSourceId,
      tocUrl: tocUrl ?? this.tocUrl,
      metadataDirty: metadataDirty ?? this.metadataDirty,
      missing: missing ?? this.missing,
      addedAt: addedAt,
      updatedAt: updatedAt ?? this.updatedAt,
      lastOpenedAt: lastOpenedAt ?? this.lastOpenedAt,
      chapterCount: chapterCount ?? this.chapterCount,
      totalChars: totalChars ?? this.totalChars,
      parseWarning: parseWarning ?? this.parseWarning,
      parsedAt: parsedAt ?? this.parsedAt,
      progress: progress ?? this.progress,
    );
  }

  Map<String, Object?> toMap() => <String, Object?>{
        'id': id,
        'libraryId': libraryId,
        'title': title,
        'author': author,
        'coverPath': coverPath,
        'description': description,
        'tags': jsonEncode(tags),
        'series': series,
        'status': status.id,
        'pinned': pinned ? 1 : 0,
        'sortWeight': sortWeight,
        'origin': origin.id,
        'format': format,
        'encoding': encoding,
        'localPath': localPath,
        'sourceFilePath': sourceFilePath,
        'fileSize': fileSize,
        'fileHash': fileHash,
        'originUrl': originUrl,
        'originSourceId': originSourceId,
        'tocUrl': tocUrl,
        'metadataDirty': jsonEncode(metadataDirty.toList()),
        'missing': missing ? 1 : 0,
        'addedAt': addedAt.millisecondsSinceEpoch,
        'updatedAt': updatedAt.millisecondsSinceEpoch,
        'lastOpenedAt': lastOpenedAt?.millisecondsSinceEpoch,
        'chapterCount': chapterCount,
        'totalChars': totalChars,
        'parseWarning': parseWarning,
        'parsedAt': parsedAt?.millisecondsSinceEpoch,
      };

  factory Book.fromMap(Map<String, Object?> m, {ReadingProgress? progress}) {
    return Book(
      id: m['id'] as String,
      libraryId: (m['libraryId'] as String?) ?? '',
      title: (m['title'] as String?) ?? '未命名',
      author: (m['author'] as String?) ?? '',
      coverPath: m['coverPath'] as String?,
      description: m['description'] as String?,
      tags: _decodeList(m['tags']),
      series: m['series'] as String?,
      status: ReadingStatus.fromId(m['status'] as String?),
      pinned: (m['pinned'] as int?) == 1,
      sortWeight: (m['sortWeight'] as int?) ?? 0,
      origin: BookOrigin.fromId(m['origin'] as String?),
      format: (m['format'] as String?) ?? 'txt',
      encoding: (m['encoding'] as String?) ?? 'utf8',
      localPath: m['localPath'] as String?,
      sourceFilePath: m['sourceFilePath'] as String?,
      fileSize: (m['fileSize'] as int?) ?? 0,
      fileHash: m['fileHash'] as String?,
      originUrl: m['originUrl'] as String?,
      originSourceId: m['originSourceId'] as String?,
      tocUrl: m['tocUrl'] as String?,
      metadataDirty: _decodeList(m['metadataDirty']).toSet(),
      missing: (m['missing'] as int?) == 1,
      addedAt: DateTime.fromMillisecondsSinceEpoch((m['addedAt'] as int?) ?? 0),
      updatedAt:
          DateTime.fromMillisecondsSinceEpoch((m['updatedAt'] as int?) ?? 0),
      lastOpenedAt: m['lastOpenedAt'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(m['lastOpenedAt'] as int),
      chapterCount: (m['chapterCount'] as int?) ?? 0,
      totalChars: (m['totalChars'] as int?) ?? 0,
      parseWarning: m['parseWarning'] as String?,
      parsedAt: m['parsedAt'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(m['parsedAt'] as int),
      progress: progress,
    );
  }
}

List<String> _decodeList(Object? raw) {
  if (raw is! String || raw.isEmpty) return const <String>[];
  try {
    final Object? decoded = jsonDecode(raw);
    if (decoded is List) return decoded.map((Object? e) => '$e').toList();
  } catch (_) {}
  return const <String>[];
}

/// 书架支持的排序字段。
enum BookSort {
  recent('recent', '最近阅读'),
  added('added', '添加时间'),
  title('title', '书名'),
  author('author', '作者'),
  progress('progress', '阅读进度');

  const BookSort(this.id, this.label);
  final String id;
  final String label;

  static BookSort fromId(String? id) => BookSort.values.firstWhere(
        (BookSort s) => s.id == id,
        orElse: () => BookSort.recent,
      );
}
