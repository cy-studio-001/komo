import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/storage/repositories/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../shared/models/book.dart';
import '../../../shared/models/library.dart';
import '../../../shared/widgets/book_cover.dart';
import '../../../shared/widgets/panel_surface.dart';
import '../../../shared/widgets/states.dart';
import '../../bookshelf/presentation/bookshelf_controller.dart';
import 'import_action.dart';
import 'library_page.dart';
import 'library_providers.dart';

class LibraryDetailPage extends ConsumerStatefulWidget {
  const LibraryDetailPage({
    super.key,
    required this.libraryId,
    this.openSettings = false,
  });

  final String libraryId;
  final bool openSettings;

  @override
  ConsumerState<LibraryDetailPage> createState() => _LibraryDetailPageState();
}

class _LibraryDetailPageState extends ConsumerState<LibraryDetailPage> {
  bool _settingsOpened = false;

  @override
  Widget build(BuildContext context) {
    final AsyncValue<Library?> libraryAsync =
        ref.watch(libraryProvider(widget.libraryId));
    final AsyncValue<List<Book>> booksAsync =
        ref.watch(libraryBooksProvider(widget.libraryId));
    final SyncJob? job = ref.watch(syncJobProvider);
    final Library? library = libraryAsync.valueOrNull;

    if (widget.openSettings && !_settingsOpened && library != null) {
      _settingsOpened = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _showSettings(context, ref, library);
      });
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(library?.name ?? '书库'),
        actions: <Widget>[
          if (library != null && library.isLocal)
            IconButton(
              tooltip: '导入文件',
              onPressed: job != null
                  ? null
                  : () => pickAndImportFiles(context, ref,
                      libraryId: widget.libraryId),
              icon: const Icon(Icons.file_download_outlined),
            ),
          if (library != null && library.isLocal)
            IconButton(
              tooltip: '扫描目录',
              onPressed: job != null
                  ? null
                  : () => runLibrarySync(context, ref, library),
              icon: const Icon(Icons.sync_rounded),
            ),
          IconButton(
            tooltip: '书库设置',
            onPressed: library == null
                ? null
                : () => _showSettings(context, ref, library),
            icon: const Icon(Icons.tune_rounded),
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          if (job != null && job.libraryId == widget.libraryId)
            _syncBanner(context, ref, job),
          Expanded(
            child: booksAsync.when(
              loading: () => const Center(
                child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2)),
              ),
              error: (Object e, StackTrace s) => Padding(
                padding: const EdgeInsets.all(Space.l),
                child: InlineError(
                  message: '书籍加载失败',
                  detail: '$e',
                  onRetry: () =>
                      ref.invalidate(libraryBooksProvider(widget.libraryId)),
                ),
              ),
              data: (List<Book> books) {
                if (books.isEmpty) {
                  final bool local = library?.isLocal == true;
                  return EmptyState(
                    icon: Icons.auto_stories_outlined,
                    title: '这个书库还没有书',
                    message: local
                        ? '扫描目录里的 TXT / EPUB，或者单独挑几个文件导入。'
                        : '在书源管理中搜索书籍并加入书架。',
                    actionLabel: local ? '扫描目录' : null,
                    onAction: local
                        ? () {
                            final Library? target = library;
                            if (target == null) return;
                            runLibrarySync(context, ref, target);
                          }
                        : null,
                    secondaryLabel: local ? '导入指定文件' : null,
                    onSecondaryAction: local
                        ? () => pickAndImportFiles(context, ref,
                            libraryId: widget.libraryId)
                        : null,
                  );
                }
                return ListView.separated(
                  padding: const EdgeInsets.fromLTRB(
                      Space.l, Space.s, Space.l, Space.xxl),
                  itemCount: books.length,
                  separatorBuilder: (_, __) => const SizedBox(height: Space.s),
                  itemBuilder: (BuildContext context, int i) => _BookRow(
                    book: books[i],
                    libraryId: widget.libraryId,
                    onDeleted: () => invalidateBookData(ref),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _syncBanner(BuildContext context, WidgetRef ref, SyncJob job) {
    final String text = job.done
        ? (job.error ?? job.report?.describe() ?? '完成')
        : '${job.progress.phase} · ${job.progress.current}';
    return Container(
      margin: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.s),
      padding: const EdgeInsets.all(Space.m),
      decoration: BoxDecoration(
        color: context.colors.primary.withOpacity(0.06),
        borderRadius: BorderRadius.circular(Radii.m),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.texts.bodySmall,
                ),
              ),
              if (!job.done)
                TextButton(
                  onPressed: () => job.cancel.cancel(),
                  child: const Text('取消'),
                )
              else
                TextButton(
                  onPressed: () =>
                      ref.read(syncJobProvider.notifier).state = null,
                  child: const Text('收起'),
                ),
            ],
          ),
          if (!job.done) ...<Widget>[
            const SizedBox(height: Space.xs),
            ClipRRect(
              borderRadius: BorderRadius.circular(Radii.pill),
              child: LinearProgressIndicator(
                value: job.progress.fraction,
                minHeight: 3,
              ),
            ),
            const SizedBox(height: Space.xs),
            Text(
              '已扫描 ${job.progress.scanned} 个文件',
              style: context.texts.labelSmall?.copyWith(
                color: context.colors.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _showSettings(
      BuildContext context, WidgetRef ref, Library library) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (BuildContext context) => Consumer(
        builder: (BuildContext context, WidgetRef ref, Widget? child) {
          final Library current =
              ref.watch(libraryProvider(library.id)).valueOrNull ?? library;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.only(bottom: Space.l),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.all(Space.l),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                            child:
                                Text('书库设置', style: context.texts.titleMedium)),
                        TextButton(
                          onPressed: () async {
                            Navigator.of(context).pop();
                            final String? path = await FilePicker.platform
                                .getDirectoryPath(dialogTitle: '选择目录');
                            if (path == null) return;
                            await ref
                                .read(libraryRepositoryProvider)
                                .update(current.copyWith(localPath: path));
                            ref.invalidate(libraryProvider(library.id));
                            ref.invalidate(librariesProvider);
                          },
                          child: const Text('更换目录'),
                        ),
                      ],
                    ),
                  ),
                  SwitchListTile(
                    title: const Text('包含子目录'),
                    subtitle: Text(
                      current.localPath ?? '未设置目录',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    value: current.recursiveScan,
                    onChanged: (bool v) async {
                      await ref
                          .read(libraryRepositoryProvider)
                          .update(current.copyWith(recursiveScan: v));
                      ref.invalidate(libraryProvider(library.id));
                    },
                  ),
                  ListTile(
                    title: const Text('识别扩展名'),
                    subtitle: Text(current.extensions.join(' · ')),
                    trailing: const Icon(Icons.chevron_right_rounded, size: 18),
                    onTap: () async {
                      final Set<String> selected = current.extensions.toSet();
                      final bool? ok = await showDialog<bool>(
                        context: context,
                        builder: (BuildContext context) => StatefulBuilder(
                          builder:
                              (BuildContext context, StateSetter setState) =>
                                  AlertDialog(
                            title: const Text('识别扩展名'),
                            content: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                for (final String ext in <String>[
                                  '.txt',
                                  '.epub'
                                ])
                                  CheckboxListTile(
                                    value: selected.contains(ext),
                                    contentPadding: EdgeInsets.zero,
                                    title: Text(ext),
                                    onChanged: (bool? v) => setState(() {
                                      if (v ?? false) {
                                        selected.add(ext);
                                      } else if (selected.length > 1) {
                                        selected.remove(ext);
                                      }
                                    }),
                                  ),
                              ],
                            ),
                            actions: <Widget>[
                              FilledButton(
                                onPressed: () =>
                                    Navigator.of(context).pop(true),
                                child: const Text('保存'),
                              ),
                            ],
                          ),
                        ),
                      );
                      if (ok == true) {
                        await ref.read(libraryRepositoryProvider).update(
                              current.copyWith(extensions: selected.toList()),
                            );
                        ref.invalidate(libraryProvider(library.id));
                      }
                    },
                  ),
                  ListTile(
                    title: const Text('设为默认书库'),
                    trailing: current.isDefault
                        ? Icon(Icons.check_rounded,
                            color: context.colors.primary)
                        : null,
                    onTap: () async {
                      await ref
                          .read(libraryRepositoryProvider)
                          .setDefault(current.id);
                      ref.invalidate(libraryProvider(library.id));
                      ref.invalidate(librariesProvider);
                    },
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _BookRow extends ConsumerWidget {
  const _BookRow({
    required this.book,
    required this.libraryId,
    required this.onDeleted,
  });

  final Book book;
  final String libraryId;
  final VoidCallback onDeleted;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return PanelSurface(
      padding: const EdgeInsets.all(Space.m),
      borderRadius: BorderRadius.circular(context.extras.surfaceRadius),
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
                    if (book.missing)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: Space.s, vertical: 1),
                        decoration: BoxDecoration(
                          color: context.colors.error.withOpacity(0.1),
                          borderRadius: BorderRadius.circular(Radii.pill),
                        ),
                        child: Text(
                          '文件丢失',
                          style: context.texts.labelSmall
                              ?.copyWith(color: context.colors.error),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  '${book.author.isEmpty ? '未知作者' : book.author} · ${book.chapterCount} 章 · ${formatBytes(book.fileSize)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.texts.labelSmall?.copyWith(
                    color: context.colors.onSurfaceVariant,
                  ),
                ),
                if ((book.parseWarning ?? '').isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      book.parseWarning!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: context.texts.labelSmall?.copyWith(
                        color: context.colors.primary.withOpacity(0.9),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert_rounded, size: 18),
            onSelected: (String value) async {
              switch (value) {
                case 'edit':
                  context.push('/library/$libraryId/book/${book.id}');
                case 'delete':
                  await _delete(context, ref, book);
                  break;
              }
            },
            itemBuilder: (BuildContext context) => <PopupMenuEntry<String>>[
              const PopupMenuItem<String>(
                  value: 'edit', child: Text('书籍详情与解析')),
              const PopupMenuItem<String>(
                  value: 'delete', child: Text('从书库删除')),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _delete(BuildContext context, WidgetRef ref, Book book) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text('删除《${book.title}》'),
        content: const Text('书籍记录与目录会被移除，源文件不会删除。阅读进度默认保留。'),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('删除')),
        ],
      ),
    );
    if (ok == true) {
      await ref
          .read(bookRepositoryProvider)
          .delete(book.id, keepProgress: true);
      onDeleted();
    }
  }
}
