import 'dart:async';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:window_manager/window_manager.dart';

import '../../../core/pagination/paginator.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/iterable_x.dart';
import '../../../core/storage/repositories/providers.dart';
import '../../../shared/models/book_source.dart';
import '../../../shared/widgets/bar_action.dart';
import '../../../shared/widgets/paper_tone_picker.dart';
import '../../../shared/widgets/states.dart';
import '../../settings/domain/app_settings.dart';
import '../../settings/domain/settings_keys.dart';
import '../../settings/presentation/settings_controller.dart';
import '../domain/reader_state.dart';
import 'reader_controller.dart';
import 'reader_cache_sheet.dart';
import 'reader_settings_sheet.dart';
import 'toc_sheet.dart';

class ReaderPage extends ConsumerStatefulWidget {
  const ReaderPage({super.key, required this.bookId, this.openToc = false});

  final String bookId;
  final bool openToc;

  @override
  ConsumerState<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends ConsumerState<ReaderPage> {
  final ScrollController _scroll = ScrollController();
  Timer? _menuTimer;
  int _lastChapter = -1;
  bool _restoringScroll = false;
  double? _dragValue;
  Timer? _sleepTimer;
  int _armedSleepMinutes = -1;
  Timer? _autoScrollTimer;
  bool _autoScrolling = false;
  // 亮度热区调整后的即时数值反馈，短暂显示后自动消失。
  double? _brightnessFeedback;
  Timer? _brightnessFeedbackTimer;
  // 翻页控制器按（章 + 分页数）身份绑定；身份变化即重建并定位当前页。
  PageController? _pager;
  int _pagerIdentity = -1;
  DateTime _edgeTurnAt = DateTime.now();
  // Riverpod 禁止在 dispose 阶段使用 ref；控制器在 initState 解析一次后缓存。
  late final ReaderController _controller;

  @override
  void initState() {
    super.initState();
    _controller = ref.read(readerControllerProvider(widget.bookId).notifier);
    HardwareKeyboard.instance.addHandler(_onKey);
    _applyImmersive(ref.read(settingsProvider).immersive);
    _armSleepTimer(ref.read(settingsProvider).sleepTimerMinutes);
    if (widget.openToc) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ref
            .read(readerControllerProvider(widget.bookId).notifier)
            .showToc(true);
      });
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _menuTimer?.cancel();
    _sleepTimer?.cancel();
    _autoScrollTimer?.cancel();
    _brightnessFeedbackTimer?.cancel();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _scroll.dispose();
    _pager?.dispose();
    _controller.saveNow();
    unawaited(_controller.commitSession());
    super.dispose();
  }

  PageController _pagerFor(ReaderState state) {
    final int identity = Object.hash(state.chapterIndex, state.pages.length);
    if (_pager == null || _pagerIdentity != identity) {
      final PageController? old = _pager;
      if (old != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
      }
      _pagerIdentity = identity;
      _pager = PageController(
        initialPage: clampIndex(state.pageIndex, state.pages.length),
      );
    }
    return _pager!;
  }

  void _syncPager(ReaderState state) {
    final PageController? pager = _pager;
    if (pager == null || !pager.hasClients) return;
    final int target = clampIndex(state.pageIndex, state.pages.length);
    if ((pager.page ?? target.toDouble()).round() == target) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // 身份可能在等待期间又变过（重排完成重建了控制器），旧控制器直接弃用。
      if (!mounted || _pager != pager || !pager.hasClients) return;
      if ((pager.page ?? target.toDouble()).round() != target) {
        pager.jumpToPage(target);
      }
    });
  }

  void _onPageChanged(int index) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(readerControllerProvider(widget.bookId).notifier).setPage(index);
    });
  }

  bool _onPagerOverscroll(
    OverscrollNotification n,
    ReaderState state,
    ReaderController controller,
  ) {
    final DateTime now = DateTime.now();
    if (state.loading ||
        now.difference(_edgeTurnAt) < const Duration(milliseconds: 800)) {
      return false;
    }
    if (n.overscroll > 40 && state.hasNext) {
      _edgeTurnAt = now;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) controller.nextPage();
      });
    } else if (n.overscroll < -40 && state.hasPrev) {
      _edgeTurnAt = now;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) controller.previousPage();
      });
    }
    return false;
  }

  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    if (!mounted) return false;
    final BuildContext? focusContext =
        FocusManager.instance.primaryFocus?.context;
    if (focusContext != null &&
        (focusContext.widget is EditableText ||
            focusContext.findAncestorWidgetOfExactType<EditableText>() !=
                null)) {
      return false;
    }
    if (ModalRoute.of(context)?.isCurrent == false) return false;
    final ReaderState? state =
        ref.read(readerControllerProvider(widget.bookId)).valueOrNull;
    if (state == null) return false;
    final ReaderController controller =
        ref.read(readerControllerProvider(widget.bookId).notifier);
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      if (state.tocVisible) {
        controller.showToc(false);
      } else if (state.settingsVisible) {
        controller.showSettings(false);
      } else {
        controller.hideMenu();
      }
      return true;
    }
    if (state.tocVisible || state.settingsVisible) return false;
    if (event.logicalKey == LogicalKeyboardKey.audioVolumeUp &&
        ref.read(settingsProvider).volumeKeys) {
      if (ref.read(settingsProvider).isScrollMode) {
        _scrollBy(1);
      } else {
        controller.nextPage();
      }
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.audioVolumeDown &&
        ref.read(settingsProvider).volumeKeys) {
      if (ref.read(settingsProvider).isScrollMode) {
        _scrollBy(-1);
      } else {
        controller.previousPage();
      }
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.bracketLeft) {
      controller.previousChapter();
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.bracketRight) {
      controller.nextChapter();
      return true;
    }
    final bool command = HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;
    if (event.logicalKey == LogicalKeyboardKey.keyT ||
        (command && event.logicalKey == LogicalKeyboardKey.keyF)) {
      controller.showToc(!(state.tocVisible));
      return true;
    }
    if (command &&
        (event.logicalKey == LogicalKeyboardKey.equal ||
            event.logicalKey == LogicalKeyboardKey.add)) {
      _bumpFontSize(1);
      return true;
    }
    if (command &&
        (event.logicalKey == LogicalKeyboardKey.minus ||
            event.logicalKey == LogicalKeyboardKey.numpadSubtract)) {
      _bumpFontSize(-1);
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.keyF && !command) {
      _toggleFullscreen();
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.slash) {
      _showShortcutsHelp();
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowRight ||
        event.logicalKey == LogicalKeyboardKey.pageDown ||
        event.logicalKey == LogicalKeyboardKey.space) {
      if (ref.read(settingsProvider).isScrollMode) {
        _scrollBy(1);
      } else {
        controller.nextPage();
      }
      return true;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft ||
        event.logicalKey == LogicalKeyboardKey.pageUp) {
      if (ref.read(settingsProvider).isScrollMode) {
        _scrollBy(-1);
      } else {
        controller.previousPage();
      }
      return true;
    }
    return false;
  }

  double _scrollStep() {
    if (!_scroll.hasClients) return 400;
    return (_scroll.position.viewportDimension * 0.85).clamp(200.0, 900.0);
  }

  void _scrollBy(double direction) {
    _scrollTo(_scroll.offset + direction * _scrollStep());
  }

  void _bumpFontSize(double delta) {
    final AppSettings settings = ref.read(settingsProvider);
    final double next = (settings.fontSize + delta).clamp(12, 36).toDouble();
    if (next == settings.fontSize) return;
    ref.read(settingsProvider.notifier).set(SettingsKeys.fontSize, next);
  }

  Future<void> _toggleFullscreen() async {
    if (kIsWeb) return;
    if (!(Platform.isWindows || Platform.isLinux || Platform.isMacOS)) return;
    try {
      final bool full = await windowManager.isFullScreen();
      await windowManager.setFullScreen(!full);
    } catch (_) {}
  }

  void _applyImmersive(bool immersive) {
    SystemChrome.setEnabledSystemUIMode(
      immersive ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
  }

  void _armSleepTimer(int minutes) {
    _sleepTimer?.cancel();
    _armedSleepMinutes = minutes;
    if (minutes <= 0) return;
    _scheduleSleep(Duration(minutes: minutes));
  }

  void _scheduleSleep(Duration delay) {
    _sleepTimer = Timer(delay, () async {
      if (!mounted) return;
      ref.read(readerControllerProvider(widget.bookId).notifier).hideMenu();
      final String? action = await showDialog<String>(
        context: context,
        builder: (BuildContext context) => AlertDialog(
          title: const Text('睡眠定时'),
          content: const Text('阅读时间到了，休息一下吧。'),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop('later'),
              child: const Text('再睡 15 分钟'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop('continue'),
              child: const Text('继续阅读'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop('exit'),
              child: const Text('退出阅读'),
            ),
          ],
        ),
      );
      if (!mounted) return;
      switch (action) {
        case 'later':
          _scheduleSleep(const Duration(minutes: 15));
          return;
        case 'continue':
          _sleepTimer?.cancel();
          return;
        case 'exit':
          context.pop();
          return;
        default:
          return;
      }
    });
  }

  void _toggleAutoScroll(AppSettings settings) {
    setState(() => _autoScrolling = !_autoScrolling);
    _autoScrollTimer?.cancel();
    if (!_autoScrolling) return;
    final double lineHeight = settings.fontSize * settings.lineHeight;
    final double linesPerSecond = settings.autoScrollSpeed / 40 / 60;
    final double pxPerFrame = lineHeight * linesPerSecond * 0.016;
    _autoScrollTimer = Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (!_scroll.hasClients) return;
      final double max = _scroll.position.maxScrollExtent;
      final double next = _scroll.offset + pxPerFrame;
      if (next < max) {
        _scroll.jumpTo(next);
        return;
      }
      final ReaderState? state =
          ref.read(readerControllerProvider(widget.bookId)).valueOrNull;
      if (settings.autoLoadNext && (state?.hasNext ?? false)) {
        ref
            .read(readerControllerProvider(widget.bookId).notifier)
            .nextChapter();
        return;
      }
      _scroll.jumpTo(max);
      setState(() => _autoScrolling = false);
      _autoScrollTimer?.cancel();
    });
  }

  void _scrollTo(double offset) {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(
      offset.clamp(0, _scroll.position.maxScrollExtent),
      duration: Motion.page,
      curve: Motion.curve,
    );
  }

  @override
  Widget build(BuildContext context) {
    final AsyncValue<ReaderState> async =
        ref.watch(readerControllerProvider(widget.bookId));
    final AppSettings settings = ref.watch(settingsProvider);

    ref.listen<AsyncValue<ReaderState>>(readerControllerProvider(widget.bookId),
        (AsyncValue<ReaderState>? prev, AsyncValue<ReaderState> next) {
      final bool was = prev?.valueOrNull?.menuVisible ?? false;
      final bool now = next.valueOrNull?.menuVisible ?? false;
      if (!was && now) {
        _scheduleAutoHide();
      } else if (was && !now) {
        _menuTimer?.cancel();
      }
    });

    if (settings.sleepTimerMinutes != _armedSleepMinutes) {
      _armSleepTimer(settings.sleepTimerMinutes);
    }

    return async.when(
      loading: () => Scaffold(
        backgroundColor: settings.paper.background,
        body: Center(
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: settings.paper.ink.withOpacity(0.5),
            ),
          ),
        ),
      ),
      error: (Object error, StackTrace stack) => Scaffold(
        backgroundColor: context.colors.surface,
        appBar: AppBar(title: const Text('打开失败')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(Space.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                InlineError(
                  message: '本书加载失败',
                  detail: '$error',
                  onRetry: () =>
                      ref.invalidate(readerControllerProvider(widget.bookId)),
                ),
                const SizedBox(height: Space.l),
                OutlinedButton(
                    onPressed: () => context.pop(), child: const Text('返回书架')),
              ],
            ),
          ),
        ),
      ),
      data: (ReaderState state) => _buildReader(state, settings),
    );
  }

  Widget _buildReader(ReaderState state, AppSettings settings) {
    return PopScope(
      canPop: !settings.exitConfirm,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (didPop) return;
        _exit();
      },
      child: _buildReaderBody(state, settings),
    );
  }

  Future<void> _exit() async {
    final AppSettings settings = ref.read(settingsProvider);
    if (settings.exitConfirm) {
      final bool? confirmed = await showDialog<bool>(
        context: context,
        builder: (BuildContext context) => AlertDialog(
          title: const Text('退出阅读？'),
          content: const Text('阅读进度已自动保存。'),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('继续阅读'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('退出'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    await ref.read(readerControllerProvider(widget.bookId).notifier).saveNow();
    if (mounted) Navigator.of(context).pop();
  }

  Widget _buildReaderBody(ReaderState state, AppSettings settings) {
    if (state.text.isEmpty && state.loading == false && state.error != null) {
      return _errorView(state, settings);
    }
    if (_lastChapter != state.chapterIndex) {
      _lastChapter = state.chapterIndex;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) _scroll.jumpTo(0);
      });
    }
    final PaperTone paper = settings.paper;
    return Scaffold(
      backgroundColor: paper.background,
      body: Stack(
        children: <Widget>[
          Positioned.fill(
            child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                final double scale = MediaQuery.textScalerOf(context).scale(1);
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  ref
                      .read(readerControllerProvider(widget.bookId).notifier)
                      .applyLayout(
                        width: constraints.maxWidth,
                        height: constraints.maxHeight,
                        textScale: scale,
                      );
                });
                return _content(state, settings, constraints);
              },
            ),
          ),
          if (settings.eyeCare) _warmOverlay(settings),
          if (settings.brightness < 0.999) _dimOverlay(1 - settings.brightness),
          if (_brightnessFeedback != null) _brightnessBadge(),
          AnimatedPositioned(
            duration: Motion.readerMenu,
            curve: Motion.curve,
            left: 0,
            right: 0,
            top: state.menuVisible ? 0 : -120,
            child: _topBar(state, settings),
          ),
          AnimatedPositioned(
            duration: Motion.readerMenu,
            curve: Motion.curve,
            left: 0,
            right: 0,
            bottom: state.menuVisible ? 0 : -220,
            child: _bottomBar(state, settings),
          ),
          if (state.loading)
            const Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: LinearProgressIndicator(
                minHeight: 2,
                backgroundColor: BrandColor.transparent,
              ),
            ),
          if (state.tocVisible)
            Positioned.fill(
              child: TocSheet(
                chapters: state.chapters,
                currentIndex: state.chapterIndex,
                onSelect: (int index) {
                  ref.read(readerControllerProvider(widget.bookId).notifier)
                    ..showToc(false)
                    ..goToChapter(index);
                },
                onClose: () => ref
                    .read(readerControllerProvider(widget.bookId).notifier)
                    .showToc(false),
              ),
            ),
        ],
      ),
    );
  }

  Widget _content(
      ReaderState state, AppSettings settings, BoxConstraints constraints) {
    final ReaderController controller =
        ref.read(readerControllerProvider(widget.bookId).notifier);
    final TextStyle base = _textStyle(settings);

    final Widget body = settings.isScrollMode
        ? _scrollBody(state, settings, base)
        : _pageBody(state, settings, base);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapUp: (TapUpDetails details) =>
          _handleTap(details, state, settings, constraints, controller),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          settings.marginLeft,
          settings.marginTop,
          settings.marginRight,
          settings.marginBottom,
        ),
        child: body,
      ),
    );
  }

  TextStyle _textStyle(AppSettings settings) {
    final PaperTone paper = settings.paper;
    final double scale = MediaQuery.textScalerOf(context).scale(1);
    return TextStyle(
      fontSize: settings.fontSize * scale,
      height: settings.lineHeight,
      letterSpacing: settings.letterSpacing,
      color: paper.ink,
      fontWeight: _weight(settings.fontWeight),
      fontFamilyFallback: ReaderFonts.fallbackFor(settings.fontFamilyId),
    );
  }

  FontWeight _weight(int value) {
    for (final FontWeight w in FontWeight.values) {
      if (w.value == value) return w;
    }
    return FontWeight.w400;
  }

  Widget _pageBody(ReaderState state, AppSettings settings, TextStyle base) {
    if (state.pages.isEmpty) {
      if (state.loading) {
        return Center(
          child: SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 1.6,
              color: settings.paper.ink.withOpacity(0.4),
            ),
          ),
        );
      }
      return _paragraphs(state.text, settings, base, 0, clip: true);
    }
    final ReaderController controller =
        ref.read(readerControllerProvider(widget.bookId).notifier);
    final PageController pager = _pagerFor(state);
    _syncPager(state);
    return NotificationListener<OverscrollNotification>(
      onNotification: (OverscrollNotification n) =>
          _onPagerOverscroll(n, state, controller),
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(
          dragDevices: const <PointerDeviceKind>{
            PointerDeviceKind.touch,
            PointerDeviceKind.mouse,
            PointerDeviceKind.stylus,
          },
        ),
        child: PageView.builder(
          key: ValueKey<int>(_pagerIdentity),
          controller: pager,
          itemCount: state.pages.length,
          physics: settings.pageAnimation == PageAnimations.none
              ? const NeverScrollableScrollPhysics()
              : const PageScrollPhysics(),
          onPageChanged: _onPageChanged,
          itemBuilder: (BuildContext context, int index) {
            final PageRange range =
                state.pages[clampIndex(index, state.pages.length)];
            final String pageText = range.start >= state.text.length
                ? ''
                : state.text.substring(range.start,
                    range.end.clamp(range.start, state.text.length));
            final bool startsParagraph =
                range.start == 0 || state.text[range.start - 1] == '\n';
            return _pageColumn(
                state, settings, base, pageText, startsParagraph, index);
          },
        ),
      ),
    );
  }

  Widget _pageColumn(
    ReaderState state,
    AppSettings settings,
    TextStyle base,
    String pageText,
    bool startsParagraph,
    int pageIndex,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (settings.showChapterTitle && pageIndex == 0)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.m),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                if (settings.showVolumeTitle &&
                    (state.chapter?.volumeTitle ?? '').isNotEmpty)
                  Text(
                    state.chapter!.volumeTitle!,
                    style: base.copyWith(
                      fontSize: base.fontSize! * 0.66,
                      color: settings.paper.subInk,
                      height: 1.6,
                    ),
                  ),
                Text(
                  state.chapter?.title ?? '',
                  style: base.copyWith(
                    fontSize: base.fontSize! * 0.92,
                    fontWeight: FontWeight.w600,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: _paragraphs(
            pageText,
            settings,
            base,
            startsParagraph ? settings.firstLineIndent.round() : 0,
            clip: true,
          ),
        ),
        _footer(state, settings, base, pageIndex),
      ],
    );
  }

  Widget _paragraphs(
    String text,
    AppSettings settings,
    TextStyle base,
    int indent, {
    bool clip = false,
  }) {
    final List<String> paragraphs = text.split('\n');
    while (paragraphs.length > 1 && paragraphs.last.trim().isEmpty) {
      paragraphs.removeLast();
    }
    final List<Widget> children = <Widget>[];
    for (int i = 0; i < paragraphs.length; i++) {
      final String paragraph = paragraphs[i];
      if (paragraph.trim().isEmpty) {
        children.add(SizedBox(height: base.fontSize! * settings.lineHeight));
        continue;
      }
      final String body =
          i == 0 && indent > 0 ? '${'　' * indent}$paragraph' : paragraph;
      children.add(
        Text(
          body,
          textAlign: settings.justify ? TextAlign.justify : TextAlign.start,
          style: base,
        ),
      );
      if (i != paragraphs.length - 1) {
        children.add(SizedBox(height: settings.paragraphSpacing));
      }
    }
    final Widget column = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
    if (!clip) return column;
    // 预算为估算值：用不可滚动 ScrollView 提供无界高度，超出部分由 viewport 裁剪。
    return SingleChildScrollView(
      physics: const NeverScrollableScrollPhysics(),
      clipBehavior: Clip.hardEdge,
      child: column,
    );
  }

  Widget _scrollBody(ReaderState state, AppSettings settings, TextStyle base) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients || _restoringScroll) return;
      if (state.charOffset > 0 &&
          _scroll.offset == 0 &&
          state.text.isNotEmpty) {
        _restoringScroll = true;
        final double max = _scroll.position.maxScrollExtent;
        final double target =
            max * (state.charOffset / state.text.length).clamp(0.0, 1.0);
        if (target > 0) _scroll.jumpTo(target);
        _restoringScroll = false;
      }
    });

    return Listener(
      onPointerUp: (_) => _commitScroll(state),
      child: NotificationListener<ScrollNotification>(
        onNotification: (ScrollNotification n) {
          if (n.metrics.maxScrollExtent > 0) {
            final double fraction =
                (n.metrics.pixels / n.metrics.maxScrollExtent).clamp(0.0, 1.0);
            _pendingFraction = fraction;
            _commitThrottle ??= Timer(const Duration(milliseconds: 300), () {
              _commitThrottle = null;
              final double? f = _pendingFraction;
              if (f != null && mounted) {
                ref
                    .read(readerControllerProvider(widget.bookId).notifier)
                    .updateScrollPosition(f);
              }
            });
          }
          if (n.metrics.extentAfter < 40 &&
              settings.autoLoadNext &&
              !state.loading) {
            final ReaderController controller =
                ref.read(readerControllerProvider(widget.bookId).notifier);
            if (state.hasNext) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) controller.nextChapter();
              });
            }
          }
          return false;
        },
        child: ListView.builder(
          controller: _scroll,
          physics: const ClampingScrollPhysics(),
          itemCount: _scrollParagraphs(state.text).length + 5,
          itemBuilder: (BuildContext context, int index) {
            final List<String> paragraphs = _scrollParagraphs(state.text);
            if (index == 0) return _scrollHeader(state, settings, base);
            final int p = index - 1;
            if (p < paragraphs.length) {
              final String paragraph = paragraphs[p];
              if (paragraph.trim().isEmpty) {
                return SizedBox(height: base.fontSize! * settings.lineHeight);
              }
              final bool first = p == 0 && settings.firstLineIndent.round() > 0;
              final String body = first
                  ? '${'　' * settings.firstLineIndent.round()}$paragraph'
                  : paragraph;
              return Padding(
                padding: EdgeInsets.only(bottom: settings.paragraphSpacing),
                child: Text(
                  body,
                  textAlign:
                      settings.justify ? TextAlign.justify : TextAlign.start,
                  style: base,
                ),
              );
            }
            final int tail = index - paragraphs.length - 1;
            switch (tail) {
              case 0:
                return SizedBox(
                    height: base.fontSize! * settings.lineHeight * 2);
              case 1:
                return Text(
                  state.hasNext ? '← 上滑继续阅读下一章' : '— 本书已读完 —',
                  textAlign: TextAlign.center,
                  style: base.copyWith(
                    fontSize: 12,
                    color: settings.paper.subInk,
                  ),
                );
              case 2:
                return const SizedBox(height: Space.xxl);
              default:
                return const SizedBox.shrink();
            }
          },
        ),
      ),
    );
  }

  String? _paraCacheText;
  List<String> _paraCache = const <String>[];

  List<String> _scrollParagraphs(String text) {
    if (_paraCacheText == text) return _paraCache;
    _paraCacheText = text;
    _paraCache = text.split('\n');
    return _paraCache;
  }

  Widget _scrollHeader(
    ReaderState state,
    AppSettings settings,
    TextStyle base,
  ) {
    if (!settings.showChapterTitle) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (settings.showVolumeTitle &&
            (state.chapter?.volumeTitle ?? '').isNotEmpty)
          Text(
            state.chapter!.volumeTitle!,
            style: base.copyWith(
              fontSize: base.fontSize! * 0.66,
              color: settings.paper.subInk,
            ),
          ),
        Text(
          state.chapter?.title ?? '',
          style: base.copyWith(
            fontSize: base.fontSize! * 0.92,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: Space.l),
      ],
    );
  }

  double? _pendingFraction;
  Timer? _commitThrottle;

  void _commitScroll(ReaderState state) {
    if (state.loading) return;
    final double? fraction = _pendingFraction;
    if (fraction == null) return;
    ref
        .read(readerControllerProvider(widget.bookId).notifier)
        .updateScrollPosition(fraction);
  }

  void _handleTap(
    TapUpDetails details,
    ReaderState state,
    AppSettings settings,
    BoxConstraints constraints,
    ReaderController controller,
  ) {
    final double w = constraints.maxWidth;
    final double h = constraints.maxHeight;
    final double x = details.localPosition.dx;
    final double y = details.localPosition.dy;

    if (state.menuVisible) {
      controller.toggleMenu();
      return;
    }

    if (y < h * 0.12) {
      _adjustBrightness(0.08);
      return;
    }
    if (y > h * 0.88) {
      _adjustBrightness(-0.08);
      return;
    }
    final bool invert = settings.clickMap == ReaderClickMap.inverted;
    if (x < w * 0.3) {
      if (invert) {
        controller.toggleMenu();
      } else if (settings.isScrollMode) {
        _scrollBy(-1);
      } else {
        controller.previousPage();
      }
      return;
    }
    if (x > w * 0.7) {
      if (invert) {
        controller.toggleMenu();
      } else if (settings.isScrollMode) {
        _scrollBy(1);
      } else {
        controller.nextPage();
      }
      return;
    }
    controller.toggleMenu();
  }

  void _adjustBrightness(double delta) {
    final double current = ref.read(settingsProvider).brightness;
    final double next = (current + delta).clamp(0.3, 1.0);
    if (next == current) return;
    ref.read(settingsProvider.notifier).set(SettingsKeys.brightness, next);
    setState(() => _brightnessFeedback = next);
    _brightnessFeedbackTimer?.cancel();
    _brightnessFeedbackTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _brightnessFeedback = null);
    });
  }

  Widget _brightnessBadge() {
    return Positioned(
      top: Space.xl,
      left: 0,
      right: 0,
      child: IgnorePointer(
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(
                horizontal: Space.m, vertical: Space.xs),
            decoration: BoxDecoration(
              color: BrandColor.scrim,
              borderRadius: BorderRadius.circular(Radii.pill),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Icon(Icons.brightness_6_outlined,
                    size: 14, color: BrandColor.onPrimary),
                const SizedBox(width: Space.xs),
                Text(
                  '${(_brightnessFeedback! * 100).round()}%',
                  style: const TextStyle(
                    fontSize: 12,
                    color: BrandColor.onPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _dragPreview(ReaderState state) {
    final int total = state.chapters.length;
    if (total == 0) return '';
    final int index = ((_dragValue ?? 0) * total).floor().clamp(0, total - 1);
    return '第 ${index + 1} 章 · ${state.chapters[index].title}';
  }

  void _scheduleAutoHide() {
    _menuTimer?.cancel();
    final int seconds = ref.read(settingsProvider).menuAutoHide.inSeconds;
    _menuTimer = Timer(Duration(seconds: seconds), () {
      if (!mounted) return;
      ref.read(readerControllerProvider(widget.bookId).notifier).hideMenu();
    });
  }

  Widget _topBar(ReaderState state, AppSettings settings) {
    final PaperTone paper = settings.paper;
    return IgnorePointer(
      ignoring: !state.menuVisible,
      child: AnimatedOpacity(
        opacity: state.menuVisible ? 1 : 0,
        duration: Motion.readerMenu,
        child: Material(
          color: paper.background,
          elevation: 0,
          child: Listener(
            onPointerDown: (_) => _scheduleAutoHide(),
            onPointerMove: (_) => _scheduleAutoHide(),
            child: SafeArea(
              bottom: false,
              child: Container(
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: paper.hairline)),
                ),
                padding: const EdgeInsets.symmetric(
                    horizontal: Space.xs, vertical: Space.xs),
                child: Row(
                  children: <Widget>[
                    IconButton(
                      tooltip: '返回书架',
                      onPressed: _exit,
                      icon: Icon(Icons.arrow_back_rounded,
                          color: paper.ink, size: 21),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            state.book.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.texts.bodyMedium?.copyWith(
                              color: paper.ink,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            state.chapter?.title ?? '',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.texts.labelSmall?.copyWith(
                              color: paper.ink.withOpacity(0.6),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (!state.book.isLocal)
                      IconButton(
                        tooltip: '缓存章节',
                        onPressed: () {
                          _menuTimer?.cancel();
                          showReaderCacheSheet(
                            context,
                            book: state.book,
                            chapters: state.chapters,
                            currentIndex: state.chapterIndex,
                          );
                        },
                        icon: Icon(Icons.download_for_offline_outlined,
                            color: paper.ink, size: 20),
                      ),
                    IconButton(
                      tooltip: '换源',
                      onPressed: state.book.isLocal
                          ? null
                          : () => _switchSource(state),
                      icon: Icon(Icons.swap_horiz_rounded,
                          color: paper.ink, size: 20),
                    ),
                    IconButton(
                      tooltip: '目录',
                      onPressed: () {
                        ref
                            .read(readerControllerProvider(widget.bookId)
                                .notifier)
                            .showToc(true);
                        _menuTimer?.cancel();
                      },
                      icon:
                          Icon(Icons.list_rounded, color: paper.ink, size: 21),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _bottomBar(ReaderState state, AppSettings settings) {
    final PaperTone paper = settings.paper;
    final ReaderController controller =
        ref.read(readerControllerProvider(widget.bookId).notifier);
    final double chapterCount =
        state.chapters.isEmpty ? 1 : state.chapters.length.toDouble();
    final double chapterFraction = state.pages.isEmpty
        ? state.chapterIndex / chapterCount
        : (state.chapterIndex + state.pageIndex / state.pageCount) /
            chapterCount;
    final double sliderValue = _dragValue ?? chapterFraction;
    return IgnorePointer(
      ignoring: !state.menuVisible,
      child: AnimatedOpacity(
        opacity: state.menuVisible ? 1 : 0,
        duration: Motion.readerMenu,
        child: SafeArea(
          top: false,
          child: Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.m),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Container(
                  decoration: BoxDecoration(
                    color: paper.background,
                    borderRadius: BorderRadius.circular(Shapes.card),
                    border: Border.all(color: paper.hairline),
                    boxShadow: Shadows.panel,
                  ),
                  child: Material(
                    type: MaterialType.transparency,
                    child: Listener(
                      onPointerDown: (_) => _scheduleAutoHide(),
                      onPointerMove: (_) => _scheduleAutoHide(),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(
                            Space.l, Space.xs, Space.l, Space.xxs),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            if (_dragValue != null)
                              Padding(
                                padding:
                                    const EdgeInsets.only(bottom: Space.xs),
                                child: Text(
                                  _dragPreview(state),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.texts.labelSmall?.copyWith(
                                    color: paper.ink.withOpacity(0.75),
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            Row(
                              children: <Widget>[
                                Text(
                                  state.progressLabel,
                                  style: context.texts.labelSmall?.copyWith(
                                      color: paper.ink.withOpacity(0.6)),
                                ),
                                Expanded(
                                  child: SliderTheme(
                                    data: SliderTheme.of(context).copyWith(
                                      activeTrackColor:
                                          paper.ink.withOpacity(0.55),
                                      inactiveTrackColor:
                                          paper.ink.withOpacity(0.16),
                                      thumbColor: paper.ink,
                                      overlayColor: paper.ink.withOpacity(0.08),
                                      trackHeight: 2,
                                      thumbShape: const RoundSliderThumbShape(
                                          enabledThumbRadius: 5),
                                      overlayShape:
                                          const RoundSliderOverlayShape(
                                              overlayRadius: 12),
                                    ),
                                    child: Semantics(
                                      label: '阅读进度',
                                      value:
                                          '${(sliderValue.clamp(0.0, 1.0) * 100).round()}%'
                                          '（共 ${state.chapters.length} 章）',
                                      child: Slider(
                                        value: sliderValue
                                            .clamp(0.0, 1.0)
                                            .toDouble(),
                                        onChanged: (double v) =>
                                            setState(() => _dragValue = v),
                                        onChangeEnd: (double v) {
                                          setState(() => _dragValue = null);
                                          final int target = clampIndex(
                                              (v * state.chapters.length)
                                                  .floor(),
                                              state.chapters.length);
                                          controller.goToChapter(target);
                                        },
                                      ),
                                    ),
                                  ),
                                ),
                                Text(
                                  formatPercent(
                                      chapterFraction.clamp(0.0, 1.0)),
                                  style: context.texts.labelSmall?.copyWith(
                                      color: paper.ink.withOpacity(0.6)),
                                ),
                              ],
                            ),
                            const SizedBox(height: Space.xs),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: <Widget>[
                                IconBarAction(
                                  icon: Icons.menu_book_outlined,
                                  label: '目录',
                                  color: paper.ink.withOpacity(0.8),
                                  onTap: () => controller.showToc(true),
                                ),
                                if (settings.isScrollMode)
                                  IconBarAction(
                                    icon: _autoScrolling
                                        ? Icons.pause_circle_outline_rounded
                                        : Icons.play_circle_outline_rounded,
                                    label: _autoScrolling ? '暂停' : '自动',
                                    color: paper.ink.withOpacity(0.8),
                                    onTap: () => _toggleAutoScroll(settings),
                                  ),
                                IconBarAction(
                                  icon: Icons.text_fields_rounded,
                                  label: '排版',
                                  color: paper.ink.withOpacity(0.8),
                                  onTap: () async {
                                    controller.showSettings(true);
                                    await showReaderSettingsSheet(context, ref);
                                    controller.showSettings(false);
                                  },
                                ),
                                IconBarAction(
                                  icon: Icons.brightness_6_outlined,
                                  label: '亮度',
                                  color: paper.ink.withOpacity(0.8),
                                  onTap: () => _showBrightness(settings),
                                ),
                                IconBarAction(
                                  icon: Icons.palette_outlined,
                                  label: '背景',
                                  color: paper.ink.withOpacity(0.8),
                                  onTap: () => _showPapers(),
                                ),
                                IconBarAction(
                                  icon: Icons.settings_outlined,
                                  label: '设置',
                                  color: paper.ink.withOpacity(0.8),
                                  onTap: () => context.push('/settings/reader'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _footer(
    ReaderState state,
    AppSettings settings,
    TextStyle base,
    int pageIndex,
  ) {
    if (settings.progressDisplay == 'none') return const SizedBox.shrink();
    final String label = switch (settings.progressDisplay) {
      'page' => '$pageIndex / ${state.pages.length}',
      'chapter' => '${state.chapterIndex + 1}/${state.chapters.length}',
      _ => formatPercent(state.percent),
    };
    return Padding(
      padding: const EdgeInsets.only(top: Space.s),
      child: Text(
        label,
        textAlign: TextAlign.center,
        style: context.texts.labelSmall
            ?.copyWith(color: settings.paper.ink.withOpacity(0.42)),
      ),
    );
  }

  Widget _warmOverlay(AppSettings settings) {
    return Positioned.fill(
      child: IgnorePointer(
        child: ColoredBox(
          color: BrandColor.warning.withOpacity(settings.eyeCareWarmth * 0.16),
        ),
      ),
    );
  }

  Widget _dimOverlay(double strength) {
    return Positioned.fill(
      child: IgnorePointer(
        child: ColoredBox(color: BrandColor.scrim.withOpacity(strength * 0.75)),
      ),
    );
  }

  Widget _errorView(ReaderState state, AppSettings settings) {
    return Scaffold(
      backgroundColor: settings.paper.background,
      appBar: AppBar(
        backgroundColor: settings.paper.background,
        foregroundColor: settings.paper.ink,
        title: Text(state.chapter?.title ?? state.book.title),
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(Space.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(Icons.cloud_off_rounded,
                  size: 30, color: settings.paper.ink.withOpacity(0.5)),
              const SizedBox(height: Space.m),
              Text(
                state.error ?? '加载失败',
                textAlign: TextAlign.center,
                style: TextStyle(color: settings.paper.ink, fontSize: 14),
              ),
              if ((state.errorHint ?? '').isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: Space.xs),
                  child: Text(
                    state.errorHint!,
                    textAlign: TextAlign.center,
                    style:
                        TextStyle(color: settings.paper.subInk, fontSize: 11.5),
                  ),
                ),
              const SizedBox(height: Space.xl),
              Wrap(
                spacing: Space.s,
                children: <Widget>[
                  OutlinedButton(
                    onPressed: () => ref
                        .read(readerControllerProvider(widget.bookId).notifier)
                        .retry(),
                    child: const Text('重试'),
                  ),
                  if (!state.book.isLocal)
                    OutlinedButton(
                      onPressed: () => _switchSource(state),
                      child: const Text('换源'),
                    ),
                  if (state.hasPrev)
                    OutlinedButton(
                      onPressed: () => ref
                          .read(
                              readerControllerProvider(widget.bookId).notifier)
                          .previousChapter(),
                      child: const Text('上一章'),
                    ),
                  if (state.hasNext)
                    OutlinedButton(
                      onPressed: () => ref
                          .read(
                              readerControllerProvider(widget.bookId).notifier)
                          .nextChapter(),
                      child: const Text('下一章'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showShortcutsHelp() async {
    await showDialog<void>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('键盘快捷键'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _shortcutRow('← / → / 空格 / PgUp / PgDn', '翻页或滚动'),
            _shortcutRow('[ / ]', '上一章 / 下一章'),
            _shortcutRow('T 或 Ctrl+F', '目录'),
            _shortcutRow('Ctrl + = / -', '字号增减'),
            _shortcutRow('F', '全屏切换'),
            _shortcutRow('音量键（可开关）', '翻页或滚动'),
            _shortcutRow('ESC', '收起菜单'),
          ],
        ),
        actions: <Widget>[
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  Widget _shortcutRow(String keys, String description) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.xxs),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 190,
            child: Text(keys, style: context.texts.labelMedium),
          ),
          Expanded(
            child: Text(
              description,
              style: context.texts.bodySmall?.copyWith(
                color: context.colors.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showBrightness(AppSettings settings) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (BuildContext context) => Consumer(
        builder: (BuildContext context, WidgetRef ref, Widget? child) {
          final AppSettings current = ref.watch(settingsProvider);
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.l),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      const Icon(Icons.brightness_low_rounded, size: 18),
                      Expanded(
                        child: Slider(
                          value: current.brightness,
                          min: 0.3,
                          max: 1,
                          onChanged: (double v) => ref
                              .read(settingsProvider.notifier)
                              .set(SettingsKeys.brightness, v),
                        ),
                      ),
                      const Icon(Icons.brightness_high_rounded, size: 18),
                    ],
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('护眼模式'),
                    subtitle: const Text('降低色温，仅在阅读页生效'),
                    value: current.eyeCare,
                    onChanged: (bool v) => ref
                        .read(settingsProvider.notifier)
                        .set(SettingsKeys.eyeCare, v),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _showPapers() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (BuildContext context) => Consumer(
        builder: (BuildContext context, WidgetRef ref, Widget? child) {
          final AppSettings current = ref.watch(settingsProvider);
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.l),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.m),
                    child: Text('纸张', style: context.texts.titleSmall),
                  ),
                  PaperTonePicker(
                    selectedId: current.paper.id,
                    onSelected: (String id) => ref
                        .read(settingsProvider.notifier)
                        .set(SettingsKeys.paperId, id),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _switchSource(ReaderState state) async {
    bool cancelled = false;
    final ValueNotifier<(int, int)> progress =
        ValueNotifier<(int, int)>((0, 0));
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext dialogContext) => _SourceSearchProgressDialog(
        progress: progress,
        onCancel: () {
          cancelled = true;
          Navigator.of(dialogContext).pop();
        },
      ),
    );
    List<SourceBook> results = const <SourceBook>[];
    try {
      results = await ref
          .read(readerControllerProvider(widget.bookId).notifier)
          .findAlternativeSources(
            onProgress: (int done, int total) => progress.value = (done, total),
            cancelled: () => cancelled,
          );
    } finally {
      if (mounted && Navigator.of(context).canPop())
        Navigator.of(context).pop();
    }
    if (!mounted || cancelled) return;
    if (results.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('没有找到其他可用书源，请先在书源管理中检查书源')),
      );
      return;
    }
    final SourceBook? picked = await showModalBottomSheet<SourceBook>(
      context: context,
      showDragHandle: true,
      builder: (BuildContext context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.all(Space.l),
              child: Text('换源：${state.book.title}',
                  style: context.texts.titleSmall),
            ),
            for (final SourceBook book in results)
              ListTile(
                title: Text(book.title),
                subtitle: Text(
                    '${book.sourceName} · ${book.author} ${book.lastChapter}'),
                onTap: () => Navigator.of(context).pop(book),
              ),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final KomoBookSource? source =
        await ref.read(sourceRepositoryProvider).byUrl(picked.sourceId);
    if (source == null) return;
    try {
      await ref
          .read(readerControllerProvider(widget.bookId).notifier)
          .applyAlternativeSource(source, picked);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('换源失败：$e')));
    }
  }
}

class _SourceSearchProgressDialog extends StatelessWidget {
  const _SourceSearchProgressDialog({
    required this.progress,
    required this.onCancel,
  });

  final ValueNotifier<(int, int)> progress;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: Space.l),
              ValueListenableBuilder<(int, int)>(
                valueListenable: progress,
                builder:
                    (BuildContext context, (int, int) value, Widget? child) {
                  final int done = value.$1;
                  final int total = value.$2;
                  return Text(
                    total == 0 || done == total
                        ? '正在查找其他书源…'
                        : '正在搜索书源 $done / $total…',
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: Space.m),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(onPressed: onCancel, child: const Text('取消')),
          ),
        ],
      ),
    );
  }
}
