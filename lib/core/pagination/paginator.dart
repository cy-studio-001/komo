import 'dart:isolate';
import 'dart:math' as math;

/// 不可变的分页参数；任一字段变化都会使缓存失效。
class PaginationMetrics {
  const PaginationMetrics({
    required this.pageWidth,
    required this.pageHeight,
    required this.fontSize,
    required this.lineHeight,
    required this.letterSpacing,
    required this.paragraphSpacing,
    required this.firstLineIndent,
    required this.fontId,
    this.reserveTop = 0,
    this.reserveBottom = 0,
  });

  final double pageWidth;
  final double pageHeight;
  final double fontSize;
  final double lineHeight;
  final double letterSpacing;
  final double paragraphSpacing;
  final double firstLineIndent;
  final String fontId;

  /// 首页顶部固定占位（章节标题区高度），不参与正文排版。
  final double reserveTop;

  /// 每页底部固定占位（页脚进度文字高度）。
  final double reserveBottom;

  double get cjkWidth => fontSize + letterSpacing;

  double get latinWidth => fontSize * 0.52 + letterSpacing;
}

class PageRange {
  const PageRange(this.start, this.end);
  final int start;
  final int end;
  int get length => end - start;
}

class PaginationResult {
  const PaginationResult(this.pages, this.totalChars);
  final List<PageRange> pages;
  final int totalChars;

  int pageOfOffset(int offset) {
    if (pages.isEmpty) return 0;
    int low = 0;
    int high = pages.length - 1;
    while (low < high) {
      final int mid = (low + high + 1) >> 1;
      if (pages[mid].start <= offset) {
        low = mid;
      } else {
        high = mid - 1;
      }
    }
    return low;
  }
}

/// 断行与分页引擎：重计算在 isolate 中执行，主线程只接收页边界。
class Paginator {
  const Paginator();

  /// 同步核心：像素预算与渲染一致，扣除页脚与首页标题占位。
  PaginationResult paginate(String text, PaginationMetrics m) {
    if (text.isEmpty) {
      return const PaginationResult(<PageRange>[PageRange(0, 0)], 0);
    }
    final int n = text.length;
    final double lh = m.lineHeight;

    final List<int> starts = <int>[];
    final List<int> ends = <int>[];
    final List<double> costs = <double>[];
    final List<bool> gaps = <bool>[];

    int i = 0;
    while (i < n) {
      final int sectionEnd = _nextParagraphEnd(text, i);
      if (sectionEnd > i) {
        int cursor = i;
        bool first = true;
        while (cursor < sectionEnd) {
          final double available = first
              ? math.max(m.cjkWidth, m.pageWidth - m.firstLineIndent)
              : m.pageWidth;
          int fit = _charsThatFit(text, cursor, sectionEnd, available, m);
          if (fit <= 0) fit = 1;
          starts.add(cursor);
          ends.add(cursor + fit);
          costs.add(lh);
          gaps.add(false);
          cursor += fit;
          first = false;
        }
      } else {
        starts.add(i);
        ends.add(i);
        costs.add(lh);
        gaps.add(false);
      }
      if (sectionEnd < n) {
        starts.add(sectionEnd);
        ends.add(sectionEnd + 1);
        costs.add(m.paragraphSpacing);
        gaps.add(true);
        i = sectionEnd + 1;
      } else {
        i = sectionEnd;
      }
    }

    final List<int> pageFirstRows = <int>[];
    int pageFirstRow = 0;
    double used = 0;
    for (int r = 0; r < starts.length; r++) {
      if (gaps[r] && r == pageFirstRow) {
        continue; // 跨页边界的段间空隙：两页上都不渲染，不计费。
      }
      final double budget = math.max(
        lh,
        m.pageHeight -
            m.reserveBottom -
            (pageFirstRows.isEmpty ? m.reserveTop : 0),
      );
      if (used + costs[r] > budget && r > pageFirstRow) {
        pageFirstRows.add(pageFirstRow);
        pageFirstRow = r;
        used = 0;
      }
      used += costs[r];
    }
    pageFirstRows.add(pageFirstRow);

    // 页区间无缝衔接；跨页空隙由下一页起点裁掉。
    final List<PageRange> pages = <PageRange>[];
    for (int p = 0; p < pageFirstRows.length; p++) {
      final int first = pageFirstRows[p];
      final int rangeStart = starts[first];
      final int rangeEnd = p + 1 < pageFirstRows.length
          ? math.max(starts[pageFirstRows[p + 1]], rangeStart)
          : n;
      pages.add(PageRange(rangeStart, math.max(rangeEnd, rangeStart)));
    }
    if (pages.isEmpty) pages.add(PageRange(0, n));
    return PaginationResult(pages, n);
  }

  int _nextParagraphEnd(String text, int start) {
    final int idx = text.indexOf('\n', start);
    return idx < 0 ? text.length : idx;
  }

  int _charsThatFit(
    String text,
    int start,
    int end,
    double available,
    PaginationMetrics m,
  ) {
    double used = 0;
    int i = start;
    int lastSpace = -1;
    while (i < end) {
      int next = i + 1;
      bool surrogatePair = false;
      // 代理对不可从中间断开；emoji 等按全角宽度计，否则会低估行宽导致溢出。
      if (i + 1 < end) {
        final int hi = text.codeUnitAt(i);
        if (hi >= 0xD800 && hi <= 0xDBFF) {
          final int lo = text.codeUnitAt(i + 1);
          if (lo >= 0xDC00 && lo <= 0xDFFF) {
            next = i + 2;
            surrogatePair = true;
          }
        }
      }
      final double w = surrogatePair || _isWide(text.codeUnitAt(i))
          ? m.cjkWidth
          : m.latinWidth;
      if (used + w > available && i > start) break;
      if (text.codeUnitAt(i) == 0x20) lastSpace = i;
      used += w;
      i = next;
    }
    if (i < end && lastSpace > start && i - lastSpace <= 16) {
      return lastSpace - start + 1;
    }
    return i - start;
  }

  // 这些标点在中文字体里按全角宽度渲染，但不在 CJK 区块内，需显式计入；
  // 否则会低估行宽，导致实际行数多于预估、内容超出页面预算。
  static bool _isWide(int code) =>
      (code >= 0x2E80 && code <= 0x9FFF) ||
      (code >= 0xAC00 && code <= 0xD7AF) ||
      (code >= 0xF900 && code <= 0xFAFF) ||
      (code >= 0xFF00 && code <= 0xFFEF) ||
      (code >= 0x3000 && code <= 0x303F) ||
      code == 0x00B7 || // ·
      code == 0x2014 || // —
      (code >= 0x2018 && code <= 0x201D) || // ‘ ’ “ ”
      code == 0x2026 || // …
      code == 0x22EF; // ⋯

  /// 在短生命周期 isolate 中执行分页。
  static Future<PaginationResult> paginateInIsolate(
    String text,
    PaginationMetrics metrics,
  ) async {
    if (text.length < 12000) {
      return const Paginator().paginate(text, metrics);
    }
    return Isolate.run(() => const Paginator().paginate(text, metrics));
  }
}

class PageCacheKey {
  const PageCacheKey({
    required this.bookId,
    required this.chapterIndex,
    required this.metrics,
  });

  final String bookId;
  final int chapterIndex;
  final PaginationMetrics metrics;

  @override
  bool operator ==(Object other) =>
      other is PageCacheKey &&
      other.bookId == bookId &&
      other.chapterIndex == chapterIndex &&
      _sameMetrics(other.metrics, metrics);

  static bool _sameMetrics(PaginationMetrics a, PaginationMetrics b) =>
      a.pageWidth.round() == b.pageWidth.round() &&
      a.pageHeight.round() == b.pageHeight.round() &&
      a.fontSize == b.fontSize &&
      a.lineHeight == b.lineHeight &&
      a.letterSpacing == b.letterSpacing &&
      a.paragraphSpacing == b.paragraphSpacing &&
      a.firstLineIndent == b.firstLineIndent &&
      a.fontId == b.fontId &&
      a.reserveTop.round() == b.reserveTop.round() &&
      a.reserveBottom.round() == b.reserveBottom.round();

  @override
  int get hashCode => Object.hash(
        bookId,
        chapterIndex,
        metrics.pageWidth.round(),
        metrics.pageHeight.round(),
        metrics.fontSize,
        metrics.lineHeight,
        metrics.letterSpacing,
        metrics.paragraphSpacing,
        metrics.firstLineIndent,
        metrics.fontId,
        metrics.reserveTop.round(),
        metrics.reserveBottom.round(),
      );
}

/// 分页结果的有界 LRU 缓存。
class PaginationCache {
  PaginationCache({this.capacity = 24});

  final int capacity;
  final Map<PageCacheKey, PaginationResult> _map =
      <PageCacheKey, PaginationResult>{};

  PaginationResult? get(PageCacheKey key) {
    final PaginationResult? value = _map.remove(key);
    if (value != null) _map[key] = value;
    return value;
  }

  void put(PageCacheKey key, PaginationResult result) {
    _map.remove(key);
    _map[key] = result;
    while (_map.length > capacity) {
      _map.remove(_map.keys.first);
    }
  }

  void clear() => _map.clear();

  int get length => _map.length;
}
