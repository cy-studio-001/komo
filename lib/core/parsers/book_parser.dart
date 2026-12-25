import '../txt_parser/chapter_rule.dart';
import '../txt_parser/encoding.dart';
import '../txt_parser/txt_parser.dart';

/// 统一解析契约：TXT 与 EPUB 均产出规范化 UTF-8 文本的字节区间目录。
abstract class BookParser {
  String get format;

  Future<BookParseResult> parse({
    required String path,
    TextEncoding? encodingOverride,
    ChapterRule rule = const ChapterRule(),
    void Function(int read, int total)? onProgress,
    bool Function()? isCancelled,
  });
}

class BookParseResult {
  const BookParseResult({
    required this.format,
    required this.title,
    required this.chapters,
    required this.totalBytes,
    required this.totalChars,
    required this.encoding,
    required this.encodingConfident,
    required this.usedFallback,
    required this.fallbackChunkChars,
    required this.warnings,
    required this.volumes,
    this.author,
    this.description,
    this.language,
    this.coverBytes,
    this.normalizedTextPath,
    this.normalizedText,
    this.encodingNote,
  });

  final String format;
  final String title;
  final String? author;
  final String? description;
  final String? language;
  final List<int>? coverBytes;

  /// EPUB 规范化文本的缓存路径（偏移指向该文件）。
  final String? normalizedTextPath;

  /// EPUB 规范化后的文本内容，由导入流程写入缓存。
  final String? normalizedText;

  final List<ParsedChapter> chapters;
  final int totalBytes;
  final int totalChars;
  final TextEncoding encoding;
  final bool encodingConfident;
  final String? encodingNote;
  final bool usedFallback;
  final int fallbackChunkChars;
  final List<String> warnings;
  final List<String> volumes;

  bool get hasVolumes => volumes.isNotEmpty;
}
