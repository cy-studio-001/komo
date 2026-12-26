import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/repositories/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/url_guard.dart';
import '../../../shared/models/book_source.dart';
import '../../../shared/widgets/panel_surface.dart';
import '../../../shared/widgets/states.dart';
import '../data/source_service.dart';
import 'source_cover_thumb.dart';
import 'source_shelf_actions.dart';

/// 搜索结果详情页：先用基础信息渲染，再后台调用 bookInfo 补全。
class SourceBookDetailPage extends ConsumerStatefulWidget {
  const SourceBookDetailPage({
    super.key,
    required this.sourceUrl,
    required this.bookUrl,
    required this.title,
    this.author = '',
    this.coverUrl = '',
    this.intro = '',
    this.lastChapter = '',
  });

  final String sourceUrl;
  final String bookUrl;
  final String title;
  final String author;
  final String coverUrl;
  final String intro;
  final String lastChapter;

  @override
  ConsumerState<SourceBookDetailPage> createState() =>
      _SourceBookDetailPageState();
}

class _SourceBookDetailPageState extends ConsumerState<SourceBookDetailPage> {
  bool _loading = true;
  bool _adding = false;
  String? _error;

  KomoBookSource? _source;
  late String _title = widget.title;
  late String _author = widget.author;
  late String _coverUrl = widget.coverUrl;
  late String _intro = widget.intro;
  late String _lastChapter = widget.lastChapter;
  String _kind = '';
  String _wordCount = '';

  SourceBook get _book => SourceBook(
        sourceId: widget.sourceUrl,
        sourceName: _source?.name ?? '',
        title: _title,
        author: _author,
        intro: _intro,
        kind: _kind,
        lastChapter: _lastChapter,
        url: widget.bookUrl,
        coverUrl: _coverUrl,
      );

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!UrlGuard.isAllowed(widget.sourceUrl) ||
        !UrlGuard.isAllowed(widget.bookUrl) ||
        (widget.coverUrl.trim().isNotEmpty &&
            !UrlGuard.isAllowed(widget.coverUrl))) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = UrlGuard.rejectMessage;
        });
      }
      return;
    }
    try {
      final KomoBookSource? source =
          await ref.read(sourceRepositoryProvider).byUrl(widget.sourceUrl);
      if (source == null) {
        if (mounted) {
          setState(() {
            _loading = false;
            _error = '书源已删除，无法加载详情';
          });
        }
        return;
      }
      _source = source;
      final Map<String, String> info =
          await ref.read(sourceServiceProvider).bookInfo(source, _book);
      if (!mounted) return;
      setState(() {
        _title = (info['name'] ?? '').isNotEmpty ? info['name']! : _title;
        _author = info['author'] ?? _author;
        _intro = info['intro'] ?? _intro;
        _kind = info['kind'] ?? _kind;
        _lastChapter = info['lastChapter'] ?? _lastChapter;
        _wordCount = info['wordCount'] ?? _wordCount;
        final String cover = (info['coverUrl'] ?? '').trim();
        if (cover.isNotEmpty) _coverUrl = cover;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '详情加载失败，可尝试直接加入书架';
      });
    }
  }

  Future<void> _addToShelf() async {
    final KomoBookSource? source = _source;
    if (source == null) return;
    setState(() => _adding = true);
    await addSourceBookToShelf(
      context,
      ref,
      _book,
      onBusy: (bool busy) {
        if (mounted) setState(() => _adding = busy);
      },
    );
    if (mounted) setState(() => _adding = false);
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = context.colors;
    final KomoBookSource? source = _source;
    return Scaffold(
      appBar: AppBar(title: const Text('书籍详情')),
      body: ListView(
        padding:
            const EdgeInsets.fromLTRB(Space.l, Space.l, Space.l, Space.xxl),
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              if (source != null)
                SourceCoverThumb(
                  book: _book,
                  source: source,
                  width: 96,
                  height: 132,
                  radius: Radii.s,
                )
              else
                Container(
                  width: 96,
                  height: 132,
                  decoration: BoxDecoration(
                    color: colors.primary.withOpacity(0.08),
                    borderRadius: BorderRadius.circular(Radii.s),
                  ),
                ),
              const SizedBox(width: Space.l),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(_title, style: context.texts.titleLarge),
                    const SizedBox(height: Space.xs),
                    Text(
                      _author.isEmpty ? '未知作者' : _author,
                      style: context.texts.bodyMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: Space.s),
                    _metaRow(colors, '来源', source?.name ?? '—'),
                    if (_kind.isNotEmpty) _metaRow(colors, '分类', _kind),
                    if (_wordCount.isNotEmpty)
                      _metaRow(colors, '字数', _wordCount),
                    if (_lastChapter.isNotEmpty)
                      _metaRow(colors, '最新', _lastChapter),
                  ],
                ),
              ),
            ],
          ),
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: Space.l),
              child: Center(
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: Space.m),
              child: InlineError(message: _error!, compact: true),
            ),
          const SizedBox(height: Space.l),
          if (_intro.isNotEmpty) ...<Widget>[
            Text('简介', style: context.texts.titleSmall),
            const SizedBox(height: Space.s),
            PanelSurface(
              padding: const EdgeInsets.all(Space.m),
              borderRadius: BorderRadius.circular(context.extras.surfaceRadius),
              child: Text(
                _intro,
                style: context.texts.bodyMedium?.copyWith(height: 1.6),
              ),
            ),
          ],
          const SizedBox(height: Space.xl),
          FilledButton(
            onPressed: _adding || source == null ? null : _addToShelf,
            style:
                FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            child: _adding
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('加入书架'),
          ),
        ],
      ),
    );
  }

  Widget _metaRow(ColorScheme colors, String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Text(
        '$label：$value',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: context.texts.labelSmall?.copyWith(
          color: colors.onSurfaceVariant,
        ),
      ),
    );
  }
}
