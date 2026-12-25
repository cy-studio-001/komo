import 'package:sqflite/sqflite.dart';

import '../../../shared/models/book.dart';
import '../../../shared/models/chapter.dart';
import '../../../shared/models/reading_progress.dart';
import '../../../shared/models/shelf_item.dart';
import '../base_repository.dart';

class BookRepository extends BaseRepository {
  const BookRepository(super.appDb);

  static const String _selectWithProgress = '''
    SELECT b.*, p.chapterIndex AS p_chapterIndex, p.chapterId AS p_chapterId,
           p.charOffset AS p_charOffset, p.pageIndex AS p_pageIndex,
           p.percent AS p_percent, p.updatedAt AS p_updatedAt,
           p.chapterTitle AS p_chapterTitle, p.volumeTitle AS p_volumeTitle,
           p.scrollOffset AS p_scrollOffset
    FROM books b
    LEFT JOIN reading_progress p ON p.bookId = b.id
  ''';

  Future<List<Book>> all({
    String? libraryId,
    BookOrigin? origin,
    String? query,
    BookSort sort = BookSort.recent,
    bool includeMissing = true,
    bool descending = false,
    bool onlyShelved = false,
  }) async {
    final List<String> where = <String>[];
    final List<Object?> args = <Object?>[];
    if (onlyShelved) {
      where.add('EXISTS (SELECT 1 FROM shelf_items s WHERE s.bookId = b.id)');
    }
    if (libraryId != null && libraryId.isNotEmpty) {
      where.add('b.libraryId = ?');
      args.add(libraryId);
    }
    if (origin != null) {
      where.add('b.origin = ?');
      args.add(origin.id);
    }
    if (!includeMissing) {
      where.add('b.missing = 0');
    }
    if (query != null && query.trim().isNotEmpty) {
      where.add('(b.title LIKE ? OR b.author LIKE ? OR b.description LIKE ?)');
      final String like = '%${query.trim()}%';
      args
        ..add(like)
        ..add(like)
        ..add(like);
    }
    final String whereSql = where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}';
    final List<Map<String, Object?>> rows = await db.rawQuery(
      '$_selectWithProgress $whereSql ${_orderBy(sort, descending)}',
      args,
    );
    return rows.map(_toBook).toList();
  }

  String _orderBy(BookSort sort, bool descending) {
    final String dir = descending ? 'ASC' : 'DESC';
    final String textDir = descending ? 'DESC' : 'ASC';
    switch (sort) {
      case BookSort.recent:
        return 'ORDER BY b.pinned DESC, '
            'COALESCE(p.updatedAt, b.lastOpenedAt, b.addedAt) $dir';
      case BookSort.added:
        return 'ORDER BY b.pinned DESC, b.addedAt $dir';
      case BookSort.title:
        return 'ORDER BY b.pinned DESC, b.title COLLATE NOCASE $textDir';
      case BookSort.author:
        return 'ORDER BY b.pinned DESC, b.author COLLATE NOCASE $textDir';
      case BookSort.progress:
        return 'ORDER BY b.pinned DESC, COALESCE(p.percent, 0) $dir';
    }
  }

  Book _toBook(Map<String, Object?> row) {
    ReadingProgress? progress;
    if (row['p_chapterIndex'] != null) {
      progress = ReadingProgress(
        bookId: row['id'] as String,
        chapterIndex: (row['p_chapterIndex'] as int?) ?? 0,
        chapterId: (row['p_chapterId'] as int?) ?? 0,
        charOffset: (row['p_charOffset'] as int?) ?? 0,
        pageIndex: (row['p_pageIndex'] as int?) ?? 0,
        percent: (row['p_percent'] as num?)?.toDouble() ?? 0,
        updatedAt: DateTime.fromMillisecondsSinceEpoch(
          (row['p_updatedAt'] as int?) ?? 0,
        ),
        chapterTitle: row['p_chapterTitle'] as String?,
        volumeTitle: row['p_volumeTitle'] as String?,
        scrollOffset: (row['p_scrollOffset'] as num?)?.toDouble() ?? 0,
      );
    }
    return Book.fromMap(row, progress: progress);
  }

  Future<Book?> byId(String id) async {
    final List<Map<String, Object?>> rows = await db.rawQuery(
      '$_selectWithProgress WHERE b.id = ? LIMIT 1',
      <Object?>[id],
    );
    return rows.isEmpty ? null : _toBook(rows.first);
  }

  Future<Book?> byLocalPath(String path) async {
    final List<Map<String, Object?>> rows = await db.query(
      'books',
      where: 'localPath = ? OR sourceFilePath = ?',
      whereArgs: <Object?>[path, path],
      limit: 1,
    );
    return rows.isEmpty ? null : Book.fromMap(rows.first);
  }

  Future<Book?> bySourceUrl(String originUrl) async {
    final List<Map<String, Object?>> rows = await db.query(
      'books',
      where: 'originUrl = ?',
      whereArgs: <Object?>[originUrl],
      limit: 1,
    );
    return rows.isEmpty ? null : Book.fromMap(rows.first);
  }

  Future<void> insert(Book book) async {
    await db.insert(
      'books',
      book.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 书源入库原子写入：book + chapters + shelf_item 同事务。
  Future<void> insertFromSource({
    required Book book,
    required List<Chapter> chapters,
    required ShelfItem shelfItem,
  }) async {
    await db.transaction((Transaction txn) async {
      await txn.insert(
        'books',
        book.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      final Batch batch = txn.batch();
      for (final Chapter c in chapters) {
        batch.insert('chapters', c.toMap());
      }
      await batch.commit(noResult: true);
      await txn.insert(
        'shelf_items',
        shelfItem.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
  }

  Future<void> update(Book book) async {
    await db.update(
      'books',
      book.toMap(),
      where: 'id = ?',
      whereArgs: <Object?>[book.id],
    );
  }

  /// 局部更新：只改动指定列，保留用户编辑过的元数据。
  Future<void> patch(String bookId, Map<String, Object?> values,
      {Set<String>? skipIfDirty}) async {
    Map<String, Object?> payload = values;
    if (skipIfDirty != null && skipIfDirty.isNotEmpty) {
      final Book? current = await byId(bookId);
      if (current != null) {
        payload = Map<String, Object?>.from(values);
        for (final String field in skipIfDirty) {
          if (current.metadataDirty.contains(field)) payload.remove(field);
        }
      }
    }
    if (payload.isEmpty) return;
    payload['updatedAt'] = DateTime.now().millisecondsSinceEpoch;
    await db.update('books', payload,
        where: 'id = ?', whereArgs: <Object?>[bookId]);
  }

  /// 标记文件丢失，不改元数据与进度。
  Future<void> markMissing(String bookId, bool missing) async {
    await db.update(
      'books',
      <String, Object?>{
        'missing': missing ? 1 : 0,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: <Object?>[bookId],
    );
  }

  /// 原子应用重解析结果：章节、进度与计数同事务更新。
  Future<void> applyReparse({
    required String bookId,
    required List<Chapter> chapters,
    ReadingProgress? progress,
    required Map<String, Object?> bookPatch,
  }) async {
    await db.transaction((Transaction txn) async {
      await txn.delete('chapters',
          where: 'bookId = ?', whereArgs: <Object?>[bookId]);
      final Batch batch = txn.batch();
      for (final Chapter c in chapters) {
        batch.insert('chapters', c.toMap());
      }
      await batch.commit(noResult: true);

      if (progress != null) {
        final List<Map<String, Object?>> rows = await txn.query(
          'chapters',
          columns: <String>['id'],
          where: 'bookId = ? AND idx = ?',
          whereArgs: <Object?>[bookId, progress.chapterIndex],
          limit: 1,
        );
        final int chapterId =
            rows.isEmpty ? 0 : (rows.first['id'] as int?) ?? 0;
        await txn.insert(
          'reading_progress',
          progress.copyWith(chapterId: chapterId).toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }

      final Map<String, Object?> payload = Map<String, Object?>.from(bookPatch);
      payload['updatedAt'] = DateTime.now().millisecondsSinceEpoch;
      await txn.update('books', payload,
          where: 'id = ?', whereArgs: <Object?>[bookId]);
    });
  }

  Future<void> delete(String bookId,
      {bool keepProgress = true, bool deleteCache = true}) async {
    await db.transaction((Transaction txn) async {
      await txn.delete('chapters',
          where: 'bookId = ?', whereArgs: <Object?>[bookId]);
      await txn.delete('shelf_items',
          where: 'bookId = ?', whereArgs: <Object?>[bookId]);
      if (!keepProgress) {
        await txn.delete('reading_progress',
            where: 'bookId = ?', whereArgs: <Object?>[bookId]);
        await txn.delete('reading_sessions',
            where: 'bookId = ?', whereArgs: <Object?>[bookId]);
      }
      if (deleteCache) {
        await txn.delete('chapter_cache',
            where: 'bookId = ?', whereArgs: <Object?>[bookId]);
      }
      await txn.delete('books', where: 'id = ?', whereArgs: <Object?>[bookId]);
    });
  }

  Future<void> deleteMany(List<String> ids, {bool keepProgress = true}) async {
    if (ids.isEmpty) return;
    await db.transaction((Transaction txn) async {
      for (final String id in ids) {
        await txn
            .delete('chapters', where: 'bookId = ?', whereArgs: <Object?>[id]);
        await txn.delete('shelf_items',
            where: 'bookId = ?', whereArgs: <Object?>[id]);
        if (!keepProgress) {
          await txn.delete('reading_progress',
              where: 'bookId = ?', whereArgs: <Object?>[id]);
          await txn.delete('reading_sessions',
              where: 'bookId = ?', whereArgs: <Object?>[id]);
        }
        await txn.delete('chapter_cache',
            where: 'bookId = ?', whereArgs: <Object?>[id]);
        await txn.delete('books', where: 'id = ?', whereArgs: <Object?>[id]);
      }
    });
  }

  Future<int> count({String? libraryId}) async {
    final List<Map<String, Object?>> rows = await db.rawQuery(
      libraryId == null
          ? 'SELECT COUNT(*) AS c FROM books'
          : 'SELECT COUNT(*) AS c FROM books WHERE libraryId = ?',
      libraryId == null ? null : <Object?>[libraryId],
    );
    return (rows.first['c'] as int?) ?? 0;
  }

  Future<void> touchOpened(String bookId) async {
    await db.update(
      'books',
      <String, Object?>{'lastOpenedAt': DateTime.now().millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: <Object?>[bookId],
    );
  }

  Future<List<Book>> recentlyRead({int limit = 5}) async {
    final List<Map<String, Object?>> rows = await db.rawQuery(
      '$_selectWithProgress WHERE p.bookId IS NOT NULL '
      'ORDER BY p.updatedAt DESC LIMIT ?',
      <Object?>[limit],
    );
    return rows.map(_toBook).toList();
  }

  Future<Book?> lastRead() async {
    final List<Book> recent = await recentlyRead(limit: 1);
    return recent.isEmpty ? null : recent.first;
  }

  Future<Set<String>> existingPaths() async {
    final List<Map<String, Object?>> rows = await db.query(
      'books',
      columns: <String>['localPath', 'sourceFilePath'],
    );
    final Set<String> out = <String>{};
    for (final Map<String, Object?> r in rows) {
      final Object? a = r['localPath'];
      final Object? b = r['sourceFilePath'];
      if (a is String && a.isNotEmpty) out.add(a);
      if (b is String && b.isNotEmpty) out.add(b);
    }
    return out;
  }
}
