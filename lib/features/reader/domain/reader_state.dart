import '../../../core/pagination/paginator.dart';
import '../../../shared/models/book.dart';
import '../../../shared/models/chapter.dart';

/// 阅读界面的全部不可变状态。
class ReaderState {
  const ReaderState({
    required this.book,
    required this.chapters,
    required this.chapterIndex,
    required this.text,
    this.pages = const <PageRange>[],
    this.pageIndex = 0,
    this.charOffset = 0,
    this.scrollOffset = 0,
    this.loading = false,
    this.error,
    this.errorHint,
    this.retryAvailable = true,
    this.menuVisible = false,
    this.tocVisible = false,
    this.settingsVisible = false,
    this.tocVisibleChapter,
    this.fromCache = false,
    this.percent = 0,
  });

  final Book book;
  final List<Chapter> chapters;
  final int chapterIndex;
  final String text;

  final List<PageRange> pages;
  final int pageIndex;

  /// 章内字符偏移，进度的唯一依据。
  final int charOffset;
  final double scrollOffset;

  final bool loading;
  final String? error;
  final String? errorHint;
  final bool retryAvailable;

  final bool menuVisible;
  final bool tocVisible;
  final bool settingsVisible;
  final int? tocVisibleChapter;
  final bool fromCache;
  final double percent;

  Chapter? get chapter => chapterIndex >= 0 && chapterIndex < chapters.length
      ? chapters[chapterIndex]
      : null;

  bool get hasPrev => chapterIndex > 0;
  bool get hasNext => chapterIndex < chapters.length - 1;

  int get pageCount => pages.isEmpty ? 1 : pages.length;

  String get progressLabel {
    if (chapter == null) return '';
    return '${chapterIndex + 1}/${chapters.length}';
  }

  ReaderState copyWith({
    Book? book,
    List<Chapter>? chapters,
    int? chapterIndex,
    String? text,
    List<PageRange>? pages,
    int? pageIndex,
    int? charOffset,
    double? scrollOffset,
    bool? loading,
    String? error,
    String? errorHint,
    bool? retryAvailable,
    bool? menuVisible,
    bool? tocVisible,
    bool? settingsVisible,
    int? tocVisibleChapter,
    bool? fromCache,
    double? percent,
    bool clearError = false,
  }) {
    return ReaderState(
      book: book ?? this.book,
      chapters: chapters ?? this.chapters,
      chapterIndex: chapterIndex ?? this.chapterIndex,
      text: text ?? this.text,
      pages: pages ?? this.pages,
      pageIndex: pageIndex ?? this.pageIndex,
      charOffset: charOffset ?? this.charOffset,
      scrollOffset: scrollOffset ?? this.scrollOffset,
      loading: loading ?? this.loading,
      error: clearError ? null : (error ?? this.error),
      errorHint: clearError ? null : (errorHint ?? this.errorHint),
      retryAvailable: retryAvailable ?? this.retryAvailable,
      menuVisible: menuVisible ?? this.menuVisible,
      tocVisible: tocVisible ?? this.tocVisible,
      settingsVisible: settingsVisible ?? this.settingsVisible,
      tocVisibleChapter: tocVisibleChapter ?? this.tocVisibleChapter,
      fromCache: fromCache ?? this.fromCache,
      percent: percent ?? this.percent,
    );
  }
}
