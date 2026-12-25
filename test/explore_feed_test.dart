import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komo/features/source/data/explore_feed.dart';
import 'package:komo/features/source/data/source_service.dart';
import 'package:komo/shared/models/book_source.dart';

class _FakeSourceService extends SourceService {
  _FakeSourceService(this.feeds);

  final Map<String, List<SourceBook>> feeds;
  final List<String> requested = <String>[];

  @override
  Future<List<ExploreCatalogItem>> exploreCatalog(
    KomoBookSource source,
  ) async {
    requested.add(source.url);
    return <ExploreCatalogItem>[
      ExploreCatalogItem(title: '推荐', url: '${source.url}/explore'),
    ];
  }

  @override
  Future<List<SourceBook>> explore(
    KomoBookSource source,
    ExploreCatalogItem item, {
    int page = 1,
  }) async {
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
}
