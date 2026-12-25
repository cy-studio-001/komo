import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/repositories/providers.dart';
import '../../../shared/models/book_source.dart';
import 'source_service.dart';

/// 有「发现」能力的启用书源集合。
final FutureProvider<List<KomoBookSource>> exploreSourcesProvider =
    FutureProvider<List<KomoBookSource>>((Ref ref) async {
  final List<KomoBookSource> sources =
      await ref.watch(sourceRepositoryProvider).all(includeDisabled: false);
  return sources.where((KomoBookSource s) => s.hasExplore).toList();
});

/// 书源发现推荐的内存缓存（按书源 URL 保存已加载首页）。
class ExploreFeedCacheNotifier extends Notifier<Map<String, List<SourceBook>>> {
  @override
  Map<String, List<SourceBook>> build() => const <String, List<SourceBook>>{};

  bool has(String sourceUrl) => state.containsKey(sourceUrl);

  List<SourceBook>? peek(String sourceUrl) => state[sourceUrl];

  void put(String sourceUrl, List<SourceBook> books) {
    if (books.isEmpty) return;
    state = <String, List<SourceBook>>{
      ...state,
      sourceUrl: List<SourceBook>.unmodifiable(books),
    };
  }
}

final NotifierProvider<ExploreFeedCacheNotifier, Map<String, List<SourceBook>>>
    exploreFeedCacheProvider =
    NotifierProvider<ExploreFeedCacheNotifier, Map<String, List<SourceBook>>>(
  ExploreFeedCacheNotifier.new,
);

/// 一条书源推荐：书籍条目 + 其所属书源（封面解析需要完整书源配置）。
class SourceRecommendation {
  const SourceRecommendation({required this.source, required this.book});

  final KomoBookSource source;
  final SourceBook book;

  String get key => '${source.url}::${book.url}';
}

List<SourceRecommendation> _collectRecommendations(
  Map<String, List<SourceBook>> cache,
  List<KomoBookSource> sources,
) {
  final List<SourceRecommendation> result = <SourceRecommendation>[];
  final Set<String> seen = <String>{};
  for (final KomoBookSource source in sources) {
    final List<SourceBook>? books = cache[source.url];
    if (books == null) continue;
    for (final SourceBook book in books) {
      final String title = book.title.trim();
      if (title.isEmpty) continue;
      final String dedupeKey =
          '${title.toLowerCase()}|${book.author.trim().toLowerCase()}';
      if (!seen.add(dedupeKey)) continue;
      result.add(SourceRecommendation(source: source, book: book));
    }
  }
  return result;
}

/// 当前已加载（缓存）的推荐内容：首页先用它即时展示，不等待网络。
final Provider<List<SourceRecommendation>> loadedSourceRecommendationsProvider =
    Provider<List<SourceRecommendation>>((Ref ref) {
  final Map<String, List<SourceBook>> cache =
      ref.watch(exploreFeedCacheProvider);
  final List<KomoBookSource> sources =
      ref.watch(exploreSourcesProvider).valueOrNull ?? const <KomoBookSource>[];
  return _collectRecommendations(cache, sources);
});

/// 确保所有可发现书源都有推荐缓存：已加载的源直接复用，只请求缺失的源。
final FutureProvider<List<SourceRecommendation>> sourceRecommendationsProvider =
    FutureProvider<List<SourceRecommendation>>((Ref ref) async {
  final List<KomoBookSource> sources =
      await ref.watch(exploreSourcesProvider.future);
  final Map<String, List<SourceBook>> cache =
      ref.read(exploreFeedCacheProvider);
  final List<KomoBookSource> missing =
      sources.where((KomoBookSource s) => !cache.containsKey(s.url)).toList();
  if (missing.isNotEmpty) {
    final SourceService service = ref.read(sourceServiceProvider);
    final ExploreFeedCacheNotifier notifier =
        ref.read(exploreFeedCacheProvider.notifier);
    await Future.wait<void>(missing.map((KomoBookSource source) async {
      try {
        final List<ExploreCatalogItem> catalogs =
            await service.exploreCatalog(source);
        if (catalogs.isEmpty) return;
        final List<SourceBook> books =
            await service.explore(source, catalogs.first, page: 1);
        try {
          notifier.put(source.url, books);
        } catch (_) {}
      } catch (_) {}
    }));
  }
  return _collectRecommendations(
    ref.read(exploreFeedCacheProvider),
    sources,
  );
});
