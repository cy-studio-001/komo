import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komo/core/js_runtime/js_sandbox.dart';
import 'package:komo/core/pagination/paginator.dart';
import 'package:komo/core/storage/database.dart';
import 'package:komo/core/storage/repositories/book_repository.dart';
import 'package:komo/core/storage/repositories/chapter_repository.dart';
import 'package:komo/core/storage/repositories/library_repository.dart';
import 'package:komo/core/storage/repositories/progress_repository.dart';
import 'package:komo/core/storage/repositories/shelf_repository.dart';
import 'package:komo/core/storage/repositories/source_repository.dart';
import 'package:komo/features/library/data/import_service.dart';
import 'package:komo/features/library/data/library_service.dart';
import 'package:komo/features/reader/data/chapter_content_source.dart';
import 'package:komo/features/source/data/source_service.dart';
import 'package:komo/shared/models/book.dart';
import 'package:komo/shared/models/chapter.dart';
import 'package:komo/shared/models/library.dart';
import 'package:komo/shared/models/reading_progress.dart';

void main() {
  late Directory tempDir;
  late LibraryService service;
  late BookRepository books;
  late ChapterRepository chapters;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    tempDir = await Directory.systemTemp.createTemp('komo_it_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall call) async => tempDir.path,
    );
    await AppDatabase.instance.open(overridePath: '${tempDir.path}/test.db');
    books = BookRepository(AppDatabase.instance);
    chapters = ChapterRepository(AppDatabase.instance);
    service = LibraryService(
      books: books,
      chapters: chapters,
      libraries: LibraryRepository(AppDatabase.instance),
    );
  });

  tearDownAll(() async {
    await AppDatabase.instance.close();
    await tempDir.delete(recursive: true);
    debugDefaultTargetPlatformOverride = null;
  });

  test('schema exposes every required table', () async {
    final List<Map<String, Object?>> rows = await AppDatabase.instance.db
        .rawQuery("SELECT name FROM sqlite_master WHERE type='table'");
    final Set<String> tables =
        rows.map((Map<String, Object?> r) => r['name'] as String).toSet();
    for (final String table in <String>[
      'libraries',
      'books',
      'chapters',
      'reading_progress',
      'reading_sessions',
      'shelf_items',
      'tags',
      'book_tags',
      'book_sources',
      'chapter_cache',
    ]) {
      expect(tables, contains(table), reason: 'missing table $table');
    }
  });

  test('library scan imports every sample file and keeps a usable TOC',
      () async {
    final Library library = Library(
      id: 'lib_test',
      name: '测试书库',
      type: LibraryType.local,
      localPath: Directory('samples').absolute.path,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
      isDefault: true,
    );
    await LibraryRepository(AppDatabase.instance).insert(library);

    final ImportReport report = await service.syncLibrary(library);
    expect(report.imported.length, 14, reason: report.describe());
    expect(report.errors.length, 1, reason: report.describe());
    expect(report.errors.single.key, '15-epub-missing-spine.epub');

    final List<Book> all = await books.all(libraryId: library.id);
    expect(all.length, 14);

    final Book epub = all.firstWhere(
        (Book b) => b.sourceFilePath!.endsWith('13-epub2-ncx.epub'));
    expect(epub.format, 'epub');
    expect(epub.chapterCount, 2);

    final Book standard = all.firstWhere(
        (Book b) => b.sourceFilePath!.endsWith('01-standard-utf8.txt'));
    expect(standard.chapterCount, 100);
    expect(standard.format, 'txt');

    final List<Chapter> toc = await chapters.of(standard.id);
    expect(toc.length, 100);
    expect(toc.first.title, contains('第1章'));
    expect(toc.first.startByte, lessThan(toc.first.endByte));

    final ImportReport again = await service.syncLibrary(library);
    expect(again.imported, isEmpty);
    expect(again.missingMarked, 0);
  });

  test('chapter body reads back through byte offsets and paginates', () async {
    final List<Book> all = await books.all();
    final Book book = all.firstWhere(
        (Book b) => b.sourceFilePath!.endsWith('01-standard-utf8.txt'));
    final List<Chapter> toc = await chapters.of(book.id);
    final Chapter chapter = toc[3];

    final ChapterContentSource source = ChapterContentSource(
      cache: ChapterCacheRepository(AppDatabase.instance),
      sources: SourceService(sandbox: JsSandbox()),
      sourceRepository: SourceRepository(AppDatabase.instance),
    );
    final ChapterContent content = await source.load(book, chapter);
    expect(content.text.trim(), isNotEmpty);
    expect(content.text, contains('夜色'));

    const PaginationMetrics metrics = PaginationMetrics(
      pageWidth: 320,
      pageHeight: 560,
      fontSize: 18,
      lineHeight: 31.5,
      letterSpacing: 0.4,
      paragraphSpacing: 10,
      firstLineIndent: 36,
      fontId: 'system-400-false',
    );
    final PaginationResult pages = await Paginator.paginateInIsolate(
      content.text,
      metrics,
    );
    expect(pages.pages, isNotEmpty);
    expect(pages.pages.last.end, content.text.length);

    const PaginationMetrics larger = PaginationMetrics(
      pageWidth: 320,
      pageHeight: 560,
      fontSize: 24,
      lineHeight: 42,
      letterSpacing: 0.4,
      paragraphSpacing: 10,
      firstLineIndent: 48,
      fontId: 'system-400-false',
    );
    final PaginationResult repaged =
        await Paginator.paginateInIsolate(content.text, larger);
    expect(repaged.pages.length, greaterThanOrEqualTo(pages.pages.length));

    final int anchor = pages.pages.length > 1
        ? pages.pages[1].start
        : pages.pages.first.start + 1;
    final int newPage = repaged.pageOfOffset(anchor);
    expect(repaged.pages[newPage].start, lessThanOrEqualTo(anchor));
    expect(repaged.pages[newPage].end, greaterThan(anchor));
  });

  test('progress and TOC survive a database re-open', () async {
    final List<Book> all = await books.all();
    final Book book = all.firstWhere(
      (Book b) => b.sourceFilePath!.endsWith('01-standard-utf8.txt'),
    );
    final List<Chapter> toc = await chapters.of(book.id);
    await ProgressRepository(AppDatabase.instance).save(
      ReadingProgress(
        bookId: book.id,
        chapterIndex: 4,
        chapterId: toc[4].id,
        charOffset: 128,
        pageIndex: 2,
        percent: 0.05,
        updatedAt: DateTime.now(),
        chapterTitle: toc[4].title,
      ),
    );

    await AppDatabase.instance.close();
    await AppDatabase.instance.open(overridePath: '${tempDir.path}/test.db');

    final Book? reopened =
        await BookRepository(AppDatabase.instance).byId(book.id);
    expect(reopened, isNotNull);
    expect(reopened!.progress?.chapterIndex, 4);
    expect(reopened.progress?.charOffset, 128);
    expect(reopened.percent, closeTo(0.05, 0.0001));
    expect((await ChapterRepository(AppDatabase.instance).of(book.id)).length,
        toc.length);
  });

  test('shelf sort reverses on the descending flag', () async {
    final List<String> asc =
        (await books.all(sort: BookSort.title)).map((Book b) => b.id).toList();
    final List<String> desc = (await books.all(
      sort: BookSort.title,
      descending: true,
    ))
        .map((Book b) => b.id)
        .toList();
    expect(desc, asc.reversed.toList());
  });

  test('ad-hoc import adds a book and reports duplicates', () async {
    final File file = File('${tempDir.path}/extra-import.txt');
    await file.writeAsString('第一章 起\n\n正文一。\n\n第二章 承\n\n正文二。\n');
    final FileImportService importer = FileImportService(
      libraryService: service,
      libraries: LibraryRepository(AppDatabase.instance),
      books: books,
    );

    final int before = await books.count();
    final FileImportResult result =
        await importer.importPaths(<String>[file.path]);
    expect(result.report.errors, isEmpty);
    expect(result.books, hasLength(1));
    expect(await books.count(), before + 1);
    expect(await chapters.of(result.books.first.id), hasLength(2));

    final FileImportResult again =
        await importer.importPaths(<String>[file.path]);
    expect(again.books, isEmpty);
    expect(again.report.skipped, hasLength(1));
    expect(await books.count(), before + 1);
  });
}
