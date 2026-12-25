import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komo/core/theme/app_theme.dart';
import 'package:komo/features/reader/presentation/toc_sheet.dart';
import 'package:komo/features/settings/domain/app_settings.dart';
import 'package:komo/features/settings/presentation/reader_preview_card.dart';
import 'package:komo/features/settings/presentation/settings_controller.dart';
import 'package:komo/shared/models/chapter.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    prefs = await SharedPreferences.getInstance();
  });

  Widget wrap(Widget child) {
    return ProviderScope(
      overrides: <Override>[prefsProvider.overrideWithValue(prefs)],
      child: MaterialApp(
        theme: buildKomoTheme(
          brightness: Brightness.light,
          paper: PaperTones.byId('rice'),
        ),
        home: Scaffold(body: child),
      ),
    );
  }

  Chapter chapter(int index, String title,
      {String? volume, bool empty = false}) {
    return Chapter(
      id: index + 1,
      bookId: 'bk_test',
      index: index,
      title: title,
      rawTitle: title,
      startByte: 0,
      endByte: 0,
      charStart: 0,
      charCount: 100,
      volumeTitle: volume,
      isEmpty: empty,
    );
  }

  testWidgets('TOC renders, filters and reports the tapped chapter', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(420, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final List<Chapter> chapters = <Chapter>[
      for (int i = 0; i < 40; i++)
        chapter(i, '第${i + 1}章 风起', volume: i < 20 ? '第一卷' : '第二卷'),
    ];
    int? picked;
    bool closed = false;

    await tester.pumpWidget(
      wrap(
        TocSheet(
          chapters: chapters,
          currentIndex: 24,
          onSelect: (int index) => picked = index,
          onClose: () => closed = true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.textContaining('当前第 25 章'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '风起');
    await tester.pumpAndSettle();
    expect(find.textContaining('找到 40 章'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.enterText(find.byType(TextField), '不存在的章节');
    await tester.pumpAndSettle();
    expect(find.text('没有匹配的章节'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();
    await tester.tap(find.text('第3章 风起', findRichText: true));
    await tester.pumpAndSettle();
    expect(picked, 2);

    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(closed, isTrue);
  });

  testWidgets('TOC stays intact with empty chapters and no volumes', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      wrap(
        TocSheet(
          chapters: <Chapter>[
            chapter(0, '楔子'),
            chapter(1, '第一章', empty: true),
            chapter(2, '第二章'),
          ],
          currentIndex: 0,
          onSelect: (_) {},
          onClose: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('空'), findsOneWidget);
  });

  testWidgets('settings preview reflects typography changes', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(420, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      wrap(ReaderPreviewCard(settings: AppSettings.defaults())),
    );
    await tester.pumpAndSettle();
    expect(find.text('预览'), findsOneWidget);
    expect(find.textContaining('18pt'), findsOneWidget);
    expect(tester.takeException(), isNull);

    final AppSettings larger = AppSettings.fromMap(
      AppSettings.defaults().patch(<String, Object?>{'reader.font.size': 28.0}),
    );
    await tester.pumpWidget(wrap(ReaderPreviewCard(settings: larger)));
    await tester.pumpAndSettle();
    expect(find.textContaining('28pt'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
