import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/repositories/providers.dart';
import '../../../core/utils/debouncer.dart';
import '../../../shared/models/book.dart';
import '../../../shared/models/library.dart';

/// 书库相关共享 provider，供导入、详情与编辑页统一失效缓存。

final FutureProviderFamily<Library?, String> libraryProvider =
    FutureProvider.family<Library?, String>((Ref ref, String id) {
  ref.watch(bookDataVersionProvider);
  return ref.watch(libraryRepositoryProvider).byId(id);
});

final FutureProviderFamily<List<Book>, String> libraryBooksProvider =
    FutureProvider.family<List<Book>, String>((Ref ref, String id) async {
  ref.watch(bookDataVersionProvider);
  return ref
      .watch(bookRepositoryProvider)
      .all(libraryId: id, includeMissing: true);
});

/// 书库页默认视图的书库筛选；null = 全部书库。
final StateProvider<String?> libraryViewFilterProvider =
    StateProvider<String?>((Ref ref) => null);

/// 书库页搜索词：UI 输入即更新，防抖后才落到 state 触发重查。
class LibrarySearchNotifier extends Notifier<String> {
  final Debouncer _debouncer =
      Debouncer(duration: const Duration(milliseconds: 200));

  @override
  String build() {
    ref.onDispose(_debouncer.dispose);
    return '';
  }

  void set(String query) {
    _debouncer.run(() => state = query);
  }

  void clear() {
    _debouncer.cancel();
    state = '';
  }
}

final NotifierProvider<LibrarySearchNotifier, String> librarySearchProvider =
    NotifierProvider<LibrarySearchNotifier, String>(
  LibrarySearchNotifier.new,
);

/// 书库页是否处于「管理」视图；Riverpod 持有，切换导航壳不丢失。
final StateProvider<bool> libraryManagingProvider =
    StateProvider<bool>((Ref ref) => false);

/// 全库书籍（本地 + 书源），书库页默认视图的数据源；带书库筛选与搜索词。
final FutureProvider<List<Book>> allLibraryBooksProvider =
    FutureProvider<List<Book>>((Ref ref) async {
  ref.watch(bookDataVersionProvider);
  final String? libraryId = ref.watch(libraryViewFilterProvider);
  final String query = ref.watch(librarySearchProvider);
  return ref.watch(bookRepositoryProvider).all(
        libraryId: libraryId,
        query: query.isEmpty ? null : query,
        includeMissing: true,
      );
});

/// 在架书目集合，书库页标记哪些书已在书架上。
final FutureProvider<Set<String>> shelfBookIdsProvider =
    FutureProvider<Set<String>>((Ref ref) async {
  ref.watch(bookDataVersionProvider);
  return ref.watch(shelfRepositoryProvider).shelfBookIds();
});

/// 写库统一失效入口：数据变更后调用，相关视图自动重查。
void invalidateBookData(WidgetRef ref) {
  ref.read(bookDataVersionProvider.notifier).state++;
}
