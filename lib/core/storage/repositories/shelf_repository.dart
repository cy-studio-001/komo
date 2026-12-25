import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../../../shared/models/shelf_item.dart';
import '../base_repository.dart';

class ShelfRepository extends BaseRepository {
  const ShelfRepository(super.appDb);

  Future<List<ShelfItem>> all() async {
    final List<Map<String, Object?>> rows = await db.query(
      'shelf_items',
      orderBy: 'sortOrder ASC, addedAt ASC',
    );
    return rows.map(ShelfItem.fromMap).toList();
  }

  Future<void> put(ShelfItem item) async {
    await db.insert(
      'shelf_items',
      item.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 把书加入书架（重复加入幂等）。
  Future<void> addBook(String bookId, String libraryId) async {
    await db.insert(
      'shelf_items',
      <String, Object?>{
        'id': 'sh_$bookId',
        'bookId': bookId,
        'libraryId': libraryId,
        'addedAt': DateTime.now().millisecondsSinceEpoch,
        'pinned': 0,
        'sortOrder': 0,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 移出书架；books.pinned 同步清零，避免两表分歧。
  Future<void> removeBook(String bookId) async {
    await db.transaction((Transaction txn) async {
      await txn.delete(
        'shelf_items',
        where: 'bookId = ?',
        whereArgs: <Object?>[bookId],
      );
      await txn.update(
        'books',
        <String, Object?>{'pinned': 0},
        where: 'id = ?',
        whereArgs: <Object?>[bookId],
      );
    });
  }

  Future<Set<String>> shelfBookIds() async {
    final List<Map<String, Object?>> rows =
        await db.query('shelf_items', columns: <String>['bookId']);
    return <String>{
      for (final Map<String, Object?> row in rows) row['bookId']! as String,
    };
  }

  Future<void> setPinned(String bookId, bool pinned) async {
    // 两表必须同事务：中途失败会让 books.pinned 与 shelf_items.pinned 分歧。
    await db.transaction((Transaction txn) async {
      await txn.update(
        'shelf_items',
        <String, Object?>{'pinned': pinned ? 1 : 0},
        where: 'bookId = ?',
        whereArgs: <Object?>[bookId],
      );
      await txn.update(
        'books',
        <String, Object?>{'pinned': pinned ? 1 : 0},
        where: 'id = ?',
        whereArgs: <Object?>[bookId],
      );
    });
  }

  Future<void> reorder(List<String> bookIds) async {
    await db.transaction((Transaction txn) async {
      for (int i = 0; i < bookIds.length; i++) {
        await txn.update(
          'shelf_items',
          <String, Object?>{'sortOrder': i},
          where: 'bookId = ?',
          whereArgs: <Object?>[bookIds[i]],
        );
        await txn.update(
          'books',
          <String, Object?>{'sortWeight': i},
          where: 'id = ?',
          whereArgs: <Object?>[bookIds[i]],
        );
      }
    });
  }

  Future<void> remove(String bookId) async {
    await db.transaction((Transaction txn) async {
      await txn.delete(
        'shelf_items',
        where: 'bookId = ?',
        whereArgs: <Object?>[bookId],
      );
      await txn.update(
        'books',
        <String, Object?>{'pinned': 0, 'sortWeight': 0},
        where: 'id = ?',
        whereArgs: <Object?>[bookId],
      );
    });
  }

  Future<bool> contains(String bookId) async {
    final List<Map<String, Object?>> rows = await db.query(
      'shelf_items',
      where: 'bookId = ?',
      whereArgs: <Object?>[bookId],
      limit: 1,
    );
    return rows.isNotEmpty;
  }
}

/// 书源章节正文缓存。
class ChapterCacheRepository extends BaseRepository {
  const ChapterCacheRepository(super.appDb);

  Future<String?> get(String bookId, int index) async {
    final List<Map<String, Object?>> rows = await db.query(
      'chapter_cache',
      where: 'bookId = ? AND idx = ?',
      whereArgs: <Object?>[bookId, index],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['content'] as String?;
  }

  /// 某本书已缓存的有效章节下标集合（供手动缓存跳过已有章节）。
  Future<Set<int>> cachedIndices(String bookId) async {
    final List<Map<String, Object?>> rows = await db.query(
      'chapter_cache',
      columns: <String>['idx'],
      where: 'bookId = ? AND length(content) > 0',
      whereArgs: <Object?>[bookId],
    );
    return <int>{
      for (final Map<String, Object?> row in rows)
        if (row['idx'] is int) row['idx']! as int,
    };
  }

  Future<void> put(String bookId, int index, String content) async {
    await db.insert(
      'chapter_cache',
      <String, Object?>{
        'bookId': bookId,
        'idx': index,
        'content': content,
        // 用 UTF-8 字节数计量缓存体积。
        'byteSize': utf8.encode(content).length,
        'cachedAt': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<int> totalBytes() => appDb.cacheSize();

  Future<void> clear() => appDb.clearChapterCache();

  /// 只清一本书的缓存：换源等操作不应波及其他书的离线章节。
  Future<void> clearBook(String bookId) async {
    await db.delete(
      'chapter_cache',
      where: 'bookId = ?',
      whereArgs: <Object?>[bookId],
    );
  }

  Future<void> pruneTo(int maxBytes) async {
    int total = await totalBytes();
    if (total <= maxBytes) return;
    final List<Map<String, Object?>> rows = await db.rawQuery(
      'SELECT bookId, idx, byteSize FROM chapter_cache ORDER BY cachedAt ASC',
    );
    final List<Object?> victims = <Object?>[];
    for (final Map<String, Object?> row in rows) {
      if (total <= maxBytes) break;
      victims.add(row['bookId']);
      victims.add(row['idx']);
      total -= (row['byteSize'] as int?) ?? 0;
    }
    if (victims.isEmpty) return;
    final StringBuffer placeholders = StringBuffer();
    for (int i = 0; i < victims.length; i += 2) {
      if (i > 0) placeholders.write(' OR ');
      placeholders.write('(bookId = ? AND idx = ?)');
    }
    await db.delete(
      'chapter_cache',
      where: placeholders.toString(),
      whereArgs: victims,
    );
  }
}
