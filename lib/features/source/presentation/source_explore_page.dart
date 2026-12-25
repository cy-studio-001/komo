import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/models/book_source.dart';
import '../../../shared/widgets/panel_surface.dart';
import '../../../shared/widgets/states.dart';
import '../data/explore_feed.dart';
import '../data/source_service.dart';
import 'source_cover_thumb.dart';
import 'source_shelf_actions.dart';

/// 发现页：按书源 exploreUrl/exploreRule 加载推荐列表。
class SourceExplorePage extends ConsumerStatefulWidget {
  const SourceExplorePage({super.key, this.initialSourceUrl});

  final String? initialSourceUrl;

  @override
  ConsumerState<SourceExplorePage> createState() => _SourceExplorePageState();
}

class _SourceExplorePageState extends ConsumerState<SourceExplorePage> {
  List<KomoBookSource>? _sources;
  KomoBookSource? _source;
  List<ExploreCatalogItem>? _catalogs;
  ExploreCatalogItem? _catalog;
  final List<SourceBook> _books = <SourceBook>[];
  int _page = 1;
  bool _loading = false;
  bool _loadingMore = false;
  String? _error;
  final Set<String> _adding = <String>{};
  final ScrollController _scroll = ScrollController();
  // 跨页去重与「没有更多」判定。
  final Set<String> _seenUrls = <String>{};
  bool _noMore = false;
  int _autoFills = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _boot());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _boot() async {
    try {
      final List<KomoBookSource> sources =
          await ref.read(exploreSourcesProvider.future);
      if (!mounted) return;
      setState(() => _sources = sources);
      if (sources.isEmpty) return;
      final KomoBookSource pick = sources.firstWhere(
        (KomoBookSource s) => s.url == widget.initialSourceUrl,
        orElse: () => sources.first,
      );
      await _selectSource(pick);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _selectSource(KomoBookSource source) async {
    setState(() {
      _source = source;
      _catalogs = null;
      _catalog = null;
      _books.clear();
      _error = null;
      _loading = true;
    });
    try {
      final List<ExploreCatalogItem> catalogs =
          await ref.read(sourceServiceProvider).exploreCatalog(source);
      if (!mounted) return;
      setState(() => _catalogs = catalogs);
      if (catalogs.isNotEmpty) {
        await _selectCatalog(catalogs.first);
      } else {
        setState(() => _loading = false);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '$e';
        });
      }
    }
  }

  Future<void> _selectCatalog(ExploreCatalogItem catalog) async {
    setState(() {
      _catalog = catalog;
      _books.clear();
      _seenUrls.clear();
      _noMore = false;
      _autoFills = 0;
      _page = 1;
      _loading = true;
      _error = null;
    });
    await _load(reset: true);
  }

  Future<void> _load({bool reset = false}) async {
    final KomoBookSource? source = _source;
    final ExploreCatalogItem? catalog = _catalog;
    if (source == null || catalog == null) return;
    final int page = reset ? 1 : _page;
    try {
      final List<SourceBook> found = await ref
          .read(sourceServiceProvider)
          .explore(source, catalog, page: page);
      if (!mounted) return;
      setState(() {
        if (reset) {
          _books.clear();
          _seenUrls.clear();
          _noMore = false;
        }
        int added = 0;
        for (final SourceBook b in found) {
          if (_seenUrls.add(b.url)) {
            _books.add(b);
            added++;
          }
        }
        _page = page + 1;
        _loading = false;
        _loadingMore = false;
        if (!reset && (found.isEmpty || added == 0)) _noMore = true;
      });
      if (reset && _books.isNotEmpty) {
        ref.read(exploreFeedCacheProvider.notifier).put(source.url, _books);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) => _autoFillIfNeeded());
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadingMore = false;
          if (reset) {
            _books.clear();
            _seenUrls.clear();
          }
          _error = '$e';
        });
      }
    }
  }

  void _autoFillIfNeeded() {
    if (!mounted || _loading || _loadingMore || _error != null) return;
    if (_noMore || !_scroll.hasClients) return;
    if (_scroll.position.extentAfter >= 200) return;
    if (_autoFills >= 3) return;
    _autoFills++;
    _loadMore();
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _loading) return;
    setState(() {
      _loadingMore = true;
      _error = null;
    });
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final List<KomoBookSource>? sources = _sources;
    return Scaffold(
      appBar: AppBar(
        title: Text(_source?.name ?? '发现'),
        actions: <Widget>[
          if (sources != null && sources.length > 1)
            PopupMenuButton<KomoBookSource>(
              tooltip: '切换书源',
              icon: const Icon(Icons.swap_horiz_rounded),
              onSelected: _selectSource,
              itemBuilder: (BuildContext context) =>
                  <PopupMenuEntry<KomoBookSource>>[
                for (final KomoBookSource s in sources)
                  PopupMenuItem<KomoBookSource>(
                    value: s,
                    child: Text(s.name, overflow: TextOverflow.ellipsis),
                  ),
              ],
            ),
        ],
      ),
      body: _body(context, sources),
    );
  }

  Widget _body(BuildContext context, List<KomoBookSource>? sources) {
    if (sources == null) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (sources.isEmpty) {
      return EmptyState(
        icon: Icons.travel_explore_rounded,
        title: '没有可用的发现书源',
        message: '「发现」来自书源的 exploreUrl 推荐规则；导入带发现规则的书源后即可浏览推荐列表。',
        actionLabel: '去书源管理',
        onAction: () => context.push('/sources'),
      );
    }
    return Column(
      children: <Widget>[
        if (_catalogs != null && _catalogs!.isNotEmpty)
          SizedBox(
            height: 40,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: Space.l),
              scrollDirection: Axis.horizontal,
              itemCount: _catalogs!.length,
              separatorBuilder: (_, __) => const SizedBox(width: Space.s),
              itemBuilder: (BuildContext context, int index) {
                final ExploreCatalogItem item = _catalogs![index];
                final bool active = _catalog == item;
                return ChoiceChip(
                  label: Text(item.title),
                  selected: active,
                  showCheckmark: false,
                  labelPadding: const EdgeInsets.symmetric(horizontal: Space.m),
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => _selectCatalog(item),
                );
              },
            ),
          ),
        Expanded(child: _list(context)),
      ],
    );
  }

  Widget _list(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (_error != null && _books.isEmpty) {
      return SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.all(Space.l),
          child: InlineError(
            message: '发现列表加载失败',
            detail: _error!,
            onRetry: () => _selectCatalog(_catalog!),
          ),
        ),
      );
    }
    if (_books.isEmpty) {
      return EmptyState(
        icon: Icons.category_outlined,
        title: '该分类暂时没有内容',
        message: '站点可能改版或规则失效，可切换分类或书源重试。',
        actionLabel: '重试',
        onAction: () => _selectCatalog(_catalog!),
      );
    }
    final bool canPage = (_catalog?.supportsPaging ?? false) && !_noMore;
    return NotificationListener<ScrollNotification>(
      onNotification: (ScrollNotification n) {
        if (canPage &&
            n.metrics.extentAfter < 200 &&
            !_loadingMore &&
            _error == null) {
          _loadMore();
        }
        return false;
      },
      child: ListView.separated(
        controller: _scroll,
        padding:
            const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.xxl),
        itemCount: _books.length + (canPage || _error != null ? 1 : 0),
        separatorBuilder: (_, __) => const SizedBox(height: Space.s),
        itemBuilder: (BuildContext context, int index) {
          if (index >= _books.length) {
            if (_error != null) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: Space.s),
                child: InlineError(
                  message: '加载更多失败',
                  detail: _error!,
                  onRetry: _loadMore,
                ),
              );
            }
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: Space.m),
              child: Center(
                child: _loadingMore
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : TextButton.icon(
                        onPressed: _loadMore,
                        icon: const Icon(Icons.download_rounded, size: 16),
                        label: const Text('加载更多'),
                      ),
              ),
            );
          }
          return _bookRow(context, _books[index]);
        },
      ),
    );
  }

  Widget _bookRow(BuildContext context, SourceBook book) {
    final bool busy = _adding.contains(book.key);
    final Uri detailUri = Uri(
      path: '/sources/book',
      queryParameters: <String, String>{
        'source': book.sourceId,
        'book': book.url,
        'title': book.title,
        'author': book.author,
        'cover': book.coverUrl,
        'intro': book.intro,
        'last': book.lastChapter,
      },
    );
    return PanelSurface(
      borderRadius: BorderRadius.circular(context.extras.surfaceRadius),
      clip: true,
      child: InkWell(
        onTap: () => context.push(detailUri.toString()),
        child: Padding(
          padding: const EdgeInsets.all(Space.m),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SourceCoverThumb(
                book: book,
                source: _source!,
                width: 52,
                height: 72,
              ),
              const SizedBox(width: Space.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      book.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.texts.titleSmall,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      <String>[
                        if (book.author.isNotEmpty) book.author,
                        if (book.kind.isNotEmpty) book.kind,
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.texts.labelSmall?.copyWith(
                        color: context.colors.onSurfaceVariant,
                      ),
                    ),
                    if (book.intro.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: Space.xs),
                        child: Text(
                          book.intro,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: context.texts.labelSmall?.copyWith(
                            color: context.colors.onSurfaceVariant,
                            height: 1.4,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: Space.s),
              FilledButton.tonal(
                onPressed: busy
                    ? null
                    : () => addSourceBookToShelf(
                          context,
                          ref,
                          book,
                          onBusy: (bool b) => setState(() => b
                              ? _adding.add(book.key)
                              : _adding.remove(book.key)),
                        ),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: Space.m),
                ),
                child: busy
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 1.8))
                    : const Text('加入书架'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
