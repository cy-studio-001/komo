import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../../../shared/models/book_source.dart';
import '../base_repository.dart';

class SourceImportSummary {
  SourceImportSummary();

  final List<KomoBookSource> imported = <KomoBookSource>[];
  final List<KomoBookSource> duplicated = <KomoBookSource>[];
  final List<MapEntry<KomoBookSource, List<String>>> invalid =
      <MapEntry<KomoBookSource, List<String>>>[];

  int get successCount => imported.length;
  int get duplicateCount => duplicated.length;
  int get invalidCount => invalid.length;
  int get total => successCount + duplicateCount + invalidCount;

  String describe() =>
      '成功 $successCount 条 · 重复 $duplicateCount 条 · 无效 $invalidCount 条';
}

class SourceRepository extends BaseRepository {
  const SourceRepository(super.appDb);

  Future<List<KomoBookSource>> all({bool includeDisabled = true}) async {
    final List<Map<String, Object?>> rows = await db.query(
      'book_sources',
      where: includeDisabled ? null : 'enabled = 1',
      orderBy: 'customOrder ASC, weight DESC, name ASC',
    );
    return rows.map(KomoBookSource.fromMap).toList();
  }

  Future<KomoBookSource?> byUrl(String url) async {
    final List<Map<String, Object?>> rows = await db.query(
      'book_sources',
      where: 'url = ?',
      whereArgs: <Object?>[url],
      limit: 1,
    );
    return rows.isEmpty ? null : KomoBookSource.fromMap(rows.first);
  }

  Future<List<String>> groups() async {
    final List<Map<String, Object?>> rows = await db.query(
      'book_sources',
      columns: <String>['grp'],
      distinct: true,
      orderBy: 'grp ASC',
    );
    return rows
        .map((Map<String, Object?> r) => (r['grp'] as String?) ?? '默认')
        .toSet()
        .toList();
  }

  Future<int> count() async {
    final List<Map<String, Object?>> rows =
        await db.rawQuery('SELECT COUNT(*) AS c FROM book_sources');
    return (rows.first['c'] as int?) ?? 0;
  }

  Future<void> upsert(KomoBookSource source) async {
    await db.insert(
      'book_sources',
      source.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 按 `bookSourceUrl` 去重导入；覆盖时保留本地启用状态。
  Future<SourceImportSummary> importAll(
    List<KomoBookSource> sources, {
    bool overwrite = false,
    bool markInvalid = true,
  }) async {
    final SourceImportSummary summary = SourceImportSummary();
    if (sources.isEmpty) return summary;
    await db.transaction((Transaction txn) async {
      final Set<String> urls = sources.map((KomoBookSource s) => s.url).toSet();
      final String placeholders =
          List<String>.filled(urls.length, '?').join(',');
      final List<Map<String, Object?>> existingRows = await txn.query(
        'book_sources',
        columns: <String>['url', 'enabled'],
        where: 'url IN ($placeholders)',
        whereArgs: urls.toList(),
      );
      final Map<String, bool> enabledByUrl = <String, bool>{
        for (final Map<String, Object?> r in existingRows)
          r['url'] as String: (r['enabled'] as int?) == 1,
      };
      final Set<String> knownUrls = enabledByUrl.keys.toSet();
      for (final KomoBookSource source in sources) {
        final List<String> issues = source.validate();
        final bool exists = knownUrls.contains(source.url);
        if (exists && !overwrite) {
          summary.duplicated.add(source);
          continue;
        }
        KomoBookSource toSave = source;
        if (exists) {
          toSave = source.copyWith(enabled: enabledByUrl[source.url] ?? false);
        }
        if (issues.isNotEmpty && markInvalid) {
          toSave = toSave.copyWith(
            status: SourceStatus.broken,
            lastError: issues.join('；'),
          );
          summary.invalid
              .add(MapEntry<KomoBookSource, List<String>>(source, issues));
        } else {
          summary.imported.add(source);
        }
        await txn.insert(
          'book_sources',
          toSave.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
    return summary;
  }

  Future<void> setEnabled(String url, bool enabled) async {
    await db.update(
      'book_sources',
      <String, Object?>{
        'enabled': enabled ? 1 : 0,
        'status':
            enabled ? SourceStatus.unchecked.id : SourceStatus.disabled.id,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'url = ?',
      whereArgs: <Object?>[url],
    );
  }

  Future<void> setEnabledMany(List<String> urls, bool enabled) async {
    if (urls.isEmpty) return;
    final String placeholders = List<String>.filled(urls.length, '?').join(',');
    await db.rawUpdate(
      'UPDATE book_sources SET enabled = ?, status = ?, updatedAt = ? WHERE url IN ($placeholders)',
      <Object?>[
        enabled ? 1 : 0,
        enabled ? SourceStatus.unchecked.id : SourceStatus.disabled.id,
        DateTime.now().millisecondsSinceEpoch,
        ...urls,
      ],
    );
  }

  Future<void> updateStatus(
    String url,
    SourceStatus status, {
    List<String>? limitedFeatures,
    String? error,
    int? respondTime,
  }) async {
    await db.update(
      'book_sources',
      <String, Object?>{
        'status': status.id,
        'limitedFeatures':
            limitedFeatures == null ? null : jsonEncode(limitedFeatures),
        'lastCheckedAt': DateTime.now().millisecondsSinceEpoch,
        'lastError': error,
        'respondTime': respondTime ?? 0,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'url = ?',
      whereArgs: <Object?>[url],
    );
  }

  Future<void> delete(String url) async {
    await db
        .delete('book_sources', where: 'url = ?', whereArgs: <Object?>[url]);
  }

  Future<void> deleteMany(List<String> urls) async {
    if (urls.isEmpty) return;
    final String placeholders = List<String>.filled(urls.length, '?').join(',');
    await db.delete('book_sources',
        where: 'url IN ($placeholders)', whereArgs: urls);
  }

  Future<void> replaceAll(List<KomoBookSource> sources) async {
    await db.transaction((Transaction txn) async {
      await txn.delete('book_sources');
      for (final KomoBookSource s in sources) {
        await txn.insert('book_sources', s.toMap());
      }
    });
  }
}
