import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komo/core/storage/database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory tempDir;

  setUpAll(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tempDir = await Directory.systemTemp.createTemp('komo_mig_');
  });

  tearDownAll(() async {
    await AppDatabase.instance.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
    debugDefaultTargetPlatformOverride = null;
  });

  test('v1 book_sources upgrades to v2 with cookie column, data intact',
      () async {
    final String dbPath = '${tempDir.path}/migration.db';
    final Database v1 = await openDatabase(
      dbPath,
      version: 1,
      onCreate: (Database d, int version) async {
        await d.execute('''
          CREATE TABLE book_sources (
            url TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            grp TEXT,
            type INTEGER NOT NULL DEFAULT 1,
            comment TEXT,
            enabled INTEGER NOT NULL DEFAULT 1,
            enabledExplore INTEGER NOT NULL DEFAULT 0,
            header TEXT,
            loginUrl TEXT,
            loginUi TEXT,
            loginCheckJs TEXT,
            searchUrl TEXT,
            searchRule TEXT,
            exploreUrl TEXT,
            exploreRule TEXT,
            bookInfoRule TEXT,
            tocRule TEXT,
            contentRule TEXT,
            status TEXT,
            limitedFeatures TEXT,
            lastCheckedAt INTEGER,
            lastError TEXT,
            respondTime INTEGER NOT NULL DEFAULT 0,
            weight INTEGER NOT NULL DEFAULT 0,
            customOrder INTEGER NOT NULL DEFAULT 0,
            addedAt INTEGER NOT NULL,
            updatedAt INTEGER NOT NULL
          )
        ''');
      },
    );
    await v1.insert('book_sources', <String, Object?>{
      'url': 'https://legacy.com/src',
      'name': '旧书源',
      'addedAt': 1,
      'updatedAt': 1,
    });
    await v1.close();

    await AppDatabase.instance.open(overridePath: dbPath);

    final List<Map<String, Object?>> rows = await AppDatabase.instance.db
        .rawQuery('SELECT url, name, cookie FROM book_sources');
    expect(rows.length, 1);
    expect(rows.first['name'], '旧书源');
    expect(rows.first['cookie'], '');
  });

  test('corrupt v2 db recovers from v1 backup and migrates to v2', () async {
    await AppDatabase.instance.close();
    final String dbPath = '${tempDir.path}/recovery.db';

    Future<void> createV1(String path) async {
      final Database v1 = await openDatabase(
        path,
        version: 1,
        onCreate: (Database d, int version) async {
          await d.execute('''
            CREATE TABLE book_sources (
              url TEXT PRIMARY KEY,
              name TEXT NOT NULL,
              grp TEXT,
              type INTEGER NOT NULL DEFAULT 1,
              comment TEXT,
              enabled INTEGER NOT NULL DEFAULT 1,
              enabledExplore INTEGER NOT NULL DEFAULT 0,
              header TEXT,
              loginUrl TEXT,
              loginUi TEXT,
              loginCheckJs TEXT,
              searchUrl TEXT,
              searchRule TEXT,
              exploreUrl TEXT,
              exploreRule TEXT,
              bookInfoRule TEXT,
              tocRule TEXT,
              contentRule TEXT,
              status TEXT,
              limitedFeatures TEXT,
              lastCheckedAt INTEGER,
              lastError TEXT,
              respondTime INTEGER NOT NULL DEFAULT 0,
              weight INTEGER NOT NULL DEFAULT 0,
              customOrder INTEGER NOT NULL DEFAULT 0,
              addedAt INTEGER NOT NULL,
              updatedAt INTEGER NOT NULL
            )
          ''');
        },
      );
      await v1.insert('book_sources', <String, Object?>{
        'url': 'https://backup.com/src',
        'name': '备份书源',
        'addedAt': 1,
        'updatedAt': 1,
      });
      await v1.close();
    }

    await createV1(dbPath);
    await File(dbPath).copy('$dbPath.bak');
    await File(dbPath).writeAsString('not a sqlite database');

    await AppDatabase.instance.open(overridePath: dbPath);
    final List<Map<String, Object?>> versionRows =
        await AppDatabase.instance.db.rawQuery('PRAGMA user_version');
    expect(versionRows.first.values.first, 2);

    final List<Map<String, Object?>> columns = await AppDatabase.instance.db
        .rawQuery('PRAGMA table_info(book_sources)');
    expect(
      columns.map((Map<String, Object?> r) => r['name']),
      contains('cookie'),
    );
    final List<Map<String, Object?>> rows = await AppDatabase.instance.db
        .rawQuery('SELECT name, cookie FROM book_sources');
    expect(rows.single['name'], '备份书源');
    expect(rows.single['cookie'], '');
    expect(await File('$dbPath.broken').exists(), isTrue);
  });
}
