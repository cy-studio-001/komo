import 'dart:async';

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

/// 正缓存 TTL：有推荐内容时 30 分钟内不再请求。
const Duration kExploreFeedPositiveTtl = Duration(minutes: 30);

/// 负缓存 TTL：空结果或失败时 3 分钟后允许重试。
const Duration kExploreFeedNegativeTtl = Duration(minutes: 3);

/// 缓存条目上限，超出按最旧时间淘汰。
const int kExploreFeedMaxEntries = 32;

/// 可注入时钟（测试用）。
final Provider<DateTime Function()> exploreFeedClockProvider =
    Provider<DateTime Function()>((Ref ref) => DateTime.now);

/// 书源发现推荐的内存缓存（按书源 URL 保存已加载首页与写入时间）。
class ExploreFeedCacheNotifier extends Notifier<Map<String, List<SourceBook>>> {
  final Map<String, DateTime> _fetchedAt = <String, DateTime>{};

  DateTime _now() => ref.read(exploreFeedClockProvider)();

  @override
  Map<String, List<SourceBook>> build() {
    _fetchedAt.clear();
    return const <String, List<SourceBook>>{};
  }

  bool has(String sourceUrl) => state.containsKey(sourceUrl);

  List<SourceBook>? peek(String sourceUrl) => state[sourceUrl];

  bool isFresh(String sourceUrl) {
    final List<SourceBook>? books = state[sourceUrl];
    final DateTime? at = _fetchedAt[sourceUrl];
    if (books == null || at == null) return false;
    final Duration ttl = books.isEmpty
        ? kExploreFeedNegativeTtl
        : kExploreFeedPositiveTtl;
    final Duration age = _now().difference(at);
    return !age.isNegative && age < ttl;
  }

  void put(String sourceUrl, List<SourceBook> books) {
    final DateTime now = _now();
    if (!state.containsKey(sourceUrl) &&
        state.length >= kExploreFeedMaxEntries) {
      String? oldestKey;
      DateTime? oldestAt;
      for (final MapEntry<String, DateTime> entry in _fetchedAt.entries) {
        if (oldestAt == null || entry.value.isBefore(oldestAt)) {
          oldestAt = entry.value;
          oldestKey = entry.key;
        }
      }
      oldestKey ??= state.keys.first;
      _fetchedAt.remove(oldestKey);
      state = Map<String, List<SourceBook>>.of(state)..remove(oldestKey);
    }
    _fetchedAt[sourceUrl] = now;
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

/// 发现页整体抓取超时（测试可覆盖）。
final Provider<Duration> exploreFeedTimeoutProvider =
    Provider<Duration>((Ref ref) => const Duration(seconds: 30));

/// 确保所有可发现书源都有推荐缓存：已加载的源直接复用，只请求缺失的源。
final FutureProvider<List<SourceRecommendation>> sourceRecommendationsProvider =
    FutureProvider<List<SourceRecommendation>>((Ref ref) async {
  final List<KomoBookSource> sources =
      await ref.watch(exploreSourcesProvider.future);
  final ExploreFeedCacheNotifier cacheNotifier =
      ref.read(exploreFeedCacheProvider.notifier);
  final List<KomoBookSource> missing =
      sources.where((KomoBookSource s) => !cacheNotifier.isFresh(s.url)).toList();
  if (missing.isNotEmpty) {
    final SourceService service = ref.read(sourceServiceProvider);
    int cursor = 0;
    bool timedOut = false;
    Future<void> worker() async {
      while (cursor < missing.length && !timedOut) {
        final KomoBookSource source = missing[cursor++];
        try {
          final List<ExploreCatalogItem> catalogs =
              await service.exploreCatalog(source);
          if (timedOut) return;
          final List<SourceBook> books = catalogs.isEmpty
              ? const <SourceBook>[]
              : await service.explore(source, catalogs.first, page: 1);
          if (timedOut) return;
          try {
            cacheNotifier.put(source.url, books);
          } catch (_) {}
        } catch (_) {
          if (timedOut) return;
          try {
            cacheNotifier.put(source.url, const <SourceBook>[]);
          } catch (_) {}
        }
      }
    }

    final int workers = missing.length.clamp(1, 4);
    try {
      await Future.wait<void>(<Future<void>>[
        for (int i = 0; i < workers; i++) worker(),
      ]).timeout(ref.read(exploreFeedTimeoutProvider));
    } on TimeoutException {
      timedOut = true;
    }
  }
  return _collectRecommendations(
    ref.read(exploreFeedCacheProvider),
    sources,
  );
});
