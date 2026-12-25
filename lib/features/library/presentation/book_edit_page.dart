import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/storage/repositories/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/txt_parser/chapter_rule.dart';
import '../../../core/txt_parser/encoding.dart';
import '../../../core/txt_parser/parse_isolate.dart';
import '../../../core/txt_parser/txt_parser.dart';
import '../../../core/utils/debouncer.dart';
import '../../../core/utils/formatters.dart';
import '../../../shared/models/book.dart';
import '../../../shared/models/chapter.dart';
import '../../../shared/models/reading_progress.dart';
import '../../../shared/widgets/book_cover.dart';
import '../../../shared/models/book_source.dart';
import '../../../shared/widgets/settings_section.dart';
import '../../source/data/cover_service.dart';
import '../../source/data/source_service.dart';
import '../data/library_service.dart';
import 'library_providers.dart';

final FutureProviderFamily<Book?, String> bookProvider =
    FutureProvider.family<Book?, String>((Ref ref, String id) {
  return ref.watch(bookRepositoryProvider).byId(id);
});

final FutureProviderFamily<List<Chapter>, String> bookChaptersProvider =
    FutureProvider.family<List<Chapter>, String>((Ref ref, String id) {
  return ref.watch(chapterRepositoryProvider).of(id);
});

class BookEditPage extends ConsumerStatefulWidget {
  const BookEditPage(
      {super.key, required this.libraryId, required this.bookId});

  final String libraryId;
  final String bookId;

  @override
  ConsumerState<BookEditPage> createState() => _BookEditPageState();
}

class _BookEditPageState extends ConsumerState<BookEditPage> {
  final TextEditingController _title = TextEditingController();
  final TextEditingController _author = TextEditingController();
  final TextEditingController _series = TextEditingController();
  final TextEditingController _tags = TextEditingController();
  final TextEditingController _description = TextEditingController();
  ReadingStatus _status = ReadingStatus.none;
  bool _pinned = false;
  bool _loaded = false;
  String? _coverPath;
  bool _fetchingCover = false;

  Future<void> _fetchSourceCover(Book book) async {
    if (_fetchingCover) return;
    final String sourceId = book.originSourceId ?? '';
    if (sourceId.isEmpty || (book.originUrl ?? '').isEmpty) {
      _snack('该书不是来自书源，无法获取封面');
      return;
    }
    setState(() => _fetchingCover = true);
    try {
      final source = await ref.read(sourceRepositoryProvider).byUrl(sourceId);
      if (source == null) {
        _snack('找不到该书源');
        return;
      }
      final info = await ref.read(sourceServiceProvider).bookInfo(
            source,
            SourceBook(
              sourceId: source.url,
              sourceName: source.name,
              title: book.title,
              author: book.author,
              url: book.originUrl ?? '',
            ),
          );
      final String coverUrl = info['coverUrl'] ?? '';
      if (coverUrl.isEmpty) {
        _snack('该书源未提供封面');
        return;
      }
      final String? path = await ref.read(coverServiceProvider).fetch(
            coverUrl: coverUrl,
            headers: source.header,
            referer: book.originUrl,
            pageUrl: book.originUrl,
          );
      if (path == null) {
        _snack('封面下载失败，可能是源站防盗链');
        return;
      }
      if (!mounted) return;
      setState(() => _coverPath = path);
      _snack('已获取封面，保存后生效');
    } catch (e) {
      _snack('获取封面失败：$e');
    } finally {
      if (mounted) setState(() => _fetchingCover = false);
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  void dispose() {
    _title.dispose();
    _author.dispose();
    _series.dispose();
    _tags.dispose();
    _description.dispose();
    super.dispose();
  }

  void _hydrate(Book book) {
    if (_loaded) return;
    _loaded = true;
    _title.text = book.title;
    _author.text = book.author;
    _series.text = book.series ?? '';
    _tags.text = book.tags.join('，');
    _description.text = book.description ?? '';
    _status = book.status;
    _pinned = book.pinned;
    _coverPath = book.coverPath;
  }

  @override
  Widget build(BuildContext context) {
    final AsyncValue<Book?> async = ref.watch(bookProvider(widget.bookId));
    final Book? book = async.valueOrNull;
    if (book == null) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(
          child: async.isLoading
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('书籍不存在'),
        ),
      );
    }
    _hydrate(book);

    return Scaffold(
      appBar: AppBar(
        title: const Text('书籍信息'),
        actions: <Widget>[
          TextButton(
            onPressed: () => _save(book),
            child: const Text('保存'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: Space.xxl),
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                GestureDetector(
                  onTap: () async {
                    final FilePickerResult? result =
                        await FilePicker.platform.pickFiles(
                      type: FileType.image,
                      dialogTitle: '选择封面',
                    );
                    final String? path = result?.files.single.path;
                    if (path != null) setState(() => _coverPath = path);
                  },
                  child: Stack(
                    children: <Widget>[
                      BookCover(
                        title: book.title,
                        author: book.author,
                        path: _coverPath,
                        width: 92,
                      ),
                      Positioned(
                        right: 0,
                        bottom: 0,
                        child: Container(
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            color: context.colors.scrim,
                            borderRadius: BorderRadius.circular(Radii.pill),
                          ),
                          child: const Icon(
                            Icons.edit_rounded,
                            size: 11,
                            color: BrandColor.onPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: Space.l),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(book.title, style: context.texts.titleMedium),
                      const SizedBox(height: 2),
                      Text(
                        '${book.format.toUpperCase()} · ${TextEncoding.fromId(book.encoding).label} · ${formatBytes(book.fileSize)}',
                        style: context.texts.labelSmall?.copyWith(
                          color: context.colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: Space.xs),
                      Text(
                        '${book.chapterCount} 章 · ${formatCount(book.totalChars)} 字',
                        style: context.texts.labelSmall?.copyWith(
                          color: context.colors.onSurfaceVariant,
                        ),
                      ),
                      if (book.origin == BookOrigin.source &&
                          (book.originUrl ?? '').isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: Space.xs),
                          child: TextButton.icon(
                            onPressed: _fetchingCover
                                ? null
                                : () => _fetchSourceCover(book),
                            icon: _fetchingCover
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 1.8),
                                  )
                                : const Icon(Icons.image_outlined, size: 16),
                            label: const Text('从书源获取封面'),
                            style: TextButton.styleFrom(
                              padding: EdgeInsets.zero,
                              minimumSize: const Size(0, 36),
                              alignment: Alignment.centerLeft,
                            ),
                          ),
                        ),
                      const SizedBox(height: Space.s),
                      if (book.parseWarning != null)
                        Text(
                          book.parseWarning!,
                          style: context.texts.labelSmall?.copyWith(
                            color: context.colors.primary,
                          ),
                        ),
                      if (book.metadataDirty.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: Space.xs),
                          child: Text(
                            '已手动编辑：${book.metadataDirty.join('、')}（重新扫描不会覆盖）',
                            style: context.texts.labelSmall?.copyWith(
                              color: context.colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          SettingsSection(
            title: '元数据',
            children: <Widget>[
              _field('书名', _title),
              _field('作者', _author),
              _field('系列 / 卷', _series),
              _field('标签', _tags, hint: '用逗号分隔'),
              _field('简介', _description, maxLines: 4),
              SettingsTile(
                title: '阅读状态',
                trailing: DropdownButton<ReadingStatus>(
                  value: _status,
                  underline: const SizedBox.shrink(),
                  items: ReadingStatus.values
                      .map((ReadingStatus s) => DropdownMenuItem<ReadingStatus>(
                          value: s, child: Text(s.label)))
                      .toList(),
                  onChanged: (ReadingStatus? v) =>
                      setState(() => _status = v ?? _status),
                ),
              ),
              SettingsSwitchTile(
                title: '置顶',
                value: _pinned,
                onChanged: (bool v) => setState(() => _pinned = v),
              ),
            ],
          ),
          SettingsSection(
            title: '文件与解析',
            children: <Widget>[
              SettingsValueTile(
                title: '源文件',
                value: book.sourceFilePath ?? book.localPath ?? '未知',
                subtitle: book.missing ? '文件丢失，请重新定位' : null,
                onTap: () => _relocate(book),
              ),
              SettingsValueTile(
                title: '重新定位文件',
                value: '选择文件',
                subtitle: '文件被移动或重命名后使用',
                onTap: () => _relocate(book),
              ),
              SettingsValueTile(
                title: '重新解析目录',
                value: '编码 / 章节规则',
                subtitle: '支持自定义正则与实时预览',
                onTap: () => _reparse(book),
              ),
              SettingsValueTile(
                title: '章节管理',
                value: '${book.chapterCount} 章',
                subtitle: '重命名 · 合并 · 删除误识别章节',
                onTap: () => _manageChapters(book),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.l, Space.xl, Space.l, 0),
            child: OutlinedButton.icon(
              onPressed: () => _delete(book),
              icon: const Icon(Icons.delete_outline_rounded, size: 18),
              label: const Text('从书库删除'),
              style: OutlinedButton.styleFrom(
                foregroundColor: context.colors.error,
                minimumSize: const Size(double.infinity, 46),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _field(String label, TextEditingController controller,
      {String? hint, int maxLines = 1}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.l, Space.m, Space.l, Space.s),
      child: TextField(
        controller: controller,
        maxLines: maxLines,
        decoration: InputDecoration(labelText: label, hintText: hint),
      ),
    );
  }

  Future<void> _save(Book book) async {
    final Set<String> dirty = Set<String>.from(book.metadataDirty);
    final Map<String, Object?> patch = <String, Object?>{};

    void consider(String field, Object? current, Object? next) {
      if ('$current' == '$next') return;
      patch[field] = next;
      dirty.add(field);
    }

    consider('title', book.title, _title.text.trim());
    consider('author', book.author, _author.text.trim());
    consider('series', book.series ?? '', _series.text.trim());
    consider('description', book.description ?? '', _description.text.trim());
    final List<String> tags = _tags.text
        .split(RegExp(r'[,，、\s]+'))
        .map((String s) => s.trim())
        .where((String s) => s.isNotEmpty)
        .toList();
    consider('tags', book.tags.join(','), tags.join(','));
    consider('status', book.status.id, _status.id);
    consider('coverPath', book.coverPath ?? '', _coverPath ?? '');
    final bool pinnedChanged = book.pinned != _pinned;

    if (patch.isEmpty && !pinnedChanged) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    if (patch.isNotEmpty) {
      // 元数据与 metadataDirty 必须同一次写入，避免重扫覆盖用户编辑。
      patch['metadataDirty'] = jsonEncode(dirty.toList());
      await ref.read(bookRepositoryProvider).patch(book.id, patch);
    }
    if (pinnedChanged) {
      await ref.read(shelfRepositoryProvider).setPinned(book.id, _pinned);
    }
    ref.invalidate(bookProvider(book.id));
    invalidateBookData(ref);
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('已保存')));
      Navigator.of(context).pop();
    }
  }

  Future<void> _delete(Book book) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text('删除《${book.title}》'),
        content: const Text('目录会被移除，源文件保持不变，阅读进度默认保留。'),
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
    if (ok != true || !mounted) return;
    await ref.read(bookRepositoryProvider).delete(book.id, keepProgress: true);
    invalidateBookData(ref);
    if (mounted) context.pop();
  }

  Future<void> _relocate(Book book) async {
    final FilePickerResult? result = await FilePicker.platform.pickFiles(
      dialogTitle: '重新定位源文件',
      allowMultiple: false,
    );
    final String? path = result?.files.single.path;
    if (path == null) return;
    try {
      await ref.read(libraryServiceProvider).relocate(book, path);
      ref.invalidate(bookProvider(book.id));
      ref.invalidate(bookChaptersProvider(book.id));
      invalidateBookData(ref);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('已重新定位')));
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('重新定位失败：$e')));
    }
  }

  // ---- re-parse ----------------------------------------------------------

  Future<void> _reparse(Book book) async {
    if (book.format != 'txt') {
      final bool? ok = await showDialog<bool>(
        context: context,
        builder: (BuildContext context) => AlertDialog(
          title: const Text('重新解析'),
          content: const Text('EPUB 的章节来自容器内的 spine / 目录，重新导入即可。是否立即重新导入该文件？'),
          actions: <Widget>[
            TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('取消')),
            FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('重新导入')),
          ],
        ),
      );
      if (ok == true) await _relocate(book);
      return;
    }

    final _ReparseOptions? options = await showDialog<_ReparseOptions>(
      context: context,
      builder: (BuildContext context) => _ReparseDialog(
        path: book.sourceFilePath ?? book.localPath ?? '',
        initialEncoding: TextEncoding.fromId(book.encoding),
      ),
    );
    if (options == null || !context.mounted) return;

    final ReadingProgress? progress =
        await ref.read(progressRepositoryProvider).get(book.id);
    if (!mounted) return;

    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext dialogContext) =>
          const _BusyDialog(message: '正在重新解析…'),
    );

    try {
      final TxtParseResult result = await TxtParseIsolate.run(
        path: book.sourceFilePath ?? book.localPath ?? '',
        encoding: options.encoding,
        rule: ChapterRule(
            customPattern: options.pattern, customFlags: options.flags),
      );
      String? note;
      ReadingProgress? remapped;
      if (progress != null) {
        final int mapped =
            _mapProgress(progress, result.chapters, book.chapterCount);
        remapped = progress.copyWith(
          chapterIndex: mapped,
          chapterId: 0,
          charOffset: 0,
          pageIndex: 0,
          percent:
              (mapped / math.max(1, result.chapters.length)).clamp(0.0, 1.0),
        );
        note = mapped == progress.chapterIndex
            ? '阅读位置已按偏移映射到新目录'
            : '阅读位置已按章节比例重新定位到第 ${mapped + 1} 章';
      }
      // 章节、进度、计数在同一事务写入，失败整体回滚。
      await ref.read(bookRepositoryProvider).applyReparse(
        bookId: book.id,
        chapters: result.chapters
            .map((ParsedChapter c) => Chapter.fromParsed(book.id, c))
            .toList(),
        progress: remapped,
        bookPatch: <String, Object?>{
          'chapterCount': result.chapters.length,
          'totalChars': result.totalChars,
          'encoding': result.encoding.id,
          'parseWarning':
              result.warnings.isEmpty ? null : result.warnings.join('；'),
          'parsedAt': DateTime.now().millisecondsSinceEpoch,
        },
      );
      ref.invalidate(bookProvider(book.id));
      ref.invalidate(bookChaptersProvider(book.id));
      invalidateBookData(ref);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            '解析完成：${result.chapters.length} 章'
            '${result.usedFallback ? '（未识别到章节，已按字数切分）' : ''}'
            '${note == null ? '' : ' · $note'}',
          ),
        ),
      );
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('重新解析失败：$e')));
    } finally {
      if (mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    }
  }

  int _mapProgress(
    ReadingProgress progress,
    List<ParsedChapter> chapters,
    int oldChapterCount,
  ) {
    if (chapters.isEmpty) return 0;
    final String? title = progress.chapterTitle;
    if (title != null && title.isNotEmpty) {
      final int exact =
          chapters.indexWhere((ParsedChapter c) => c.title == title);
      if (exact >= 0) {
        return exact;
      }
    }
    final double ratio =
        (progress.chapterIndex / math.max(1, oldChapterCount)).clamp(0.0, 1.0);
    return (chapters.length * ratio).floor().clamp(0, chapters.length - 1);
  }

  // ---- chapter management ------------------------------------------------

  Future<void> _manageChapters(Book book) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (BuildContext context) => Consumer(
        builder: (BuildContext context, WidgetRef ref, Widget? child) {
          final List<Chapter> chapters =
              ref.watch(bookChaptersProvider(book.id)).valueOrNull ??
                  const <Chapter>[];
          return SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.75,
            child: Column(
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.all(Space.l),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Text('章节管理（${chapters.length}）',
                            style: context.texts.titleMedium),
                      ),
                      Text(
                        '长按可重命名或合并',
                        style: context.texts.labelSmall?.copyWith(
                          color: context.colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: chapters.length,
                    itemBuilder: (BuildContext context, int i) {
                      final Chapter chapter = chapters[i];
                      return ListTile(
                        dense: true,
                        title: Text(
                          chapter.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.texts.bodyMedium,
                        ),
                        subtitle: Text(
                          '${chapter.charCount} 字${chapter.isEmpty ? ' · 空章' : ''}',
                          style: context.texts.labelSmall?.copyWith(
                            color: context.colors.onSurfaceVariant,
                          ),
                        ),
                        onTap: () => _chapterActions(book, chapter),
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _chapterActions(Book book, Chapter chapter) async {
    final String? action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (BuildContext context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ListTile(
              leading: const Icon(Icons.drive_file_rename_outline_rounded),
              title: const Text('重命名章节'),
              onTap: () => Navigator.of(context).pop('rename'),
            ),
            if (chapter.index > 0)
              ListTile(
                leading: const Icon(Icons.merge_type_rounded),
                title: const Text('合并到上一章'),
                onTap: () => Navigator.of(context).pop('merge'),
              ),
            ListTile(
              leading: Icon(Icons.delete_outline_rounded,
                  color: context.colors.error),
              title:
                  Text('删除本章', style: TextStyle(color: context.colors.error)),
              onTap: () => Navigator.of(context).pop('delete'),
            ),
          ],
        ),
      ),
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'rename':
        final TextEditingController controller =
            TextEditingController(text: chapter.title);
        final bool? ok = await showDialog<bool>(
          context: context,
          builder: (BuildContext context) => AlertDialog(
            title: const Text('重命名章节'),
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
          await ref
              .read(chapterRepositoryProvider)
              .rename(chapter.id, controller.text.trim());
          ref.invalidate(bookChaptersProvider(book.id));
        }
      case 'merge':
        await ref
            .read(chapterRepositoryProvider)
            .mergeIntoPrevious(book.id, chapter.index);
        ref.invalidate(bookChaptersProvider(book.id));
      case 'delete':
        await ref
            .read(chapterRepositoryProvider)
            .delete(book.id, chapter.index);
        ref.invalidate(bookChaptersProvider(book.id));
    }
  }
}

class _ReparseOptions {
  const _ReparseOptions(this.encoding, this.pattern, this.flags);
  final TextEncoding? encoding;
  final String? pattern;
  final List<String> flags;
}

class _BusyDialog extends StatelessWidget {
  const _BusyDialog({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      content: Row(
        children: <Widget>[
          const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: Space.l),
          Expanded(child: Text(message)),
        ],
      ),
    );
  }
}

class _ReparseDialog extends StatefulWidget {
  const _ReparseDialog({required this.path, required this.initialEncoding});

  final String path;
  final TextEncoding initialEncoding;

  @override
  State<_ReparseDialog> createState() => _ReparseDialogState();
}

class _ReparseDialogState extends State<_ReparseDialog> {
  late TextEncoding _encoding = widget.initialEncoding;
  final TextEditingController _pattern = TextEditingController();
  bool _ignoreCase = true;
  List<String> _preview = <String>[];
  int _matchCount = 0;
  String? _error;
  bool _loading = false;
  // 正则每敲一个字符就全量重扫 256KB 文本太奢侈：300ms 防抖批量执行。
  final Debouncer _previewDebounce =
      Debouncer(duration: const Duration(milliseconds: 300));
  // 用代次拦截乱序返回的预览结果。
  int _previewGeneration = 0;

  @override
  void initState() {
    super.initState();
    _runPreview();
  }

  @override
  void dispose() {
    _pattern.dispose();
    _previewDebounce.dispose();
    super.dispose();
  }

  Future<void> _runPreview() async {
    final int generation = ++_previewGeneration;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final File file = File(widget.path);
      final RandomAccessFile raf = await file.open(mode: FileMode.read);
      final int length = await raf.length();
      final int readLength = math.min(length, 262144);
      final Uint8List bytes = await raf.read(readLength);
      await raf.close();
      final String text = EncodingDetector.decodeFragment(bytes, _encoding);
      final ChapterRule rule = ChapterRule(
        customPattern:
            _pattern.text.trim().isEmpty ? null : _pattern.text.trim(),
        customFlags: _ignoreCase ? const <String>['i'] : const <String>[],
      );
      final List<String> hits = <String>[];
      int count = 0;
      for (final String line in text.split(RegExp(r'\r\n|\r|\n'))) {
        final ChapterLineMatch? match = rule.match(line);
        if (match == null) continue;
        count++;
        if (hits.length < 12)
          hits.add(
              '${match.kind == ChapterLineKind.volume ? '卷' : '章'} · ${match.title}');
      }
      if (!mounted || generation != _previewGeneration) return;
      setState(() {
        _preview = hits;
        _matchCount = count;
        _loading = false;
        _error = rule.isCustomInvalid ? '正则表达式无效' : null;
      });
    } catch (e) {
      if (!mounted || generation != _previewGeneration) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('重新解析'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              DropdownButtonFormField<TextEncoding>(
                value: _encoding,
                decoration: const InputDecoration(labelText: '文件编码'),
                items: TextEncoding.values
                    .map((TextEncoding e) => DropdownMenuItem<TextEncoding>(
                        value: e, child: Text(e.label)))
                    .toList(),
                onChanged: (TextEncoding? v) {
                  setState(() => _encoding = v ?? _encoding);
                  _runPreview();
                },
              ),
              const SizedBox(height: Space.m),
              TextField(
                controller: _pattern,
                decoration: const InputDecoration(
                  labelText: '自定义章节正则（可选）',
                  hintText: r'^第\s*(\d+)\s*章\s*(.*)$',
                  helperText: '留空则使用内置规则；第一个捕获组作为章节名',
                ),
                onChanged: (_) => _previewDebounce.run(_runPreview),
              ),
              Row(
                children: <Widget>[
                  Checkbox(
                    value: _ignoreCase,
                    onChanged: (bool? v) {
                      setState(() => _ignoreCase = v ?? true);
                      _runPreview();
                    },
                  ),
                  const Text('忽略大小写'),
                  const Spacer(),
                  if (_loading)
                    const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 1.6)),
                ],
              ),
              const SizedBox(height: Space.s),
              Text(
                _error ?? '预览：前 256KB 命中 $_matchCount 处',
                style: context.texts.labelSmall?.copyWith(
                  color: _error == null
                      ? context.colors.onSurfaceVariant
                      : context.colors.error,
                ),
              ),
              const SizedBox(height: Space.s),
              Container(
                constraints: const BoxConstraints(maxHeight: 190),
                decoration: BoxDecoration(
                  color:
                      context.colors.surfaceContainerHighest.withOpacity(0.4),
                  borderRadius: BorderRadius.circular(Radii.s),
                ),
                child: _preview.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(Space.m),
                        child: Text(
                          '没有命中任何章节',
                          style: context.texts.labelSmall?.copyWith(
                            color: context.colors.onSurfaceVariant,
                          ),
                        ),
                      )
                    : ListView.builder(
                        shrinkWrap: true,
                        padding: const EdgeInsets.all(Space.s),
                        itemCount: _preview.length,
                        itemBuilder: (BuildContext context, int i) => Padding(
                          padding: const EdgeInsets.symmetric(
                              vertical: 2, horizontal: Space.xs),
                          child: Text(_preview[i],
                              style: context.texts.labelSmall),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消')),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(
            _ReparseOptions(
              _encoding,
              _pattern.text.trim().isEmpty ? null : _pattern.text.trim(),
              _ignoreCase ? const <String>['i'] : const <String>[],
            ),
          ),
          child: const Text('开始解析'),
        ),
      ],
    );
  }
}
