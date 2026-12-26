import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/repositories/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/logger.dart';
import '../../../shared/models/book.dart';
import '../../../shared/models/chapter.dart';
import '../../settings/domain/app_settings.dart';
import '../../settings/presentation/settings_controller.dart';
import '../data/book_cache_service.dart';

/// 阅读器菜单「缓存章节」：选择缓存范围（预设或自定义数量）后批量缓存。
Future<void> showReaderCacheSheet(
  BuildContext context, {
  required Book book,
  required List<Chapter> chapters,
  required int currentIndex,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    isDismissible: false,
    enableDrag: false,
    builder: (BuildContext context) => _ReaderCacheSheet(
      book: book,
      chapters: chapters,
      currentIndex: currentIndex,
    ),
  );
}

enum _CacheSheetPhase { loading, selecting, running, done }

enum _CachePreset { current, next50, next200, all, custom }

class _ReaderCacheSheet extends ConsumerStatefulWidget {
  const _ReaderCacheSheet({
    required this.book,
    required this.chapters,
    required this.currentIndex,
  });

  final Book book;
  final List<Chapter> chapters;
  final int currentIndex;

  @override
  ConsumerState<_ReaderCacheSheet> createState() => _ReaderCacheSheetState();
}

class _ReaderCacheSheetState extends ConsumerState<_ReaderCacheSheet> {
  final ScrollController _scroll = ScrollController();
  final Set<int> _selected = <int>{};

  _CacheSheetPhase _phase = _CacheSheetPhase.loading;
  _CachePreset? _preset;
  int? _customCount;
  bool _cancelRequested = false;
  int _eligibleCount = 0;
  int _cachedCount = 0;
  List<Chapter> _available = const <Chapter>[];
  BookCacheProgress? _progress;
  BookCacheResult? _result;
  String? _error;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    try {
      final Set<int> cached =
          await ref.read(chapterCacheRepositoryProvider).cachedIndices(
                widget.book.id,
              );
      if (!mounted) return;
      final List<Chapter> eligible =
          widget.chapters.where((Chapter c) => !c.isEmpty).toList();
      final List<Chapter> available =
          eligible.where((Chapter c) => !cached.contains(c.index)).toList();
      setState(() {
        _eligibleCount = eligible.length;
        _cachedCount =
            eligible.where((Chapter c) => cached.contains(c.index)).length;
        _available = available;
        _phase = _CacheSheetPhase.selecting;
        if (available.any((Chapter c) => c.index == widget.currentIndex)) {
          _selected.add(widget.currentIndex);
          _preset = _CachePreset.current;
        }
      });
      final int currentPos =
          available.indexWhere((Chapter c) => c.index >= widget.currentIndex);
      if (currentPos > 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_scroll.hasClients) return;
          final double target = ((currentPos - 1) * 56.0)
              .clamp(0.0, _scroll.position.maxScrollExtent)
              .toDouble();
          _scroll.jumpTo(target);
        });
      }
    } catch (e) {
      log.e('reader', '读取章节缓存状态失败', detail: '$e');
      if (!mounted) return;
      setState(() {
        _error = '读取缓存状态失败，请稍后重试';
        _phase = _CacheSheetPhase.done;
      });
    }
  }

  void _applyPreset(_CachePreset preset) {
    if (_available.isEmpty) return;
    setState(() {
      _notice = null;
      _preset = preset;
      if (preset == _CachePreset.custom) return;
      final int current = widget.currentIndex;
      _selected.clear();
      for (final Chapter chapter in _available) {
        final int index = chapter.index;
        final bool picked = switch (preset) {
          _CachePreset.current => index == current,
          _CachePreset.next50 => index > current && index <= current + 50,
          _CachePreset.next200 => index > current && index <= current + 200,
          _CachePreset.all => true,
          _CachePreset.custom => false,
        };
        if (picked) _selected.add(index);
      }
    });
  }

  List<Chapter> _customPool() {
    final List<Chapter> fromCurrent = _available
        .where((Chapter c) => c.index >= widget.currentIndex)
        .toList();
    return fromCurrent.isEmpty ? _available : fromCurrent;
  }

  Future<void> _promptCustomCount() async {
    final List<Chapter> pool = _customPool();
    if (pool.isEmpty) return;
    final int max = pool.length;
    String input = (_customCount ?? 20).clamp(1, max).toString();
    final int? count = await showDialog<int>(
      context: context,
      builder: (BuildContext dialogContext) {
        String? errorText;
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter setDialogState) {
            void submit() {
              final int? parsed = int.tryParse(input.trim());
              if (parsed == null || parsed <= 0) {
                setDialogState(() => errorText = '请输入大于 0 的整数');
                return;
              }
              Navigator.of(dialogContext).pop(parsed);
            }

            return AlertDialog(
              title: const Text('自定义缓存数量'),
              content: TextFormField(
                initialValue: input,
                autofocus: true,
                keyboardType: TextInputType.number,
                inputFormatters: <TextInputFormatter>[
                  FilteringTextInputFormatter.digitsOnly,
                ],
                decoration: InputDecoration(
                  labelText: '章节数量',
                  helperText: '从当前章起往后选，最多 $max 章',
                  suffixText: '章',
                  errorText: errorText,
                ),
                onChanged: (String value) {
                  input = value;
                  if (errorText != null) {
                    setDialogState(() => errorText = null);
                  }
                },
                onFieldSubmitted: (_) => submit(),
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: submit,
                  child: const Text('确定'),
                ),
              ],
            );
          },
        );
      },
    );
    if (!mounted || count == null) return;
    final int wanted = count.clamp(1, max);
    setState(() {
      _notice = null;
      _preset = _CachePreset.custom;
      _customCount = wanted;
      _selected.clear();
      for (final Chapter chapter in pool.take(wanted)) {
        _selected.add(chapter.index);
      }
    });
  }

  void _clearSelection() {
    setState(() {
      _selected.clear();
      _preset = null;
      _notice = null;
    });
  }

  Future<void> _startCache() async {
    final List<Chapter> chosen =
        _available.where((Chapter c) => _selected.contains(c.index)).toList();
    if (chosen.isEmpty) return;
    setState(() {
      _phase = _CacheSheetPhase.running;
      _cancelRequested = false;
      _progress = null;
      _result = null;
      _error = null;
    });
    try {
      final AppSettings settings = ref.read(settingsProvider);
      final BookCacheResult result = await ref
          .read(bookCacheServiceProvider)
          .cacheBook(
            widget.book,
            chosen,
            concurrency: settings.concurrency,
            requestInterval: Duration(milliseconds: settings.requestInterval),
            retryCount: settings.retryCount,
            cancelled: () => _cancelRequested,
            onProgress: (BookCacheProgress progress) {
              if (!mounted) return;
              setState(() => _progress = progress);
            },
          );
      if (!mounted) return;
      setState(() {
        _result = result;
        _phase = _CacheSheetPhase.done;
      });
    } catch (e) {
      log.e('reader', '缓存章节任务异常', detail: '$e');
      if (!mounted) return;
      setState(() {
        _error = '缓存失败，请稍后重试';
        _phase = _CacheSheetPhase.done;
      });
    }
  }

  void _cancel() {
    if (_phase != _CacheSheetPhase.running || _cancelRequested) return;
    setState(() => _cancelRequested = true);
  }

  @override
  Widget build(BuildContext context) {
    final bool running = _phase == _CacheSheetPhase.running;
    final String subtitle = switch (_phase) {
      _CacheSheetPhase.loading => '正在读取已缓存章节…',
      _CacheSheetPhase.selecting =>
        '已缓存 $_cachedCount / $_eligibleCount 章 · 仅显示未缓存章节',
      _CacheSheetPhase.running => '正在缓存所选章节',
      _CacheSheetPhase.done => '本次缓存任务已结束',
    };
    return PopScope(
      canPop: !running,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.72,
          child: Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(
                    Space.l, Space.m, Space.s, Space.s),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text('缓存章节', style: context.texts.titleMedium),
                          const SizedBox(height: 2),
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.texts.labelSmall?.copyWith(
                              color: context.colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭',
                      onPressed:
                          running ? null : () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(child: _body(context)),
              if (_phase == _CacheSheetPhase.selecting && _available.isNotEmpty)
                _footer(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    switch (_phase) {
      case _CacheSheetPhase.loading:
        return const Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        );
      case _CacheSheetPhase.selecting:
        if (_available.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(Space.xl),
              child: Text(
                _eligibleCount == 0 ? '这本书没有可缓存的章节' : '本书章节已全部缓存',
                textAlign: TextAlign.center,
                style: context.texts.bodyMedium?.copyWith(
                  color: context.colors.onSurfaceVariant,
                ),
              ),
            ),
          );
        }
        return Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  Space.l, Space.s, Space.l, Space.xs),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: Space.s,
                  runSpacing: Space.xs,
                  children: <Widget>[
                    _presetChip('本章', _CachePreset.current),
                    _presetChip('后50章', _CachePreset.next50),
                    _presetChip('后200章', _CachePreset.next200),
                    _presetChip('整本', _CachePreset.all),
                    _presetChip('自定义', _CachePreset.custom),
                  ],
                ),
              ),
            ),
            if (_notice != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                    Space.l, 0, Space.l, Space.xs),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _notice!,
                    style: context.texts.labelSmall?.copyWith(
                      color: context.colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            Expanded(
              child: ListView.builder(
                controller: _scroll,
                itemExtent: 56,
                itemCount: _available.length,
                itemBuilder: (BuildContext context, int i) {
                  final Chapter chapter = _available[i];
                  return CheckboxListTile(
                    value: _selected.contains(chapter.index),
                    onChanged: (bool? value) {
                      setState(() {
                        _preset = _CachePreset.custom;
                        if (value ?? false) {
                          _selected.add(chapter.index);
                        } else {
                          _selected.remove(chapter.index);
                        }
                      });
                    },
                    title: Text(
                      chapter.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.texts.bodyMedium,
                    ),
                    controlAffinity: ListTileControlAffinity.leading,
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: Space.s),
                  );
                },
              ),
            ),
          ],
        );
      case _CacheSheetPhase.running:
        final BookCacheProgress? progress = _progress;
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(Space.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  '已缓存 ${progress?.cached ?? 0} / ${progress?.total ?? _selected.length} 章',
                  style: context.texts.bodyMedium,
                ),
                const SizedBox(height: Space.m),
                ClipRRect(
                  borderRadius: BorderRadius.circular(Radii.pill),
                  child: LinearProgressIndicator(
                    value: progress?.fraction,
                    minHeight: 4,
                  ),
                ),
                const SizedBox(height: Space.m),
                Text(
                  (progress?.current ?? '').isEmpty
                      ? '准备中…'
                      : '正在缓存：${progress!.current}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: context.texts.bodySmall?.copyWith(
                    color: context.colors.onSurfaceVariant,
                  ),
                ),
                if ((progress?.failed ?? 0) > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: Space.xs),
                    child: Text(
                      '失败 ${progress!.failed} 章',
                      style: context.texts.labelSmall?.copyWith(
                        color: context.colors.error,
                      ),
                    ),
                  ),
                const SizedBox(height: Space.l),
                OutlinedButton(
                  onPressed: _cancelRequested ? null : _cancel,
                  child: Text(_cancelRequested ? '正在取消…' : '取消'),
                ),
              ],
            ),
          ),
        );
      case _CacheSheetPhase.done:
        final BookCacheResult? result = _result;
        final bool failedAll = _error != null;
        final bool cancelled = result?.cancelled == true;
        final String headline = failedAll
            ? '缓存失败'
            : cancelled
                ? '已取消缓存'
                : (result?.failed ?? 0) > 0
                    ? '缓存完成（部分失败）'
                    : '缓存完成';
        final String detail = failedAll
            ? _error!
            : cancelled
                ? '已缓存 ${result?.cached ?? 0} / ${result?.total ?? 0} 章'
                : (result?.failed ?? 0) > 0
                    ? '成功 ${result?.cached ?? 0} / ${result?.total ?? 0} 章，失败 ${result?.failed ?? 0} 章'
                    : '已缓存 ${result?.cached ?? 0} / ${result?.total ?? 0} 章';
        return Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(Space.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  failedAll
                      ? Icons.error_outline_rounded
                      : cancelled
                          ? Icons.cancel_outlined
                          : Icons.download_done_rounded,
                  size: 32,
                  color:
                      failedAll ? context.colors.error : context.colors.primary,
                ),
                const SizedBox(height: Space.m),
                Text(headline, style: context.texts.titleMedium),
                const SizedBox(height: Space.xs),
                Text(
                  detail,
                  textAlign: TextAlign.center,
                  style: context.texts.bodySmall?.copyWith(
                    color: context.colors.onSurfaceVariant,
                  ),
                ),
                if ((result?.lastError ?? '').isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: Space.xs),
                    child: Text(
                      result!.lastError!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: context.texts.labelSmall?.copyWith(
                        color: context.colors.error,
                      ),
                    ),
                  ),
                const SizedBox(height: Space.l),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('完成'),
                ),
              ],
            ),
          ),
        );
    }
  }

  Widget _presetChip(String label, _CachePreset preset) {
    return ChoiceChip(
      label: Text(label),
      selected: _preset == preset,
      showCheckmark: false,
      visualDensity: VisualDensity.compact,
      labelPadding: const EdgeInsets.symmetric(horizontal: Space.m),
      onSelected: (_) {
        if (preset == _CachePreset.custom) {
          _promptCustomCount();
          return;
        }
        if (preset == _CachePreset.current &&
            !_available.any(
                (Chapter c) => c.index == widget.currentIndex)) {
          setState(() => _notice = '当前章已缓存');
          return;
        }
        _applyPreset(preset);
      },
    );
  }

  Widget _footer(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.m),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              '已选 ${_selected.length} 章',
              style: context.texts.bodySmall?.copyWith(
                color: context.colors.onSurfaceVariant,
              ),
            ),
          ),
          if (_selected.isNotEmpty)
            TextButton(
              onPressed: _clearSelection,
              child: const Text('清空'),
            ),
          FilledButton.icon(
            onPressed: _selected.isEmpty ? null : _startCache,
            icon: const Icon(Icons.download_rounded, size: 18),
            label: const Text('开始缓存'),
          ),
        ],
      ),
    );
  }
}
