import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komo/core/storage/database.dart';
import 'package:komo/core/storage/repositories/shelf_repository.dart';
import 'package:komo/core/storage/repositories/source_repository.dart';
import 'package:komo/features/reader/data/book_cache_service.dart';
import 'package:komo/features/reader/data/chapter_content_source.dart';
import 'package:komo/features/source/data/source_service.dart';
import 'package:komo/shared/models/book.dart';
import 'package:komo/shared/models/chapter.dart';

class _FakeContentSource extends ChapterContentSource {
  _FakeContentSource({
    required super.cache,
    this.failing = const <int>{},
    this.failAttempts = const <int, int>{},
  }) : super(
          sources: SourceService(),
          sourceRepository: SourceRepository(AppDatabase.instance),
        );

  final Set<int> failing;
  final Map<int, int> failAttempts;
  final List<int> requested = <int>[];
  final Map<int, int> attempts = <int, int>{};

  @override
  Future<ChapterContent> load(Book book, Chapter chapter) async {
    requested.add(chapter.index);
    final int attempt = (attempts[chapter.index] ?? 0) + 1;
    attempts[chapter.index] = attempt;
    if (failing.contains(chapter.index)) {
      throw StateError('boom ${chapter.index}');
    }
    if (attempt <= (failAttempts[chapter.index] ?? 0)) {
      throw StateError('transient ${chapter.index} #$attempt');
    }
    final String text = '第${chapter.index}章正文';
    await cache.put(book.id, chapter.index, text);
    return ChapterContent(text: text, fromCache: false);
  }
}

Book _book() => Book(
      id: 'bk_cache_test',
      libraryId: 'lib_cloud',
      title: '缓存测试书',
      author: '作者',
      origin: BookOrigin.source,
      format: 'txt',
      encoding: 'utf8',
      addedAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );

Chapter _chapter(int index, {bool empty = false}) => Chapter(
      id: index + 1,
      bookId: 'bk_cache_test',
      index: index,
      title: '第${index + 1}章',
      rawTitle: '第${index + 1}章',
      startByte: 0,
      endByte: 0,
      charStart: 0,
      charCount: 100,
      isEmpty: empty,
    );

void main() {
  late Directory tempDir;
  late ChapterCacheRepository cache;

  setUpAll(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    tempDir = await Directory.systemTemp.createTemp('komo_book_cache_');
    await AppDatabase.instance.open(overridePath: '${tempDir.path}/test.db');
    cache = ChapterCacheRepository(AppDatabase.instance);
  });

  tearDownAll(() async {
    await AppDatabase.instance.close();
    await tempDir.delete(recursive: true);
    debugDefaultTargetPlatformOverride = null;
  });

  setUp(() async {
    await cache.clear();
  });

  test('manual cache skips cached and empty chapters', () async {
    final Book book = _book();
    await cache.put(book.id, 1, '已有正文');
    final _FakeContentSource source = _FakeContentSource(cache: cache);
    final BookCacheService service =
        BookCacheService(cache: cache, content: source);
    final List<BookCacheProgress> updates = <BookCacheProgress>[];

    final BookCacheResult result = await service.cacheBook(
      book,
      <Chapter>[
        _chapter(0),
        _chapter(1),
        _chapter(2),
        _chapter(3, empty: true),
      ],
      concurrency: 2,
      onProgress: updates.add,
    );

    expect(result.total, 3);
    expect(result.done, 3);
    expect(result.skipped, 1);
    expect(result.cached, 3);
    expect(result.failed, 0);
    expect(result.cancelled, isFalse);
    expect(source.requested.toSet(), <int>{0, 2});
    expect(await cache.cachedIndices(book.id), <int>{0, 1, 2});
    expect(updates.last.done, 3);
    expect(updates.last.fraction, 1.0);
  });

  test('manual cache counts failures and keeps running', () async {
    final Book book = _book();
    final _FakeContentSource source =
        _FakeContentSource(cache: cache, failing: <int>{2});
    final BookCacheService service =
        BookCacheService(cache: cache, content: source);

    final BookCacheResult result = await service.cacheBook(
      book,
      <Chapter>[_chapter(0), _chapter(1), _chapter(2)],
      concurrency: 2,
    );

    expect(result.total, 3);
    expect(result.done, 3);
    expect(result.cached, 2);
    expect(result.failed, 1);
    expect(result.cancelled, isFalse);
    expect(result.lastError, contains('boom 2'));
    expect(source.requested.toSet(), <int>{0, 1, 2});
  });

  test('manual cache stops before starting when already cancelled', () async {
    final Book book = _book();
    final _FakeContentSource source = _FakeContentSource(cache: cache);
    final BookCacheService service =
        BookCacheService(cache: cache, content: source);

    final BookCacheResult result = await service.cacheBook(
      book,
      <Chapter>[_chapter(0), _chapter(1)],
      cancelled: () => true,
    );

    expect(result.cancelled, isTrue);
    expect(result.cached, 0);
    expect(source.requested, isEmpty);
  });

  test('manual cache waits requestInterval between chapters', () async {
    final Book book = _book();
    final _FakeContentSource source = _FakeContentSource(cache: cache);
    final BookCacheService service =
        BookCacheService(cache: cache, content: source);
    final Stopwatch watch = Stopwatch()..start();

    final BookCacheResult result = await service.cacheBook(
      book,
      <Chapter>[_chapter(0), _chapter(1), _chapter(2), _chapter(3)],
      concurrency: 1,
      requestInterval: const Duration(milliseconds: 50),
    );
    watch.stop();

    expect(result.cached, 4);
    expect(result.failed, 0);
    expect(watch.elapsedMilliseconds, greaterThanOrEqualTo(190));
  });

  test('manual cache retries failed chapters up to retryCount', () async {
    final Book book = _book();
    final _FakeContentSource source = _FakeContentSource(
      cache: cache,
      failing: <int>{2},
      failAttempts: <int, int>{0: 2},
    );
    final BookCacheService service =
        BookCacheService(cache: cache, content: source);

    final BookCacheResult result = await service.cacheBook(
      book,
      <Chapter>[_chapter(0), _chapter(1), _chapter(2)],
      concurrency: 1,
      retryCount: 2,
    );

    expect(result.cached, 2);
    expect(result.failed, 1);
    expect(source.requested.where((int i) => i == 0).length, 3);
    expect(source.requested.where((int i) => i == 1).length, 1);
    expect(source.requested.where((int i) => i == 2).length, 3);
    expect(result.lastError, contains('boom 2'));
  });
}
