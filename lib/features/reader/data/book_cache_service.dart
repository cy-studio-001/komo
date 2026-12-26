import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/repositories/providers.dart';
import '../../../core/storage/repositories/shelf_repository.dart';
import '../../../core/utils/logger.dart';
import '../../../shared/models/book.dart';
import '../../../shared/models/chapter.dart';
import 'chapter_content_source.dart';

/// 一次手动缓存任务的即时进度。
class BookCacheProgress {
  const BookCacheProgress({
    required this.total,
    required this.done,
    required this.cached,
    required this.failed,
    this.current = '',
    this.lastError,
  });

  final int total;

  final int done;

  final int cached;

  final int failed;

  final String current;

  final String? lastError;

  double get fraction => total <= 0 ? 1 : (done / total).clamp(0.0, 1.0);
}

/// 手动缓存任务结束后的汇总。
class BookCacheResult {
  const BookCacheResult({
    required this.total,
    required this.done,
    required this.cached,
    required this.skipped,
    required this.failed,
    required this.cancelled,
    this.lastError,
  });

  final int total;
  final int done;
  final int cached;
  final int skipped;
  final int failed;
  final bool cancelled;
  final String? lastError;
}

/// 手动缓存云端书籍所选章节：只拉取未缓存章节，跳过空章，支持取消。
class BookCacheService {
  BookCacheService({
    required this.cache,
    required this.content,
  });

  final ChapterCacheRepository cache;
  final ChapterContentSource content;

  Future<BookCacheResult> cacheBook(
    Book book,
    List<Chapter> chapters, {
    int concurrency = 2,
    Duration requestInterval = Duration.zero,
    int retryCount = 0,
    void Function(BookCacheProgress progress)? onProgress,
    bool Function()? cancelled,
  }) async {
    final List<Chapter> eligible =
        chapters.where((Chapter c) => !c.isEmpty).toList();
    final Set<int> cachedIndices = await cache.cachedIndices(book.id);
    final int already =
        eligible.where((Chapter c) => cachedIndices.contains(c.index)).length;
    final List<Chapter> pending = eligible
        .where((Chapter c) => !cachedIndices.contains(c.index))
        .toList();

    int done = already;
    int cached = already;
    int failed = 0;
    String current = '';
    String? lastError;
    bool stopped = false;

    void emit() {
      onProgress?.call(BookCacheProgress(
        total: eligible.length,
        done: done,
        cached: cached,
        failed: failed,
        current: current,
        lastError: lastError,
      ));
    }

    emit();
    if (pending.isNotEmpty && !(cancelled?.call() ?? false)) {
      int cursor = 0;
      final int workers =
          concurrency.clamp(1, 4).toInt().clamp(1, pending.length);
      final int retries = retryCount < 0 ? 0 : retryCount;
      Future<void> pause() async {
        if (requestInterval > Duration.zero) {
          await Future<void>.delayed(requestInterval);
        }
      }

      Future<void> worker() async {
        while (true) {
          if (stopped || (cancelled?.call() ?? false)) {
            stopped = true;
            return;
          }
          if (cursor >= pending.length) return;
          final Chapter chapter = pending[cursor++];
          current = chapter.title;
          emit();
          bool ok = false;
          Object? error;
          for (int attempt = 0; attempt <= retries; attempt++) {
            try {
              await content.load(book, chapter);
              ok = true;
              break;
            } catch (e) {
              error = e;
              if (attempt >= retries ||
                  stopped ||
                  (cancelled?.call() ?? false)) {
                break;
              }
              await pause();
              if (stopped || (cancelled?.call() ?? false)) break;
            }
          }
          if (ok) {
            cached++;
          } else {
            failed++;
            lastError = '$error';
            log.w('cache', '手动缓存章节失败：${book.title} / ${chapter.title}',
                detail: '$error');
          }
          done++;
          emit();
          await pause();
        }
      }

      await Future.wait<void>(<Future<void>>[
        for (int i = 0; i < workers; i++) worker(),
      ]);
    }

    return BookCacheResult(
      total: eligible.length,
      done: done,
      cached: cached,
      skipped: already,
      failed: failed,
      cancelled: done < eligible.length,
      lastError: lastError,
    );
  }
}

final Provider<BookCacheService> bookCacheServiceProvider =
    Provider<BookCacheService>(
  (Ref ref) => BookCacheService(
    cache: ref.watch(chapterCacheRepositoryProvider),
    content: ref.watch(chapterContentSourceProvider),
  ),
);
