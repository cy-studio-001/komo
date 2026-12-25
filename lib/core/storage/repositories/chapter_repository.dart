import 'package:sqflite/sqflite.dart';

import '../../../shared/models/chapter.dart';
import '../base_repository.dart';

class ChapterRepository extends BaseRepository {
  const ChapterRepository(super.appDb);

  Future<List<Chapter>> of(String bookId) async {
    final List<Map<String, Object?>> rows = await db.query(
      'chapters',
      where: 'bookId = ?',
      whereArgs: <Object?>[bookId],
      orderBy: 'idx ASC',
    );
    return rows.map(Chapter.fromMap).toList();
  }

  /// 大书分页读取目录，避免一次性加载十万章。
  Future<List<Chapter>> page(String bookId,
      {int offset = 0, int limit = 200}) async {
    final List<Map<String, Object?>> rows = await db.query(
      'chapters',
      where: 'bookId = ?',
      whereArgs: <Object?>[bookId],
      orderBy: 'idx ASC',
      offset: offset,
      limit: limit,
    );
    return rows.map(Chapter.fromMap).toList();
  }

  Future<Chapter?> byIndex(String bookId, int index) async {
    final List<Map<String, Object?>> rows = await db.query(
      'chapters',
      where: 'bookId = ? AND idx = ?',
      whereArgs: <Object?>[bookId, index],
      limit: 1,
    );
    return rows.isEmpty ? null : Chapter.fromMap(rows.first);
  }

  Future<Chapter?> byId(int id) async {
    final List<Map<String, Object?>> rows = await db.query(
      'chapters',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    return rows.isEmpty ? null : Chapter.fromMap(rows.first);
  }

  Future<int> count(String bookId) async {
    final List<Map<String, Object?>> rows = await db.rawQuery(
      'SELECT COUNT(*) AS c FROM chapters WHERE bookId = ?',
      <Object?>[bookId],
    );
    return (rows.first['c'] as int?) ?? 0;
  }

  /// 原子替换目录，避免重解析留下半成品。
  Future<void> replaceAll(String bookId, List<Chapter> chapters) async {
    await db.transaction((Transaction txn) async {
      await txn.delete('chapters',
          where: 'bookId = ?', whereArgs: <Object?>[bookId]);
      final Batch batch = txn.batch();
      for (final Chapter c in chapters) {
        batch.insert('chapters', c.toMap());
      }
      await batch.commit(noResult: true);
    });
  }

  Future<void> rename(int id, String title) async {
    await db.update(
      'chapters',
      <String, Object?>{'title': title},
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
  }

  /// 将 [index] 合并到上一章，章节范围延伸至被删章末尾。
  Future<void> mergeIntoPrevious(String bookId, int index) async {
    if (index <= 0) return;
    await db.transaction((Transaction txn) async {
      final List<Map<String, Object?>> rows = await txn.query(
        'chapters',
        where: 'bookId = ? AND idx IN (?, ?)',
        whereArgs: <Object?>[bookId, index - 1, index],
        orderBy: 'idx ASC',
      );
      if (rows.length < 2) return;
      final Chapter prev = Chapter.fromMap(rows[0]);
      final Chapter target = Chapter.fromMap(rows[1]);
      await txn.update(
        'chapters',
        <String, Object?>{
          'endByte': target.endByte,
          'charCount': target.endByte == 0
              ? prev.charCount + target.charCount
              : target.charStart + target.charCount - prev.charStart,
          'isEmpty': 0,
        },
        where: 'id = ?',
        whereArgs: <Object?>[prev.id],
      );
      await txn
          .delete('chapters', where: 'id = ?', whereArgs: <Object?>[target.id]);
      await txn.rawUpdate(
        'UPDATE chapters SET idx = idx - 1 WHERE bookId = ? AND idx > ?',
        <Object?>[bookId, index],
      );
    });
  }

  Future<void> delete(String bookId, int index) async {
    await db.transaction((Transaction txn) async {
      await txn.delete(
        'chapters',
        where: 'bookId = ? AND idx = ?',
        whereArgs: <Object?>[bookId, index],
      );
      await txn.rawUpdate(
        'UPDATE chapters SET idx = idx - 1 WHERE bookId = ? AND idx > ?',
        <Object?>[bookId, index],
      );
    });
  }
}
