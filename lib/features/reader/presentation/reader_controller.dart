import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/pagination/paginator.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/storage/repositories/providers.dart';
import '../../../core/storage/repositories/source_repository.dart';
import '../../../core/utils/debouncer.dart';
import '../../../core/utils/errors.dart';
import '../../../core/utils/iterable_x.dart';
import '../../../core/utils/logger.dart';
import '../../../shared/models/book.dart';
import '../../../shared/models/book_source.dart';
import '../../../shared/models/chapter.dart';
import '../../../shared/models/reading_progress.dart';
import '../../settings/domain/app_settings.dart';
import '../../settings/presentation/settings_controller.dart';
import '../../source/data/source_service.dart';
import '../data/chapter_content_source.dart';
import '../domain/reader_state.dart';

final AsyncNotifierProviderFamily<ReaderController, ReaderState, String>
    readerControllerProvider =
    AsyncNotifierProvider.family<ReaderController, ReaderState, String>(
  ReaderController.new,
);

class ReaderController extends FamilyAsyncNotifier<ReaderState, String> {
  late Book _book;
  List<Chapter> _chapters = const <Chapter>[];

  final PaginationCache _pageCache = PaginationCache();
  final Throttler _saveThrottle =
      Throttler(interval: const Duration(milliseconds: 800));

  PaginationMetrics? _metrics;
  // 排版代数：窗口拖动会连续触发重排，完成顺序不定，过期的结果必须丢弃。
  int _layoutGen = 0;
  // 加载代数：目录连点/连按快捷键会并发加载章节，过期的结果必须丢弃。
  int _loadGen = 0;

  DateTime _sessionStart = DateTime.now();
  int _sessionSeconds = 0;
  // 本次会话累计净读字数（正向位置差估算），随会话提交落库。
  int _sessionChars = 0;
  // 上次统计位：章号 × 单章上限 + 章内字符偏移，换章/翻页都体现在正向推进。
  int _lastAbsChar = -1;

  /// 连续跳过空章的上限（见 [_loadChapter]）。
  static const int _maxEmptyHops = 8;

  /// [build] 执行期间为 true：此时不能写 `state`。
  bool _booting = true;

  AppSettings get _settings => ref.read(settingsProvider);

  @override
  Future<ReaderState> build(String arg) async {
    final String bookId = arg;
    final Book? book = await ref.read(bookRepositoryProvider).byId(bookId);
    if (book == null) {
      throw KomoException('书籍不存在或已被删除');
    }
    _book = book;
    _chapters = await ref.read(chapterRepositoryProvider).of(bookId);
    final ReadingProgress? progress =
        await ref.read(progressRepositoryProvider).get(bookId);

    final int startIndex =
        clampIndex(progress?.chapterIndex ?? 0, _chapters.length);

    ref.onDispose(() {
      _saveThrottle.dispose();
      // 先提交会话再递增版本号，保证重查能读到刚写入的数据。
      _commitSession();
      try {
        ref.read(bookDataVersionProvider.notifier).state++;
      } catch (_) {
        // 容器已销毁：无人再读取该版本号，丢弃即可。
      }
    });

    _booting = true;
    try {
      return await _loadChapter(
        startIndex,
        charOffset: progress?.charOffset ?? 0,
        pageIndex: progress?.pageIndex ?? 0,
        initial: true,
      );
    } finally {
      _booting = false;
    }
  }

  // ---- chapter loading ---------------------------------------------------

  ReaderState _staleState(int target) =>
      state.valueOrNull ??
      ReaderState(
        book: _book,
        chapters: _chapters,
        chapterIndex: clampIndex(target, _chapters.length),
        text: '',
      );

  Future<ReaderState> _loadChapter(
    int index, {
    int charOffset = 0,
    int pageIndex = 0,
    bool initial = false,
    bool keepMenu = false,
    int hops = 0,
    int? gen,
  }) async {
    final int run = gen ?? ++_loadGen;
    if (_chapters.isEmpty) {
      return ReaderState(
        book: _book,
        chapters: const <Chapter>[],
        chapterIndex: 0,
        text: '',
        error: '这本书还没有目录，请在书库中重新解析',
        retryAvailable: false,
      );
    }
    final int target = clampIndex(index, _chapters.length);
    final Chapter chapter = _chapters[target];
    final ReaderState? previous = _booting ? null : state.valueOrNull;

    if (!_booting) {
      if (run != _loadGen) return _staleState(target);
      state = AsyncData(
        ReaderState(
          book: _book,
          chapters: _chapters,
          chapterIndex: target,
          text: previous?.chapterIndex == target ? previous!.text : '',
          loading: true,
          menuVisible: keepMenu ? (previous?.menuVisible ?? false) : false,
          tocVisible: keepMenu ? (previous?.tocVisible ?? false) : false,
          percent: _percentOf(target, 0),
        ),
      );
    }

    try {
      final ChapterContent content =
          await ref.read(chapterContentSourceProvider).load(_book, chapter);
      if (run != _loadGen) return _staleState(target);
      String text = content.text;
      String? warning = content.warning;
      if (text.trim().isEmpty &&
          _settings.skipEmptyChapters &&
          _chapters.length > 1 &&
          hops < _maxEmptyHops) {
        // 自动跳过空章；hop 预算防止末尾连续空章来回递归。
        final int next =
            target + 1 < _chapters.length ? target + 1 : target - 1;
        if (next != target) {
          return _loadChapter(
            next,
            initial: initial,
            keepMenu: keepMenu,
            hops: hops + 1,
            gen: run,
          );
        }
      }
      if (text.length > 2000000) {
        warning = '章节超过 200 万字符，已按页分块加载';
      }
      List<PageRange> pages = const <PageRange>[];
      int pageIndex2 = pageIndex;
      if (!_settings.isScrollMode && _metrics != null) {
        final PaginationResult result = await _paginate(chapter.index, text);
        if (run != _loadGen) return _staleState(target);
        pages = result.pages;
        pageIndex2 = result.pageOfOffset(charOffset.clamp(0, text.length));
      }
      final ReaderState next = ReaderState(
        book: _book,
        chapters: _chapters,
        chapterIndex: target,
        text: text,
        pages: pages,
        pageIndex: pageIndex2,
        charOffset: pages.isEmpty
            ? charOffset.clamp(0, text.length)
            : pages[pageIndex2].start,
        error: warning,
        errorHint: warning == null ? null : '提示',
        menuVisible: keepMenu ? (previous?.menuVisible ?? false) : false,
        tocVisible: keepMenu ? (previous?.tocVisible ?? false) : false,
        fromCache: content.fromCache,
        percent:
            _percentOf(target, text.isEmpty ? 0 : charOffset / text.length),
      );
      if (run != _loadGen) return _staleState(target);
      _persist(next);
      return next;
    } on KomoException catch (e) {
      if (run != _loadGen) return _staleState(target);
      log.e('reader', '章节加载失败：${chapter.title}', detail: '$e');
      return ReaderState(
        book: _book,
        chapters: _chapters,
        chapterIndex: target,
        text: '',
        error: e.message,
        errorHint: e.detail ?? e.code,
        retryAvailable: true,
        percent: _percentOf(target, 0),
      );
    } catch (e) {
      if (run != _loadGen) return _staleState(target);
      return ReaderState(
        book: _book,
        chapters: _chapters,
        chapterIndex: target,
        text: '',
        error: '章节加载失败',
        errorHint: '$e',
        retryAvailable: true,
      );
    }
  }

  Future<PaginationResult> _paginate(int chapterIndex, String text) async {
    final PaginationMetrics metrics = _metrics!;
    final PageCacheKey key = PageCacheKey(
      bookId: _book.id,
      chapterIndex: chapterIndex,
      metrics: metrics,
    );
    final PaginationResult? cached = _pageCache.get(key);
    if (cached != null) return cached;
    final PaginationResult result =
        await Paginator.paginateInIsolate(text, metrics);
    _pageCache.put(key, result);
    unawaited(_prefetch(pageIndexFor: chapterIndex));
    return result;
  }

  Future<void> _prefetch({required int pageIndexFor}) async {
    final int count = _settings.preloadEnabled ? _settings.preloadChapters : 0;
    if (count <= 0) return;
    for (int delta = 1; delta <= count; delta++) {
      for (final int next in <int>[
        pageIndexFor + delta,
        pageIndexFor - delta
      ]) {
        if (next < 0 || next >= _chapters.length) continue;
        final PageCacheKey key = PageCacheKey(
          bookId: _book.id,
          chapterIndex: next,
          metrics: _metrics!,
        );
        if (_pageCache.get(key) != null) continue;
        try {
          final ChapterContent content = await ref
              .read(chapterContentSourceProvider)
              .load(_book, _chapters[next]);
          if (content.text.isEmpty) continue;
          final PaginationResult result =
              await Paginator.paginateInIsolate(content.text, _metrics!);
          _pageCache.put(key, result);
        } catch (_) {}
      }
    }
  }

  // ---- layout ------------------------------------------------------------

  /// 视口或排版变化时重新分页，并保持字符偏移。
  Future<void> applyLayout({
    required double width,
    required double height,
    required double textScale,
  }) async {
    final AppSettings settings = _settings;
    final double fontSize = settings.fontSize * textScale;
    final double lineHeightPx = fontSize * settings.lineHeight;
    final double pageWidth = width - settings.marginLeft - settings.marginRight;
    final double pageHeight =
        height - settings.marginTop - settings.marginBottom;

    final double reserveTop = settings.showChapterTitle
        ? (settings.showVolumeTitle ? fontSize * 0.66 * 1.6 : 0) +
            fontSize * 0.92 * 1.5 +
            12
        : 0;

    final PaginationMetrics nextMetrics = PaginationMetrics(
      pageWidth: pageWidth.clamp(80, 4000),
      pageHeight: pageHeight.clamp(80, 4000),
      fontSize: fontSize,
      lineHeight: lineHeightPx,
      letterSpacing: settings.letterSpacing,
      paragraphSpacing: settings.paragraphSpacing,
      firstLineIndent: settings.firstLineIndent * fontSize,
      fontId:
          '${settings.fontFamilyId}-${settings.fontWeight}-${settings.justify}',
      reserveTop: reserveTop,
      // 预留 26px 页脚 + 一行余量，避免估算误差导致底部溢出。
      reserveBottom: 26 + lineHeightPx,
    );

    final PaginationMetrics? previousMetrics = _metrics;
    if (previousMetrics != null && _sameMetrics(previousMetrics, nextMetrics)) {
      return;
    }
    _metrics = nextMetrics;

    final ReaderState? current = state.valueOrNull;
    if (current == null || current.text.isEmpty) return;

    if (settings.isScrollMode) {
      state = AsyncData(current.copyWith(pages: const <PageRange>[]));
      return;
    }
    _layoutGen++;
    final int gen = _layoutGen;
    final int chapterAtStart = current.chapterIndex;
    final PaginationResult result =
        await _paginate(current.chapterIndex, current.text);
    // 过期重排结果丢弃；锚点取当前状态的字符偏移。
    if (gen != _layoutGen) return;
    final ReaderState? live = state.valueOrNull;
    if (live == null || live.chapterIndex != chapterAtStart) return;
    final int anchor = live.charOffset.clamp(0, live.text.length);
    final int page = result.pageOfOffset(anchor);
    state = AsyncData(
      live.copyWith(
        pages: result.pages,
        pageIndex: page,
        charOffset: result.pages.isEmpty ? anchor : result.pages[page].start,
      ),
    );
  }

  bool _sameMetrics(PaginationMetrics a, PaginationMetrics b) =>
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

  // ---- navigation --------------------------------------------------------

  Future<void> goToChapter(int index, {int charOffset = 0}) async {
    await _goToChapter(index, charOffset: charOffset);
  }

  Future<bool> _goToChapter(int index, {int charOffset = 0}) async {
    final ReaderState? current = state.valueOrNull;
    if (current == null) return false;
    if (index < 0 || index >= _chapters.length) return false;
    final int run = ++_loadGen;
    final ReaderState next = await _loadChapter(
      index,
      charOffset: charOffset,
      keepMenu: current.tocVisible,
      gen: run,
    );
    if (run != _loadGen) return false;
    state = AsyncData(next);
    return true;
  }

  Future<void> nextChapter() =>
      goToChapter((state.valueOrNull?.chapterIndex ?? 0) + 1);

  Future<void> previousChapter() =>
      goToChapter((state.valueOrNull?.chapterIndex ?? 0) - 1);

  Future<void> nextPage() async {
    final ReaderState? current = state.valueOrNull;
    if (current == null) return;
    if (current.pageIndex + 1 < current.pageCount) {
      _setPage(current, current.pageIndex + 1);
      return;
    }
    if (current.hasNext && _settings.autoLoadNext) {
      await nextChapter();
    }
  }

  Future<void> previousPage() async {
    final ReaderState? current = state.valueOrNull;
    if (current == null) return;
    if (current.pageIndex > 0) {
      _setPage(current, current.pageIndex - 1);
      return;
    }
    if (current.hasPrev) {
      final bool applied = await _goToChapter(current.chapterIndex - 1);
      if (!applied) return;
      final ReaderState? after = state.valueOrNull;
      if (after != null && after.pages.isNotEmpty) {
        _setPage(after, after.pages.length - 1);
      }
    }
  }

  void _setPage(ReaderState current, int pageIndex) {
    final int clamped = clampIndex(pageIndex, current.pageCount);
    final int offset = current.pages.isEmpty
        ? current.charOffset
        : current.pages[clamped].start;
    final ReaderState next = current.copyWith(
      pageIndex: clamped,
      charOffset: offset,
      percent:
          _percentOf(current.chapterIndex, _chapterFraction(current, offset)),
    );
    state = AsyncData(next);
    _persist(next);
  }

  /// PageView 翻页回调：同步用户拖拽后的页码。
  void setPage(int index) {
    final ReaderState? current = state.valueOrNull;
    if (current == null || current.loading || index == current.pageIndex)
      return;
    if (index < 0 || index >= current.pages.length) return;
    _setPage(current, index);
  }

  /// 滚动模式以章内字符偏移上报位置。
  void updateScrollPosition(double offsetFraction) {
    final ReaderState? current = state.valueOrNull;
    if (current == null || current.loading) return;
    final double fraction = offsetFraction.clamp(0.0, 1.0);
    final int offset = (current.text.length * fraction).round();
    final ReaderState next = current.copyWith(
      charOffset: offset,
      scrollOffset: fraction,
      percent: _percentOf(current.chapterIndex, fraction),
    );
    state = AsyncData(next);
    _persist(next);
  }

  /// 在当前章内跳转（进度条/目录）。
  void seekToChapterFraction(double fraction) {
    final ReaderState? current = state.valueOrNull;
    if (current == null || current.text.isEmpty) return;
    final int offset = (current.text.length * fraction.clamp(0.0, 1.0)).round();
    if (current.pages.isEmpty) {
      state = AsyncData(current.copyWith(charOffset: offset));
      _persist(state.requireValue);
      return;
    }
    final int page = _pageCache
            .get(
              PageCacheKey(
                bookId: _book.id,
                chapterIndex: current.chapterIndex,
                metrics: _metrics!,
              ),
            )
            ?.pageOfOffset(offset) ??
        current.pageIndex;
    _setPage(current, page);
  }

  double _chapterFraction(ReaderState state, int offset) =>
      state.text.isEmpty ? 0 : (offset / state.text.length).clamp(0.0, 1.0);

  double _percentOf(int chapterIndex, double fraction) {
    if (_chapters.isEmpty) return 0;
    // 按字符量加权：章节长短悬殊时，按章序号算出的百分比会大幅失真。
    final int target = clampIndex(chapterIndex, _chapters.length);
    final int total =
        _chapters.fold<int>(0, (int a, Chapter c) => a + c.charCount);
    if (total <= 0) {
      final double value =
          (chapterIndex + fraction.clamp(0.0, 1.0)) / _chapters.length;
      return value.clamp(0.0, 1.0);
    }
    int before = 0;
    for (int i = 0; i < target; i++) {
      before += _chapters[i].charCount;
    }
    final double value =
        (before + _chapters[target].charCount * fraction.clamp(0.0, 1.0)) /
            total;
    return value.clamp(0.0, 1.0);
  }

  // ---- chrome ------------------------------------------------------------

  void toggleMenu() {
    final ReaderState? current = state.valueOrNull;
    if (current == null) return;
    state = AsyncData(current.copyWith(menuVisible: !current.menuVisible));
  }

  void hideMenu() {
    final ReaderState? current = state.valueOrNull;
    if (current == null || !current.menuVisible) return;
    // 目录显隐只由 showToc 控制：菜单自动隐藏不能顺手关闭目录抽屉。
    state =
        AsyncData(current.copyWith(menuVisible: false, settingsVisible: false));
  }

  void showToc(bool visible) {
    final ReaderState? current = state.valueOrNull;
    if (current == null) return;
    state = AsyncData(current.copyWith(
        tocVisible: visible, menuVisible: visible || current.menuVisible));
  }

  void showSettings(bool visible) {
    final ReaderState? current = state.valueOrNull;
    if (current == null) return;
    state = AsyncData(current.copyWith(settingsVisible: visible));
  }

  // ---- recovery ----------------------------------------------------------

  Future<void> retry() async {
    final ReaderState? current = state.valueOrNull;
    if (current == null) return;
    final int run = ++_loadGen;
    final ReaderState next = await _loadChapter(
      current.chapterIndex,
      charOffset: current.charOffset,
      keepMenu: true,
      gen: run,
    );
    if (run != _loadGen) return;
    state = AsyncData(next);
  }

  /// 丢弃已缓存正文并重新加载（书源书）。
  Future<void> refreshChapter() async {
    final ReaderState? current = state.valueOrNull;
    if (current == null) return;
    if (!_book.isLocal) {
      await ref
          .read(chapterCacheRepositoryProvider)
          .put(_book.id, current.chapterIndex, '');
    }
    await retry();
  }

  /// 在已启用书源中搜索同名书，最多 8 个源；单个失败不影响其他源。
  Future<List<SourceBook>> findAlternativeSources({
    void Function(int done, int total)? onProgress,
    bool Function()? cancelled,
  }) async {
    final SourceRepository repo = ref.read(sourceRepositoryProvider);
    final List<KomoBookSource> sources =
        (await repo.all(includeDisabled: false))
            .where((KomoBookSource s) => s.hasSearch)
            .take(8)
            .toList();
    final SourceService service = ref.read(sourceServiceProvider);
    final RegExp whitespace = RegExp(r'\s');
    final String wanted = _book.title.replaceAll(whitespace, '');
    final List<SourceBook> found = <SourceBook>[];
    int cursor = 0;
    int done = 0;
    onProgress?.call(0, sources.length);
    Future<void> worker() async {
      while (cursor < sources.length && found.length < 8) {
        if (cancelled?.call() ?? false) return;
        final KomoBookSource source = sources[cursor++];
        try {
          final List<SourceBook> result =
              await service.search(source, _book.title);
          found.addAll(
            result.where(
                (SourceBook b) => b.title.replaceAll(whitespace, '') == wanted),
          );
        } catch (_) {
        } finally {
          done++;
          onProgress?.call(done, sources.length);
        }
      }
    }

    await Future.wait(<Future<void>>[worker(), worker(), worker()]);
    return found;
  }

  /// 用其他书源的目录替换本书目录，尽量保持阅读位置。
  Future<void> applyAlternativeSource(
      KomoBookSource source, SourceBook book) async {
    final SourceService service = ref.read(sourceServiceProvider);
    final Map<String, String> info = await service.bookInfo(source, book);
    final String tocUrl =
        info['tocUrl']?.isNotEmpty == true ? info['tocUrl']! : book.url;
    final List<SourceChapter> toc = await service.toc(source, tocUrl);
    final int keepIndex = state.valueOrNull?.chapterIndex ?? 0;

    final List<Chapter> chapters = <Chapter>[
      for (int i = 0; i < toc.length; i++)
        Chapter(
          id: 0,
          bookId: _book.id,
          index: i,
          title: toc[i].title,
          rawTitle: toc[i].title,
          startByte: 0,
          endByte: 0,
          charStart: 0,
          charCount: 0,
          isEmpty: toc[i].isVolume,
          sourceUrl: toc[i].url,
        ),
    ];
    await ref.read(chapterRepositoryProvider).replaceAll(_book.id, chapters);
    await ref.read(bookRepositoryProvider).patch(_book.id, <String, Object?>{
      'originSourceId': source.url,
      'originUrl': book.url,
      'tocUrl': tocUrl,
      'author': book.author,
      'chapterCount': chapters.length,
      'title': state.valueOrNull?.book.title ?? _book.title,
    });
    await ref.read(chapterCacheRepositoryProvider).clearBook(_book.id);
    _chapters = chapters;
    final Book? refreshed =
        await ref.read(bookRepositoryProvider).byId(_book.id);
    if (refreshed != null) _book = refreshed;
    final int run = ++_loadGen;
    final ReaderState next = await _loadChapter(
      clampIndex(keepIndex, chapters.length),
      keepMenu: false,
      gen: run,
    );
    if (run != _loadGen) return;
    state = AsyncData(next);
  }

  // ---- persistence -------------------------------------------------------

  void _persist(ReaderState state) {
    _saveThrottle.run(() => _write(state));
    _book = _book.copyWith(lastOpenedAt: DateTime.now());
  }

  Future<void> saveNow() async {
    final ReaderState? current = state.valueOrNull;
    if (current == null) return;
    await _write(current, force: true);
  }

  Future<void> _write(ReaderState current, {bool force = false}) async {
    final Chapter? chapter = current.chapter;
    if (chapter == null) return;
    final ReadingProgress progress = ReadingProgress(
      bookId: _book.id,
      chapterIndex: current.chapterIndex,
      chapterId: chapter.id,
      charOffset: current.charOffset,
      pageIndex: current.pageIndex,
      percent: current.percent,
      updatedAt: DateTime.now(),
      chapterTitle: chapter.title,
      volumeTitle: chapter.volumeTitle,
      scrollOffset: current.scrollOffset,
    );
    try {
      await ref.read(progressRepositoryProvider).save(progress);
      await ref.read(bookRepositoryProvider).touchOpened(_book.id);
    } catch (e) {
      log.e('reader', '保存阅读进度失败', detail: '$e');
    }
    _tallyChars(current);
  }

  void _tallyChars(ReaderState current) {
    final int absChar = current.chapterIndex * 10000000 +
        (current.charOffset.isFinite ? current.charOffset.round() : 0);
    if (_lastAbsChar < 0) {
      _lastAbsChar = absChar;
      return;
    }
    final int delta = absChar - _lastAbsChar;
    if (delta > 0) {
      _sessionChars += delta.clamp(0, 4000);
      _lastAbsChar = absChar;
    }
  }

  /// 应用进入后台时调用：提交进度与会话。
  Future<void> onAppPaused() async {
    await saveNow();
    await _commitSession();
  }

  /// 退出阅读页时提交会话，避免桌面端不关窗导致统计不更新。
  Future<void> commitSession() => _commitSession();

  Future<void> _commitSession() async {
    final int seconds = DateTime.now().difference(_sessionStart).inSeconds;
    _sessionStart = DateTime.now();
    final int chars = _sessionChars;
    _sessionChars = 0;
    if (seconds <= 2 && chars == 0) return;
    _sessionSeconds += seconds;
    try {
      await ref.read(sessionRepositoryProvider).add(
            bookId: _book.id,
            seconds: seconds,
            chars: chars,
          );
    } catch (_) {}
  }

  int get sessionSeconds => _sessionSeconds;

  /// 阅读纸张色由页面自行应用，不走主题。
  PaperTone get paper => _settings.paper;
}
