import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komo/features/source/data/explore_feed.dart';
import 'package:komo/features/source/data/source_service.dart';
import 'package:komo/shared/models/book_source.dart';

class _FakeSourceService extends SourceService {
  _FakeSourceService(
    this.feeds, {
    this.delay = Duration.zero,
    this.emptyCatalog = const <String>{},
    this.throwing = const <String>{},
  });

  final Map<String, List<SourceBook>> feeds;
  final Duration delay;
  final Set<String> emptyCatalog;
  final Set<String> throwing;
  final List<String> requested = <String>[];
  int exploreCalls = 0;
  int active = 0;
  int maxActive = 0;

  @override
  Future<List<ExploreCatalogItem>> exploreCatalog(
    KomoBookSource source,
  ) async {
    requested.add(source.url);
    active++;
    if (active > maxActive) maxActive = active;
    try {
      if (delay > Duration.zero) await Future<void>.delayed(delay);
      if (throwing.contains(source.url)) {
        throw StateError('boom ${source.url}');
      }
      if (emptyCatalog.contains(source.url)) {
        return const <ExploreCatalogItem>[];
      }
      return <ExploreCatalogItem>[
        ExploreCatalogItem(title: '推荐', url: '${source.url}/explore'),
      ];
    } finally {
      active--;
    }
  }

  @override
  Future<List<SourceBook>> explore(
    KomoBookSource source,
    ExploreCatalogItem item, {
    int page = 1,
  }) async {
    exploreCalls++;
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    return feeds[source.url] ?? const <SourceBook>[];
  }
}

KomoBookSource _source(String url) => KomoBookSource(
      url: url,
      name: '书源 $url',
      addedAt: DateTime(2026),
      updatedAt: DateTime(2026),
      exploreUrl: '$url/explore',
      explore: const ExploreRule(bookList: '.item', bookUrl: 'a@href'),
    );

SourceBook _book(String sourceUrl, String title, String author, String url) =>
    SourceBook(
      sourceId: sourceUrl,
      sourceName: sourceUrl,
      title: title,
      author: author,
      url: url,
    );

void main() {
  test('loaded recommendations win and only missing sources are fetched',
      () async {
    final KomoBookSource cached = _source('https://a.test');
    final KomoBookSource missing = _source('https://b.test');
    final _FakeSourceService service =
        _FakeSourceService(<String, List<SourceBook>>{
      missing.url: <SourceBook>[
        _book(missing.url, '新书', '作者乙', 'https://b.test/book/1'),
        _book(missing.url, '旧书', '作者甲', 'https://b.test/book/2'),
      ],
    });
    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        exploreSourcesProvider.overrideWith(
          (Ref ref) async => <KomoBookSource>[cached, missing],
        ),
        sourceServiceProvider.overrideWithValue(service),
      ],
    );
    addTearDown(container.dispose);

    await container.read(exploreSourcesProvider.future);
    container.read(exploreFeedCacheProvider.notifier).put(
      cached.url,
      <SourceBook>[
        _book(cached.url, '旧书', '作者甲', 'https://a.test/book/1'),
      ],
    );

    final List<SourceRecommendation> loaded =
        container.read(loadedSourceRecommendationsProvider);
    expect(
        loaded.map((SourceRecommendation r) => r.book.title), <String>['旧书']);

    final List<SourceRecommendation> merged =
        await container.read(sourceRecommendationsProvider.future);
    expect(service.requested, <String>[missing.url]);
    expect(
      merged.map((SourceRecommendation r) => r.book.title).toSet(),
      <String>{'旧书', '新书'},
    );
    final SourceRecommendation old =
        merged.firstWhere((SourceRecommendation r) => r.book.title == '旧书');
    expect(old.source.url, cached.url);
    expect(container.read(loadedSourceRecommendationsProvider).length, 2);
  });

  test('explore feed limits concurrent source requests', () async {
    final List<KomoBookSource> sources = <KomoBookSource>[
      for (int i = 0; i < 30; i++) _source('https://s$i.test'),
    ];
    final _FakeSourceService service = _FakeSourceService(
      <String, List<SourceBook>>{
        for (final KomoBookSource s in sources)
          s.url: <SourceBook>[
            _book(s.url, '书 ${s.url}', '作者', '${s.url}/1'),
          ],
      },
      delay: const Duration(milliseconds: 15),
    );
    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        exploreSourcesProvider.overrideWith(
          (Ref ref) async => sources,
        ),
        sourceServiceProvider.overrideWithValue(service),
      ],
    );
    addTearDown(container.dispose);
    await container.read(exploreSourcesProvider.future);

    final List<SourceRecommendation> recs =
        await container.read(sourceRecommendationsProvider.future);

    expect(service.requested.length, 30);
    expect(service.maxActive, lessThanOrEqualTo(4));
    expect(service.maxActive, greaterThan(1));
    expect(recs.length, 30);
  });

  test('empty or failing sources are cached and not requested again', () async {
    final KomoBookSource empty = _source('https://empty.test');
    final KomoBookSource failing = _source('https://fail.test');
    final _FakeSourceService service = _FakeSourceService(
      <String, List<SourceBook>>{},
      emptyCatalog: <String>{empty.url},
      throwing: <String>{failing.url},
    );
    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        exploreSourcesProvider.overrideWith(
          (Ref ref) async => <KomoBookSource>[empty, failing],
        ),
        sourceServiceProvider.overrideWithValue(service),
      ],
    );
    addTearDown(container.dispose);

    final List<SourceRecommendation> first =
        await container.read(sourceRecommendationsProvider.future);
    expect(first, isEmpty);
    expect(service.requested.length, 2);
    expect(
      container.read(exploreFeedCacheProvider).containsKey(empty.url),
      isTrue,
    );
    expect(
      container.read(exploreFeedCacheProvider).containsKey(failing.url),
      isTrue,
    );

    container.invalidate(sourceRecommendationsProvider);
    await container.read(sourceRecommendationsProvider.future);
    expect(service.requested.length, 2);
  });

  test('正缓存与负缓存按 TTL 过期后重新请求', () async {
    final KomoBookSource positive = _source('https://pos.test');
    final KomoBookSource negative = _source('https://neg.test');
    final _FakeSourceService service = _FakeSourceService(
      <String, List<SourceBook>>{
        positive.url: <SourceBook>[
          _book(positive.url, '新书', '作者', 'https://pos.test/1'),
        ],
      },
      emptyCatalog: <String>{negative.url},
    );
    DateTime now = DateTime(2026, 1, 1);
    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        exploreSourcesProvider.overrideWith(
          (Ref ref) async => <KomoBookSource>[positive, negative],
        ),
        sourceServiceProvider.overrideWithValue(service),
        exploreFeedClockProvider.overrideWithValue(() => now),
      ],
    );
    addTearDown(container.dispose);
    await container.read(exploreSourcesProvider.future);

    int requestsFor(String url) =>
        service.requested.where((String u) => u == url).length;

    final List<SourceRecommendation> first =
        await container.read(sourceRecommendationsProvider.future);
    expect(first.length, 1);
    expect(requestsFor(positive.url), 1);
    expect(requestsFor(negative.url), 1);

    // 立即刷新：正负缓存都命中。
    container.invalidate(sourceRecommendationsProvider);
    await container.read(sourceRecommendationsProvider.future);
    expect(requestsFor(positive.url), 1);
    expect(requestsFor(negative.url), 1);

    // 4 分钟后：负缓存（3 分钟）过期重试，正缓存（30 分钟）仍命中。
    now = now.add(const Duration(minutes: 4));
    container.invalidate(sourceRecommendationsProvider);
    await container.read(sourceRecommendationsProvider.future);
    expect(requestsFor(negative.url), 2);
    expect(requestsFor(positive.url), 1);

    // 31 分钟后：正缓存也过期。
    now = now.add(const Duration(minutes: 27));
    container.invalidate(sourceRecommendationsProvider);
    await container.read(sourceRecommendationsProvider.future);
    expect(requestsFor(positive.url), 2);
  });

  test('缓存条目超过上限时淘汰最旧条目', () {
    DateTime now = DateTime(2026, 1, 1);
    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        exploreFeedClockProvider.overrideWithValue(() => now),
      ],
    );
    addTearDown(container.dispose);
    final ExploreFeedCacheNotifier notifier =
        container.read(exploreFeedCacheProvider.notifier);
    for (int i = 0; i < 40; i++) {
      now = now.add(const Duration(seconds: 1));
      final String url = 'https://s$i.test';
      notifier.put(url, <SourceBook>[
        _book(url, '书$i', '作者', '$url/1'),
      ]);
    }
    final Map<String, List<SourceBook>> cache =
        container.read(exploreFeedCacheProvider);
    expect(cache.length, kExploreFeedMaxEntries);
    expect(cache.containsKey('https://s0.test'), isFalse);
    expect(cache.containsKey('https://s7.test'), isFalse);
    expect(cache.containsKey('https://s8.test'), isTrue);
    expect(cache.containsKey('https://s39.test'), isTrue);
  });

  test('超时后停止领取任务且不再写缓存', () async {
    final List<KomoBookSource> sources = <KomoBookSource>[
      for (int i = 0; i < 6; i++) _source('https://slow$i.test'),
    ];
    final _FakeSourceService service = _FakeSourceService(
      <String, List<SourceBook>>{
        for (final KomoBookSource s in sources)
          s.url: <SourceBook>[_book(s.url, '书 ${s.url}', '作者', '${s.url}/1')],
      },
      delay: const Duration(milliseconds: 120),
    );
    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        exploreSourcesProvider.overrideWith((Ref ref) async => sources),
        sourceServiceProvider.overrideWithValue(service),
        exploreFeedTimeoutProvider
            .overrideWithValue(const Duration(milliseconds: 20)),
      ],
    );
    addTearDown(container.dispose);
    await container.read(exploreSourcesProvider.future);

    final List<SourceRecommendation> recs =
        await container.read(sourceRecommendationsProvider.future);
    expect(recs, isEmpty);
    final int requestedAtTimeout = service.requested.length;
    expect(requestedAtTimeout, 4);
    expect(service.exploreCalls, 0);
    expect(container.read(exploreFeedCacheProvider), isEmpty);

    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(service.requested.length, requestedAtTimeout);
    expect(service.exploreCalls, 0);
    expect(container.read(exploreFeedCacheProvider), isEmpty);
  });
}
