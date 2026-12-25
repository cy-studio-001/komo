import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komo/core/storage/database.dart';
import 'package:komo/core/storage/repositories/shelf_repository.dart';
import 'package:komo/core/theme/app_theme.dart';
import 'package:komo/features/reader/presentation/reader_cache_sheet.dart';
import 'package:komo/features/settings/presentation/settings_controller.dart';
import 'package:komo/shared/models/book.dart';
import 'package:komo/shared/models/chapter.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
}
