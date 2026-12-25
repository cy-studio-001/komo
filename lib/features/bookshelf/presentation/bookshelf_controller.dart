import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/repositories/providers.dart';
import '../../../core/utils/debouncer.dart';
import '../../../shared/models/book.dart';
import '../../../shared/models/library.dart';
import '../../settings/domain/app_settings.dart';
import '../../settings/domain/settings_keys.dart';
import '../../settings/presentation/settings_controller.dart';

class ShelfFilter {
  const ShelfFilter({
    this.libraryId,
    this.query = '',
    this.sort = BookSortKey.recent,
    this.onlyInProgress = false,
    this.descending = false,
  });

  final String? libraryId;
  final String query;
  final BookSortKey sort;
  final bool onlyInProgress;

  /// 反转排序方向（置顶书仍在最前）。
  final bool descending;

  ShelfFilter copyWith({
    String? libraryId,
    bool clearLibrary = false,
    String? query,
    BookSortKey? sort,
    bool? onlyInProgress,
    bool? descending,
  }) {
    return ShelfFilter(
      libraryId: clearLibrary ? null : (libraryId ?? this.libraryId),
      query: query ?? this.query,
      sort: sort ?? this.sort,
      onlyInProgress: onlyInProgress ?? this.onlyInProgress,
      descending: descending ?? this.descending,
    );
  }
}

/// 由 Riverpod 持有筛选/排序状态，切换导航壳时不会丢失书架状态。
class ShelfFilterNotifier extends Notifier<ShelfFilter> {
  final Debouncer _queryDebounce =
      Debouncer(duration: const Duration(milliseconds: 200));

  @override
  ShelfFilter build() {
    ref.onDispose(_queryDebounce.dispose);
    final AppSettings settings = ref.read(settingsProvider);
    return ShelfFilter(
      sort: settings.shelfSort,
      descending: settings.shelfSortDesc,
    );
  }

  void selectLibrary(String? libraryId) {
    state =
        state.copyWith(libraryId: libraryId, clearLibrary: libraryId == null);
    ref
        .read(settingsProvider.notifier)
        .set(SettingsKeys.lastLibraryId, libraryId ?? '');
  }

  // 性能优化：搜索词输入做 200ms 防抖，避免每个按键都打一次数据库。
  void setQuery(String query) {
    _queryDebounce.run(() => state = state.copyWith(query: query));
  }

  void setSort(BookSortKey sort) {
    state = state.copyWith(sort: sort);
    ref.read(settingsProvider.notifier).set(SettingsKeys.shelfSort, sort.id);
  }

  void toggleDescending() {
    final bool next = !state.descending;
    state = state.copyWith(descending: next);
    ref.read(settingsProvider.notifier).set(SettingsKeys.shelfSortDesc, next);
  }

  void toggleInProgress() =>
      state = state.copyWith(onlyInProgress: !state.onlyInProgress);
}

final NotifierProvider<ShelfFilterNotifier, ShelfFilter> shelfFilterProvider =
    NotifierProvider<ShelfFilterNotifier, ShelfFilter>(ShelfFilterNotifier.new);

final FutureProvider<List<Library>> librariesProvider =
    FutureProvider<List<Library>>((Ref ref) async {
  ref.watch(bookDataVersionProvider);
  return ref.watch(libraryRepositoryProvider).all();
});

final FutureProvider<List<Book>> shelfBooksProvider =
    FutureProvider<List<Book>>((Ref ref) async {
  ref.watch(bookDataVersionProvider);
  final ShelfFilter filter = ref.watch(shelfFilterProvider);
  final List<Book> books = await ref.watch(bookRepositoryProvider).all(
        libraryId: filter.libraryId,
        query: filter.query,
        sort: _toSort(filter.sort),
        includeMissing: true,
        descending: filter.descending,
        onlyShelved: true,
      );
  if (!filter.onlyInProgress) return books;
  return books.where((Book b) => b.percent > 0 && b.percent < 1).toList();
});

BookSort _toSort(BookSortKey key) {
  switch (key) {
    case BookSortKey.recent:
      return BookSort.recent;
    case BookSortKey.added:
      return BookSort.added;
    case BookSortKey.title:
      return BookSort.title;
    case BookSortKey.author:
      return BookSort.author;
    case BookSortKey.progress:
      return BookSort.progress;
  }
}

/// 书架工具栏与书卡共用的多选状态。
final StateProvider<Set<String>> shelfSelectionProvider =
    StateProvider<Set<String>>((Ref ref) => <String>{});
