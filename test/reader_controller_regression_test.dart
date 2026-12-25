import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komo/core/pagination/paginator.dart';
import 'package:komo/core/storage/database.dart';
import 'package:komo/core/storage/repositories/book_repository.dart';
import 'package:komo/core/storage/repositories/chapter_repository.dart';
import 'package:komo/core/storage/repositories/shelf_repository.dart';
import 'package:komo/core/theme/app_theme.dart';
import 'package:komo/features/reader/domain/reader_state.dart';
import 'package:komo/features/reader/presentation/reader_controller.dart';
import 'package:komo/features/reader/presentation/reader_page.dart';
import 'package:komo/features/settings/domain/settings_keys.dart';
import 'package:komo/features/settings/presentation/settings_controller.dart';
import 'package:komo/shared/models/book.dart';
import 'package:komo/shared/models/chapter.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;
  late SharedPreferences prefs;
  final List<String> chapterTexts = <String>[];

  String buildText(int chapterIndex) {
    final StringBuffer sb = StringBuffer();
    for (int i = 0; i < 160; i++) {
      sb.writeln('第$chapterIndex章 第$i段 这是一段用于测试分页与滚动定位的正文内容，需要足够长才能撑满多页。');
      if (i != 159) sb.writeln();
    }
    return sb.toString();
  }

  Future<String> seedBook(String bookId) async {
    final BookRepository books = BookRepository(AppDatabase.instance);
    final ChapterRepository chapters = ChapterRepository(AppDatabase.instance);
    final ChapterCacheRepository cache =
        ChapterCacheRepository(AppDatabase.instance);
    final DateTime now = DateTime.now();
    await books.insert(
      Book(
        id: bookId,
        libraryId: 'lib_test',
        title: '回归测试书',
        author: 'tester',
        origin: BookOrigin.source,
        format: 'txt',
        encoding: 'utf8',
        addedAt: now,
        updatedAt: now,
        chapterCount: 4,
      ),
    );
    await chapters.replaceAll(bookId, <Chapter>[
      for (int i = 0; i < 4; i++)
        Chapter(
          id: 0,
          bookId: bookId,
          index: i,
          title: '第${i + 1}章',
          rawTitle: '第${i + 1}章',
          startByte: 0,
          endByte: 0,
          charStart: 0,
          charCount: 1000,
          sourceUrl: 'https://example.com/$i',
        ),
    ]);
    for (int i = 0; i < 4; i++) {
      await cache.put(bookId, i, chapterTexts[i]);
    }
    return bookId;
  }

  setUpAll(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    tempDir = await Directory.systemTemp.createTemp('komo_reader_ctrl_');
    await AppDatabase.instance.open(overridePath: '${tempDir.path}/test.db');
    for (int i = 0; i < 4; i++) {
      chapterTexts.add(buildText(i));
    }
  });

  tearDownAll(() async {
    await AppDatabase.instance.close();
    await tempDir.delete(recursive: true);
    debugDefaultTargetPlatformOverride = null;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      SettingsKeys.readerMode: ReaderModes.page,
      SettingsKeys.preloadEnabled: false,
    });
    prefs = await SharedPreferences.getInstance();
  });

  void disposeAfterDrain(
    ProviderContainer container,
    ReaderController controller,
  ) {
    addTearDown(() async {
      try {
        await controller.commitSession();
      } catch (_) {}
      container.dispose();
    });
  }

  Future<(ProviderContainer, ReaderController)> openReader(
      String bookId) async {
    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[prefsProvider.overrideWithValue(prefs)],
    );
    await container.read(readerControllerProvider(bookId).future);
    final ReaderController controller =
        container.read(readerControllerProvider(bookId).notifier);
    disposeAfterDrain(container, controller);
    return (container, controller);
  }

  test('updateScrollPosition ignores the chapter-loading phase', () async {
    final String bookId = await seedBook('bk_scroll_loading');
    final (_, ReaderController controller) = await openReader(bookId);
    final Future<void> loading = controller.goToChapter(1);
    final ReaderState during = controller.state.valueOrNull!;
    expect(during.loading, isTrue);
    expect(during.text, isEmpty);

    controller.updateScrollPosition(0.6);
    final ReaderState after = controller.state.valueOrNull!;
    expect(after.loading, isTrue);
    expect(after.scrollOffset, 0);
    await loading;
  });

  test('hideMenu does not close the TOC drawer', () async {
    final String bookId = await seedBook('bk_hide_menu');
    final (_, ReaderController controller) = await openReader(bookId);
    controller.showToc(true);
    expect(controller.state.valueOrNull!.tocVisible, isTrue);
    expect(controller.state.valueOrNull!.menuVisible, isTrue);

    controller.hideMenu();
    expect(controller.state.valueOrNull!.menuVisible, isFalse);
    expect(controller.state.valueOrNull!.tocVisible, isTrue);
  });

  test('rapid goToChapter calls keep only the latest navigation', () async {
    final String bookId = await seedBook('bk_rapid_chapter');
    final (_, ReaderController controller) = await openReader(bookId);
    await Future.wait(<Future<void>>[
      controller.goToChapter(1),
      controller.goToChapter(2),
      controller.goToChapter(3),
    ]);
    final ReaderState state = controller.state.valueOrNull!;
    expect(state.chapterIndex, 3);
    expect(state.text, chapterTexts[3]);
  });

  test('setPage drops out-of-range page indices', () async {
    final String bookId = await seedBook('bk_page_bounds');
    final (_, ReaderController controller) = await openReader(bookId);
    await controller.applyLayout(width: 400, height: 600, textScale: 1);
    final ReaderState before = controller.state.valueOrNull!;
    expect(before.pages.length, greaterThan(1));

    controller.setPage(9999);
    expect(controller.state.valueOrNull!.pageIndex, before.pageIndex);
    controller.setPage(-3);
    expect(controller.state.valueOrNull!.pageIndex, before.pageIndex);

    controller.setPage(1);
    expect(controller.state.valueOrNull!.pageIndex, 1);
  });

  test('changing only the bottom margin repaginates', () async {
    final String bookId = await seedBook('bk_margin_repaginate');
    final (ProviderContainer container, ReaderController controller) =
        await openReader(bookId);
    await controller.applyLayout(width: 400, height: 600, textScale: 1);
    final int before = controller.state.valueOrNull!.pages.length;
    expect(before, greaterThan(1));

    container
        .read(settingsProvider.notifier)
        .set(SettingsKeys.marginBottom, 96.0);
    await controller.applyLayout(width: 400, height: 600, textScale: 1);
    final int after = controller.state.valueOrNull!.pages.length;
    expect(after, greaterThan(before));
  });

  test('backtracking does not double-count session characters', () async {
    final String bookId = await seedBook('bk_tally_chars');
    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[prefsProvider.overrideWithValue(prefs)],
    );
    await container.read(readerControllerProvider(bookId).future);
    final ReaderController controller =
        container.read(readerControllerProvider(bookId).notifier);
    disposeAfterDrain(container, controller);
    await controller.applyLayout(width: 400, height: 600, textScale: 1);
    final List<PageRange> pages = controller.state.valueOrNull!.pages;
    expect(pages.length, greaterThan(2));

    int cap(int value) => value.clamp(0, 4000).toInt();
    final int expected = cap(pages[1].start - pages[0].start) +
        cap(pages[2].start - pages[1].start);

    await controller.saveNow();
    controller.setPage(1);
    await controller.saveNow();
    controller.setPage(2);
    await controller.saveNow();
    controller.setPage(1);
    await controller.saveNow();
    controller.setPage(0);
    await controller.saveNow();
    controller.setPage(1);
    await controller.saveNow();
    controller.setPage(2);
    await controller.saveNow();

    await controller.commitSession();
    final List<Map<String, Object?>> rows = await AppDatabase.instance.db.query(
      'reading_sessions',
      columns: <String>['chars'],
      where: 'bookId = ?',
      whereArgs: <Object?>[bookId],
    );
    final int chars = rows.fold<int>(
      0,
      (int sum, Map<String, Object?> row) =>
          sum + ((row['chars'] as int?) ?? 0),
    );
    expect(chars, expected);
    expect(chars, lessThan(expected * 2));
  });

  test('switching chapters does not reset the session timer', () async {
    final String bookId = await seedBook('bk_session_timer');
    final (_, ReaderController controller) = await openReader(bookId);
    await Future<void>.delayed(const Duration(milliseconds: 1600));
    await controller.goToChapter(1);
    await Future<void>.delayed(const Duration(milliseconds: 1600));
    await controller.commitSession();

    final List<Map<String, Object?>> rows = await AppDatabase.instance.db.query(
      'reading_sessions',
      columns: <String>['seconds'],
      where: 'bookId = ?',
      whereArgs: <Object?>[bookId],
    );
    expect(rows, isNotEmpty);
    final int seconds = rows.fold<int>(
      0,
      (int sum, Map<String, Object?> row) =>
          sum + ((row['seconds'] as int?) ?? 0),
    );
    expect(seconds, greaterThanOrEqualTo(2));
  });

  testWidgets('dismissing the sleep dialog keeps the reader page open',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // testWidgets 的 foundation 调试变量校验先于 addTearDown 执行，
    // 因此用 try/finally 保证断言失败时也在用例返回前还原。
    try {
      late String bookId;
      late ProviderContainer container;
      late ReaderController controller;
      await tester.runAsync(() async {
        bookId = await seedBook('bk_sleep_dialog_cancel');
        SharedPreferences.setMockInitialValues(<String, Object>{
          SettingsKeys.readerMode: ReaderModes.page,
          SettingsKeys.preloadEnabled: false,
          SettingsKeys.sleepTimerMinutes: 1,
        });
        prefs = await SharedPreferences.getInstance();
        container = ProviderContainer(
          overrides: <Override>[prefsProvider.overrideWithValue(prefs)],
        );
        await container.read(readerControllerProvider(bookId).future);
        controller = container.read(readerControllerProvider(bookId).notifier);
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      disposeAfterDrain(container, controller);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: buildKomoTheme(
              brightness: Brightness.light,
              paper: PaperTones.byId('rice'),
            ),
            home: ReaderPage(bookId: bookId),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ReaderPage), findsOneWidget);

      await tester.pump(const Duration(minutes: 1, seconds: 1));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('睡眠定时'), findsOneWidget);

      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(ReaderPage), findsOneWidget);

      await tester.runAsync(() async {
        await controller.commitSession();
        await controller.saveNow();
      });
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async {
        await controller.saveNow();
      });
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
