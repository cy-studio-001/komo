import 'package:sqflite/sqflite.dart';

import '../../../shared/models/reading_progress.dart';
import '../base_repository.dart';

class ProgressRepository extends BaseRepository {
  const ProgressRepository(super.appDb);

  Future<ReadingProgress?> get(String bookId) async {
    final List<Map<String, Object?>> rows = await db.query(
      'reading_progress',
      where: 'bookId = ?',
      whereArgs: <Object?>[bookId],
      limit: 1,
    );
    return rows.isEmpty ? null : ReadingProgress.fromMap(rows.first);
  }

  Future<void> save(ReadingProgress progress) async {
    await db.insert(
      'reading_progress',
      progress.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> saveMany(Iterable<ReadingProgress> items) async {
    final Batch batch = db.batch();
    for (final ReadingProgress p in items) {
      batch.insert(
        'reading_progress',
        p.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  Future<void> clear(String bookId) async {
    await db.delete(
      'reading_progress',
      where: 'bookId = ?',
      whereArgs: <Object?>[bookId],
    );
  }

  Future<List<ReadingProgress>> all() async {
    final List<Map<String, Object?>> rows = await db.query('reading_progress');
    return rows.map(ReadingProgress.fromMap).toList();
  }
}

class SessionRepository extends BaseRepository {
  const SessionRepository(super.appDb);

  Future<void> add({
    required String bookId,
    required int seconds,
    required int chars,
  }) async {
    if (seconds <= 0 && chars <= 0) return;
    final String day = _dayKey(DateTime.now());
    await db.transaction((Transaction txn) async {
      final List<Map<String, Object?>> existing = await txn.query(
        'reading_sessions',
        where: 'bookId = ? AND day = ?',
        whereArgs: <Object?>[bookId, day],
        limit: 1,
      );
      if (existing.isEmpty) {
        await txn.insert('reading_sessions', <String, Object?>{
          'bookId': bookId,
          'day': day,
          'seconds': seconds,
          'chars': chars,
          'updatedAt': DateTime.now().millisecondsSinceEpoch,
        });
      } else {
        await txn.rawUpdate(
          'UPDATE reading_sessions SET seconds = seconds + ?, chars = chars + ?, updatedAt = ? WHERE id = ?',
          <Object?>[
            seconds,
            chars,
            DateTime.now().millisecondsSinceEpoch,
            existing.first['id']
          ],
        );
      }
    });
  }

  Future<ReadingStats> stats() async {
    final String today = _dayKey(DateTime.now());
    final List<Map<String, Object?>> totals = await db.rawQuery(
      'SELECT COALESCE(SUM(seconds),0) AS s, COALESCE(SUM(chars),0) AS c, COUNT(DISTINCT day) AS d FROM reading_sessions',
    );
    final List<Map<String, Object?>> todayRows = await db.rawQuery(
      'SELECT COALESCE(SUM(seconds),0) AS s FROM reading_sessions WHERE day = ?',
      <Object?>[today],
    );
    final List<Map<String, Object?>> days = await db.rawQuery(
      'SELECT DISTINCT day FROM reading_sessions ORDER BY day DESC',
    );
    final Set<String> daySet =
        days.map((Map<String, Object?> r) => r['day'] as String).toSet();
    int streak = 0;
    DateTime cursor = DateTime.now();
    while (daySet.contains(_dayKey(cursor))) {
      streak++;
      cursor = cursor.subtract(const Duration(days: 1));
    }
    return ReadingStats(
      todaySeconds: (todayRows.first['s'] as int?) ?? 0,
      totalSeconds: (totals.first['s'] as int?) ?? 0,
      totalChars: (totals.first['c'] as int?) ?? 0,
      days: (totals.first['d'] as int?) ?? 0,
      streak: streak,
    );
  }

  /// 最近 [count] 天的每日阅读秒数，按自然日对齐（含今天）。
  Future<List<MapEntry<String, int>>> lastDays(int count) async {
    final List<Map<String, Object?>> rows = await db.rawQuery(
      'SELECT day, SUM(seconds) AS s FROM reading_sessions GROUP BY day ORDER BY day DESC LIMIT ?',
      <Object?>[count],
    );
    final Map<String, int> byDay = <String, int>{
      for (final Map<String, Object?> r in rows)
        r['day'] as String: (r['s'] as int?) ?? 0,
    };
    final List<MapEntry<String, int>> out = <MapEntry<String, int>>[];
    final DateTime now = DateTime.now();
    for (int i = count - 1; i >= 0; i--) {
      final String key = _dayKey(now.subtract(Duration(days: i)));
      out.add(MapEntry<String, int>(key, byDay[key] ?? 0));
    }
    return out;
  }

  static String _dayKey(DateTime t) =>
      '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
}
