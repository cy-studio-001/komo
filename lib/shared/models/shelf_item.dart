/// 书架归属：置顶与手动排序，使 [Book] 只做书目记录。
class ShelfItem {
  const ShelfItem({
    required this.id,
    required this.bookId,
    required this.libraryId,
    required this.addedAt,
    this.pinned = false,
    this.sortOrder = 0,
  });

  final String id;
  final String bookId;
  final String libraryId;
  final DateTime addedAt;
  final bool pinned;
  final int sortOrder;

  Map<String, Object?> toMap() => <String, Object?>{
        'id': id,
        'bookId': bookId,
        'libraryId': libraryId,
        'addedAt': addedAt.millisecondsSinceEpoch,
        'pinned': pinned ? 1 : 0,
        'sortOrder': sortOrder,
      };

  factory ShelfItem.fromMap(Map<String, Object?> m) => ShelfItem(
        id: m['id'] as String,
        bookId: m['bookId'] as String,
        libraryId: m['libraryId'] as String,
        addedAt:
            DateTime.fromMillisecondsSinceEpoch((m['addedAt'] as int?) ?? 0),
        pinned: (m['pinned'] as int?) == 1,
        sortOrder: (m['sortOrder'] as int?) ?? 0,
      );
}
