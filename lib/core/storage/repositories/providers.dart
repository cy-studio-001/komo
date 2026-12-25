import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../database.dart';
import 'book_repository.dart';
import 'chapter_repository.dart';
import 'library_repository.dart';
import 'progress_repository.dart';
import 'shelf_repository.dart';
import 'source_repository.dart';

/// 数据库实例入口，启动时创建并打开。
final Provider<AppDatabase> appDatabaseProvider = Provider<AppDatabase>(
  (Ref ref) => AppDatabase.instance,
);

/// 书籍数据版本号：books/shelf/libraries 写操作后自增，驱动查询失效。
final StateProvider<int> bookDataVersionProvider =
    StateProvider<int>((Ref ref) => 0);

final Provider<LibraryRepository> libraryRepositoryProvider =
    Provider<LibraryRepository>(
  (Ref ref) => LibraryRepository(ref.watch(appDatabaseProvider)),
);

final Provider<BookRepository> bookRepositoryProvider =
    Provider<BookRepository>(
  (Ref ref) => BookRepository(ref.watch(appDatabaseProvider)),
);

final Provider<ChapterRepository> chapterRepositoryProvider =
    Provider<ChapterRepository>(
  (Ref ref) => ChapterRepository(ref.watch(appDatabaseProvider)),
);

final Provider<ProgressRepository> progressRepositoryProvider =
    Provider<ProgressRepository>(
  (Ref ref) => ProgressRepository(ref.watch(appDatabaseProvider)),
);

final Provider<SessionRepository> sessionRepositoryProvider =
    Provider<SessionRepository>(
  (Ref ref) => SessionRepository(ref.watch(appDatabaseProvider)),
);

final Provider<ShelfRepository> shelfRepositoryProvider =
    Provider<ShelfRepository>(
  (Ref ref) => ShelfRepository(ref.watch(appDatabaseProvider)),
);

final Provider<ChapterCacheRepository> chapterCacheRepositoryProvider =
    Provider<ChapterCacheRepository>(
  (Ref ref) => ChapterCacheRepository(ref.watch(appDatabaseProvider)),
);

final Provider<SourceRepository> sourceRepositoryProvider =
    Provider<SourceRepository>(
  (Ref ref) => SourceRepository(ref.watch(appDatabaseProvider)),
);
