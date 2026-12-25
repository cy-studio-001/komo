import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/models/chapter.dart';
import '../../settings/domain/settings_keys.dart';
import '../../settings/presentation/settings_controller.dart';

/// 两级目录（卷 → 章），固定行高便于直接定位当前章。
class TocSheet extends ConsumerStatefulWidget {
  const TocSheet({
    super.key,
    required this.chapters,
    required this.currentIndex,
    required this.onSelect,
    required this.onClose,
  });

  final List<Chapter> chapters;
  final int currentIndex;
  final ValueChanged<int> onSelect;
  final VoidCallback onClose;

  @override
  ConsumerState<TocSheet> createState() => _TocSheetState();
}

const double _chapterRowHeight = 60;
const double _volumeRowHeight = 44;

class _TocRow {
  const _TocRow.volume(String this.volume)
      : chapter = null,
        height = _volumeRowHeight;

  const _TocRow.chapter(Chapter this.chapter)
      : volume = null,
        height = _chapterRowHeight;

  final String? volume;
  final Chapter? chapter;
  final double height;
}

class _TocSheetState extends ConsumerState<TocSheet> {
  // 桌面端键盘优先：打开目录直接聚焦搜索框；移动端不自动弹键盘遮挡列表。
  static bool get _focusSearchOnOpen =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);
  bool _ascending = true;
  String _query = '';
  final TextEditingController _search = TextEditingController();
  late final ScrollController _scroll;
  List<_TocRow> _rows = const <_TocRow>[];

  @override
  void initState() {
    super.initState();
    _rows = _buildRows();
    _scroll = ScrollController(
      initialScrollOffset: (_offsetOfCurrent() - 90).clamp(0, double.infinity),
    );
  }

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  List<Chapter> get _visibleChapters {
    final Iterable<Chapter> base = _query.isEmpty
        ? widget.chapters
        : widget.chapters.where(
            (Chapter c) => c.title.toLowerCase().contains(_query.toLowerCase()),
          );
    final List<Chapter> list = base.toList();
    return _ascending ? list : list.reversed.toList();
  }

  List<_TocRow> _buildRows() {
    final List<_TocRow> rows = <_TocRow>[];
    String? lastVolume;
    for (final Chapter chapter in _visibleChapters) {
      final String? volume = chapter.volumeTitle;
      if (volume != null && volume.isNotEmpty && volume != lastVolume) {
        rows.add(_TocRow.volume(volume));
        lastVolume = volume;
      }
      rows.add(_TocRow.chapter(chapter));
    }
    return rows;
  }

  double _offsetOfCurrent() {
    double offset = 0;
    for (final _TocRow row in _rows) {
      if (row.chapter?.index == widget.currentIndex) return offset;
      offset += row.height;
    }
    return 0;
  }

  void _applyQuery(String value) {
    setState(() {
      _query = value.trim();
      _rows = _buildRows();
    });
    _resetScroll();
  }

  void _toggleOrder() {
    setState(() {
      _ascending = !_ascending;
      _rows = _buildRows();
    });
    _resetScroll();
  }

  void _resetScroll() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.jumpTo(0);
    });
  }

  @override
  Widget build(BuildContext context) {
    final bool showNumbers =
        ref.watch(settingsProvider).flag(SettingsKeys.showTocNumbers);
    final int matches = _rows.where((_TocRow r) => r.chapter != null).length;

    return GestureDetector(
      onTap: widget.onClose,
      child: ColoredBox(
        color: context.colors.scrim.withOpacity(0.28),
        child: Align(
          alignment: Alignment.centerRight,
          child: GestureDetector(
            onTap: () {},
            child: SizedBox(
              width: MediaQuery.sizeOf(context).width >= Space.breakpoint
                  ? 400
                  : MediaQuery.sizeOf(context).width * 0.88,
              height: double.infinity,
              child: Material(
                color: context.extras.panelFillSolid,
                child: SafeArea(
                  child: Column(
                    children: <Widget>[
                      _header(context, matches),
                      Padding(
                        padding:
                            const EdgeInsets.symmetric(horizontal: Space.l),
                        child: TextField(
                          controller: _search,
                          autofocus: _focusSearchOnOpen,
                          textInputAction: TextInputAction.search,
                          decoration: InputDecoration(
                            hintText: '搜索章节标题',
                            prefixIcon:
                                const Icon(Icons.search_rounded, size: 18),
                            isDense: true,
                            suffixIcon: _query.isEmpty
                                ? null
                                : IconButton(
                                    icon: const Icon(Icons.close_rounded,
                                        size: 16),
                                    onPressed: () {
                                      _search.clear();
                                      _applyQuery('');
                                    },
                                  ),
                          ),
                          onChanged: _applyQuery,
                        ),
                      ),
                      const SizedBox(height: Space.s),
                      const Divider(height: 1),
                      Expanded(
                        child: _rows.isEmpty
                            ? Center(
                                child: Text(
                                  '没有匹配的章节',
                                  style: context.texts.bodySmall?.copyWith(
                                    color: context.colors.onSurfaceVariant,
                                  ),
                                ),
                              )
                            : Scrollbar(
                                controller: _scroll,
                                child: ListView.builder(
                                  controller: _scroll,
                                  itemCount: _rows.length,
                                  itemBuilder: (BuildContext context, int i) {
                                    final _TocRow row = _rows[i];
                                    return SizedBox(
                                      height: row.height,
                                      child: row.volume != null
                                          ? _volumeHeader(context, row.volume!)
                                          : _chapterTile(context, row.chapter!,
                                              showNumbers),
                                    );
                                  },
                                ),
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context, int matches) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.l, Space.l, Space.s, Space.s),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('目录', style: context.texts.titleMedium),
                Text(
                  _query.isEmpty
                      ? '共 ${widget.chapters.length} 章 · 当前第 ${widget.currentIndex + 1} 章'
                      : '找到 $matches 章',
                  style: context.texts.labelSmall?.copyWith(
                    color: context.colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: _ascending ? '当前正序，点击倒序' : '当前倒序，点击正序',
            onPressed: _toggleOrder,
            icon: Icon(
              _ascending
                  ? Icons.arrow_downward_rounded
                  : Icons.arrow_upward_rounded,
              size: 18,
            ),
          ),
          IconButton(
            tooltip: '回到当前章',
            onPressed: () {
              if (!_scroll.hasClients) return;
              _scroll.animateTo(
                (_offsetOfCurrent() - 90)
                    .clamp(0, _scroll.position.maxScrollExtent),
                duration: Motion.state,
                curve: Motion.curve,
              );
            },
            icon: const Icon(Icons.my_location_rounded, size: 18),
          ),
          IconButton(
            tooltip: '关闭',
            onPressed: widget.onClose,
            icon: const Icon(Icons.close_rounded, size: 20),
          ),
        ],
      ),
    );
  }

  Widget _volumeHeader(BuildContext context, String volume) {
    return Container(
      alignment: Alignment.bottomLeft,
      padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.xs),
      child: Text(
        volume,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: context.texts.labelMedium?.copyWith(
          color: context.extras.accent,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _chapterTile(BuildContext context, Chapter chapter, bool showNumbers) {
    final bool isCurrent = chapter.index == widget.currentIndex;
    final TextStyle base =
        (context.texts.bodyMedium ?? const TextStyle()).copyWith(
      color: chapter.isEmpty
          ? context.colors.onSurfaceVariant.withOpacity(0.5)
          : isCurrent
              ? context.colors.primary
              : context.colors.onSurface,
      fontWeight: isCurrent ? FontWeight.w600 : FontWeight.w400,
    );
    final TextStyle hit = base.copyWith(
      color: context.colors.primary,
      fontWeight: FontWeight.w700,
      backgroundColor: context.colors.primary.withOpacity(0.12),
    );

    return InkWell(
      onTap: () => widget.onSelect(chapter.index),
      child: Container(
        color: isCurrent
            ? context.extras.accent.withOpacity(0.10)
            : BrandColor.transparent,
        padding:
            const EdgeInsets.symmetric(horizontal: Space.l, vertical: Space.xs),
        child: Row(
          children: <Widget>[
            Container(
              width: 3,
              height: 18,
              margin: const EdgeInsets.only(right: Space.s),
              decoration: BoxDecoration(
                color:
                    isCurrent ? context.extras.accent : BrandColor.transparent,
                borderRadius: BorderRadius.circular(Radii.pill),
              ),
            ),
            if (showNumbers)
              SizedBox(
                width: 38,
                child: Text(
                  '${chapter.index + 1}',
                  style: context.texts.labelSmall?.copyWith(
                    color: isCurrent
                        ? context.colors.primary
                        : context.colors.onSurfaceVariant.withOpacity(0.55),
                  ),
                ),
              ),
            Expanded(
              child: RichText(
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                text: TextSpan(
                  children: _highlight(chapter.title, base, hit),
                ),
              ),
            ),
            if (chapter.isEmpty)
              Padding(
                padding: const EdgeInsets.only(left: Space.xs),
                child: Text(
                  '空',
                  style: context.texts.labelSmall?.copyWith(
                    color: context.colors.onSurfaceVariant.withOpacity(0.5),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  List<TextSpan> _highlight(String text, TextStyle base, TextStyle hit) {
    if (_query.isEmpty) return <TextSpan>[TextSpan(text: text, style: base)];
    final String lower = text.toLowerCase();
    final String needle = _query.toLowerCase();
    final List<TextSpan> spans = <TextSpan>[];
    int start = 0;
    while (true) {
      final int at = lower.indexOf(needle, start);
      if (at < 0) {
        spans.add(TextSpan(text: text.substring(start), style: base));
        return spans;
      }
      if (at > start) {
        spans.add(TextSpan(text: text.substring(start, at), style: base));
      }
      spans.add(
        TextSpan(text: text.substring(at, at + needle.length), style: hit),
      );
      start = at + needle.length;
    }
  }
}
