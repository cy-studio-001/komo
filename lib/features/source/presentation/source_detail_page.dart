import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/repositories/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/errors.dart';
import '../../../core/utils/logger.dart';
import '../../../core/utils/url_guard.dart';
import '../../../shared/models/book_source.dart';
import '../../../shared/widgets/settings_section.dart';
import '../../../shared/widgets/states.dart';
import '../../library/presentation/library_page.dart';
import '../data/source_service.dart';

final FutureProviderFamily<KomoBookSource?, String> bookSourceProvider =
    FutureProvider.family<KomoBookSource?, String>((Ref ref, String url) {
  return ref.watch(sourceRepositoryProvider).byUrl(url);
});

class SourceDetailPage extends ConsumerStatefulWidget {
  const SourceDetailPage({super.key, required this.sourceUrl});

  final String sourceUrl;

  @override
  ConsumerState<SourceDetailPage> createState() => _SourceDetailPageState();
}

class _SourceDetailPageState extends ConsumerState<SourceDetailPage> {
  final TextEditingController _keyword = TextEditingController(text: '我的');
  bool _running = false;
  final List<String> _steps = <String>[];
  List<SourceBook> _results = const <SourceBook>[];
  final List<MapEntry<String, String>> _fields = <MapEntry<String, String>>[];
  final List<String> _tocSample = <String>[];
  String? _contentSample;
  String? _error;

  @override
  void dispose() {
    _keyword.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!UrlGuard.isAllowed(widget.sourceUrl)) {
      return Scaffold(
        appBar: AppBar(title: const Text('书源详情')),
        body: const Center(child: Text(UrlGuard.rejectMessage)),
      );
    }
    final AsyncValue<KomoBookSource?> async =
        ref.watch(bookSourceProvider(widget.sourceUrl));
    final KomoBookSource? source = async.valueOrNull;

    return Scaffold(
      appBar: AppBar(
        title: Text(source?.name ?? '书源详情'),
        actions: <Widget>[
          if (source != null) ...<Widget>[
            IconButton(
              tooltip: '编辑',
              onPressed: () => _edit(source),
              icon: const Icon(Icons.edit_outlined),
            ),
            IconButton(
              tooltip: '删除',
              onPressed: () => _delete(source),
              icon: const Icon(Icons.delete_outline_rounded),
            ),
          ],
        ],
      ),
      body: source == null
          ? Center(
              child: async.isLoading
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('书源不存在'),
            )
          : ListView(
              padding: const EdgeInsets.only(bottom: Space.xxl),
              children: <Widget>[
                Padding(
                  padding:
                      const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, 0),
                  child: InlineError(
                    message: '兼容受限说明',
                    detail: source.status == SourceStatus.limited
                        ? '该书源使用了部分未实现的语法${source.limitedFeatures.isEmpty ? '' : '：${source.limitedFeatures.join('、')}'}，相应字段可能为空。'
                        : 'XPath 规则不受支持，遇到时会返回明确错误而不是空白。',
                    compact: true,
                  ),
                ),
                SettingsSection(
                  title: '基础信息',
                  children: <Widget>[
                    SettingsTile(
                        title: '名称',
                        trailing:
                            Text(source.name, style: context.texts.labelSmall)),
                    SettingsTile(
                        title: '分组',
                        trailing: Text(source.group,
                            style: context.texts.labelSmall)),
                    SettingsTile(
                      title: 'URL',
                      subtitle: source.url,
                      trailing: IconButton(
                        icon: const Icon(Icons.copy_rounded, size: 16),
                        onPressed: () =>
                            Clipboard.setData(ClipboardData(text: source.url)),
                      ),
                    ),
                    SettingsTile(
                      title: '状态',
                      trailing: Text(source.status.label,
                          style: context.texts.labelSmall),
                    ),
                    SettingsSwitchTile(
                      title: '启用',
                      value: source.enabled,
                      onChanged: (bool v) async {
                        await ref
                            .read(sourceRepositoryProvider)
                            .setEnabled(source.url, v);
                        ref.invalidate(bookSourceProvider(source.url));
                        ref.invalidate(allSourcesProvider);
                      },
                    ),
                    if ((source.comment ?? '').isNotEmpty)
                      SettingsTile(title: '注释', subtitle: source.comment),
                  ],
                ),
                SettingsSection(
                  title: '规则',
                  children: <Widget>[
                    _ruleTile('搜索 URL', source.searchUrl),
                    _ruleTile('书籍列表', source.search.bookList),
                    _ruleTile('书名', source.search.name),
                    _ruleTile('作者', source.search.author),
                    _ruleTile('详情页 URL', source.search.bookUrl),
                    _ruleTile('目录页 URL', source.bookInfo.tocUrl),
                    _ruleTile('章节列表', source.toc.list),
                    _ruleTile('章节名', source.toc.name),
                    _ruleTile('正文', source.content.content),
                    if ((source.content.replaceRegex ?? '').isNotEmpty)
                      _ruleTile('替换正则', source.content.replaceRegex),
                  ],
                ),
                SettingsSection(
                  title: '调试面板',
                  description: '逐步执行搜索 → 详情 → 目录 → 正文，任何一步失败都会给出规则名与 URL。',
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.all(Space.l),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: TextField(
                              controller: _keyword,
                              decoration: const InputDecoration(
                                labelText: '搜索关键词',
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: Space.s),
                          FilledButton(
                            onPressed:
                                _running ? null : () => _runDebug(source),
                            child: _running
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2),
                                  )
                                : const Text('运行'),
                          ),
                        ],
                      ),
                    ),
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                            Space.l, 0, Space.l, Space.s),
                        child: InlineError(
                          message: _error!,
                          detail: _steps.isEmpty ? null : _steps.join('\n'),
                          compact: true,
                        ),
                      ),
                    if (_steps.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                            Space.l, 0, Space.l, Space.s),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            for (final String step in _steps)
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 1),
                                child: Text(
                                  '· $step',
                                  style: context.texts.labelSmall?.copyWith(
                                    color: context.colors.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton(
                                onPressed: () => Clipboard.setData(
                                    ClipboardData(text: _steps.join('\n'))),
                                child: const Text('复制步骤'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (_results.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                            Space.l, 0, Space.l, Space.s),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text('命中 ${_results.length} 条，第一条字段解析：',
                                style: context.texts.labelSmall),
                            const SizedBox(height: Space.xs),
                            for (final MapEntry<String, String> field
                                in _fields)
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 1),
                                child: Text(
                                  '${field.key}: ${field.value}',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.texts.labelSmall?.copyWith(
                                    color: context.colors.onSurfaceVariant,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    if (_tocSample.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                            Space.l, 0, Space.l, Space.s),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text('目录前 3 章：', style: context.texts.labelSmall),
                            for (final String line in _tocSample)
                              Text(
                                line,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.texts.labelSmall,
                              ),
                          ],
                        ),
                      ),
                    if (_contentSample != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                            Space.l, 0, Space.l, Space.l),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text('正文前 200 字：', style: context.texts.labelSmall),
                            const SizedBox(height: Space.xs),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(Space.m),
                              decoration: BoxDecoration(
                                color: context.colors.surfaceContainerHighest
                                    .withOpacity(0.4),
                                borderRadius: BorderRadius.circular(Radii.s),
                              ),
                              child: SelectableText(
                                _contentSample!,
                                style: context.texts.labelSmall,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
            ),
    );
  }

  Widget _ruleTile(String label, String? rule) {
    return SettingsTile(
      title: label,
      subtitle: (rule ?? '').isEmpty ? '未配置' : rule,
      trailing: (rule ?? '').isEmpty
          ? null
          : IconButton(
              icon: const Icon(Icons.copy_rounded, size: 15),
              onPressed: () => Clipboard.setData(ClipboardData(text: rule!)),
            ),
    );
  }

  Future<void> _runDebug(KomoBookSource source) async {
    setState(() {
      _running = true;
      _steps.clear();
      _results = const <SourceBook>[];
      _fields.clear();
      _tocSample.clear();
      _contentSample = null;
      _error = null;
    });
    final SourceService service = ref.read(sourceServiceProvider);
    void onStep(String message) {
      if (mounted) setState(() => _steps.add(message));
    }

    try {
      final List<SourceBook> results = await service.search(
        source,
        _keyword.text.trim(),
        onStep: onStep,
      );
      if (results.isEmpty) {
        throw KomoException(
          '未搜索到结果',
          detail: '关键词「${_keyword.text.trim()}」没有匹配书籍，请检查搜索规则或更换关键词',
        );
      }
      final SourceBook first = results.first;
      if (!mounted) return;
      setState(() {
        _results = results;
        _fields
          ..add(MapEntry<String, String>('书名', first.title))
          ..add(MapEntry<String, String>('作者', first.author))
          ..add(MapEntry<String, String>('封面', first.coverUrl))
          ..add(MapEntry<String, String>('详情页', first.url))
          ..add(MapEntry<String, String>('最新章节', first.lastChapter));
      });

      final Map<String, String> info = await service.bookInfo(source, first);
      final String tocUrl =
          info['tocUrl']?.isNotEmpty == true ? info['tocUrl']! : first.url;
      final List<SourceChapter> toc = await service.toc(
        source,
        tocUrl,
        onStep: onStep,
      );
      if (!mounted) return;
      setState(() {
        _tocSample.addAll(
          toc.take(3).map((SourceChapter c) => '${c.title} → ${c.url}'),
        );
      });

      final SourceChapter sample = toc.firstWhere(
        (SourceChapter c) => !c.isVolume,
        orElse: () => toc.first,
      );
      final String content = await service.content(
        source,
        sample.url,
        chapterTitle: sample.title,
      );
      if (!mounted) return;
      setState(() {
        _contentSample =
            content.length > 200 ? content.substring(0, 200) : content;
        _steps.add('正文长度 ${content.length} 字');
        _steps.add('请求记录 ${service.http.records.length} 条');
      });
      await ref.read(sourceRepositoryProvider).updateStatus(
            source.url,
            SourceStatus.available,
            respondTime: service.http.records.isEmpty
                ? 0
                : service.http.records.first.elapsed.inMilliseconds,
          );
      ref.invalidate(bookSourceProvider(source.url));
      ref.invalidate(allSourcesProvider);
      log.i('source', '调试成功：${source.name}');
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e is RuleException ? e.pinpoint : '$e');
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  Future<void> _edit(KomoBookSource source) async {
    final TextEditingController name = TextEditingController(text: source.name);
    final TextEditingController group =
        TextEditingController(text: source.group);
    final TextEditingController searchUrl =
        TextEditingController(text: source.searchUrl ?? '');
    String? nameError;
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => StatefulBuilder(
        builder: (BuildContext context, StateSetter setDialogState) =>
            AlertDialog(
          title: const Text('编辑书源'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                TextField(
                  controller: name,
                  autofocus: true,
                  decoration: InputDecoration(
                    labelText: '名称',
                    errorText: nameError,
                  ),
                ),
                const SizedBox(height: Space.m),
                TextField(
                    controller: group,
                    decoration: const InputDecoration(labelText: '分组')),
                const SizedBox(height: Space.m),
                TextField(
                  controller: searchUrl,
                  decoration: const InputDecoration(
                    labelText: '搜索 URL',
                    hintText: 'https://site.com/search?q={{key}}',
                  ),
                ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('取消')),
            FilledButton(
              onPressed: () {
                if (name.text.trim().isEmpty) {
                  setDialogState(() => nameError = '名称不能为空');
                  return;
                }
                Navigator.of(context).pop(true);
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    final String trimmedName = name.text.trim();
    final String trimmedGroup = group.text.trim();
    final String trimmedSearchUrl = searchUrl.text.trim();
    name.dispose();
    group.dispose();
    searchUrl.dispose();
    if (ok != true || trimmedName.isEmpty) return;
    final KomoBookSource updated = source.copyWith(
      name: trimmedName,
      group: trimmedGroup.isEmpty ? '默认' : trimmedGroup,
      searchUrl: trimmedSearchUrl,
    );
    await ref.read(sourceRepositoryProvider).upsert(updated);
    if (!mounted) return;
    ref.invalidate(bookSourceProvider(source.url));
    ref.invalidate(allSourcesProvider);
  }

  Future<void> _delete(KomoBookSource source) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text('删除书源「${source.name}」'),
        content: const Text('书架上的书籍会保留，但可能无法继续加载新章节。'),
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
    await ref.read(sourceRepositoryProvider).delete(source.url);
    ref.invalidate(allSourcesProvider);
    if (mounted) Navigator.of(context).pop();
  }
}
