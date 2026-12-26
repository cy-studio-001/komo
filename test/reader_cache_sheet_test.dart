import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komo/core/storage/database.dart';
import 'package:komo/core/storage/repositories/shelf_repository.dart';
import 'package:komo/core/storage/repositories/source_repository.dart';
import 'package:komo/core/theme/app_theme.dart';
import 'package:komo/features/reader/data/book_cache_service.dart';
import 'package:komo/features/reader/data/chapter_content_source.dart';
import 'package:komo/features/reader/presentation/reader_cache_sheet.dart';
import 'package:komo/features/settings/domain/settings_keys.dart';
import 'package:komo/features/settings/presentation/settings_controller.dart';
import 'package:komo/features/source/data/source_service.dart';
import 'package:komo/shared/models/book.dart';
import 'package:komo/shared/models/chapter.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeBookCacheService extends BookCacheService {
  _FakeBookCacheService(ChapterCacheRepository cache)
      : super(
          cache: cache,
          content: ChapterContentSource(
            cache: cache,
            sources: SourceService(),
            sourceRepository: SourceRepository(AppDatabase.instance),
          ),
        );

  int? concurrency;
  Duration? requestInterval;
  int? retryCount;

  @override
  Future<BookCacheResult> cacheBook(
    Book book,
    List<Chapter> chapters, {
    int concurrency = 2,
    Duration requestInterval = Duration.zero,
    int retryCount = 0,
    void Function(BookCacheProgress progress)? onProgress,
    bool Function()? cancelled,
  }) async {
    this.concurrency = concurrency;
    this.requestInterval = requestInterval;
    this.retryCount = retryCount;
    return BookCacheResult(
      total: chapters.length,
      done: chapters.length,
      cached: chapters.length,
      skipped: 0,
      failed: 0,
      cancelled: false,
    );
  }
}

class _ThrowingBookCacheService extends _FakeBookCacheService {
  _ThrowingBookCacheService(super.cache);

  @override
  Future<BookCacheResult> cacheBook(
    Book book,
    List<Chapter> chapters, {
    int concurrency = 2,
    Duration requestInterval = Duration.zero,
    int retryCount = 0,
    void Function(BookCacheProgress progress)? onProgress,
    bool Function()? cancelled,
  }) async {
    throw StateError('internal-secret-detail');
  }
}

Book _book() => Book(
      id: 'bk_sheet_test',
      libraryId: 'lib_cloud',
      title: '云端测试书',
      author: '作者',
      origin: BookOrigin.source,
      format: 'txt',
      encoding: 'utf8',
      addedAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );

List<Chapter> _chapters() => <Chapter>[
      for (int i = 0; i < 230; i++)
        Chapter(
          id: i + 1,
          bookId: 'bk_sheet_test',
          index: i,
          title: '第${i + 1}章 标题',
          rawTitle: '第${i + 1}章 标题',
          startByte: 0,
          endByte: 0,
          charStart: 0,
          charCount: 100,
        ),
    ];

void main() {
  late Directory tempDir;
  late SharedPreferences prefs;

  setUpAll(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    tempDir = await Directory.systemTemp.createTemp('komo_cache_sheet_');
    await AppDatabase.instance.open(overridePath: '${tempDir.path}/test.db');
    for (int i = 0; i < 6; i++) {
      await ChapterCacheRepository(AppDatabase.instance)
          .put('bk_sheet_test', i, '已缓存正文 $i');
    }
  });

  tearDownAll(() async {
    await AppDatabase.instance.close();
    await tempDir.delete(recursive: true);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('reader cache sheet selects chapters without overflow',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    prefs = await SharedPreferences.getInstance();
    try {
      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[prefsProvider.overrideWithValue(prefs)],
          child: MaterialApp(
            theme: buildKomoTheme(
              brightness: Brightness.light,
              paper: PaperTones.byId('rice'),
            ),
            home: Builder(
              builder: (BuildContext context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => showReaderCacheSheet(
                      context,
                      book: _book(),
                      chapters: _chapters(),
                      currentIndex: 10,
                    ),
                    child: const Text('打开缓存面板'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开缓存面板'));
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(
            const Duration(milliseconds: 100),
          ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('缓存章节'), findsOneWidget);
      expect(find.textContaining('仅显示未缓存章节'), findsOneWidget);
      expect(find.text('已选 1 章'), findsOneWidget);
      expect(find.text('本章'), findsOneWidget);
      expect(find.text('后50章'), findsOneWidget);
      expect(find.text('后200章'), findsOneWidget);
      expect(find.text('整本'), findsOneWidget);
      expect(find.text('自定义'), findsOneWidget);

      await tester.tap(find.text('后50章'));
      await tester.pump();
      expect(find.text('已选 50 章'), findsOneWidget);

      await tester.tap(find.text('后200章'));
      await tester.pump();
      expect(find.text('已选 200 章'), findsOneWidget);

      await tester.tap(find.text('整本'));
      await tester.pump();
      expect(find.text('已选 224 章'), findsOneWidget);

      await tester.tap(find.text('自定义'));
      await tester.pumpAndSettle();
      expect(find.text('自定义缓存数量'), findsOneWidget);
      expect(find.text('从当前章起往后选，最多 220 章'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField), '0');
      await tester.tap(find.text('确定'));
      await tester.pump();
      expect(find.text('自定义缓存数量'), findsOneWidget);
      expect(find.text('请输入大于 0 的整数'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField), '20');
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(find.text('已选 20 章'), findsOneWidget);
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '自定义'))
            .selected,
        isTrue,
      );

      await tester.tap(find.text('自定义'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), '999');
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(find.text('已选 220 章'), findsOneWidget);

      await tester.tap(find.text('自定义'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), '5');
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.text('已选 220 章'), findsOneWidget);

      await tester.tap(find.text('清空'));
      await tester.pump();
      expect(find.text('已选 0 章'), findsOneWidget);

      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      expect(find.text('缓存章节'), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('reader cache sheet explains when current chapter is cached',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[prefsProvider.overrideWithValue(prefs)],
        child: MaterialApp(
          theme: buildKomoTheme(
            brightness: Brightness.light,
            paper: PaperTones.byId('rice'),
          ),
          home: Builder(
            builder: (BuildContext context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => showReaderCacheSheet(
                    context,
                    book: _book(),
                    chapters: _chapters(),
                    currentIndex: 3,
                  ),
                  child: const Text('打开缓存面板'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开缓存面板'));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(
          const Duration(milliseconds: 100),
        ));
    await tester.pumpAndSettle();
    expect(find.text('已选 0 章'), findsOneWidget);

    await tester.tap(find.text('本章'));
    await tester.pump();
    expect(find.text('当前章已缓存'), findsOneWidget);
    expect(find.text('已选 0 章'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reader cache sheet hides raw exception details',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    prefs = await SharedPreferences.getInstance();
    final _ThrowingBookCacheService service =
        _ThrowingBookCacheService(ChapterCacheRepository(AppDatabase.instance));
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          prefsProvider.overrideWithValue(prefs),
          bookCacheServiceProvider.overrideWithValue(service),
        ],
        child: MaterialApp(
          theme: buildKomoTheme(
            brightness: Brightness.light,
            paper: PaperTones.byId('rice'),
          ),
          home: Builder(
            builder: (BuildContext context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => showReaderCacheSheet(
                    context,
                    book: _book(),
                    chapters: _chapters(),
                    currentIndex: 10,
                  ),
                  child: const Text('打开缓存面板'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开缓存面板'));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(
          const Duration(milliseconds: 100),
        ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始缓存'));
    await tester.pumpAndSettle();
    expect(find.text('缓存失败'), findsOneWidget);
    expect(find.text('缓存失败，请稍后重试'), findsOneWidget);
    expect(find.textContaining('internal-secret-detail'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reader cache sheet passes throttling settings to service',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(<String, Object>{
      SettingsKeys.concurrency: 3,
      SettingsKeys.requestInterval: 500,
      SettingsKeys.retryCount: 2,
    });
    prefs = await SharedPreferences.getInstance();
    final _FakeBookCacheService service =
        _FakeBookCacheService(ChapterCacheRepository(AppDatabase.instance));
    try {
      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            prefsProvider.overrideWithValue(prefs),
            bookCacheServiceProvider.overrideWithValue(service),
          ],
          child: MaterialApp(
            theme: buildKomoTheme(
              brightness: Brightness.light,
              paper: PaperTones.byId('rice'),
            ),
            home: Builder(
              builder: (BuildContext context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => showReaderCacheSheet(
                      context,
                      book: _book(),
                      chapters: _chapters(),
                      currentIndex: 10,
                    ),
                    child: const Text('打开缓存面板'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开缓存面板'));
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(
            const Duration(milliseconds: 100),
          ));
      await tester.pumpAndSettle();
      expect(find.text('已选 1 章'), findsOneWidget);

      await tester.tap(find.text('开始缓存'));
      await tester.pumpAndSettle();

      expect(service.concurrency, 3);
      expect(service.requestInterval, const Duration(milliseconds: 500));
      expect(service.retryCount, 2);
      expect(find.text('缓存完成'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(find.text('缓存章节'), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
