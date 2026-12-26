import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../utils/logger.dart';

/// 当前 schema 版本；新增迁移时同步递增。
const int kDatabaseVersion = 2;

/// 版本化 SQLite 访问：升级前自动备份，失败时恢复备份并抛错。
class AppDatabase {
  AppDatabase._();

  static final AppDatabase instance = AppDatabase._();

  Database? _db;
  String? _path;
  bool _initialised = false;

  Database get db {
    final Database? value = _db;
    if (value == null) {
      throw StateError('AppDatabase.open() must be awaited before use');
    }
    return value;
  }

  bool get isOpen => _db != null;

  String get path => _path ?? '';

  Future<Database> open({String? overridePath}) async {
    if (_db != null) return _db!;
    if (!_initialised) {
      if (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux ||
          defaultTargetPlatform == TargetPlatform.macOS) {
        sqfliteFfiInit();
        databaseFactory = databaseFactoryFfi;
      }
      _initialised = true;
    }

    final String dbPath = overridePath ?? await _defaultPath();
    _path = dbPath;
    await Directory(p.dirname(dbPath)).create(recursive: true);

    _db = await _openWithRecovery(dbPath);
    return _db!;
  }

  Future<String> _defaultPath() async {
    final Directory dir = await getApplicationSupportDirectory();
    final Directory target = Directory(p.join(dir.path, 'komo'));
    await target.create(recursive: true);
    return p.join(target.path, 'komo.db');
  }

  Future<Database> _open(String dbPath) {
    return openDatabase(
      dbPath,
      version: kDatabaseVersion,
      onConfigure: (Database d) async {
        await d.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: (Database d, int version) async {
        await _createSchema(d);
      },
      onUpgrade: (Database d, int from, int to) async {
        await _migrate(d, from, to, dbPath);
      },
      onDowngrade: (Database d, int from, int to) async {
        log.w('db', '数据库版本回退 $from → $to，按兼容模式打开');
      },
    );
  }

  Future<Database> _openWithRecovery(String dbPath) async {
    try {
      return await _open(dbPath);
    } catch (e, st) {
      log.e('db', '数据库打开失败，尝试从备份恢复', detail: '$e\n$st');
      final File backup = File('$dbPath.bak');
      if (await backup.exists()) {
        final File broken = File('$dbPath.broken');
        final File current = File(dbPath);
        if (await current.exists()) await current.copy(broken.path);
        await backup.copy(dbPath);
        try {
          final Database recovered = await _open(dbPath);
          log.i('db', '已从备份恢复并完成迁移');
          return recovered;
        } catch (re, rst) {
          log.e('db', '备份恢复后仍无法打开', detail: '$re\n$rst');
          rethrow;
        }
      }
      rethrow;
    }
  }

  Future<void> _migrate(
    Database d,
    int from,
    int to,
    String dbPath,
  ) async {
    final File current = File(dbPath);
    if (await current.exists()) {
      await current.copy('$dbPath.bak');
      log.i('db', '升级前已备份到 $dbPath.bak（v$from → v$to）');
    }
    try {
      for (int v = from + 1; v <= to; v++) {
        final Future<void> Function(Database)? step = _migrations[v];
        if (step != null) await step(d);
        log.i('db', '已应用迁移 v$v');
      }
    } catch (e, st) {
      log.e('db', '迁移失败，回滚数据库', detail: '$e\n$st');
      rethrow;
    }
  }

  /// 迁移步骤；v1 为初始结构。
  static final Map<int, Future<void> Function(Database)> _migrations =
      <int, Future<void> Function(Database)>{
    2: (Database d) async {
      // v2: legado 登录态支持 —— 书源新增 cookie 列。
      await d.execute(
        "ALTER TABLE book_sources ADD COLUMN cookie TEXT NOT NULL DEFAULT ''",
      );
    },
  };

  static Future<void> _createSchema(Database d) async {
    final Batch batch = d.batch();

    batch.execute('''
      CREATE TABLE libraries (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        type TEXT NOT NULL,
        localPath TEXT,
        sourceIds TEXT,
        createdAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        sortOrder INTEGER NOT NULL DEFAULT 0,
        isDefault INTEGER NOT NULL DEFAULT 0,
        recursiveScan INTEGER NOT NULL DEFAULT 1,
        extensions TEXT
      )
    ''');

    batch.execute('''
      CREATE TABLE books (
        id TEXT PRIMARY KEY,
        libraryId TEXT NOT NULL,
        title TEXT NOT NULL,
        author TEXT,
        coverPath TEXT,
        description TEXT,
        tags TEXT,
        series TEXT,
        status TEXT,
        pinned INTEGER NOT NULL DEFAULT 0,
        sortWeight INTEGER NOT NULL DEFAULT 0,
        origin TEXT NOT NULL,
        format TEXT NOT NULL,
        encoding TEXT NOT NULL,
        localPath TEXT,
        sourceFilePath TEXT,
        fileSize INTEGER NOT NULL DEFAULT 0,
        fileHash TEXT,
        originUrl TEXT,
        originSourceId TEXT,
        tocUrl TEXT,
        metadataDirty TEXT,
        chapterRule TEXT,
        missing INTEGER NOT NULL DEFAULT 0,
        addedAt INTEGER NOT NULL,
        updatedAt INTEGER NOT NULL,
        lastOpenedAt INTEGER,
        chapterCount INTEGER NOT NULL DEFAULT 0,
        totalChars INTEGER NOT NULL DEFAULT 0,
        parseWarning TEXT,
        parsedAt INTEGER
      )
    ''');

    batch.execute('''
      CREATE TABLE chapters (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        bookId TEXT NOT NULL,
        idx INTEGER NOT NULL,
        title TEXT NOT NULL,
        rawTitle TEXT,
        startByte INTEGER NOT NULL DEFAULT 0,
        endByte INTEGER NOT NULL DEFAULT 0,
        charStart INTEGER NOT NULL DEFAULT 0,
        charCount INTEGER NOT NULL DEFAULT 0,
        volumeTitle TEXT,
        sourceUrl TEXT,
        isEmpty INTEGER NOT NULL DEFAULT 0
      )
    ''');

    batch.execute('''
      CREATE TABLE reading_progress (
        bookId TEXT PRIMARY KEY,
        chapterIndex INTEGER NOT NULL DEFAULT 0,
        chapterId INTEGER NOT NULL DEFAULT 0,
        charOffset INTEGER NOT NULL DEFAULT 0,
        pageIndex INTEGER NOT NULL DEFAULT 0,
        percent REAL NOT NULL DEFAULT 0,
        updatedAt INTEGER NOT NULL,
        chapterTitle TEXT,
        volumeTitle TEXT,
        scrollOffset REAL NOT NULL DEFAULT 0
      )
    ''');

    batch.execute('''
      CREATE TABLE reading_sessions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        bookId TEXT NOT NULL,
        day TEXT NOT NULL,
        seconds INTEGER NOT NULL DEFAULT 0,
        chars INTEGER NOT NULL DEFAULT 0,
        updatedAt INTEGER NOT NULL
      )
    ''');

    batch.execute('''
      CREATE TABLE shelf_items (
        id TEXT PRIMARY KEY,
        bookId TEXT NOT NULL,
        libraryId TEXT NOT NULL,
        addedAt INTEGER NOT NULL,
        pinned INTEGER NOT NULL DEFAULT 0,
        sortOrder INTEGER NOT NULL DEFAULT 0
      )
    ''');

    batch.execute('''
      CREATE TABLE tags (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL
      )
    ''');

    batch.execute('''
      CREATE TABLE book_tags (
        bookId TEXT NOT NULL,
        tagId TEXT NOT NULL,
        PRIMARY KEY (bookId, tagId)
      )
    ''');

    batch.execute('''
      CREATE TABLE book_sources (
        url TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        grp TEXT,
        type INTEGER NOT NULL DEFAULT 1,
        comment TEXT,
        enabled INTEGER NOT NULL DEFAULT 1,
        enabledExplore INTEGER NOT NULL DEFAULT 0,
        header TEXT,
        cookie TEXT NOT NULL DEFAULT '',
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

    batch.execute('''
      CREATE TABLE chapter_cache (
        bookId TEXT NOT NULL,
        idx INTEGER NOT NULL,
        content TEXT NOT NULL,
        byteSize INTEGER NOT NULL DEFAULT 0,
        cachedAt INTEGER NOT NULL,
        PRIMARY KEY (bookId, idx)
      )
    ''');

    batch.execute('CREATE INDEX idx_books_library ON books(libraryId)');
    batch.execute('CREATE INDEX idx_books_origin ON books(origin)');
    batch.execute('CREATE INDEX idx_chapters_book ON chapters(bookId, idx)');
    batch.execute('CREATE INDEX idx_sessions_day ON reading_sessions(day)');
    batch.execute('CREATE INDEX idx_shelf_book ON shelf_items(bookId)');
    batch.execute('CREATE INDEX idx_sources_group ON book_sources(grp)');

    await batch.commit(noResult: true);
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
  }

  /// 缓存字节数（供缓存管理页面使用）。
  Future<int> cacheSize() async {
    final List<Map<String, Object?>> rows = await db
        .rawQuery('SELECT COALESCE(SUM(byteSize), 0) AS s FROM chapter_cache');
    return (rows.first['s'] as int?) ?? 0;
  }

  Future<void> clearChapterCache() async {
    await db.delete('chapter_cache');
  }
}
