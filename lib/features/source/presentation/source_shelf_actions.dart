import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/repositories/providers.dart';
import '../../../core/utils/formatters.dart' show newId;
import '../../../shared/models/book.dart';
import '../../../shared/models/book_source.dart';
import '../../../shared/models/chapter.dart';
import '../../../shared/models/library.dart';
import '../../../shared/models/shelf_item.dart';
import '../../bookshelf/presentation/bookshelf_controller.dart';
import '../../library/presentation/library_providers.dart';
import '../data/cover_service.dart';
import '../data/source_service.dart';
import 'source_cover_thumb.dart';

/// 把书源搜索/发现结果加入书架：详情 → 目录 → 建书+章节+书架项（单事务）。
Future<void> addSourceBookToShelf(
  BuildContext context,
  WidgetRef ref,
  SourceBook book, {
  void Function(bool busy)? onBusy,
}) async {
  void snack(String message) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  onBusy?.call(true);
  try {
    final Book? existing =
        await ref.read(bookRepositoryProvider).bySourceUrl(book.url);
    if (existing != null) {
      snack('《${existing.title}》已在书架中');
      return;
    }
    final KomoBookSource? source =
        await ref.read(sourceRepositoryProvider).byUrl(book.sourceId);
    if (source == null) throw StateError('书源不存在');
    final SourceService service = ref.read(sourceServiceProvider);
    final Map<String, String> info = await service.bookInfo(source, book);
    final String tocUrl =
        info['tocUrl']?.isNotEmpty == true ? info['tocUrl']! : book.url;
    final List<SourceChapter> toc = await service.toc(source, tocUrl);

    final Library target =
        await ref.read(libraryRepositoryProvider).ensureCloudLibrary();

    final String? coverPath = await SourceCoverCache.resolveCover(
      ref.read(coverServiceProvider),
      service,
      source,
      book,
    );

    final String bookId = newId('bk_');
    final Book entity = Book(
      id: bookId,
      libraryId: target.id,
      title: info['name']?.isNotEmpty == true ? info['name']! : book.title,
      author: info['author'] ?? book.author,
      description: info['intro'] ?? book.intro,
      coverPath: coverPath,
      origin: BookOrigin.source,
      format: 'txt',
      encoding: 'utf8',
      originUrl: book.url,
      originSourceId: source.url,
      tocUrl: tocUrl,
      addedAt: DateTime.now(),
      updatedAt: DateTime.now(),
      chapterCount: toc.length,
      totalChars: 0,
    );
    await ref.read(bookRepositoryProvider).insertFromSource(
          book: entity,
          chapters: <Chapter>[
            for (int i = 0; i < toc.length; i++)
              Chapter(
                id: 0,
                bookId: bookId,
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
          ],
          shelfItem: ShelfItem(
            id: newId('sh_'),
            bookId: bookId,
            libraryId: target.id,
            addedAt: DateTime.now(),
          ),
        );
    ref.invalidate(shelfBooksProvider);
    ref.invalidate(librariesProvider);
    ref.invalidate(shelfBookIdsProvider);
    ref.invalidate(allLibraryBooksProvider);
    snack('已加入书架：${entity.title}（${toc.length} 章）');
  } catch (e) {
    snack('加入书架失败：$e');
  } finally {
    onBusy?.call(false);
  }
}
