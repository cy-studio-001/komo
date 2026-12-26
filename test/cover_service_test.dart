import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komo/features/source/data/cover_service.dart';
import 'package:komo/shared/models/book_source.dart';
import 'package:komo/core/utils/errors.dart';
import 'package:komo/features/source/data/source_http.dart';
import 'package:komo/features/source/data/source_service.dart';
import 'package:komo/features/source/presentation/source_cover_thumb.dart';

class _ImageHttp extends SourceHttp {
  _ImageHttp(this.bodies, {this.failFirst = false});

  final Map<String, List<int>> bodies;
  final bool failFirst;
  final Map<String, int> calls = <String, int>{};

  @override
  Future<List<int>> getBytes(
    String url, {
    Map<String, String> headers = const <String, String>{},
    Duration? overrideTimeout,
  }) async {
    calls[url] = (calls[url] ?? 0) + 1;
    if (failFirst && calls[url] == 1) {
      throw NetworkException('HTTP 403', statusCode: 403, url: url);
    }
    final List<int>? body = bodies[url];
    if (body == null) {
      throw NetworkException('HTTP 404', statusCode: 404, url: url);
    }
    return body;
  }
}

class _HtmlHttp extends SourceHttp {
  _HtmlHttp(this.pages);

  final Map<String, String> pages;
  final Map<String, int> calls = <String, int>{};

  @override
  Future<SourceResponse> get(
    String url, {
    Map<String, String> headers = const <String, String>{},
    Map<String, String>? cookies,
    String? cookieHeader,
    String? charset,
    String method = 'GET',
    Map<String, String>? form,
    String? rawBody,
    int? overrideTimeoutSeconds,
  }) async {
    calls[url] = (calls[url] ?? 0) + 1;
    final String? body = pages[url];
    if (body == null) {
      throw NetworkException('HTTP 404', statusCode: 404, url: url);
    }
    return SourceResponse(
      body: body,
      url: url,
      statusCode: 200,
      elapsed: Duration.zero,
      bytes: body.length,
    );
  }

  @override
  Future<String> getHead(
    String url, {
    Map<String, String> headers = const <String, String>{},
    int maxBytes = 65536,
    int? overrideTimeoutSeconds,
  }) async {
    calls[url] = (calls[url] ?? 0) + 1;
    final String? body = pages[url];
    if (body == null) {
      throw NetworkException('HTTP 404', statusCode: 404, url: url);
    }
    return body;
  }
}

List<int> _png([int size = 64]) {
  final List<int> bytes = <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  while (bytes.length < size) {
    bytes.add(0x00);
  }
  return bytes;
}

void main() {
  late Directory tmp;

  setUp(() async {
    SourceCoverCache.debugReset();
    tmp = await Directory.systemTemp.createTemp('komo_cover_test');
  });

  tearDown(() async {
    imageCache.clear();
    imageCache.clearLiveImages();

    SourceCoverCache.debugReset();
    // Windows 上图片文件句柄可能还没释放，删不掉不该让测试失败。
    try {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    } on FileSystemException {
      // ignore
    }
  });

  test('下载真实 PNG 并写入缓存目录', () async {
    const String url = 'https://img.example.com/a.png';
    final _ImageHttp http = _ImageHttp(<String, List<int>>{url: _png()});
    final CoverService service = CoverService(http: http, directory: tmp);

    final String? path = await service.fetch(coverUrl: url);

    expect(path, isNotNull);
    expect(await File(path!).exists(), isTrue);
    expect(path.endsWith('.png'), isTrue);
    expect(await File(path).length(), greaterThan(10));
  });

  test('同一 URL 第二次直接命中缓存，不再请求', () async {
    const String url = 'https://img.example.com/b.jpg';
    final _ImageHttp http = _ImageHttp(<String, List<int>>{
      url: <int>[0xFF, 0xD8, 0xFF, 0xE0, ...List<int>.filled(60, 0)],
    });
    final CoverService service = CoverService(http: http, directory: tmp);

    final String? first = await service.fetch(coverUrl: url);
    final String? second = await service.fetch(coverUrl: url);

    expect(first, isNotNull);
    expect(second, first);
    expect(http.calls[url], 1);
  });

  test('返回 HTML 的防盗链页不会写成封面', () async {
    const String url = 'https://img.example.com/blocked.png';
    final _ImageHttp http = _ImageHttp(<String, List<int>>{
      url: '<html>forbidden</html>'.codeUnits,
    });
    final CoverService service = CoverService(http: http, directory: tmp);

    expect(await service.fetch(coverUrl: url), isNull);
  });

  test('超大图片被拒绝', () async {
    const String url = 'https://img.example.com/huge.png';
    final _ImageHttp http = _ImageHttp(<String, List<int>>{
      url: _png(4 * 1024 * 1024 + 8),
    });
    final CoverService service = CoverService(http: http, directory: tmp);

    expect(await service.fetch(coverUrl: url), isNull);
  });

  test('第一次 403 时用站点根 Referer 重试成功', () async {
    const String url = 'https://img.example.com/c.png';
    final _ImageHttp http =
        _ImageHttp(<String, List<int>>{url: _png()}, failFirst: true);
    final CoverService service = CoverService(http: http, directory: tmp);

    final String? path = await service.fetch(coverUrl: url);

    expect(path, isNotNull);
    expect(http.calls[url], 2);
  });

  test('相对封面地址按详情页地址补全', () async {
    const String base = 'https://book.example.com/book/1/';
    const String url = 'https://book.example.com/book/1/cover.png';
    final _ImageHttp http = _ImageHttp(<String, List<int>>{url: _png()});
    final CoverService service = CoverService(http: http, directory: tmp);

    final String? path = await service.fetch(
      coverUrl: 'cover.png',
      pageUrl: base,
    );

    expect(path, isNotNull);
    expect(http.calls[url], 1);
  });

  test('魔术字节识别', () {
    expect(imageExtensionForTesting(_png()), 'png');
    expect(
      imageExtensionForTesting(
          <int>[0xFF, 0xD8, 0xFF, 0xE0, 0, 0, 0, 0, 0, 0, 0, 0]),
      'jpg',
    );
    expect(
      imageExtensionForTesting(
        <int>[0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x45, 0x42, 0x50],
      ),
      'webp',
    );
    expect(imageExtensionForTesting('<html>'.codeUnits), isNull);
  });

  test('缩略图缓存：同 URL 并发只下载一次', () async {
    const String url = 'https://img.example.com/thumb-${'a'}.png';
    final _ImageHttp http = _ImageHttp(<String, List<int>>{url: _png()});
    final CoverService service = CoverService(http: http, directory: tmp);

    final List<String?> results = await Future.wait<String?>(<Future<String?>>[
      SourceCoverCache.load(service, url),
      SourceCoverCache.load(service, url),
      SourceCoverCache.load(service, url),
    ]);

    expect(results.every((String? p) => p != null), isTrue);
    expect(http.calls[url], 1);
    expect(SourceCoverCache.peek(url), isNotNull);
  });

  test('缩略图缓存：失败会被记住，不再重复请求', () async {
    const String url = 'https://img.example.com/broken-thumb.png';
    final _ImageHttp http = _ImageHttp(<String, List<int>>{
      url: '<html>nope</html>'.codeUnits,
    });
    final CoverService service = CoverService(http: http, directory: tmp);

    expect(await SourceCoverCache.load(service, url), isNull);
    expect(SourceCoverCache.isKnownFailure(url), isTrue);

    final int callsAfterFirst = http.calls[url] ?? 0;
    expect(await SourceCoverCache.load(service, url), isNull);
    expect(http.calls[url], callsAfterFirst);
  });

  testWidgets('缩略图：取到封面后渲染 Image', (WidgetTester tester) async {
    const String url = 'https://img.example.com/widget.png';
    final _ImageHttp http = _ImageHttp(<String, List<int>>{url: _png()});
    final CoverService service = CoverService(http: http, directory: tmp);
    final KomoBookSource source = _source();

    // 先真实异步取到封面并写入缓存，避免依赖墙钟轮询等待下载完成。
    final String? cachedPath = await tester
        .runAsync<String?>(() => SourceCoverCache.loadImage(service, url));
    expect(cachedPath, isNotNull);

    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[coverServiceProvider.overrideWithValue(service)],
        child: MaterialApp(
          home: Scaffold(
            body: SourceCoverThumb(
              book: const SourceBook(
                sourceId: 's',
                sourceName: '源',
                title: '三体',
                url: 'https://book.example.com/1',
                coverUrl: url,
              ),
              source: source,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(Image), findsOneWidget);
    expect(http.calls[url], 1);

    await tester.pumpWidget(const SizedBox());
    imageCache.clear();
    imageCache.clearLiveImages();
  });

  testWidgets('缩略图：搜索未给图片地址时，从详情页 og:image 兜底', (WidgetTester tester) async {
    const String bookUrl = 'https://book.example.com/9';
    const String imgUrl = 'https://img.example.com/og-9.jpg';
    final _HtmlHttp htmlHttp = _HtmlHttp(<String, String>{
      bookUrl:
          '<html><head><meta property="og:image" content="$imgUrl"></head></html>',
    });
    final _ImageHttp imageHttp = _ImageHttp(<String, List<int>>{
      imgUrl: <int>[0xFF, 0xD8, 0xFF, 0xE0, ...List<int>.filled(60, 0)],
    });
    final CoverService service = CoverService(http: imageHttp, directory: tmp);
    final SourceService sources = SourceService(http: htmlHttp);
    final KomoBookSource source = _source();

    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          coverServiceProvider.overrideWithValue(service),
          sourceServiceProvider.overrideWithValue(sources),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SourceCoverThumb(
              book: const SourceBook(
                sourceId: 's',
                sourceName: '源',
                title: '书',
                url: bookUrl,
                coverUrl: bookUrl,
              ),
              source: source,
            ),
          ),
        ),
      ),
    );

    await tester.runAsync(() async {
      for (int i = 0; i < 250; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
        if (find.byType(Image).evaluate().isNotEmpty) break;
      }
    });

    expect(find.byType(Image), findsOneWidget);
    expect(htmlHttp.calls[bookUrl], 1);
    expect(imageHttp.calls[imgUrl], 1);

    await tester.pumpWidget(const SizedBox());
    imageCache.clear();
    imageCache.clearLiveImages();
  });

  test('无扩展名 CDN 封面也能解析', () async {
    const String cdnUrl = 'https://img.example.com/202312/a1b2c3';
    final _ImageHttp http = _ImageHttp(<String, List<int>>{cdnUrl: _png()});
    final CoverService covers = CoverService(http: http, directory: tmp);
    final SourceService sources =
        SourceService(http: _HtmlHttp(<String, String>{}));
    final KomoBookSource source = KomoBookSource(
      url: 'https://book.example.com',
      name: '测试书源',
      addedAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );
    const SourceBook book = SourceBook(
      sourceId: 'https://book.example.com',
      sourceName: '测试书源',
      title: '书',
      url: '', // 无详情页地址，只走直接下载
      coverUrl: cdnUrl,
    );

    final String? path = await SourceCoverCache.resolveCover(
      covers,
      sources,
      source,
      book,
    );
    expect(path, isNotNull, reason: '无扩展名图片地址必须能下载成功');
    expect(http.calls[cdnUrl], 1);
  });

  test('队列不丢弃：30 个不同封面并发请求全部成功', () async {
    final Map<String, List<int>> bodies = <String, List<int>>{};
    for (int i = 0; i < 30; i++) {
      bodies['https://img.example.com/cover-$i.png'] = _png();
    }
    final _ImageHttp http = _ImageHttp(bodies);
    final CoverService service = CoverService(http: http, directory: tmp);

    final List<Future<String?>> futures = <Future<String?>>[
      for (int i = 0; i < 30; i++)
        SourceCoverCache.loadImage(
            service, 'https://img.example.com/cover-$i.png'),
    ];
    final List<String?> results = await Future.wait<String?>(futures);

    final int ok = results.where((String? p) => p != null).length;
    expect(ok, 30, reason: '队列不应因并发/排队而丢弃任何封面');
  });
}

KomoBookSource _source() => KomoBookSource(
      url: 'https://book.example.com',
      name: '测试书源',
      addedAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );
