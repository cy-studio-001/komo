import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/storage/repositories/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../shared/models/book.dart';
import '../../../shared/models/library.dart';
import '../../../shared/widgets/bar_action.dart';
import '../../../shared/widgets/book_cover.dart';
import '../../../shared/widgets/hover_glow.dart';
import '../../../shared/widgets/panel_surface.dart';
import '../../../shared/widgets/states.dart';
import '../../library/presentation/import_action.dart';
import '../../library/presentation/library_providers.dart'
    show invalidateBookData;
import '../../settings/domain/app_settings.dart';
import '../../settings/domain/settings_keys.dart';
import '../../settings/presentation/settings_controller.dart';
import '../../source/data/cover_service.dart';
import 'bookshelf_controller.dart';

class BookshelfPage extends ConsumerStatefulWidget {
  const BookshelfPage({super.key});

  @override
  ConsumerState<BookshelfPage> createState() => _BookshelfPageState();
}

class _BookshelfPageState extends ConsumerState<BookshelfPage> {
  bool _searching = false;
  // 多选模式的独立开关：菜单点「多选」进入空多选态，而不是预选第一本。
  bool _multiSelect = false;
  final TextEditingController _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _backfillCovers();
    });
  }

  Future<void> _backfillCovers() async {
    final int updated = await backfillSourceCovers(ref);
    if (updated > 0 && mounted) invalidateBookData(ref);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppSettings settings = ref.watch(settingsProvider);
    final List<Book> books =
        ref.watch(shelfBooksProvider).valueOrNull ?? const <Book>[];
    final Set<String> selection = ref.watch(shelfSelectionProvider);
    final bool selecting = _multiSelect || selection.isNotEmpty;

    return Scaffold(
      backgroundColor: Color.alphaBlend(
        context.colors.primary.withOpacity(0.02),
        context.colors.surface,
      ),
      body: SafeArea(
        child: Column(
          children: <Widget>[
            _header(context, settings, selecting, books, selection),
            if (_searching) _searchBar(),
            _libraryChips(),
            Expanded(
              child: _body(books, settings, selection),
            ),
          ],
        ),
      ),
      bottomNavigationBar: selecting ? _selectionBar(selection) : null,
    );
  }

  Widget _header(
    BuildContext context,
    AppSettings settings,
    bool selecting,
    List<Book> books,
    Set<String> selection,
  ) {
    if (selecting) {
      final List<Book> picked =
          books.where((Book b) => selection.contains(b.id)).toList();
      return Padding(
        padding: const EdgeInsets.fromLTRB(Space.s, Space.s, Space.l, Space.s),
        child: Row(
          children: <Widget>[
            IconButton(
              icon: const Icon(Icons.close_rounded),
              onPressed: () {
                setState(() => _multiSelect = false);
                ref.read(shelfSelectionProvider.notifier).state = <String>{};
              },
            ),
            Expanded(
              child: Text('已选择 ${selection.length} 本',
                  style: context.texts.titleMedium),
            ),
            IconButton(
              tooltip: '全选',
              icon: const Icon(Icons.select_all_rounded),
              onPressed: () => ref.read(shelfSelectionProvider.notifier).state =
                  books.map((Book b) => b.id).toSet(),
            ),
            if (picked.isNotEmpty)
              IconButton(
                tooltip: picked.every((Book b) => b.pinned) ? '取消置顶' : '置顶',
                icon: const Icon(Icons.push_pin_outlined),
                onPressed: () => _bulkPin(picked),
              ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.xl, Space.l, Space.m, Space.s),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Container(
                      width: 3,
                      height: 20,
                      margin: const EdgeInsets.only(right: Space.s),
                      decoration: BoxDecoration(
                        color: context.extras.accent,
                        borderRadius: BorderRadius.circular(Radii.pill),
                      ),
                    ),
                    Text('书架', style: context.texts.headlineSmall),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  _shelfSubtitle(books),
                  style: context.texts.labelSmall?.copyWith(
                    color: context.colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '搜索',
            icon: Icon(
                _searching ? Icons.search_off_rounded : Icons.search_rounded),
            onPressed: () {
              setState(() => _searching = !_searching);
              if (!_searching) {
                _search.clear();
                ref.read(shelfFilterProvider.notifier).setQuery('');
              }
            },
          ),
          _sortButton(settings),
          IconButton(
            tooltip: settings.shelfLayout == 'grid' ? '切换为列表' : '切换为网格',
            icon: Icon(
              settings.shelfLayout == 'grid'
                  ? Icons.view_agenda_outlined
                  : Icons.grid_view_rounded,
            ),
            onPressed: () => ref.read(settingsProvider.notifier).set(
                  SettingsKeys.shelfLayout,
                  settings.shelfLayout == 'grid' ? 'list' : 'grid',
                ),
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_horiz_rounded),
            onSelected: (String value) {
              switch (value) {
                case 'import':
                  pickAndImportFiles(context, ref);
                case 'select':
                  if (books.isNotEmpty) {
                    setState(() => _multiSelect = true);
                  }
                case 'filter':
                  ref.read(shelfFilterProvider.notifier).toggleInProgress();
                case 'desc':
                  ref.read(shelfFilterProvider.notifier).toggleDescending();
                case 'sync':
                  context.go('/library');
              }
            },
            itemBuilder: (BuildContext context) => <PopupMenuEntry<String>>[
              const PopupMenuItem<String>(
                value: 'import',
                child: Text('导入 TXT / EPUB'),
              ),
              const PopupMenuItem<String>(value: 'select', child: Text('多选管理')),
              CheckedPopupMenuItem<String>(
                value: 'filter',
                checked: ref.watch(shelfFilterProvider).onlyInProgress,
                child: const Text('仅在读'),
              ),
              CheckedPopupMenuItem<String>(
                value: 'desc',
                checked: ref.watch(shelfFilterProvider).descending,
                child: const Text('倒序排列'),
              ),
              const PopupMenuItem<String>(value: 'sync', child: Text('管理书库')),
            ],
          ),
        ],
      ),
    );
  }

  String _shelfSubtitle(List<Book> books) {
    final int reading =
        books.where((Book b) => b.percent > 0 && b.percent < 1).length;
    if (books.isEmpty) return '还没有书';
    return '共 ${books.length} 本 · 在读 $reading 本';
  }

  Widget _sortButton(AppSettings settings) {
    return PopupMenuButton<BookSortKey>(
      tooltip: '排序',
      icon: const Icon(Icons.swap_vert_rounded),
      initialValue: settings.shelfSort,
      onSelected: (BookSortKey value) =>
          ref.read(shelfFilterProvider.notifier).setSort(value),
      itemBuilder: (BuildContext context) => BookSortKey.values
          .map(
            (BookSortKey key) => PopupMenuItem<BookSortKey>(
              value: key,
              child: Text(key.label),
            ),
          )
          .toList(),
    );
  }

  Widget _searchBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.s),
      child: TextField(
        controller: _search,
        autofocus: true,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: '搜索书名、作者或简介',
          prefixIcon: const Icon(Icons.search_rounded, size: 20),
          suffixIcon: ValueListenableBuilder<TextEditingValue>(
            valueListenable: _search,
            builder: (BuildContext context, TextEditingValue value,
                    Widget? _) =>
                value.text.isEmpty
                    ? const SizedBox.shrink()
                    : IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.close_rounded, size: 16),
                        onPressed: () {
                          _search.clear();
                          ref.read(shelfFilterProvider.notifier).setQuery('');
                        },
                      ),
          ),
        ),
        onChanged: (String value) =>
            ref.read(shelfFilterProvider.notifier).setQuery(value),
      ),
    );
  }

  Widget _libraryChips() {
    final List<Library> libraries =
        ref.watch(librariesProvider).valueOrNull ?? const <Library>[];
    if (libraries.isEmpty) return const SizedBox.shrink();
    final ShelfFilter filter = ref.watch(shelfFilterProvider);
    return SizedBox(
      height: 46,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding:
            const EdgeInsets.symmetric(horizontal: Space.l, vertical: Space.xs),
        children: <Widget>[
          _chip('全部', filter.libraryId == null,
              () => ref.read(shelfFilterProvider.notifier).selectLibrary(null)),
          for (final Library library in libraries)
            _chip(
              library.name,
              filter.libraryId == library.id,
              () => ref
                  .read(shelfFilterProvider.notifier)
                  .selectLibrary(library.id),
            ),
        ],
      ),
    );
  }

  Widget _chip(String label, bool selected, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(right: Space.s),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        showCheckmark: false,
        visualDensity: VisualDensity.compact,
        labelPadding: const EdgeInsets.symmetric(horizontal: Space.m),
        onSelected: (_) => onTap(),
      ),
    );
  }

  Widget _body(List<Book> books, AppSettings settings, Set<String> selection) {
    final AsyncValue<List<Book>> async = ref.watch(shelfBooksProvider);
    if (async.isLoading && books.isEmpty) {
      return const Center(
        child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    if (async.hasError) {
      return Padding(
        padding: const EdgeInsets.all(Space.l),
        child: InlineError(
          message: '书架加载失败',
          detail: '${async.error}',
          onRetry: () => ref.invalidate(shelfBooksProvider),
        ),
      );
    }
    if (books.isEmpty) {
      final ShelfFilter filter = ref.watch(shelfFilterProvider);
      final bool filtering =
          filter.query.isNotEmpty || filter.libraryId != null;
      return EmptyState(
        icon:
            filtering ? Icons.search_off_rounded : Icons.auto_stories_outlined,
        title: filtering ? '没有匹配的书籍' : '书架还是空的',
        message: filtering
            ? '换个关键词，或切回「全部」书库。'
            : '直接把 TXT / EPUB 拖进来就好——也可以先建一个书库目录，之后自动同步。',
        actionLabel: filtering ? null : '导入文件',
        onAction: filtering ? null : () => pickAndImportFiles(context, ref),
        secondaryLabel: filtering ? null : '管理书库',
        onSecondaryAction: filtering ? null : () => context.go('/library'),
        hint: filtering ? null : '支持 .txt / .epub · 可一次选多本',
      );
    }
    if (settings.shelfLayout == 'list') {
      return AnimatedSwitcher(
        duration: Motion.state,
        switchInCurve: Motion.curve,
        switchOutCurve: Motion.curveIn,
        child: KeyedSubtree(
          key: const ValueKey<String>('list'),
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(
                Space.l, Space.xs, Space.l, Space.xxl),
            itemCount: books.length,
            separatorBuilder: (_, __) => const SizedBox(height: Space.s),
            itemBuilder: (BuildContext context, int index) => _BookListRow(
              book: books[index],
              selected: selection.contains(books[index].id),
              selecting: selection.isNotEmpty,
              onTap: () => _onBookTap(books[index], selection),
              onLongPress: () => _onBookLongPress(books[index]),
            ),
          ),
        ),
      );
    }
    return AnimatedSwitcher(
      duration: Motion.state,
      switchInCurve: Motion.curve,
      switchOutCurve: Motion.curveIn,
      child: KeyedSubtree(
        key: const ValueKey<String>('grid'),
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            final double cover = settings.shelfCoverSize.clamp(88, 180);
            final int columns =
                (constraints.maxWidth / (cover + Space.l)).floor().clamp(2, 8);
            return GridView.builder(
              padding: const EdgeInsets.fromLTRB(
                  Space.l, Space.xs, Space.l, Space.xxl),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                crossAxisSpacing: Space.m,
                mainAxisSpacing: Space.l,
                childAspectRatio: cover / (cover * 1.42 + 46),
              ),
              itemCount: books.length,
              itemBuilder: (BuildContext context, int index) => _BookGridCard(
                book: books[index],
                selected: selection.contains(books[index].id),
                selecting: selection.isNotEmpty,
                coverWidth: cover,
                onTap: () => _onBookTap(books[index], selection),
                onLongPress: () => _onBookLongPress(books[index]),
              ),
            );
          },
        ),
      ),
    );
  }

  // ---- interactions ------------------------------------------------------

  Future<void> _onBookTap(Book book, Set<String> selection) async {
    if (selection.isNotEmpty) {
      final Set<String> next = Set<String>.from(selection);
      if (!next.remove(book.id)) next.add(book.id);
      ref.read(shelfSelectionProvider.notifier).state = next;
      return;
    }
    final AppSettings settings = ref.read(settingsProvider);
    final bool hasProgress =
        book.progress != null && book.progress!.chapterIndex > 0;
    if (book.missing) {
      _showMissing(book);
      return;
    }
    if (hasProgress && !settings.jumpDirectly) {
      final String? choice = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        builder: (BuildContext context) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              ListTile(
                leading: const Icon(Icons.play_arrow_rounded),
                title: const Text('继续阅读'),
                subtitle: Text(
                  '${book.progress!.chapterTitle ?? '上次位置'} · ${formatPercent(book.percent)}',
                ),
                onTap: () => Navigator.of(context).pop('continue'),
              ),
              ListTile(
                leading: const Icon(Icons.restart_alt_rounded),
                title: const Text('从头开始'),
                onTap: () => Navigator.of(context).pop('restart'),
              ),
              const SizedBox(height: Space.s),
            ],
          ),
        ),
      );
      if (choice == null) return;
      if (choice == 'restart') {
        await ref.read(progressRepositoryProvider).clear(book.id);
        invalidateBookData(ref);
      }
    }
    if (!mounted) return;
    context.push('/book/${book.id}');
  }

  Future<void> _onBookLongPress(Book book) async {
    HapticFeedback.mediumImpact();
    final String? action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (BuildContext context) => _BookActionSheet(book: book),
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'select':
        setState(() => _multiSelect = true);
        ref.read(shelfSelectionProvider.notifier).state = <String>{book.id};
      case 'toc':
        context.push('/book/${book.id}?toc=1');
      case 'edit':
        context.push('/library/${book.libraryId}/book/${book.id}');
      case 'pin':
        await _togglePinned(book);
      case 'read':
        await _markRead(book);
      case 'delete':
        await _deleteBooks(<Book>[book]);
    }
  }

  Future<void> _togglePinned(Book book) async {
    await ref.read(shelfRepositoryProvider).setPinned(book.id, !book.pinned);
    invalidateBookData(ref);
  }

  Future<void> _bulkPin(List<Book> books) async {
    final bool allPinned = books.every((Book b) => b.pinned);
    for (final Book book in books) {
      await ref.read(shelfRepositoryProvider).setPinned(book.id, !allPinned);
    }
    invalidateBookData(ref);
  }

  Future<void> _markRead(Book book) async {
    await ref.read(bookRepositoryProvider).patch(book.id, <String, Object?>{
      'status': ReadingStatus.finished.id,
    });
    invalidateBookData(ref);
  }

  Future<void> _deleteBooks(List<Book> books) async {
    bool keepProgress = true;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => StatefulBuilder(
        builder: (BuildContext context, StateSetter setState) => AlertDialog(
          title: Text(books.length == 1
              ? '删除《${books.first.title}》'
              : '删除 ${books.length} 本书'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text('书籍记录会从书架移除，源文件不会被删除。'),
              const SizedBox(height: Space.m),
              CheckboxListTile(
                value: !keepProgress,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('同时删除阅读进度'),
                subtitle: const Text('默认保留，便于以后重新加入时继续阅读'),
                onChanged: (bool? value) =>
                    setState(() => keepProgress = !(value ?? false)),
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
    if (confirmed != true) return;
    for (final Book book in books) {
      await ref
          .read(bookRepositoryProvider)
          .delete(book.id, keepProgress: keepProgress);
    }
    ref.read(shelfSelectionProvider.notifier).state = <String>{};
    setState(() => _multiSelect = false);
    invalidateBookData(ref);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(books.length == 1
            ? '已删除《${books.first.title}》'
            : '已删除 ${books.length} 本书'),
      ));
    }
  }

  void _showMissing(Book book) {
    showDialog<void>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('文件已丢失'),
        content: Text(
          '《${book.title}》的源文件不在原位置了。\n\n'
          '路径：${book.sourceFilePath ?? book.localPath ?? '未知'}\n\n'
          '元数据与阅读进度已保留，可在“编辑书籍”里重新定位文件。',
        ),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('知道了')),
          FilledButton(
            onPressed: () {
              Navigator.of(context).pop();
              context.push('/library/${book.libraryId}/book/${book.id}');
            },
            child: const Text('重新定位'),
          ),
        ],
      ),
    );
  }

  Widget _selectionBar(Set<String> selection) {
    final bool hasPicks = selection.isNotEmpty;
    return PanelSurface(
      borderRadius: BorderRadius.zero,
      border: false,
      padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.m),
      child: SafeArea(
        top: false,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: <Widget>[
            IconBarAction(
              icon: Icons.library_add_outlined,
              label: '加入书库',
              onTap: hasPicks ? () => _moveToLibrary(selection) : null,
            ),
            IconBarAction(
              icon: Icons.check_circle_outline_rounded,
              label: '标记已读',
              onTap: hasPicks
                  ? () async {
                      for (final String id in selection) {
                        await ref
                            .read(bookRepositoryProvider)
                            .patch(id, <String, Object?>{
                          'status': ReadingStatus.finished.id,
                        });
                      }
                      ref.read(shelfSelectionProvider.notifier).state =
                          <String>{};
                      invalidateBookData(ref);
                    }
                  : null,
            ),
            IconBarAction(
              icon: Icons.delete_outline_rounded,
              label: '删除',
              color: hasPicks ? context.colors.error : null,
              onTap: hasPicks
                  ? () async {
                      final List<Book> books =
                          ref.read(shelfBooksProvider).valueOrNull ??
                              const <Book>[];
                      await _deleteBooks(
                        books
                            .where((Book b) => selection.contains(b.id))
                            .toList(),
                      );
                    }
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _moveToLibrary(Set<String> ids) async {
    final List<Library> libraries =
        await ref.read(libraryRepositoryProvider).all();
    if (!mounted) return;
    final String? target = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (BuildContext context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.all(Space.l),
              child: Text('移动到书库', style: context.texts.titleMedium),
            ),
            for (final Library library in libraries)
              ListTile(
                leading: Icon(
                  library.isLocal
                      ? Icons.folder_outlined
                      : Icons.language_rounded,
                ),
                title: Text(library.name),
                onTap: () => Navigator.of(context).pop(library.id),
              ),
            const SizedBox(height: Space.s),
          ],
        ),
      ),
    );
    if (target == null) return;
    for (final String id in ids) {
      await ref.read(bookRepositoryProvider).patch(id, <String, Object?>{
        'libraryId': target,
      });
    }
    ref.read(shelfSelectionProvider.notifier).state = <String>{};
    setState(() => _multiSelect = false);
    invalidateBookData(ref);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('已移动 ${ids.length} 本书'),
      ));
    }
  }
}

// ---------------------------------------------------------------------------

class _BookGridCard extends StatelessWidget {
  const _BookGridCard({
    required this.book,
    required this.selected,
    required this.selecting,
    required this.coverWidth,
    required this.onTap,
    required this.onLongPress,
  });

  final Book book;
  final bool selected;
  final bool selecting;
  final double coverWidth;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    return HoverGlow(
      radius: Radii.m,
      child: GestureDetector(
        onTap: onTap,
        onLongPress: onLongPress,
        onSecondaryTapUp: (_) => onLongPress(),
        behavior: HitTestBehavior.opaque,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: Stack(
                children: <Widget>[
                  Positioned.fill(
                    child: AnimatedContainer(
                      duration: Motion.state,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(Radii.m),
                        boxShadow: <BoxShadow>[
                          ...Shadows.cover,
                          if (selecting && selected)
                            BoxShadow(
                              color: context.colors.primary.withOpacity(0.35),
                              blurRadius: 0,
                              spreadRadius: 2,
                            ),
                        ],
                      ),
                      child: BookCover(
                        title: book.title,
                        author: book.author,
                        path: book.coverPath,
                        width: coverWidth,
                        radius: Radii.m,
                        missing: book.missing,
                      ),
                    ),
                  ),
                  if (book.pinned)
                    Positioned(
                      top: Space.xs,
                      right: Space.xs,
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: context.colors.scrim,
                          borderRadius: BorderRadius.circular(Radii.pill),
                        ),
                        child: const Icon(
                          Icons.push_pin_rounded,
                          size: 11,
                          color: BrandColor.onPrimary,
                        ),
                      ),
                    ),
                  if (selecting)
                    Positioned(
                      top: Space.xs,
                      left: Space.xs,
                      child: Icon(
                        selected
                            ? Icons.check_circle_rounded
                            : Icons.radio_button_unchecked_rounded,
                        size: 19,
                        color: selected
                            ? context.colors.primary
                            : BrandColor.onPrimary,
                        shadows: const <Shadow>[
                          Shadow(color: BrandColor.shadow, blurRadius: 4),
                        ],
                      ),
                    ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: _ProgressHairline(percent: book.percent),
                  ),
                ],
              ),
            ),
            const SizedBox(height: Space.s),
            Text(
              book.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.texts.bodyMedium
                  ?.copyWith(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 1),
            Text(
              book.percent > 0
                  ? '${formatPercent(book.percent)} · ${book.author.isEmpty ? '未知作者' : book.author}'
                  : (book.author.isEmpty ? '未知作者' : book.author),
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

class _ProgressHairline extends StatelessWidget {
  const _ProgressHairline({required this.percent});

  final double percent;

  @override
  Widget build(BuildContext context) {
    if (percent <= 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 3, left: 6, right: 6),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(Radii.pill),
        child: LinearProgressIndicator(
          value: percent.clamp(0, 1),
          minHeight: 2.5,
          backgroundColor: BrandColor.onPrimary.withOpacity(0.28),
          valueColor: AlwaysStoppedAnimation<Color>(
            percent >= 0.999 ? BrandColor.gold : BrandColor.onPrimary,
          ),
        ),
      ),
    );
  }
}

class _BookListRow extends StatelessWidget {
  const _BookListRow({
    required this.book,
    required this.selected,
    required this.selecting,
    required this.onTap,
    required this.onLongPress,
  });

  final Book book;
  final bool selected;
  final bool selecting;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    return HoverGlow(
      radius: context.extras.surfaceRadius,
      child: GestureDetector(
        onTap: onTap,
        onLongPress: onLongPress,
        onSecondaryTapUp: (_) => onLongPress(),
        behavior: HitTestBehavior.opaque,
        child: PanelSurface(
          padding: const EdgeInsets.all(Space.m),
          borderRadius: BorderRadius.circular(context.extras.surfaceRadius),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              BookCover(
                title: book.title,
                author: book.author,
                path: book.coverPath,
                width: 50,
                radius: Radii.s,
                missing: book.missing,
              ),
              const SizedBox(width: Space.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            book.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.texts.titleSmall,
                          ),
                        ),
                        if (book.pinned)
                          Padding(
                            padding: const EdgeInsets.only(left: Space.xs),
                            child: Icon(
                              Icons.push_pin_rounded,
                              size: 13,
                              color: context.colors.onSurfaceVariant,
                            ),
                          ),
                        if (selecting)
                          Padding(
                            padding: const EdgeInsets.only(left: Space.s),
                            child: Icon(
                              selected
                                  ? Icons.check_circle_rounded
                                  : Icons.radio_button_unchecked_rounded,
                              size: 18,
                              color: selected
                                  ? context.colors.primary
                                  : context.colors.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${book.author.isEmpty ? '未知作者' : book.author} · ${book.origin.label}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.texts.labelSmall?.copyWith(
                        color: context.colors.onSurfaceVariant,
                      ),
                    ),
                    if (book.progress?.chapterTitle != null) ...<Widget>[
                      const SizedBox(height: Space.xs),
                      Text(
                        book.progress!.chapterTitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.texts.labelSmall?.copyWith(
                          color:
                              context.colors.onSurfaceVariant.withOpacity(0.9),
                        ),
                      ),
                    ],
                    const SizedBox(height: Space.s),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(Radii.pill),
                            child: LinearProgressIndicator(
                              value: book.percent.clamp(0, 1),
                              minHeight: 3,
                            ),
                          ),
                        ),
                        const SizedBox(width: Space.s),
                        Text(
                          formatPercent(book.percent),
                          style: context.texts.labelSmall?.copyWith(
                            color: context.colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BookActionSheet extends StatelessWidget {
  const _BookActionSheet({required this.book});

  final Book book;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.s),
              child: Row(
                children: <Widget>[
                  BookCover(
                    title: book.title,
                    author: book.author,
                    path: book.coverPath,
                    width: 38,
                    radius: Radii.xs,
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
                          book.author.isEmpty ? '未知作者' : book.author,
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
            const Divider(height: 1),
            _item(context, Icons.menu_book_outlined, '查看目录', 'toc'),
            _item(context, Icons.edit_outlined, '编辑书籍信息', 'edit'),
            _item(context, Icons.push_pin_outlined, book.pinned ? '取消置顶' : '置顶',
                'pin'),
            _item(context, Icons.check_circle_outline_rounded, '标记为已读', 'read'),
            _item(context, Icons.checklist_rounded, '多选', 'select'),
            _item(context, Icons.delete_outline_rounded, '删除', 'delete',
                danger: true),
            const SizedBox(height: Space.s),
          ],
        ),
      ),
    );
  }

  Widget _item(BuildContext context, IconData icon, String label, String value,
      {bool danger = false}) {
    final Color color =
        danger ? context.colors.error : context.colors.onSurface;
    return ListTile(
      leading: Icon(icon, size: 20, color: color),
      title:
          Text(label, style: context.texts.bodyLarge?.copyWith(color: color)),
      onTap: () => Navigator.of(context).pop(value),
    );
  }
}
