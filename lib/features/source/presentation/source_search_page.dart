import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/storage/repositories/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/logger.dart';
import '../../../shared/models/book_source.dart';
import '../../../shared/widgets/panel_surface.dart';
import '../../../shared/widgets/states.dart';
import '../data/cover_service.dart';
import '../data/source_service.dart';
import 'source_cover_thumb.dart';
import 'source_shelf_actions.dart';

class SourceSearchPage extends ConsumerStatefulWidget {
  const SourceSearchPage({super.key, this.initialKeyword = ''});

  final String initialKeyword;

  @override
  ConsumerState<SourceSearchPage> createState() => _SourceSearchPageState();
}

class _SourceSearchPageState extends ConsumerState<SourceSearchPage> {
  late final TextEditingController _keyword =
      TextEditingController(text: widget.initialKeyword);
  bool _busy = false;
  bool _searchCancelled = false;
  final List<SourceBook> _results = <SourceBook>[];
  final Map<String, String> _errors = <String, String>{};
  String? _adding;

  /// 结果卡片需要书源的 header 与 Referer 才能取到受防盗链保护的封面。
  final Map<String, KomoBookSource> _sourceById = <String, KomoBookSource>{};

  @override
  void initState() {
    super.initState();
    if (widget.initialKeyword.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _search());
    }
  }

  @override
  void dispose() {
    _searchCancelled = true;
    _keyword.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('搜索书籍')),
      body: Column(
        children: <Widget>[
          Padding(
            padding:
                const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.s),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    controller: _keyword,
                    autofocus: widget.initialKeyword.isEmpty,
                    textInputAction: TextInputAction.search,
                    decoration: const InputDecoration(
                      hintText: '输入书名或作者',
                      prefixIcon: Icon(Icons.search_rounded, size: 18),
                    ),
                    onSubmitted: (_) => _search(),
                  ),
                ),
                const SizedBox(width: Space.s),
                FilledButton(
                  onPressed: _busy ? null : _search,
                  child: _busy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('搜索'),
                ),
              ],
            ),
          ),
          if (_errors.isNotEmpty)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 132),
              child: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Space.l),
                  child: Column(
                    children: <Widget>[
                      for (final MapEntry<String, String> entry
                          in _errors.entries)
                        Padding(
                          padding: const EdgeInsets.only(bottom: Space.xs),
                          child: InlineError(
                            message: '${entry.key} 搜索失败',
                            detail: entry.value,
                            compact: true,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          Expanded(
            child: _results.isEmpty
                ? EmptyState(
                    icon: Icons.travel_explore_rounded,
                    title: _busy ? '正在搜索…' : '搜索全网书源',
                    message: _busy
                        ? '依次请求已启用的书源，可在设置中调整超时与请求间隔。'
                        : '输入书名后会使用已启用的书源搜索，结果可直接加入书架。',
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(
                        Space.l, Space.s, Space.l, Space.xxl),
                    itemCount: _results.length,
                    separatorBuilder: (_, __) =>
                        const SizedBox(height: Space.s),
                    itemBuilder: (BuildContext context, int i) =>
                        _resultCard(_results[i]),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _resultCard(SourceBook book) {
    final bool adding = _adding == book.key;
    return PanelSurface(
      borderRadius: BorderRadius.circular(context.extras.surfaceRadius),
      clip: true,
      child: InkWell(
        onTap: () => _openDetail(book),
        child: Padding(
          padding: const EdgeInsets.all(Space.m),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SourceCoverThumb(
                book: book,
                source: _sourceById[book.sourceId] ?? _fallbackSource(book),
              ),
              const SizedBox(width: Space.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(book.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.texts.titleSmall),
                    const SizedBox(height: 2),
                    Text(
                      '${book.author.isEmpty ? '未知作者' : book.author} · ${book.sourceName}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.texts.labelSmall?.copyWith(
                        color: context.colors.onSurfaceVariant,
                      ),
                    ),
                    if (book.lastChapter.isNotEmpty)
                      Text(
                        '最新：${book.lastChapter}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.texts.labelSmall?.copyWith(
                          color:
                              context.colors.onSurfaceVariant.withOpacity(0.85),
                        ),
                      ),
                    if (book.intro.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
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
                onPressed: adding ? null : () => _addToShelf(book),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 44),
                  padding: const EdgeInsets.symmetric(horizontal: Space.m),
                ),
                child: adding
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

  KomoBookSource _fallbackSource(SourceBook book) => KomoBookSource(
        url: book.sourceId,
        name: book.sourceName,
        addedAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

  void _prefetchCovers(KomoBookSource source, List<SourceBook> books) {
    final CoverService covers = ref.read(coverServiceProvider);
    final SourceService sources = ref.read(sourceServiceProvider);
    for (final SourceBook book in books) {
      unawaited(
        SourceCoverCache.resolveCover(
          covers,
          sources,
          source,
          book,
          priority: false,
        ).catchError((Object _) => null),
      );
    }
  }

  void _openDetail(SourceBook book) {
    final Uri uri = Uri(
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
    context.push(uri.toString());
  }

  Future<void> _search() async {
    final String keyword = _keyword.text.trim();
    if (keyword.isEmpty) return;
    setState(() {
      _busy = true;
      _results.clear();
      _errors.clear();
    });
    final List<KomoBookSource> sources =
        await ref.read(sourceRepositoryProvider).all(includeDisabled: false);
    final List<KomoBookSource> usable =
        sources.where((KomoBookSource s) => s.hasSearch).toList();
    SourceCoverCache.resetAttempts();
    if (usable.isEmpty) {
      setState(() => _busy = false);
      _snack('没有可用的搜索书源，请先导入并启用书源');
      return;
    }
    final SourceService service = ref.read(sourceServiceProvider);
    int cursor = 0;
    Future<void> worker() async {
      while (cursor < usable.length && !_searchCancelled) {
        final KomoBookSource source = usable[cursor++];
        _sourceById[source.url] = source;
        try {
          final List<SourceBook> found = await service.search(source, keyword);
          if (!mounted || _searchCancelled) return;
          setState(() => _results.addAll(found));
          _prefetchCovers(source, found);
        } catch (e) {
          log.w('source', '搜索失败：${source.name}', detail: '$e');
          if (mounted && !_searchCancelled) {
            setState(() => _errors[source.name] = '$e');
          }
        }
      }
    }

    await Future.wait(<Future<void>>[
      worker(),
      worker(),
      worker(),
      worker(),
    ]);
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _addToShelf(SourceBook book) async {
    await addSourceBookToShelf(
      context,
      ref,
      book,
      onBusy: (bool busy) {
        if (mounted) setState(() => _adding = busy ? book.key : null);
      },
    );
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }
}
