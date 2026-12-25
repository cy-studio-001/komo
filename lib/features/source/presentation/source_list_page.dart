import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/storage/repositories/providers.dart';
import '../../../core/storage/repositories/source_repository.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/models/book_source.dart';
import '../../../shared/widgets/hover_glow.dart';
import '../../../shared/widgets/panel_surface.dart';
import '../../../shared/widgets/states.dart';
import '../data/source_import_service.dart';
import '../../library/presentation/library_page.dart';

class SourceListPage extends ConsumerStatefulWidget {
  const SourceListPage({super.key});

  @override
  ConsumerState<SourceListPage> createState() => _SourceListPageState();
}

class _SourceListPageState extends ConsumerState<SourceListPage> {
  String _group = '全部';
  String _query = '';
  final Set<String> _selected = <String>{};

  @override
  Widget build(BuildContext context) {
    final AsyncValue<List<KomoBookSource>> async =
        ref.watch(allSourcesProvider);
    final List<KomoBookSource> all =
        async.valueOrNull ?? const <KomoBookSource>[];
    final List<String> groups = <String>[
      '全部',
      ...all.map((KomoBookSource s) => s.group).toSet()
    ];
    final List<KomoBookSource> filtered = all.where((KomoBookSource s) {
      final bool groupOk = _group == '全部' || s.group == _group;
      final String q = _query.toLowerCase();
      final bool queryOk = q.isEmpty ||
          s.name.toLowerCase().contains(q) ||
          (s.comment ?? '').toLowerCase().contains(q);
      return groupOk && queryOk;
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('书源管理'),
        actions: <Widget>[
          IconButton(
            tooltip: '搜索书籍',
            onPressed: () => context.push('/sources/search'),
            icon: const Icon(Icons.search_rounded),
          ),
          PopupMenuButton<String>(
            tooltip: '导入 / 导出',
            icon: const Icon(Icons.add_rounded),
            onSelected: _onMenu,
            itemBuilder: (BuildContext context) =>
                const <PopupMenuEntry<String>>[
              PopupMenuItem<String>(value: 'file', child: Text('从文件导入 JSON')),
              PopupMenuItem<String>(value: 'clipboard', child: Text('从剪贴板导入')),
              PopupMenuItem<String>(value: 'url', child: Text('从 URL 导入')),
              PopupMenuItem<String>(value: 'repo', child: Text('从书源仓库导入')),
              PopupMenuDivider(),
              PopupMenuItem<String>(value: 'export', child: Text('导出全部书源')),
              PopupMenuItem<String>(value: 'select', child: Text('批量管理')),
            ],
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          if (_selected.isNotEmpty) _selectionBar(),
          Padding(
            padding:
                const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.s),
            child: TextField(
              decoration: const InputDecoration(
                hintText: '搜索书源名称或注释',
                prefixIcon: Icon(Icons.search_rounded, size: 18),
              ),
              onChanged: (String v) => setState(() => _query = v.trim()),
            ),
          ),
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: Space.l),
              children: <Widget>[
                for (final String group in groups)
                  Padding(
                    padding: const EdgeInsets.only(right: Space.s),
                    child: ChoiceChip(
                      label: Text(group),
                      selected: _group == group,
                      onSelected: (_) => setState(() => _group = group),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: async.isLoading && all.isEmpty
                ? const Center(
                    child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2)),
                  )
                : filtered.isEmpty
                    ? EmptyState(
                        icon: Icons.hub_outlined,
                        title: all.isEmpty ? '还没有书源' : '没有匹配的书源',
                        message: all.isEmpty
                            ? '支持导入单个 JSON、剪贴板文本、URL 与 repository.json 索引。'
                            : null,
                        actionLabel: all.isEmpty ? '导入书源' : null,
                        onAction: all.isEmpty ? () => _importFile() : null,
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(
                            Space.l, Space.s, Space.l, Space.xxl),
                        itemCount: filtered.length,
                        separatorBuilder: (_, __) =>
                            const SizedBox(height: Space.s),
                        itemBuilder: (BuildContext context, int i) =>
                            _sourceCard(filtered[i]),
                      ),
          ),
        ],
      ),
    );
  }

  Widget _selectionBar() {
    return Container(
      color: context.colors.primary.withOpacity(0.06),
      padding:
          const EdgeInsets.symmetric(horizontal: Space.l, vertical: Space.s),
      child: Row(
        children: <Widget>[
          Text('已选择 ${_selected.length} 个', style: context.texts.bodySmall),
          const Spacer(),
          TextButton(
            onPressed: () => _bulkEnable(true),
            child: const Text('启用'),
          ),
          TextButton(
            onPressed: () => _bulkEnable(false),
            child: const Text('禁用'),
          ),
          TextButton(
            onPressed: _bulkDelete,
            style: TextButton.styleFrom(foregroundColor: context.colors.error),
            child: const Text('删除'),
          ),
          IconButton(
            onPressed: () => setState(_selected.clear),
            icon: const Icon(Icons.close_rounded, size: 18),
          ),
        ],
      ),
    );
  }

  Widget _sourceCard(KomoBookSource source) {
    final bool selected = _selected.contains(source.url);
    return HoverGlow(
      radius: context.extras.surfaceRadius,
      child: GestureDetector(
        onTap: () {
          if (_selected.isNotEmpty) {
            setState(() {
              if (!_selected.remove(source.url)) _selected.add(source.url);
            });
            return;
          }
          context
              .push('/sources/detail?url=${Uri.encodeComponent(source.url)}');
        },
        onLongPress: () => setState(() => _selected.add(source.url)),
        onSecondaryTapUp: (_) => context
            .push('/sources/detail?url=${Uri.encodeComponent(source.url)}'),
        child: PanelSurface(
          padding: const EdgeInsets.all(Space.m),
          borderRadius: BorderRadius.circular(context.extras.surfaceRadius),
          child: Row(
            children: <Widget>[
              Semantics(
                label: _statusLabel(source.status),
                child: Container(
                  width: Space.s,
                  height: Space.s,
                  margin: const EdgeInsets.only(right: Space.m),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _statusColor(source.status),
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            source.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.texts.titleSmall,
                          ),
                        ),
                        if (source.status == SourceStatus.limited)
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: Space.s, vertical: 1),
                            decoration: BoxDecoration(
                              color: context.colors.primary.withOpacity(0.1),
                              borderRadius: BorderRadius.circular(Radii.pill),
                            ),
                            child: Text(
                              '受限',
                              style: context.texts.labelSmall?.copyWith(
                                color: context.colors.primary,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${source.group} · ${source.status.label}'
                      '${source.respondTime > 0 ? ' · ${source.respondTime}ms' : ''}',
                      style: context.texts.labelSmall?.copyWith(
                        color: context.colors.onSurfaceVariant,
                      ),
                    ),
                    if ((source.lastError ?? '').isNotEmpty)
                      Text(
                        source.lastError!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.texts.labelSmall?.copyWith(
                          color: context.colors.error,
                        ),
                      ),
                  ],
                ),
              ),
              if (_selected.isNotEmpty)
                Icon(
                  selected
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked_rounded,
                  size: 18,
                  color: selected
                      ? context.colors.primary
                      : context.colors.onSurfaceVariant,
                )
              else
                Switch(
                  value: source.enabled,
                  onChanged: (bool v) async {
                    await ref
                        .read(sourceRepositoryProvider)
                        .setEnabled(source.url, v);
                    ref.invalidate(allSourcesProvider);
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Color _statusColor(SourceStatus status) {
    switch (status) {
      case SourceStatus.available:
        return BrandColor.success;
      case SourceStatus.limited:
        return BrandColor.warning;
      case SourceStatus.broken:
        return context.colors.error;
      case SourceStatus.disabled:
        return context.colors.onSurfaceVariant.withOpacity(0.4);
      case SourceStatus.unchecked:
        return context.colors.primary;
    }
  }

  String _statusLabel(SourceStatus status) {
    switch (status) {
      case SourceStatus.available:
        return '可用';
      case SourceStatus.limited:
        return '兼容受限';
      case SourceStatus.broken:
        return '失效';
      case SourceStatus.disabled:
        return '已禁用';
      case SourceStatus.unchecked:
        return '未校验';
    }
  }

  Future<void> _bulkEnable(bool enabled) async {
    await ref
        .read(sourceRepositoryProvider)
        .setEnabledMany(_selected.toList(), enabled);
    setState(_selected.clear);
    ref.invalidate(allSourcesProvider);
  }

  Future<void> _bulkDelete() async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text('删除 ${_selected.length} 个书源'),
        content: const Text('已加入书架的书籍仍然保留，但可能无法继续加载新章节。'),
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
    if (ok != true) return;
    final int count = _selected.length;
    await ref.read(sourceRepositoryProvider).deleteMany(_selected.toList());
    if (!mounted) return;
    setState(_selected.clear);
    ref.invalidate(allSourcesProvider);
    _snack('已删除 $count 个书源');
  }

  Future<void> _onMenu(String value) async {
    switch (value) {
      case 'file':
        await _importFile();
      case 'clipboard':
        await _importClipboard();
      case 'url':
        await _importUrl();
      case 'repo':
        await _importRepository();
      case 'export':
        await _export();
      case 'select':
        final List<KomoBookSource> all =
            ref.read(allSourcesProvider).valueOrNull ??
                const <KomoBookSource>[];
        final List<KomoBookSource> visible = _group == '全部'
            ? all
            : all.where((KomoBookSource s) => s.group == _group).toList();
        if (visible.isNotEmpty) {
          setState(() {
            _selected
              ..clear()
              ..addAll(visible.map((KomoBookSource s) => s.url));
          });
        }
    }
  }

  Future<void> _importFile() async {
    final FilePickerResult? result = await FilePicker.platform.pickFiles(
      dialogTitle: '选择书源 JSON',
      type: FileType.custom,
      allowedExtensions: <String>['json', 'txt'],
    );
    final String? path = result?.files.single.path;
    if (path == null) return;
    await _runImport(
        () => ref.read(sourceImportServiceProvider).importFile(path));
  }

  Future<void> _importClipboard() async {
    final ClipboardData? data = await Clipboard.getData(Clipboard.kTextPlain);
    final String text = data?.text ?? '';
    if (text.trim().isEmpty) {
      _snack('剪贴板没有文本');
      return;
    }
    await _runImport(
        () => ref.read(sourceImportServiceProvider).importText(text));
  }

  Future<String?> _promptForUrl(
      String title, String hint, String confirmLabel) async {
    final TextEditingController controller = TextEditingController();
    final String? url = await showDialog<String>(
      context: context,
      builder: (BuildContext context) => _UrlPromptDialog(
        title: title,
        hint: hint,
        confirmLabel: confirmLabel,
        controller: controller,
      ),
    );
    return url;
  }

  Future<void> _importUrl() async {
    final String? url = await _promptForUrl(
        '从 URL 导入', 'https://example.com/source.json', '导入');
    if (url == null) return;
    await _runImport(
        () => ref.read(sourceImportServiceProvider).importUrl(url));
  }

  Future<void> _importRepository() async {
    final String? url =
        await _promptForUrl('从书源仓库导入', 'repository.json 地址', '拉取');
    if (url == null || !mounted) return;

    List<RepositoryEntry> entries;
    try {
      entries =
          await ref.read(sourceImportServiceProvider).fetchRepository(url);
    } catch (e) {
      _snack('拉取仓库失败：$e');
      return;
    }
    if (!mounted) return;
    final Set<String> picked = <String>{};
    final List<RepositoryEntry>? selected =
        await showDialog<List<RepositoryEntry>>(
      context: context,
      builder: (BuildContext context) => StatefulBuilder(
        builder: (BuildContext context, StateSetter setState) => AlertDialog(
          title: Text('仓库书源（${entries.length}）'),
          content: SizedBox(
            width: 460,
            height: 380,
            child: ListView.builder(
              itemCount: entries.length,
              itemBuilder: (BuildContext context, int i) {
                final RepositoryEntry entry = entries[i];
                return CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: picked.contains(entry.url),
                  title: Text(entry.name),
                  subtitle: Text(
                    '${entry.group} · ${entry.description}'.trim(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onChanged: (bool? v) => setState(() {
                    if (v ?? false) {
                      picked.add(entry.url);
                    } else {
                      picked.remove(entry.url);
                    }
                  }),
                );
              },
            ),
          ),
          actions: <Widget>[
            TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('取消')),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(
                entries
                    .where((RepositoryEntry e) => picked.contains(e.url))
                    .toList(),
              ),
              child: Text('导入 ${picked.length} 个'),
            ),
          ],
        ),
      ),
    );
    if (selected == null || selected.isEmpty) return;
    final ValueNotifier<(int, int)> progress =
        ValueNotifier<(int, int)>((0, selected.length));
    await _runImport(
      () => ref.read(sourceImportServiceProvider).importRepositoryEntries(
            selected,
            overwrite: false,
            onProgress: (int done, int total) => progress.value = (done, total),
          ),
      progress: progress,
    );
    progress.dispose();
  }

  Future<void> _export() async {
    final List<KomoBookSource> all =
        ref.read(allSourcesProvider).valueOrNull ?? const <KomoBookSource>[];
    final List<KomoBookSource> targets = _selected.isEmpty
        ? all
        : all.where((KomoBookSource s) => _selected.contains(s.url)).toList();
    if (targets.isEmpty) {
      _snack('没有可导出的书源');
      return;
    }
    final String json = await ref
        .read(sourceImportServiceProvider)
        .exportAll(onlyUrls: targets.map((KomoBookSource s) => s.url).toList());
    // 导出必须用 UTF-8 字节，避免中文被截断。
    final Uint8List bytes = utf8.encode(json);
    final String? path = await FilePicker.platform.saveFile(
      dialogTitle: _selected.isEmpty ? '导出全部书源' : '导出所选 ${targets.length} 个书源',
      fileName: 'komo-sources.json',
      bytes: bytes,
    );
    if (path == null) return;
    _snack('已导出 ${targets.length} 个书源到 $path');
  }

  Future<void> _runImport(
    Future<SourceImportSummary> Function() action, {
    ValueNotifier<(int, int)>? progress,
  }) async {
    final bool withProgress = progress != null;
    if (withProgress) {
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (BuildContext context) =>
            _ImportProgressDialog(progress: progress),
      );
    }
    try {
      final SourceImportSummary summary = await action();
      ref.invalidate(allSourcesProvider);
      if (withProgress && mounted) Navigator.of(context).pop();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (BuildContext context) => AlertDialog(
          title: const Text('导入结果'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(summary.describe()),
              if (summary.invalid.isNotEmpty) ...<Widget>[
                const SizedBox(height: Space.m),
                for (final MapEntry<KomoBookSource, List<String>> entry
                    in summary.invalid.take(8))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(
                      '· ${entry.key.name.isEmpty ? entry.key.url : entry.key.name}：${entry.value.join('；')}',
                      style: context.texts.labelSmall,
                    ),
                  ),
                if (summary.invalid.length > 8)
                  Text(
                    '…等共 ${summary.invalid.length} 条无效',
                    style: context.texts.labelSmall?.copyWith(
                      color: context.colors.onSurfaceVariant,
                    ),
                  ),
              ],
            ],
          ),
          actions: <Widget>[
            FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('好')),
          ],
        ),
      );
    } catch (e) {
      if (withProgress && mounted) Navigator.of(context).pop();
      _snack('导入失败：$e');
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }
}

class _UrlPromptDialog extends StatefulWidget {
  const _UrlPromptDialog({
    required this.title,
    required this.hint,
    required this.confirmLabel,
    required this.controller,
  });

  final String title;
  final String hint;
  final String confirmLabel;
  final TextEditingController controller;

  @override
  State<_UrlPromptDialog> createState() => _UrlPromptDialogState();
}

class _UrlPromptDialogState extends State<_UrlPromptDialog> {
  String? _error;

  @override
  void dispose() {
    widget.controller.dispose();
    super.dispose();
  }

  void _submit() {
    final String url = widget.controller.text.trim();
    if (url.isEmpty) {
      setState(() => _error = '请输入地址');
      return;
    }
    final Uri? uri = Uri.tryParse(url);
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      setState(() => _error = '需要 http/https 开头的完整地址');
      return;
    }
    Navigator.of(context).pop(url);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: widget.controller,
        autofocus: true,
        keyboardType: TextInputType.url,
        decoration: InputDecoration(
          hintText: widget.hint,
          errorText: _error,
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: <Widget>[
        TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消')),
        FilledButton(onPressed: _submit, child: Text(widget.confirmLabel)),
      ],
    );
  }
}

class _ImportProgressDialog extends StatelessWidget {
  const _ImportProgressDialog({required this.progress});

  final ValueNotifier<(int, int)> progress;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      content: Row(
        children: <Widget>[
          const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: Space.l),
          ValueListenableBuilder<(int, int)>(
            valueListenable: progress,
            builder: (BuildContext context, (int, int) value, Widget? _) {
              final int done = value.$1;
              final int total = value.$2;
              return Text('正在拉取书源 $done / $total…');
            },
          ),
        ],
      ),
    );
  }
}
