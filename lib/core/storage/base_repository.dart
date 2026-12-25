import 'package:sqflite/sqflite.dart';

import 'database.dart';

/// 仓储基类：统一提供数据库句柄。
abstract class BaseRepository {
  const BaseRepository(this.appDb);

  final AppDatabase appDb;

  Database get db => appDb.db;
}
