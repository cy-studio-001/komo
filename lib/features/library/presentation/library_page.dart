import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/storage/repositories/library_repository.dart';
import '../../../core/storage/repositories/providers.dart';
import '../../../core/storage/repositories/shelf_repository.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/txt_parser/parse_isolate.dart';
import '../../../core/txt_parser/txt_parser.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/logger.dart';
import '../../../shared/models/book.dart';
import '../../../shared/models/book_source.dart';
import '../../../shared/models/library.dart';
import '../../../shared/widgets/book_cover.dart';
import '../../../shared/widgets/hover_glow.dart';
import '../../../shared/widgets/panel_surface.dart';
import '../../../shared/widgets/states.dart';
import '../../bookshelf/presentation/bookshelf_controller.dart';
import '../../settings/presentation/settings_controller.dart';
import '../data/library_service.dart';
import 'import_action.dart';
import 'library_providers.dart';
import '../../source/data/explore_feed.dart';
import '../../source/presentation/source_cover_thumb.dart';

/// 书库页：默认展示全部书籍，管理视图管理书库与书源。
class LibraryPage extends ConsumerWidget {
  const LibraryPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bool managing = ref.watch(libraryManagingProvider);
    return Scaffold(
      backgroundColor: Color.alphaBlend(
        context.colors.primary.withOpacity(0.02),
        context.colors.surface,
      ),
      body: SafeArea(
        child: managing
            ? _ManageView(
                onDone: () =>
                    ref.read(libraryManagingProvider.notifier).state = false)
            : const _BooksView(),
      ),
    );
  }
}

// ---- 默认视图：全部书籍 ----

class _BooksView extends ConsumerStatefulWidget {
  const _BooksView();

  @override
  ConsumerState<_BooksView> createState() => _BooksViewState();
}

class _BooksViewState extends ConsumerState<_BooksView> {
  late final TextEditingController _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AsyncValue<List<Library>> libraries = ref.watch(librariesProvider);
    final AsyncValue<List<Book>> books = ref.watch(allLibraryBooksProvider);
    final AsyncValue<Set<String>> shelfIds = ref.watch(shelfBookIdsProvider);
    final String? filterId = ref.watch(libraryViewFilterProvider);
    final String query = ref.watch(librarySearchProvider);
    ref.watch(sourceRecommendationsProvider);
    final List<SourceRecommendation> loadedRecommendations =
        ref.watch(loadedSourceRecommendationsProvider);
    final List<Book> libraryBooks = books.valueOrNull ?? const <Book>[];
    final List<_LibraryFeedItem> feedItems = query.isEmpty && filterId == null
        ? _mixedFeed(libraryBooks, loadedRecommendations)
        : <_LibraryFeedItem>[
            for (final Book book in libraryBooks) _LibraryFeedItem.book(book),
          ];

    return CustomScrollView(
      slivers: <Widget>[
        SliverToBoxAdapter(
          child: PageHeader(
            title: '书库',
            subtitle: '所有书库中的书；进入右上角「管理」可添加书库与书源',
            actions: <Widget>[
              IconButton(
                tooltip: '管理书库与书源',
                onPressed: () =>
                    ref.read(libraryManagingProvider.notifier).state = true,
                icon: const Icon(Icons.tune_rounded),
              ),
            ],
          ),
        ),
        SliverToBoxAdapter(child: _searchField(query)),
        if (query.isEmpty)
          SliverToBoxAdapter(
            child: _libraryFilterChips(context, ref,
                libraries: libraries.valueOrNull ?? const <Library>[],
                selected: filterId),
          )
        else
          SliverToBoxAdapter(child: _sourceSearchTile(query)),
        if (books.isLoading)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          )
        else if (books.hasError)
          SliverPadding(
            padding: const EdgeInsets.all(Space.l),
            sliver: SliverToBoxAdapter(
              child: InlineError(
                message: '书库加载失败',
                detail: '${books.error}',
                onRetry: () => ref.invalidate(allLibraryBooksProvider),
              ),
            ),
          )
        else if (feedItems.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyState(
              icon: query.isEmpty
                  ? Icons.local_library_outlined
                  : Icons.search_off_rounded,
              title: query.isEmpty ? '书库还没有书' : '没有找到「$query」',
              message: query.isEmpty
                  ? '导入 TXT / EPUB 文件，或添加一个存放小说的本地目录一键入库。'
                  : '本地书库中没有匹配的书，可以去书源里搜一搜。',
              actionLabel: query.isEmpty ? '导入文件' : '在书源中搜索「$query」',
              onAction: () {
                if (query.isEmpty) {
                  pickAndImportFiles(context, ref);
                } else {
                  _searchSources();
                }
              },
              secondaryLabel: query.isEmpty ? '管理书库' : '清除搜索',
              onSecondaryAction: () {
                if (query.isEmpty) {
                  ref.read(libraryManagingProvider.notifier).state = true;
                } else {
                  _clearSearch();
                }
              },
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
                Space.l, Space.xs, Space.l, Space.xxl),
            sliver: SliverGrid(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 128,
                mainAxisSpacing: Space.m,
                crossAxisSpacing: Space.m,
                childAspectRatio: 0.58,
              ),
              delegate: SliverChildBuilderDelegate(
                (BuildContext context, int index) {
                  final _LibraryFeedItem item = feedItems[index];
                  final Book? book = item.book;
                  if (book != null) {
                    return _LibraryBookCard(
                      book: book,
                      shelved: shelfIds.valueOrNull?.contains(book.id) ?? false,
                    );
                  }
                  return _LibraryRecommendationCard(
                    recommendation: item.recommendation!,
                  );
                },
                childCount: feedItems.length,
              ),
            ),
          ),
      ],
    );
  }

  List<_LibraryFeedItem> _mixedFeed(
    List<Book> books,
    List<SourceRecommendation> recommendations,
  ) {
    final List<_LibraryFeedItem> items = <_LibraryFeedItem>[
      for (final Book book in books) _LibraryFeedItem.book(book),
    ];
    if (recommendations.isEmpty) return items;

    final Set<String> libraryUrls = <String>{
      for (final Book book in books)
        if ((book.originUrl ?? '').trim().isNotEmpty) book.originUrl!.trim(),
    };
    final Set<String> libraryTitles = <String>{
      for (final Book book in books)
        if (book.title.trim().isNotEmpty)
          '${book.title.trim().toLowerCase()}|${book.author.trim().toLowerCase()}',
    };
    final List<SourceRecommendation> candidates = <SourceRecommendation>[
      for (final SourceRecommendation rec in recommendations)
        if (!libraryUrls.contains(rec.book.url.trim()) &&
            !libraryTitles.contains(
                '${rec.book.title.trim().toLowerCase()}|${rec.book.author.trim().toLowerCase()}'))
          rec,
    ];
    if (candidates.isEmpty) return items;

    final int seed = Object.hashAll(<Object?>[
          for (final Book book in books) book.id,
          for (final SourceRecommendation rec in candidates) rec.key,
        ]) &
        0x7fffffff;
    final Random random = Random(seed);
    final List<SourceRecommendation> shuffled =
        List<SourceRecommendation>.of(candidates)..shuffle(random);
    for (final SourceRecommendation rec in shuffled) {
      final int pos = items.isEmpty ? 0 : random.nextInt(items.length + 1);
      items.insert(pos, _LibraryFeedItem.recommendation(rec));
    }
    return items;
  }

  void _clearSearch() {
    _search.clear();
    ref.read(librarySearchProvider.notifier).clear();
    setState(() {});
  }

  void _searchSources() {
    final String keyword = _search.text.trim();
    if (keyword.isEmpty) return;
    context.push('/sources/search?q=${Uri.encodeComponent(keyword)}');
  }

  Widget _searchField(String query) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.l, Space.xs, Space.l, Space.s),
      child: TextField(
        controller: _search,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: '搜索本地书库，回车去书源搜索',
          prefixIcon: const Icon(Icons.search_rounded, size: 18),
          suffixIcon: query.isEmpty
              ? null
              : IconButton(
                  tooltip: '清除',
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: _clearSearch,
                ),
        ),
        onChanged: (String value) {
          ref.read(librarySearchProvider.notifier).set(value);
          setState(() {});
        },
        onSubmitted: (_) => _searchSources(),
      ),
    );
  }

  Widget _sourceSearchTile(String query) {
    final AsyncValue<List<KomoBookSource>> sources =
        ref.watch(allSourcesProvider);
    final int count =
        sources.valueOrNull?.where((KomoBookSource s) => s.hasSearch).length ??
            0;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.l, Space.xs, Space.l, Space.s),
      child: GestureDetector(
        onTap: _searchSources,
        child: HoverGlow(
          radius: context.extras.surfaceRadius,
          child: PanelSurface(
            padding: const EdgeInsets.symmetric(
                horizontal: Space.m, vertical: Space.s),
            borderRadius: BorderRadius.circular(context.extras.surfaceRadius),
            child: Row(
              children: <Widget>[
                Icon(Icons.hub_outlined,
                    size: 18, color: context.colors.primary),
                const SizedBox(width: Space.s),
                Expanded(
                  child: Text(
                    count == 0
                        ? '还没有可用书源 · 去书源管理导入后可联网搜索'
                        : '在 $count 个书源中搜索「$query」',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.texts.bodySmall,
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: context.colors.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _libraryFilterChips(
    BuildContext context,
    WidgetRef ref, {
    required List<Library> libraries,
    required String? selected,
  }) {
    if (libraries.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.l, Space.xs, Space.l, Space.s),
      child: SizedBox(
        height: 34,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: libraries.length + 1,
          separatorBuilder: (_, __) => const SizedBox(width: Space.s),
          itemBuilder: (BuildContext context, int index) {
            final bool isAll = index == 0;
            final Library? lib = isAll ? null : libraries[index - 1];
            final String label = isAll ? '全部' : '${lib!.name} ${lib.bookCount}';
            final bool active = isAll ? selected == null : selected == lib!.id;
            return ChoiceChip(
              label: Text(label),
              selected: active,
              showCheckmark: false,
              labelPadding: const EdgeInsets.symmetric(horizontal: Space.m),
              visualDensity: VisualDensity.compact,
              onSelected: (_) => ref
                  .read(libraryViewFilterProvider.notifier)
                  .state = isAll ? null : lib!.id,
            );
          },
        ),
      ),
    );
  }
}

class _LibraryBookCard extends ConsumerWidget {
  const _LibraryBookCard({required this.book, required this.shelved});

  final Book book;
  final bool shelved;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return HoverGlow(
      radius: Radii.m,
      child: GestureDetector(
        onTap: () => _showActions(context, ref),
        onSecondaryTapUp: (_) => _showActions(context, ref),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  BookCover(
                    title: book.title,
                    author: book.author,
                    path: book.coverPath,
                    width: double.infinity,
                    radius: Radii.m,
                    missing: book.missing,
                  ),
                  if (shelved)
                    Positioned(
                      top: Space.xs,
                      right: Space.xs,
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: context.colors.scrim.withOpacity(0.55),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.bookmark_rounded,
                          size: 12,
                          color: BrandColor.onPrimary,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: Space.xs),
            Text(
              book.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: context.texts.labelMedium,
            ),
            const SizedBox(height: 2),
            Text(
              book.origin == BookOrigin.source ? '书源' : '本地',
              maxLines: 1,
              style: context.texts.labelSmall?.copyWith(
                color: context.colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showActions(BuildContext context, WidgetRef ref) {
    showModalBottomSheet<void>(
      context: context,
      builder: (BuildContext sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Padding(
              padding:
                  const EdgeInsets.fromLTRB(Space.l, Space.l, Space.l, Space.s),
              child: Row(
                children: <Widget>[
                  BookCover(
                    title: book.title,
                    author: book.author,
                    path: book.coverPath,
                    width: 44,
                    radius: Radii.s,
                    missing: book.missing,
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
                        Text(
                          book.author,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.texts.labelSmall?.copyWith(
                            color: context.colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            ListTile(
              leading: const Icon(Icons.play_arrow_rounded),
              title: const Text('开始阅读'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                context.push('/book/${book.id}');
              },
            ),
            ListTile(
              leading: Icon(
                shelved
                    ? Icons.remove_circle_outline_rounded
                    : Icons.add_circle_outline_rounded,
              ),
              title: Text(shelved ? '移出书架' : '加入书架'),
              subtitle: Text(
                shelved ? '书架中不再显示这本书' : '书库中的书不会自动出现在书架',
                style: context.texts.labelSmall?.copyWith(
                  color: context.colors.onSurfaceVariant,
                ),
              ),
              onTap: () async {
                Navigator.of(sheetContext).pop();
                final ShelfRepository shelf = ref.read(shelfRepositoryProvider);
                if (shelved) {
                  await shelf.removeBook(book.id);
                } else {
                  await shelf.addBook(book.id, book.libraryId);
                }
                invalidateBookData(ref);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(shelved ? '已移出书架' : '《${book.title}》已加入书架'),
                    ),
                  );
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('编辑信息'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                context.push('/library/${book.libraryId}/book/${book.id}');
              },
            ),
            ListTile(
              leading: const Icon(Icons.folder_open_rounded),
              title: const Text('查看所在书库'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                context.push('/library/${book.libraryId}');
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _LibraryFeedItem {
  const _LibraryFeedItem.book(this.book) : recommendation = null;
  const _LibraryFeedItem.recommendation(this.recommendation) : book = null;

  final Book? book;
  final SourceRecommendation? recommendation;
}

class _LibraryRecommendationCard extends StatelessWidget {
  const _LibraryRecommendationCard({required this.recommendation});

  final SourceRecommendation recommendation;

  @override
  Widget build(BuildContext context) {
    final SourceBook book = recommendation.book;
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
    void openDetail() => context.push(detailUri.toString());
    return HoverGlow(
      radius: Radii.m,
      child: GestureDetector(
        onTap: openDetail,
        onSecondaryTapUp: (_) => openDetail(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  LayoutBuilder(
                    builder: (
                      BuildContext context,
                      BoxConstraints constraints,
                    ) =>
                        SourceCoverThumb(
                      book: book,
                      source: recommendation.source,
                      width: constraints.maxWidth,
                      height: constraints.maxHeight,
                      radius: Radii.m,
                    ),
                  ),
                  Positioned(
                    top: Space.xs,
                    right: Space.xs,
                    child: Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: context.colors.scrim.withOpacity(0.55),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.travel_explore_rounded,
                        size: 12,
                        color: BrandColor.onPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: Space.xs),
            Text(
              book.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: context.texts.labelMedium,
            ),
            const SizedBox(height: 2),
            Text(
              '推荐 · ${recommendation.source.name}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.texts.labelSmall?.copyWith(
                color: context.colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---- 管理视图：书库容器 + 书源入口 ----

class _ManageView extends ConsumerWidget {
  const _ManageView({required this.onDone});

  final VoidCallback onDone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<Library>> libraries = ref.watch(librariesProvider);
    return CustomScrollView(
      slivers: <Widget>[
        SliverToBoxAdapter(
          child: PageHeader(
            title: '管理书库',
            subtitle: '书库是容器：本地目录或一组书源',
            actions: <Widget>[
              TextButton.icon(
                onPressed: () => pickAndImportFiles(context, ref),
                icon: const Icon(Icons.file_download_outlined, size: 18),
                label: const Text('导入文件'),
              ),
              IconButton(
                tooltip: '添加本地书库',
                onPressed: () =>
                    _createLibrary(context, ref, preferLocal: true),
                icon: const Icon(Icons.create_new_folder_outlined),
              ),
              TextButton(onPressed: onDone, child: const Text('完成')),
            ],
          ),
        ),
        if (libraries.isLoading)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          )
        else if (libraries.hasError)
          SliverPadding(
            padding: const EdgeInsets.all(Space.l),
            sliver: SliverToBoxAdapter(
              child: InlineError(
                message: '书库加载失败',
                detail: '${libraries.error}',
                onRetry: () => ref.invalidate(librariesProvider),
              ),
            ),
          )
        else if ((libraries.valueOrNull ?? const <Library>[]).isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyState(
              icon: Icons.folder_open_rounded,
              title: '还没有书库',
              message: '添加一个存放 TXT / EPUB 的文件夹作为书库，之后一键同步入库；也可以先直接导入几个文件。',
              actionLabel: '添加本地书库',
              onAction: () => _createLibrary(context, ref, preferLocal: true),
              secondaryLabel: '导入文件',
              onSecondaryAction: () => pickAndImportFiles(context, ref),
            ),
          )
        else
          SliverPadding(
            padding:
                const EdgeInsets.fromLTRB(Space.l, Space.xs, Space.l, Space.m),
            sliver: SliverList.separated(
              itemCount: (libraries.valueOrNull ?? const <Library>[]).length,
              separatorBuilder: (_, __) => const SizedBox(height: Space.m),
              itemBuilder: (BuildContext context, int index) => _LibraryCard(
                library: libraries.valueOrNull![index],
              ),
            ),
          ),
        SliverToBoxAdapter(child: _manageEntries(context, ref)),
      ],
    );
  }

  Widget _manageEntries(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<KomoBookSource>> exploreSources =
        ref.watch(exploreSourcesProvider);
    final int exploreCount = exploreSources.valueOrNull?.length ?? 0;
    final AsyncValue<List<KomoBookSource>> sources =
        ref.watch(allSourcesProvider);
    final int count = sources.valueOrNull?.length ?? 0;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.xxl),
      child: Column(
        children: <Widget>[
          _entryCard(
            context,
            onTap: () => context.push('/sources/explore'),
            icon: Icons.travel_explore_rounded,
            title: '发现 · 书源推荐',
            subtitle: exploreCount == 0
                ? '导入带「发现」规则的书源后可浏览推荐列表'
                : '$exploreCount 个书源提供推荐列表',
          ),
          const SizedBox(height: Space.m),
          _entryCard(
            context,
            onTap: () => context.push('/sources'),
            icon: Icons.hub_outlined,
            title: '书源管理',
            subtitle: count == 0 ? '导入 legado 书源以搜索网络小说' : '已导入 $count 个书源',
          ),
        ],
      ),
    );
  }

  Widget _entryCard(
    BuildContext context, {
    required VoidCallback onTap,
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: HoverGlow(
        radius: context.extras.surfaceRadius,
        child: PanelSurface(
          padding: const EdgeInsets.all(Space.l),
          borderRadius: BorderRadius.circular(context.extras.surfaceRadius),
          child: Row(
            children: <Widget>[
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: context.colors.primary.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(Radii.m),
                ),
                child: Icon(icon, size: 20, color: context.colors.primary),
              ),
              const SizedBox(width: Space.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(title, style: context.texts.titleSmall),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: context.texts.labelSmall?.copyWith(
                        color: context.colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: context.colors.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> _createLibrary(BuildContext context, WidgetRef ref,
    {bool preferLocal = false}) async {
  final TextEditingController name = TextEditingController();
  LibraryType type = preferLocal ? LibraryType.local : LibraryType.source;
  final bool? ok = await showDialog<bool>(
    context: context,
    builder: (BuildContext context) => StatefulBuilder(
      builder: (BuildContext context, StateSetter setState) => AlertDialog(
        title: const Text('新建书库'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextField(
              controller: name,
              autofocus: true,
              decoration: InputDecoration(
                labelText: '书库名称',
                hintText: type == LibraryType.local ? '本地书库' : '网文书库',
              ),
            ),
            const SizedBox(height: Space.l),
            SegmentedButton<LibraryType>(
              segments: const <ButtonSegment<LibraryType>>[
                ButtonSegment<LibraryType>(
                  value: LibraryType.local,
                  label: Text('本地目录'),
                  icon: Icon(Icons.folder_outlined, size: 16),
                ),
                ButtonSegment<LibraryType>(
                  value: LibraryType.source,
                  label: Text('书源'),
                  icon: Icon(Icons.hub_outlined, size: 16),
                ),
              ],
              selected: <LibraryType>{type},
              showSelectedIcon: false,
              onSelectionChanged: (Set<LibraryType> value) =>
                  setState(() => type = value.first),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('创建')),
        ],
      ),
    ),
  );
  if (ok != true) return;
  String? path;
  if (type == LibraryType.local) {
    path = await FilePicker.platform.getDirectoryPath(dialogTitle: '选择小说目录');
    if (path == null) return;
  }
  final LibraryRepository repo = ref.read(libraryRepositoryProvider);
  final Library library = Library(
    id: newId('lib_'),
    name: name.text.trim().isEmpty
        ? (type == LibraryType.local ? '本地书库' : '网文书库')
        : name.text.trim(),
    type: type,
    localPath: path,
    createdAt: DateTime.now(),
    updatedAt: DateTime.now(),
    sortOrder: (ref.read(librariesProvider).valueOrNull?.length ?? 0),
    isDefault:
        (ref.read(librariesProvider).valueOrNull ?? const <Library>[]).isEmpty,
    recursiveScan: ref.read(settingsProvider).scanRecursive,
    extensions: ref.read(settingsProvider).scanExtensions,
  );
  await repo.insert(library);
  invalidateBookData(ref);
  if (context.mounted && type == LibraryType.local) {
    context.push('/library/${library.id}');
  }
}

class _LibraryCard extends ConsumerWidget {
  const _LibraryCard({required this.library});

  final Library library;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return HoverGlow(
      radius: context.extras.surfaceRadius,
      child: GestureDetector(
        onTap: () => context.push('/library/${library.id}'),
        onSecondaryTapUp: (_) => context.push('/library/${library.id}'),
        child: PanelSurface(
          padding: const EdgeInsets.all(Space.l),
          borderRadius: BorderRadius.circular(context.extras.surfaceRadius),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(
                    library.isLocal
                        ? Icons.folder_outlined
                        : Icons.hub_outlined,
                    size: 18,
                    color: context.colors.primary,
                  ),
                  const SizedBox(width: Space.s),
                  Expanded(
                    child: Text(
                      library.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.texts.titleSmall,
                    ),
                  ),
                  if (library.isDefault)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: Space.s, vertical: 2),
                      decoration: BoxDecoration(
                        color: context.extras.badgeFill,
                        borderRadius: BorderRadius.circular(Radii.pill),
                      ),
                      child: Text(
                        '默认',
                        style: context.texts.labelSmall?.copyWith(
                          color: context.colors.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  PopupMenuButton<String>(
                    icon: const Icon(Icons.more_horiz_rounded, size: 18),
                    onSelected: (String value) => _onMenu(context, ref, value),
                    itemBuilder: (BuildContext context) =>
                        <PopupMenuEntry<String>>[
                      const PopupMenuItem<String>(
                          value: 'rename', child: Text('重命名')),
                      const PopupMenuItem<String>(
                          value: 'default', child: Text('设为默认书库')),
                      const PopupMenuItem<String>(
                          value: 'settings', child: Text('扫描设置')),
                      const PopupMenuItem<String>(
                          value: 'delete', child: Text('删除书库')),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: Space.s),
              Text(
                library.isLocal
                    ? (library.localPath ?? '未设置目录')
                    : '关联 ${library.sourceIds.length} 个书源',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.texts.labelSmall?.copyWith(
                  color: context.colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: Space.m),
              Row(
                children: <Widget>[
                  _meta(context, '${library.bookCount} 本'),
                  const SizedBox(width: Space.m),
                  _meta(
                      context,
                      library.isLocal
                          ? (library.recursiveScan ? '含子目录' : '仅当前层')
                          : '书源书库'),
                  const Spacer(),
                  Text(
                    relativeTime(library.updatedAt),
                    style: context.texts.labelSmall?.copyWith(
                      color: context.colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _meta(BuildContext context, String text) => Text(
        text,
        style: context.texts.labelSmall?.copyWith(
          color: context.colors.onSurfaceVariant,
        ),
      );

  Future<void> _onMenu(
      BuildContext context, WidgetRef ref, String action) async {
    final LibraryRepository repo = ref.read(libraryRepositoryProvider);
    switch (action) {
      case 'rename':
        final TextEditingController controller =
            TextEditingController(text: library.name);
        final bool? ok = await showDialog<bool>(
          context: context,
          builder: (BuildContext context) => AlertDialog(
            title: const Text('重命名书库'),
            content: TextField(controller: controller, autofocus: true),
            actions: <Widget>[
              TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Text('取消')),
              FilledButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  child: const Text('保存')),
            ],
          ),
        );
        if (ok == true && controller.text.trim().isNotEmpty) {
          await repo.update(library.copyWith(name: controller.text.trim()));
          ref.invalidate(librariesProvider);
        }
      case 'default':
        await repo.setDefault(library.id);
        ref.invalidate(librariesProvider);
      case 'settings':
        if (context.mounted) context.push('/library/${library.id}?settings=1');
      case 'delete':
        bool deleteBooks = false;
        final bool? confirmed = await showDialog<bool>(
          context: context,
          builder: (BuildContext context) => StatefulBuilder(
            builder: (BuildContext context, StateSetter setState) =>
                AlertDialog(
              title: Text('删除书库「${library.name}」'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text('默认只删除书库容器，书籍与阅读进度会保留。'),
                  const SizedBox(height: Space.m),
                  CheckboxListTile(
                    value: deleteBooks,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: const Text('同时删除库内书籍与进度'),
                    subtitle: const Text('此操作不可撤销，源文件不会被删除'),
                    onChanged: (bool? v) =>
                        setState(() => deleteBooks = v ?? false),
                  ),
                ],
              ),
              actions: <Widget>[
                TextButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    child: const Text('取消')),
                FilledButton(
                    onPressed: () => Navigator.of(context).pop(true),
                    child: const Text('删除')),
              ],
            ),
          ),
        );
        if (confirmed == true) {
          await repo.delete(library.id, deleteBooks: deleteBooks);
          invalidateBookData(ref);
        }
    }
  }
}

/// 全部已导入书源，用于书源管理入口与书库筛选。
final FutureProvider<List<KomoBookSource>> allSourcesProvider =
    FutureProvider<List<KomoBookSource>>((Ref ref) async {
  return ref.watch(sourceRepositoryProvider).all();
});

/// 进行中同步的不可变快照。
class SyncJob {
  const SyncJob({
    required this.libraryId,
    required this.cancel,
    this.progress = const ScanProgress(),
    this.done = false,
    this.error,
    this.report,
  });

  final String libraryId;
  final CancelToken cancel;
  final ScanProgress progress;
  final bool done;
  final String? error;
  final ImportReport? report;

  SyncJob copyWith({
    ScanProgress? progress,
    bool? done,
    String? error,
    ImportReport? report,
  }) =>
      SyncJob(
        libraryId: libraryId,
        cancel: cancel,
        progress: progress ?? this.progress,
        done: done ?? this.done,
        error: error ?? this.error,
        report: report ?? this.report,
      );
}

final StateProvider<SyncJob?> syncJobProvider =
    StateProvider<SyncJob?>((Ref ref) => null);

Future<void> runLibrarySync(
  BuildContext context,
  WidgetRef ref,
  Library library,
) async {
  final LibraryService service = ref.read(libraryServiceProvider);
  final SyncJob initial = SyncJob(libraryId: library.id, cancel: CancelToken());
  ref.read(syncJobProvider.notifier).state = initial;
  try {
    final ImportReport report = await service.syncLibrary(
      library,
      cancel: initial.cancel,
      onProgress: (ScanProgress p) {
        final SyncJob? current = ref.read(syncJobProvider);
        if (current == null || current.libraryId != library.id) return;
        ref.read(syncJobProvider.notifier).state =
            current.copyWith(progress: p);
      },
    );
    final SyncJob? current = ref.read(syncJobProvider);
    if (current != null) {
      ref.read(syncJobProvider.notifier).state =
          current.copyWith(done: true, report: report);
    }
    invalidateBookData(ref);
    log.i('library', '同步完成：${report.describe()}');
  } on ParseCancelled {
    final SyncJob? current = ref.read(syncJobProvider);
    if (current != null) {
      ref.read(syncJobProvider.notifier).state =
          current.copyWith(done: true, error: '已取消');
    }
  } catch (e) {
    final SyncJob? current = ref.read(syncJobProvider);
    if (current != null) {
      ref.read(syncJobProvider.notifier).state =
          current.copyWith(done: true, error: '$e');
    }
  }
}
