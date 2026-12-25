import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/storage/repositories/book_repository.dart';
import '../../../core/storage/repositories/library_repository.dart';
import '../../../core/storage/repositories/providers.dart';
import '../../../core/txt_parser/parse_isolate.dart';
import '../../../core/txt_parser/txt_parser.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/logger.dart';
import '../../../shared/models/book.dart';
import '../../../shared/models/library.dart';
import 'library_service.dart';

/// 单次导入的结果。
class FileImportResult {
  const FileImportResult({
    required this.library,
    required this.report,
    required this.createdLibrary,
  });

  final Library library;
  final ImportReport report;

  final bool createdLibrary;

  List<Book> get books => report.imported;

  String describe() {
    final String base = report.describe();
    return createdLibrary ? '已新建书库「${library.name}」· $base' : base;
  }
}

/// 导入显式文件列表；没有本地书库时自动创建。
class FileImportService {
  FileImportService({
    required this.libraryService,
    required this.libraries,
    required this.books,
  });

  final LibraryService libraryService;
  final LibraryRepository libraries;
  final BookRepository books;

  static const Set<String> supportedExtensions = <String>{'.txt', '.epub'};

  /// 选择或创建接收 [paths] 的书库，并返回是否新建。
  Future<(Library, bool)> resolveTarget(
    List<String> paths, {
    String? libraryId,
  }) async {
    if (libraryId != null && libraryId.isNotEmpty) {
      final Library? explicit = await libraries.byId(libraryId);
      if (explicit != null) return (explicit, false);
    }
    final Library? predefined = await libraries.defaultLibrary();
    if (predefined != null && predefined.isLocal) return (predefined, false);

    final List<Library> all = await libraries.all();
    for (final Library library in all) {
      if (library.isLocal) return (library, false);
    }

    final String dir = paths.isEmpty ? '' : p.dirname(paths.first);
    final DateTime now = DateTime.now();
    final Library created = Library(
      id: newId('lib_'),
      name: '我的书库',
      type: LibraryType.local,
      localPath: dir.isEmpty ? null : dir,
      createdAt: now,
      updatedAt: now,
      sortOrder: all.length,
      isDefault: all.isEmpty,
      recursiveScan: true,
      extensions: const <String>['.txt', '.epub'],
    );
    await libraries.insert(created);
    log.i('import', '自动创建书库「${created.name}」→ ${created.localPath}');
    return (created, true);
  }

  /// 导入全部可读文件；已存在记为跳过，不可读/不支持写入 errors。
  Future<FileImportResult> importPaths(
    List<String> rawPaths, {
    String? libraryId,
    void Function(int done, int total, String current)? onProgress,
    CancelToken? cancel,
  }) async {
    final List<String> paths = <String>[
      for (final String raw in rawPaths)
        if (raw.trim().isNotEmpty) p.normalize(raw),
    ];
    final (Library library, bool createdLibrary) =
        await resolveTarget(paths, libraryId: libraryId);
    final ImportReport report = ImportReport();
    final Set<String> known = await books.existingPaths();

    int done = 0;
    for (final String path in paths) {
      if (cancel?.isCancelled ?? false) throw const ParseCancelled();
      done++;
      onProgress?.call(done, paths.length, p.basename(path));

      if (known.contains(path)) {
        report.skipped.add(path);
        continue;
      }
      final String ext = p.extension(path).toLowerCase();
      if (!supportedExtensions.contains(ext)) {
        report.errors
            .add(MapEntry<String, String>(p.basename(path), '不支持的格式 $ext'));
        continue;
      }
      final File file = File(path);
      if (!await file.exists()) {
        report.errors.add(MapEntry<String, String>(p.basename(path), '文件不存在'));
        continue;
      }
      final FileStat stat = await file.stat();
      if (stat.size == 0) {
        report.errors.add(MapEntry<String, String>(p.basename(path), '空文件'));
        continue;
      }
      try {
        final Book book = await libraryService.importFile(
          library,
          ScannedFile(path, stat.size, stat.modified),
          cancel: cancel,
        );
        report.imported.add(book);
      } on ParseCancelled {
        rethrow;
      } catch (e) {
        report.errors.add(MapEntry<String, String>(p.basename(path), '$e'));
        log.w('import', '导入失败：$path', detail: '$e');
      }
    }
    return FileImportResult(
      library: library,
      report: report,
      createdLibrary: createdLibrary,
    );
  }
}

final Provider<FileImportService> fileImportServiceProvider =
    Provider<FileImportService>(
  (Ref ref) => FileImportService(
    libraryService: ref.watch(libraryServiceProvider),
    libraries: ref.watch(libraryRepositoryProvider),
    books: ref.watch(bookRepositoryProvider),
  ),
);
