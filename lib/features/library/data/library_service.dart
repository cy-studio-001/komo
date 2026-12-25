import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../core/epub_parser/epub_parser.dart';
import '../../../core/parsers/book_parser.dart';
import '../../../core/storage/repositories/book_repository.dart';
import '../../../core/storage/repositories/chapter_repository.dart';
import '../../../core/storage/repositories/library_repository.dart';
import '../../../core/storage/repositories/providers.dart';
import '../../../core/txt_parser/chapter_rule.dart';
import '../../../core/txt_parser/encoding.dart';
import '../../../core/txt_parser/parse_isolate.dart';
import '../../../core/txt_parser/txt_parser.dart';
import '../../../core/utils/errors.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/logger.dart';
import '../../../shared/models/book.dart';
import '../../../shared/models/chapter.dart';
import '../../../shared/models/library.dart';

class ScannedFile {
  const ScannedFile(this.path, this.size, this.modified);
  final String path;
  final int size;
  final DateTime modified;
}

class ScanProgress {
  const ScanProgress({
    this.scanned = 0,
    this.total = 0,
    this.current = '',
    this.phase = '正在扫描目录',
  });

  final int scanned;
  final int total;
  final String current;
  final String phase;

  double? get fraction => total <= 0 ? null : (scanned / total).clamp(0, 1);
}

class ImportReport {
  ImportReport();

  final List<Book> imported = <Book>[];
  final List<String> skipped = <String>[];
  final List<MapEntry<String, String>> errors = <MapEntry<String, String>>[];
  int missingMarked = 0;
  int restored = 0;

  String describe() {
    final StringBuffer sb = StringBuffer('新增 ${imported.length} 本');
    if (missingMarked > 0) sb.write(' · 标记丢失 $missingMarked 本');
    if (restored > 0) sb.write(' · 恢复 $restored 本');
    if (skipped.isNotEmpty) sb.write(' · 跳过 ${skipped.length} 个');
    if (errors.isNotEmpty) sb.write(' · 失败 ${errors.length} 个');
    return sb.toString();
  }
}

class LibraryService {
  LibraryService({
    required this.books,
    required this.chapters,
    required this.libraries,
  });

  final BookRepository books;
  final ChapterRepository chapters;
  final LibraryRepository libraries;

  // ---- scanning ----------------------------------------------------------

  /// 列出候选文件：异步、可取消、不阻塞 UI。
  Future<List<ScannedFile>> listFiles(
    Library library, {
    void Function(ScanProgress)? onProgress,
    CancelToken? cancel,
  }) async {
    final String? root = library.localPath;
    if (root == null || root.isEmpty) return const <ScannedFile>[];
    final Directory dir = Directory(root);
    if (!await dir.exists()) {
      throw FileMissingException(root);
    }
    final Set<String> extensions =
        library.extensions.map((String e) => e.toLowerCase()).toSet();
    final List<ScannedFile> found = <ScannedFile>[];
    int scanned = 0;
    int lastEmit = 0;

    await for (final FileSystemEntity entity
        in dir.list(recursive: library.recursiveScan, followLinks: false)) {
      if (cancel?.isCancelled ?? false) throw const ParseCancelled();
      scanned++;
      if (entity is! File) continue;
      final String ext = p.extension(entity.path).toLowerCase();
      if (!extensions.contains(ext)) continue;
      try {
        final FileStat stat = await entity.stat();
        found.add(ScannedFile(entity.path, stat.size, stat.modified));
      } catch (_) {}
      if (scanned - lastEmit >= 40) {
        lastEmit = scanned;
        onProgress?.call(ScanProgress(
          scanned: scanned,
          total: found.length,
          current: p.basename(entity.path),
        ));
      }
    }
    onProgress?.call(ScanProgress(
      scanned: scanned,
      total: found.length,
      phase: '扫描完成',
    ));
    found.sort((ScannedFile a, ScannedFile b) => a.path.compareTo(b.path));
    return found;
  }

  // ---- importing ---------------------------------------------------------

  BookParser parserFor(String path) {
    final String ext = p.extension(path).toLowerCase();
    if (ext == '.epub') return EpubParser();
    return _TxtBookParser();
  }

  Future<Book> importFile(
    Library library,
    ScannedFile file, {
    TextEncoding? encoding,
    ChapterRule rule = const ChapterRule(),
    void Function(int read, int total)? onProgress,
    CancelToken? cancel,
  }) async {
    final BookParser parser = parserFor(file.path);
    final BookParseResult result = await parser.parse(
      path: file.path,
      encodingOverride: encoding,
      rule: rule,
      onProgress: onProgress,
      isCancelled: () => cancel?.isCancelled ?? false,
    );

    String readPath = file.path;
    if (result.normalizedText != null) {
      // EPUB 规范化文本写入应用数据目录，与源文件解耦。
      final Directory dir = await _textCacheDir();
      readPath = p.join(dir.path, '${_hashPath(file.path)}.txt');
      await File(readPath).writeAsString(result.normalizedText!, flush: true);
    }

    String? coverPath;
    if (result.coverBytes != null && result.coverBytes!.isNotEmpty) {
      final Directory dir = await _coverDir();
      coverPath = p.join(dir.path, '${_hashPath(file.path)}.img');
      await File(coverPath).writeAsBytes(result.coverBytes!, flush: true);
    }

    final String bookId = newId('bk_');
    final (String title, String author) = guessTitleAuthor(
      result.title,
      file.path,
      fallbackAuthor: result.author,
    );

    final Book book = Book(
      id: bookId,
      libraryId: library.id,
      title: title,
      author: author,
      description: result.description,
      coverPath: coverPath,
      tags: const <String>[],
      origin: BookOrigin.local,
      format: result.format,
      encoding: result.encoding.id,
      localPath: readPath,
      sourceFilePath: file.path,
      fileSize: file.size,
      fileHash: await fileFingerprint(file.path),
      addedAt: DateTime.now(),
      updatedAt: DateTime.now(),
      chapterCount: result.chapters.length,
      totalChars: result.totalChars,
      parseWarning: result.warnings.isEmpty ? null : result.warnings.join('；'),
      parsedAt: DateTime.now(),
    );

    await books.insert(book);
    await chapters.replaceAll(
      bookId,
      result.chapters
          .map((ParsedChapter c) => Chapter.fromParsed(bookId, c))
          .toList(),
    );
    log.i('library', '已导入《$title》 ${result.chapters.length} 章');
    return book;
  }

  /// 全量同步：新增文件、标记丢失、恢复找回。
  Future<ImportReport> syncLibrary(
    Library library, {
    void Function(ScanProgress)? onProgress,
    CancelToken? cancel,
  }) async {
    final ImportReport report = ImportReport();
    final List<ScannedFile> files = await listFiles(
      library,
      onProgress: onProgress,
      cancel: cancel,
    );
    final Set<String> existing = await books.existingPaths();
    final List<Book> libraryBooks =
        await books.all(libraryId: library.id, includeMissing: true);
    final Map<String, Book> byPath = <String, Book>{
      for (final Book b in libraryBooks)
        if ((b.sourceFilePath ?? b.localPath) != null)
          (b.sourceFilePath ?? b.localPath)!: b,
    };

    int index = 0;
    for (final ScannedFile file in files) {
      if (cancel?.isCancelled ?? false) throw const ParseCancelled();
      index++;
      onProgress?.call(ScanProgress(
        scanned: index,
        total: files.length,
        current: p.basename(file.path),
        phase: '正在解析',
      ));
      final Book? known = byPath[file.path];
      if (known != null) {
        if (known.missing) {
          await books.markMissing(known.id, false);
          report.restored++;
        }
        continue;
      }
      if (existing.contains(file.path)) {
        report.skipped.add(file.path);
        continue;
      }
      try {
        final Book book = await importFile(library, file, cancel: cancel);
        report.imported.add(book);
      } on ParseCancelled {
        rethrow;
      } catch (e) {
        report.errors
            .add(MapEntry<String, String>(p.basename(file.path), '$e'));
        log.w('library', '导入失败：${file.path}', detail: '$e');
      }
    }

    final Set<String> scannedPaths =
        files.map((ScannedFile f) => f.path).toSet();
    for (final Book book in libraryBooks) {
      if (book.missing) continue;
      final String? path = book.sourceFilePath ?? book.localPath;
      if (path == null || path.isEmpty) continue;
      if (scannedPaths.contains(path)) continue;
      if (!await File(path).exists()) {
        await books.markMissing(book.id, true);
        report.missingMarked++;
      }
    }
    return report;
  }

  /// 将丢失的书重新定位到新路径。
  Future<void> relocate(Book book, String newPath) async {
    final File target = File(newPath);
    if (!await target.exists()) throw FileMissingException(newPath);
    final String ext = p.extension(newPath).toLowerCase();
    final bool sameFormat = ext == '.${book.format}';
    if (!sameFormat) {
      final BookParser parser = parserFor(newPath);
      final BookParseResult result = await parser.parse(path: newPath);
      await chapters.replaceAll(
        book.id,
        result.chapters
            .map((ParsedChapter c) => Chapter.fromParsed(book.id, c))
            .toList(),
      );
      await books.patch(book.id, <String, Object?>{
        'format': result.format,
        'encoding': result.encoding.id,
        'localPath': newPath,
        'sourceFilePath': newPath,
        'chapterCount': result.chapters.length,
        'totalChars': result.totalChars,
        'missing': 0,
      });
      return;
    }
    await books.patch(book.id, <String, Object?>{
      'localPath': newPath,
      'sourceFilePath': newPath,
      'missing': 0,
    });
  }

  Future<Directory> _textCacheDir() async {
    final Directory base = await getApplicationSupportDirectory();
    final Directory dir = Directory(p.join(base.path, 'komo', 'text'));
    await dir.create(recursive: true);
    return dir;
  }

  Future<Directory> _coverDir() async {
    final Directory base = await getApplicationSupportDirectory();
    final Directory dir = Directory(p.join(base.path, 'komo', 'covers'));
    await dir.create(recursive: true);
    return dir;
  }

  String _hashPath(String path) =>
      sha1.convert(path.codeUnits).toString().substring(0, 16);

  /// 文件指纹：大小 + 头部 + 尾部，用于重新定位与重复提示。
  static Future<String> fileFingerprint(String path) async {
    final File file = File(path);
    if (!await file.exists()) return '';
    final int length = await file.length();
    final RandomAccessFile raf = await file.open(mode: FileMode.read);
    try {
      final head = await raf.read(length < 65536 ? length : 65536);
      String tail = '';
      if (length > 65536) {
        await raf.setPosition(length - 65536);
        tail = (await raf.read(65536)).toString();
      }
      return sha1.convert(
          <int>[...head, ...tail.codeUnits, ...'$length'.codeUnits]).toString();
    } finally {
      await raf.close();
    }
  }

  /// 从 `《书名》作者.txt` 形式的文件名猜测书名与作者。
  static (String, String) guessTitleAuthor(
    String parsedTitle,
    String path, {
    String? fallbackAuthor,
  }) {
    String name = p.basenameWithoutExtension(path).trim();
    String author = fallbackAuthor ?? '';
    final RegExp bookMark = RegExp(r'《([^》]+)》\s*(.*)$');
    final RegExpMatch? m = bookMark.firstMatch(name);
    if (m != null) {
      final String title = m.group(1)!.trim();
      final String rest = m.group(2)!.trim();
      if (rest.isNotEmpty)
        author = rest.replaceAll(RegExp(r'^作者[:：]?'), '').trim();
      return (title.isEmpty ? parsedTitle : title, author);
    }
    final RegExp byAuthor = RegExp(r'^(.+?)\s*[-—_]\s*(?:作者[:：]?)?(.+)$');
    final RegExpMatch? byMatch = byAuthor.firstMatch(name);
    if (byMatch != null && byMatch.group(1)!.trim().isNotEmpty) {
      return (
        byMatch.group(1)!.trim(),
        author.isEmpty ? byMatch.group(2)!.trim() : author
      );
    }
    return (parsedTitle.trim().isEmpty ? name : parsedTitle.trim(), author);
  }
}

class _TxtBookParser implements BookParser {
  @override
  String get format => 'txt';

  @override
  Future<BookParseResult> parse({
    required String path,
    TextEncoding? encodingOverride,
    ChapterRule rule = const ChapterRule(),
    void Function(int read, int total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final CancelToken token = CancelToken();
    if (isCancelled?.call() ?? false) throw const ParseCancelled();
    final TxtParseResult result = await TxtParseIsolate.run(
      path: path,
      encoding: encodingOverride,
      rule: rule,
      onProgress: (int read, int total) {
        if (isCancelled?.call() ?? false) token.cancel();
        onProgress?.call(read, total);
      },
      cancelToken: token,
    );
    return BookParseResult(
      format: 'txt',
      title: result.title,
      chapters: result.chapters,
      totalBytes: result.totalBytes,
      totalChars: result.totalChars,
      encoding: result.encoding,
      encodingConfident: result.encodingConfident,
      encodingNote: result.encodingNote,
      usedFallback: result.usedFallback,
      fallbackChunkChars: result.fallbackChunkChars,
      warnings: result.warnings,
      volumes: result.volumes,
    );
  }
}

final Provider<LibraryService> libraryServiceProvider =
    Provider<LibraryService>(
  (Ref ref) => LibraryService(
    books: ref.watch(bookRepositoryProvider),
    chapters: ref.watch(chapterRepositoryProvider),
    libraries: ref.watch(libraryRepositoryProvider),
  ),
);
