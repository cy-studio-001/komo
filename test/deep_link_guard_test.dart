import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:komo/app/router.dart';
import 'package:komo/core/storage/database.dart';
import 'package:komo/core/storage/repositories/providers.dart';
import 'package:komo/core/storage/repositories/source_repository.dart';
import 'package:komo/core/theme/app_theme.dart';
import 'package:komo/core/utils/url_guard.dart';
import 'package:komo/features/source/data/cover_service.dart';
import 'package:komo/features/source/data/source_http.dart';
import 'package:komo/features/source/data/source_service.dart';
import 'package:komo/features/source/presentation/source_book_detail_page.dart';
import 'package:komo/features/source/presentation/source_detail_page.dart';
import 'package:komo/shared/models/book_source.dart';

class _FakeSourceRepository extends SourceRepository {
  _FakeSourceRepository() : super(AppDatabase.instance);

  int byUrlCalls = 0;

  @override
  Future<KomoBookSource?> byUrl(String url) async {
    byUrlCalls++;
    return KomoBookSource(
      url: url,
      name: '测试书源',
      addedAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
  }
}

class _CountingSourceService extends SourceService {
  int bookInfoCalls = 0;
  int detailCoverCalls = 0;

  @override
  Future<Map<String, String>> bookInfo(
    KomoBookSource source,
    SourceBook book,
  ) async {
    bookInfoCalls++;
    return <String, String>{};
  }

  @override
  Future<String> coverFromDetail(
    KomoBookSource source,
    String bookUrl, {
    String title = '',
    String knownCover = '',
  }) async {
    detailCoverCalls++;
    return '';
  }
}

class _RecordingHttp extends SourceHttp {
  int calls = 0;

  @override
  Future<List<int>> getBytes(
    String url, {
    Map<String, String> headers = const <String, String>{},
    Duration? overrideTimeout,
  }) async {
    calls++;
    return const <int>[];
  }
}

Widget _wrap(ProviderContainer container, Widget home) {
  return UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      theme: buildKomoTheme(
        brightness: Brightness.light,
        paper: PaperTones.rice,
      ),
      home: home,
    ),
  );
}

void main() {
  group('UrlGuard', () {
    test('只允许公网 http/https 地址', () {
      expect(UrlGuard.isAllowed('https://example.com/book/1'), isTrue);
      expect(UrlGuard.isAllowed('http://example.com/a?b=1'), isTrue);

      expect(UrlGuard.isAllowed(''), isFalse);
      expect(UrlGuard.isAllowed(null), isFalse);
      expect(UrlGuard.isAllowed('file:///etc/passwd'), isFalse);
      expect(UrlGuard.isAllowed('javascript:alert(1)'), isFalse);
      expect(UrlGuard.isAllowed('data:text/plain;base64,QQ=='), isFalse);
      expect(UrlGuard.isAllowed('content://x/y'), isFalse);
      expect(UrlGuard.isAllowed('http://localhost:8080/x'), isFalse);
      expect(UrlGuard.isAllowed('http://127.0.0.1:8080/x'), isFalse);
      expect(UrlGuard.isAllowed('http://10.0.0.5/x'), isFalse);
      expect(UrlGuard.isAllowed('http://172.16.0.1/x'), isFalse);
      expect(UrlGuard.isAllowed('http://192.168.1.1/x'), isFalse);
      expect(UrlGuard.isAllowed('http://169.254.169.254/latest'), isFalse);
      expect(UrlGuard.isAllowed('http://[::1]:8080/x'), isFalse);
      expect(UrlGuard.isAllowed('http://intranet/x'), isFalse);
      expect(UrlGuard.isAllowed('http://printer.local/x'), isFalse);
      expect(UrlGuard.isAllowed('http://0177.0.0.1/x'), isFalse);
      expect(UrlGuard.isAllowed('https://example.com/${'a' * 2050}'), isFalse);
    });

    test('数字型 IP 的非规范写法一律拒绝且不误伤正常域名', () {
      for (final String bad in <String>[
        'http://0x7f.0.0.1/a',
        'http://127.1/a',
        'http://127.0.1/a',
        'http://0x7f.0.0.1:8080/a',
        'http://127.1:8080/a',
      ]) {
        expect(UrlGuard.isAllowed(bad), isFalse, reason: bad);
      }
      for (final String ok in <String>[
        'http://example.com/a',
        'https://example.com/a',
        'http://1.2.3.4.example.com/a',
        'http://a1.b2.example.com/a',
      ]) {
        expect(UrlGuard.isAllowed(ok), isTrue, reason: ok);
      }
    });

    test('SourceBookLink 解析深链参数并拒绝不安全地址', () {
      final Uri ok = Uri.parse(
        'komo://sources/book?source=https%3A%2F%2Fexample.com%2Fsrc'
        '&book=https%3A%2F%2Fexample.com%2Fbook%2F1'
        '&cover=https%3A%2F%2Fimg.example.com%2Fc.jpg&title=T',
      );
      final SourceBookLink? link = SourceBookLink.parse(ok.queryParameters);
      expect(link, isNotNull);
      expect(link!.sourceUrl, 'https://example.com/src');
      expect(link.bookUrl, 'https://example.com/book/1');
      expect(link.coverUrl, 'https://img.example.com/c.jpg');
      expect(link.title, 'T');

      for (final String bad in <String>[
        'komo://sources/book?source=https%3A%2F%2Fexample.com%2Fsrc'
            '&book=file%3A%2F%2F%2Fetc%2Fpasswd',
        'komo://sources/book?source=https%3A%2F%2Fexample.com%2Fsrc'
            '&book=http%3A%2F%2F127.0.0.1%3A8080%2Fx',
        'komo://sources/book?source=https%3A%2F%2Fexample.com%2Fsrc'
            '&book=http%3A%2F%2F192.168.1.1%2Fx',
        'komo://sources/book?source=https%3A%2F%2Fexample.com%2Fsrc'
            '&book=https%3A%2F%2Fexample.com%2Fbook%2F1'
            '&cover=http%3A%2F%2F10.0.0.1%2Fc.png',
        'komo://sources/book?source=file%3A%2F%2F%2Fa'
            '&book=https%3A%2F%2Fexample.com%2Fbook%2F1',
      ]) {
        final Uri uri = Uri.parse(bad);
        expect(SourceBookLink.parse(uri.queryParameters), isNull, reason: bad);
      }
    });
  });

  group('路由守卫', () {
    testWidgets('路由层拒绝不安全深链并展示未知路径错误页',
        (WidgetTester tester) async {
      final _FakeSourceRepository repo = _FakeSourceRepository();
      final _CountingSourceService service = _CountingSourceService();
      final ProviderContainer container = ProviderContainer(
        overrides: <Override>[
          sourceRepositoryProvider.overrideWithValue(repo),
          sourceServiceProvider.overrideWithValue(service),
          coverServiceProvider
              .overrideWithValue(CoverService(http: _RecordingHttp())),
        ],
      );
      addTearDown(container.dispose);
      final GoRouter router = container.read(routerProvider);
      router.go('/sources/book?source=https%3A%2F%2Fexample.com%2Fsrc'
          '&book=http%3A%2F%2F127.0.0.1%3A8080%2Fx');
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            theme: buildKomoTheme(
              brightness: Brightness.light,
              paper: PaperTones.rice,
            ),
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(UrlGuard.rejectMessage), findsOneWidget);
      expect(repo.byUrlCalls, 0);
      expect(service.bookInfoCalls, 0);

      router.go('/does/not/exist');
      await tester.pumpAndSettle();
      expect(find.text('页面不存在'), findsOneWidget);
    });
  });

  group('深链防御', () {
    testWidgets('非法 book URL 不进入加载流程并显示拒绝提示', (WidgetTester tester) async {
      final _FakeSourceRepository repo = _FakeSourceRepository();
      final _CountingSourceService service = _CountingSourceService();
      final ProviderContainer container = ProviderContainer(
        overrides: <Override>[
          sourceRepositoryProvider.overrideWithValue(repo),
          sourceServiceProvider.overrideWithValue(service),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(_wrap(
        container,
        const SourceBookDetailPage(
          sourceUrl: 'https://example.com/src',
          bookUrl: 'http://127.0.0.1:8080/x',
          title: '书',
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.text(UrlGuard.rejectMessage), findsOneWidget);
      expect(repo.byUrlCalls, 0);
      expect(service.bookInfoCalls, 0);
    });

    testWidgets('合法 book URL 正常发起一次详情请求', (WidgetTester tester) async {
      final _FakeSourceRepository repo = _FakeSourceRepository();
      final _CountingSourceService service = _CountingSourceService();
      final _RecordingHttp http = _RecordingHttp();
      final ProviderContainer container = ProviderContainer(
        overrides: <Override>[
          sourceRepositoryProvider.overrideWithValue(repo),
          sourceServiceProvider.overrideWithValue(service),
          coverServiceProvider.overrideWithValue(CoverService(http: http)),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(_wrap(
        container,
        const SourceBookDetailPage(
          sourceUrl: 'https://example.com/src',
          bookUrl: 'https://example.com/book/1',
          title: '书',
        ),
      ));
      await tester.pumpAndSettle();

      expect(repo.byUrlCalls, 1);
      expect(service.bookInfoCalls, 1);
      expect(http.calls, 0);
      expect(find.text(UrlGuard.rejectMessage), findsNothing);
    });

    testWidgets('SourceDetailPage 非法 sourceUrl 不查询书源', (WidgetTester tester) async {
      final _FakeSourceRepository repo = _FakeSourceRepository();
      final ProviderContainer container = ProviderContainer(
        overrides: <Override>[
          sourceRepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(_wrap(
        container,
        const SourceDetailPage(sourceUrl: 'http://192.168.1.1/x'),
      ));
      await tester.pumpAndSettle();

      expect(find.text(UrlGuard.rejectMessage), findsOneWidget);
      expect(repo.byUrlCalls, 0);
    });

    test('CoverService 拒绝内网封面地址且不发起请求', () async {
      final _RecordingHttp http = _RecordingHttp();
      final CoverService covers = CoverService(http: http);
      expect(await covers.fetch(coverUrl: 'http://127.0.0.1/a.png'), isNull);
      expect(await covers.fetch(coverUrl: 'http://192.168.1.2/a.png'), isNull);
      expect(await covers.fetch(coverUrl: 'file:///tmp/a.png'), isNull);
      expect(http.calls, 0);
    });
  });
}
