import 'package:sqflite/sqflite.dart';

import '../../../shared/models/book.dart';
import '../../../shared/models/library.dart';
import '../../utils/logger.dart';
import '../base_repository.dart';

class LibraryRepository extends BaseRepository {
  const LibraryRepository(super.appDb);

  /// 固定容器：所有从书源加入的书都归入这个云端书库，不混入本地书库。
  static const String cloudLibraryId = 'lib_cloud';
  static const String cloudLibraryName = '云端书库';

  Future<List<Library>> all() async {
    final List<Map<String, Object?>> rows = await db.query(
      'libraries',
      orderBy: 'sortOrder ASC, createdAt ASC',
    );
    final List<Map<String, Object?>> counts = await db.rawQuery(
      'SELECT libraryId, COUNT(*) AS c FROM books GROUP BY libraryId',
    );
    final Map<String, int> countByLib = <String, int>{
      for (final Map<String, Object?> r in counts)
        (r['libraryId'] as String): (r['c'] as int?) ?? 0,
    };
    return rows
        .map(
          (Map<String, Object?> r) => Library.fromMap(r).copyWith(
            bookCount: countByLib[r['id']] ?? 0,
          ),
        )
        .toList();
  }

  Future<Library?> byId(String id) async {
    final List<Map<String, Object?>> rows = await db.query('libraries',
        where: 'id = ?', whereArgs: <Object?>[id], limit: 1);
    if (rows.isEmpty) return null;
    return Library.fromMap(rows.first);
  }

  Future<Library?> defaultLibrary() async {
    final List<Map<String, Object?>> rows = await db.query(
      'libraries',
      where: 'isDefault = 1',
      limit: 1,
    );
    if (rows.isNotEmpty) return Library.fromMap(rows.first);
    final List<Map<String, Object?>> any =
        await db.query('libraries', limit: 1);
    return any.isEmpty ? null : Library.fromMap(any.first);
  }

  /// 确保固定的云端书库存在（不存在则创建，不抢默认书库标记）。
  Future<Library> ensureCloudLibrary() async {
    final Library? existing = await byId(cloudLibraryId);
    if (existing != null) return existing;
    final List<Library> allLibraries = await all();
    final DateTime now = DateTime.now();
    final Library cloud = Library(
      id: cloudLibraryId,
      name: cloudLibraryName,
      type: LibraryType.source,
      createdAt: now,
      updatedAt: now,
      sortOrder: allLibraries.length,
      isDefault: false,
    );
    await insert(cloud);
    log.i('library', '已创建云端书库');
    return cloud;
  }

  /// 把全部书源书籍（含其在书架项的归属库）收拢到 [cloud]，返回迁移本数。
  Future<int> moveSourceBooksTo(Library cloud) async {
    return db.transaction((Transaction txn) async {
      final int moved = await txn.update(
        'books',
        <String, Object?>{'libraryId': cloud.id},
        where: 'origin = ? AND libraryId != ?',
        whereArgs: <Object?>[BookOrigin.source.id, cloud.id],
      );
      await txn.update(
        'shelf_items',
        <String, Object?>{'libraryId': cloud.id},
        where: 'bookId IN (SELECT id FROM books WHERE origin = ?)',
        whereArgs: <Object?>[BookOrigin.source.id],
      );
      return moved;
    });
  }

  Future<void> insert(Library library) async {
    await db.transaction((Transaction txn) async {
      await txn.insert(
        'libraries',
        library.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      if (library.isDefault) await _clearDefaultExcept(txn, library.id);
    });
    log.i('library', '已创建书库 ${library.name}');
  }

  Future<void> update(Library library) async {
    await db.transaction((Transaction txn) async {
      await txn.update(
        'libraries',
        library.copyWith(updatedAt: DateTime.now()).toMap(),
        where: 'id = ?',
        whereArgs: <Object?>[library.id],
      );
      if (library.isDefault) await _clearDefaultExcept(txn, library.id);
    });
  }

  // 默认书库唯一性需与主写操作同事务。
  Future<void> _clearDefaultExcept(DatabaseExecutor txn, String id) async {
    await txn.update(
      'libraries',
      <String, Object?>{'isDefault': 0},
      where: 'id != ?',
      whereArgs: <Object?>[id],
    );
  }

  Future<void> setDefault(String id) async {
    await db.transaction((Transaction txn) async {
      await txn.update('libraries', <String, Object?>{'isDefault': 0});
      await txn.update(
        'libraries',
        <String, Object?>{
          'isDefault': 1,
          'updatedAt': DateTime.now().millisecondsSinceEpoch
        },
        where: 'id = ?',
        whereArgs: <Object?>[id],
      );
    });
  }

  /// 删除书库；仅在调用方显式要求时级联删除书籍。
  Future<void> delete(String id, {bool deleteBooks = false}) async {
    await db.transaction((Transaction txn) async {
      if (deleteBooks) {
        await txn.delete('chapters',
            where: 'bookId IN (SELECT id FROM books WHERE libraryId = ?)',
            whereArgs: <Object?>[id]);
        await txn.delete('reading_progress',
            where: 'bookId IN (SELECT id FROM books WHERE libraryId = ?)',
            whereArgs: <Object?>[id]);
        await txn.delete('reading_sessions',
            where: 'bookId IN (SELECT id FROM books WHERE libraryId = ?)',
            whereArgs: <Object?>[id]);
        await txn.delete('chapter_cache',
            where: 'bookId IN (SELECT id FROM books WHERE libraryId = ?)',
            whereArgs: <Object?>[id]);
        await txn.delete('shelf_items',
            where: 'bookId IN (SELECT id FROM books WHERE libraryId = ?)',
            whereArgs: <Object?>[id]);
        await txn
            .delete('books', where: 'libraryId = ?', whereArgs: <Object?>[id]);
      } else {
        final Library? fallback = await defaultLibrary();
        if (fallback != null && fallback.id != id) {
          await txn.update(
            'books',
            <String, Object?>{'libraryId': fallback.id},
            where: 'libraryId = ?',
            whereArgs: <Object?>[id],
          );
        }
      }
      await txn.delete('libraries', where: 'id = ?', whereArgs: <Object?>[id]);
    });
  }

  Future<void> reorder(List<String> orderedIds) async {
    await db.transaction((Transaction txn) async {
      for (int i = 0; i < orderedIds.length; i++) {
        await txn.update(
          'libraries',
          <String, Object?>{'sortOrder': i},
          where: 'id = ?',
          whereArgs: <Object?>[orderedIds[i]],
        );
      }
    });
  }

  Future<List<String>> groups() async {
    final List<Map<String, Object?>> rows = await db.rawQuery(
      'SELECT type, COUNT(*) AS c FROM libraries GROUP BY type',
    );
    return rows
        .map((Map<String, Object?> r) => '${r['type']}:${r['c']}')
        .toList();
  }
}
