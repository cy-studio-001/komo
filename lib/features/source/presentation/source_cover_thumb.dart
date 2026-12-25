import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/errors.dart';
import '../../../shared/models/book_source.dart';
import '../data/cover_service.dart';
import '../data/source_service.dart';

/// 全书源封面解析管线：统一队列、不丢弃任务，按 URL 双键缓存并广播刷新。
class SourceCoverCache {
  SourceCoverCache._();

  static final Map<String, String> _resolvedByImage = <String, String>{};

  static final Map<String, String> _resolvedByDetail = <String, String>{};

  static final Set<String> _permanent = <String>{};

  static final Map<String, DateTime> _softFail = <String, DateTime>{};

  static final Map<String, Future<String?>> _inflight =
      <String, Future<String?>>{};

  static final List<_CoverTask> _queueHigh = <_CoverTask>[];

  static final List<_CoverTask> _queueLow = <_CoverTask>[];
  static int _active = 0;

  static const int _maxConcurrent = 24;

  static const Duration _softCooldown = Duration(seconds: 20);

  static final Map<String, Set<void Function(String? path)>> _listeners =
      <String, Set<void Function(String? path)>>{};

  static const int _maxResolvedEntries = 500;

  /// 新搜索开始时调用：清空失败记忆，保留已成功缓存。
  static void resetAttempts() {
    _permanent.clear();
    _softFail.clear();
    _retryCount.clear();
    // 不能清零域名闸状态，否则飞行中的请求计数丢失，同域名并发激增会触发 503。
  }

  /// 测试专用：清空全部静态状态。
  @visibleForTesting
  static void debugReset() {
    _resolvedByImage.clear();
    _resolvedByDetail.clear();
    _permanent.clear();
    _softFail.clear();
    _retryCount.clear();
    for (final List<Completer<void>> waiters in _hostWaiters.values) {
      for (final Completer<void> c in waiters) {
        if (!c.isCompleted) c.complete();
      }
    }
    _hostWaiters.clear();
    _hostActive.clear();
    _hostLastDone.clear();
    _queueHigh.clear();
    _queueLow.clear();
    _inflight.clear();
    for (final Set<void Function(String?)> set in _listeners.values) {
      set.clear();
    }
    _listeners.clear();
  }

  /// 注册一个等待某目标解析完成的回调，返回取消函数。
  static void Function() listen(String key, void Function(String? path) cb) {
    _listeners.putIfAbsent(key, () => <void Function(String?)>{}).add(cb);
    return () => _listeners[key]?.remove(cb);
  }

  static String? peek(String url) =>
      _resolvedByImage[url] ?? _resolvedByDetail[url];

  static bool isPermanentFailure(String key) => _permanent.contains(key);

  /// 任意已知失败（供 UI 判断当前无封面）。
  static bool isKnownFailure(String url) =>
      _permanent.contains(url) || _softFail.containsKey(url);

  static void _notify(String key, String? path) {
    final Set<void Function(String?)>? set = _listeners[key];
    if (set == null) return;
    for (final void Function(String?) cb in set.toList()) {
      try {
        cb(path);
      } catch (_) {}
    }
  }

  static bool _isCooling(String key) {
    final DateTime? until = _softFail[key];
    if (until == null) return false;
    if (DateTime.now().isBefore(until)) return true;
    _softFail.remove(key);
    return false;
  }

  // ---- 按域名的并发闸 ----
  // 同 host 串行并留最小间隔，避免触发源站限流。
  static final Map<String, int> _hostActive = <String, int>{};
  static final Map<String, List<Completer<void>>> _hostWaiters =
      <String, List<Completer<void>>>{};

  /// 同域名并发上限：部分站点对同 IP 并发直接返回 503。
  static const int _hostConcurrent = 1;
  static const Duration _hostGap = Duration(milliseconds: 120);
  static final Map<String, DateTime> _hostLastDone = <String, DateTime>{};

  static String _hostOf(String url) {
    final Uri? uri = Uri.tryParse(url);
    return uri?.host ?? '';
  }

  static Future<T> _throughHostGate<T>(
      String url, Future<T> Function() task) async {
    final String host = _hostOf(url);
    if (host.isEmpty) return task();
    int active = _hostActive[host] ?? 0;
    if (active >= _hostConcurrent) {
      final Completer<void> slot = Completer<void>();
      _hostWaiters.putIfAbsent(host, () => <Completer<void>>[]).add(slot);
      await slot.future;
    }
    _hostActive[host] = (_hostActive[host] ?? 0) + 1;
    try {
      final DateTime? last = _hostLastDone[host];
      if (last != null) {
        final int gapMs = _hostGap.inMilliseconds -
            DateTime.now().difference(last).inMilliseconds;
        if (gapMs > 0)
          await Future<void>.delayed(Duration(milliseconds: gapMs));
      }
      return await task();
    } finally {
      _hostLastDone[host] = DateTime.now();
      _hostActive[host] = (_hostActive[host] ?? 1) - 1;
      final List<Completer<void>>? waiters = _hostWaiters[host];
      if (waiters != null && waiters.isNotEmpty) {
        waiters.removeAt(0).complete();
      }
    }
  }

  /// 单次搜索内的软失败自动重试次数（限次，防止打爆源站）。
  static final Map<String, int> _retryCount = <String, int>{};
  static const int _maxRetries = 2;

  static void _scheduleSoftRetry(String key, Future<void> Function() again) {
    final int count = (_retryCount[key] ?? 0) + 1;
    _retryCount[key] = count;
    if (count > _maxRetries) {
      return;
    }
    Future<void>.delayed(Duration(milliseconds: 800 * count), () {
      if (_permanent.contains(key)) return;
      final String? cached = _resolvedByImage[key] ?? _resolvedByDetail[key];
      if (cached != null) return;
      _softFail.remove(key);
      again();
    });
  }

  static void _rememberImage(String key, String path) {
    if (_resolvedByImage.length >= _maxResolvedEntries) {
      _resolvedByImage.remove(_resolvedByImage.keys.first);
    }
    _resolvedByImage[key] = path;
    _notify(key, path);
  }

  static void _rememberDetail(String key, String path) {
    if (_resolvedByDetail.length >= _maxResolvedEntries) {
      _resolvedByDetail.remove(_resolvedByDetail.keys.first);
    }
    _resolvedByDetail[key] = path;
    _notify(key, path);
  }

  // ---- 队列 ----

  static void _enqueue(_CoverTask task, {bool high = true}) {
    (high ? _queueHigh : _queueLow).add(task);
    _pump();
  }

  static void _pump() {
    while (_active < _maxConcurrent) {
      final _CoverTask? task = _queueHigh.isNotEmpty
          ? _queueHigh.removeAt(0)
          : _queueLow.isNotEmpty
              ? _queueLow.removeAt(0)
              : null;
      if (task == null) break;
      _active++;
      // 任务必须自带错误处理，否则一次抛错会成为未捕获异常并可能让队列卡住。
      task.run().then((_) {}, onError: (Object e, StackTrace _) {
        try {
          task.onError(e);
        } catch (_) {}
      }).whenComplete(() {
        _active--;
        _pump();
      });
    }
  }

  // ---- 公共入口 ----

  /// 兼容旧调用的别名（等价于 [loadImage]）。
  static Future<String?> load(
    CoverService service,
    String url, {
    Map<String, String> headers = const <String, String>{},
    String? referer,
  }) =>
      loadImage(service, url, headers: headers, referer: referer);

  /// 直接按图片地址下载并缓存。返回本地路径或 null。
  static Future<String?> loadImage(
    CoverService service,
    String url, {
    Map<String, String> headers = const <String, String>{},
    String? referer,
  }) {
    if (url.isEmpty) return Future<String?>.value(null);
    final String? known = _resolvedByImage[url];
    if (known != null) return Future<String?>.value(known);
    if (_permanent.contains(url)) return Future<String?>.value(null);
    if (_isCooling(url)) return Future<String?>.value(null);
    final Future<String?>? running = _inflight[url];
    if (running != null) return running;

    final Completer<String?> completer = Completer<String?>();
    _inflight[url] = completer.future;
    _enqueue(_CoverTask(
      run: () async {
        final String? path = await service.fetch(
          coverUrl: url,
          headers: headers,
          referer: referer,
        );
        if (path != null) {
          _rememberImage(url, path);
        } else {
          _softFail[url] = DateTime.now().add(_softCooldown);
          _notify(url, null);
        }
        _inflight.remove(url);
        if (!completer.isCompleted) completer.complete(path);
        if (path == null && _softFail.containsKey(url)) {
          _scheduleSoftRetry(url, () async {
            await loadImage(service, url, headers: headers, referer: referer);
          });
        }
        return path;
      },
      onError: (Object e) {
        _softFail[url] = DateTime.now().add(_softCooldown);
        _notify(url, null);
        _inflight.remove(url);
        if (!completer.isCompleted) completer.complete(null);
        _scheduleSoftRetry(url, () async {
          await loadImage(service, url, headers: headers, referer: referer);
        });
      },
    ));
    return completer.future;
  }

  /// 解析一本书封面：coverUrl → 详情页轻量解析 → og:image 兜底。
  static Future<String?> resolveCover(
    CoverService covers,
    SourceService sources,
    KomoBookSource source,
    SourceBook book, {
    bool priority = true,
  }) {
    final String imageUrl = book.coverUrl.trim();
    final bool looksImage =
        imageUrl.isNotEmpty && SourceService.isImageAddress(imageUrl);
    final String key = looksImage ? imageUrl : 'detail:${book.url}';

    final String? cached = _resolvedByDetail[key] ?? _resolvedByImage[imageUrl];
    if (cached != null) return Future<String?>.value(cached);
    if (_permanent.contains(key)) return Future<String?>.value(null);
    if (_isCooling(key)) return Future<String?>.value(null);
    final Future<String?>? running = _inflight[key];
    if (running != null) return running;

    final Completer<String?> completer = Completer<String?>();
    _inflight[key] = completer.future;
    _enqueue(
        _CoverTask(
          run: () async {
            final String? path = await _doResolve(
              covers,
              sources,
              source,
              book,
              imageUrl.isEmpty ? null : imageUrl,
              key,
            );
            _inflight.remove(key);
            if (!completer.isCompleted) completer.complete(path);
            if (path == null && _softFail.containsKey(key)) {
              _scheduleSoftRetry(key, () async {
                await resolveCover(covers, sources, source, book,
                    priority: priority);
              });
            }
            return path;
          },
          onError: (Object e) {
            _softFail[key] = DateTime.now().add(_softCooldown);
            _notify(key, null);
            _inflight.remove(key);
            if (!completer.isCompleted) completer.complete(null);
            _scheduleSoftRetry(key, () async {
              await resolveCover(covers, sources, source, book,
                  priority: priority);
            });
          },
        ),
        high: priority);
    return completer.future;
  }

  static Future<String?> _doResolve(
    CoverService covers,
    SourceService sources,
    KomoBookSource source,
    SourceBook book,
    String? searchCoverUrl,
    String key,
  ) async {
    final Stopwatch sw = Stopwatch()..start();
    // ignore: avoid_print
    print(
        'COVERDIAG start title=${book.title} isImg=${searchCoverUrl == null ? false : SourceService.isImageAddress(searchCoverUrl)} t=${DateTime.now().millisecondsSinceEpoch}');
    final bool looksLikeWebPage = searchCoverUrl != null &&
        !SourceService.isImageAddress(searchCoverUrl) &&
        RegExp(r'\.(s?html?|php|jsp|aspx?|json|xml)$', caseSensitive: false)
            .hasMatch(Uri.tryParse(searchCoverUrl)?.path ?? '');
    if (searchCoverUrl != null &&
        _isHttp(searchCoverUrl) &&
        !looksLikeWebPage) {
      final String? path = await covers.fetch(
        coverUrl: searchCoverUrl,
        headers: source.header,
        referer: book.url,
      );
      if (path != null) {
        // ignore: avoid_print
        print(
            'COVERDIAG ok-direct title=${book.title} ms=${sw.elapsedMilliseconds}');
        _rememberImage(searchCoverUrl, path);
        _rememberDetail(key, path);
        return path;
      }
      // ignore: avoid_print
      print(
          'COVERDIAG direct-fail title=${book.title} ms=${sw.elapsedMilliseconds}');
    }

    if (book.url.isNotEmpty) {
      try {
        final String resolved = await _throughHostGate(
          book.url,
          () => sources.coverFromDetail(
            source,
            book.url,
            title: book.title,
            knownCover: book.coverUrl,
          ),
        );
        if (resolved.isNotEmpty && _isHttp(resolved)) {
          final String? path = await covers.fetch(
            coverUrl: resolved,
            headers: source.header,
            referer: book.url,
            pageUrl: book.url,
          );
          if (path != null) {
            // ignore: avoid_print
            print(
                'COVERDIAG ok-detail title=${book.title} ms=${sw.elapsedMilliseconds}');
            _rememberImage(resolved, path);
            _rememberDetail(key, path);
            return path;
          }
          _softFail[key] = DateTime.now().add(_softCooldown);
          _notify(key, null);
          return null;
        }
        // ignore: avoid_print
        print(
            'COVERDIAG no-cover title=${book.title} ms=${sw.elapsedMilliseconds}');
        _permanent.add(key);
        _notify(key, null);
        return null;
      } catch (e) {
        // ignore: avoid_print
        print(
            'COVERDIAG detail-error title=${book.title} url=${book.url} err=$e');
        final int? code = e is NetworkException ? e.statusCode : null;
        final bool throttled = code == 429 || code == 503;
        _softFail[key] = DateTime.now().add(
          throttled ? const Duration(minutes: 5) : _softCooldown,
        );
        _notify(key, null);
        return null;
      }
    }

    _permanent.add(key);
    _notify(key, null);
    return null;
  }

  static bool _isHttp(String url) {
    final Uri? uri = Uri.tryParse(url.trim());
    return uri != null && (uri.scheme == 'http' || uri.scheme == 'https');
  }
}

class _CoverTask {
  _CoverTask({required this.run, required this.onError});

  final Future<String?> Function() run;
  final void Function(Object error) onError;
}

/// 搜索结果缩略图：有封面显示图片，否则显示同尺寸占位块。
class SourceCoverThumb extends ConsumerStatefulWidget {
  const SourceCoverThumb({
    super.key,
    required this.book,
    required this.source,
    this.width = 44,
    this.height = 60,
    this.radius = Radii.xs,
  });

  final SourceBook book;
  final KomoBookSource source;
  final double width;
  final double height;
  final double radius;

  @override
  ConsumerState<SourceCoverThumb> createState() => _SourceCoverThumbState();
}

class _SourceCoverThumbState extends ConsumerState<SourceCoverThumb> {
  String? _path;
  void Function()? _unlisten;

  String get _key {
    final String image = widget.book.coverUrl.trim();
    return image.isNotEmpty && SourceService.isImageAddress(image)
        ? image
        : 'detail:${widget.book.url}';
  }

  @override
  void initState() {
    super.initState();
    _unlisten = SourceCoverCache.listen(_key, _onResolved);
    _resolve();
  }

  @override
  void didUpdateWidget(SourceCoverThumb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.book.url != widget.book.url ||
        oldWidget.book.coverUrl != widget.book.coverUrl) {
      _unlisten?.call();
      setState(() => _path = null);
      _unlisten = SourceCoverCache.listen(_key, _onResolved);
      _resolve();
    }
  }

  @override
  void dispose() {
    _unlisten?.call();
    super.dispose();
  }

  void _onResolved(String? path) {
    if (!mounted || path == null || _path == path) return;
    setState(() => _path = path);
  }

  void _resolve() {
    final String? known = SourceCoverCache.peek(_key);
    if (known != null) {
      _path = known;
      return;
    }
    SourceCoverCache.resolveCover(
      ref.read(coverServiceProvider),
      ref.read(sourceServiceProvider),
      widget.source,
      widget.book,
    ).then((String? path) {
      if (!mounted || path == null) return;
      setState(() => _path = path);
    }).catchError((Object _) {});
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = context.colors;
    final Widget placeholder = Container(
      width: widget.width,
      height: widget.height,
      decoration: BoxDecoration(
        color: colors.primary.withOpacity(0.08),
        borderRadius: BorderRadius.circular(widget.radius),
      ),
      alignment: Alignment.center,
      child: Text(
        widget.book.title.isEmpty ? '书' : widget.book.title.characters.first,
        style: context.texts.titleMedium?.copyWith(color: colors.primary),
      ),
    );

    final String? path = _path;
    if (path == null) return placeholder;

    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(widget.radius),
        child: Image.file(
          File(path),
          fit: BoxFit.cover,
          cacheWidth: (widget.width * 3).round(),
          errorBuilder: (BuildContext c, Object e, StackTrace? s) {
            // ignore: avoid_print
            print('COVERDIAG image-error title=${widget.book.title} '
                'path=$path err=$e');
            return placeholder;
          },
        ),
      ),
    );
  }
}
