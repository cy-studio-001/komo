import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/database.dart';
import '../../../core/storage/repositories/providers.dart';
import '../../../core/utils/errors.dart';
import '../../../shared/models/book.dart';
import '../../../shared/models/library.dart';
import '../../../shared/models/book_source.dart';
import '../../../shared/models/reading_progress.dart';
import '../domain/app_settings.dart';
import '../domain/settings_keys.dart';
import '../presentation/settings_controller.dart';

class BackupResult {
  const BackupResult({
    required this.libraries,
    required this.books,
    required this.sources,
    required this.progress,
    required this.settings,
    this.warnings = const <String>[],
  });

  final int libraries;
  final int books;
  final int sources;
  final int progress;
  final int settings;
  final List<String> warnings;

  String describe() =>
      '书库 $libraries · 书籍 $books · 书源 $sources · 进度 $progress · 设置项 $settings';
}

/// JSON 备份：带版本头，不包含书籍文件本体。
class BackupService {
  BackupService(this.ref);

  final Ref ref;

  static const int formatVersion = 1;

  Future<String> exportJson() async {
    final List<Library> libraries =
        await ref.read(libraryRepositoryProvider).all();
    final List<Book> books =
        await ref.read(bookRepositoryProvider).all(includeMissing: true);
    final List<KomoBookSource> sources =
        await ref.read(sourceRepositoryProvider).all();
    final List<ReadingProgress> progress =
        await ref.read(progressRepositoryProvider).all();
    final AppSettings settings = ref.read(settingsProvider);

    final Map<String, Object?> payload = <String, Object?>{
      'app': 'KOMO',
      'format': formatVersion,
      'exportedAt': DateTime.now().toIso8601String(),
      'dbVersion': kDatabaseVersion,
      'libraries': libraries.map((Library l) => l.toMap()).toList(),
      'books': books.map((Book b) => b.toMap()).toList(),
      'sources': sources.map((KomoBookSource s) => s.toMap()).toList(),
      'progress': progress.map((ReadingProgress p) => p.toMap()).toList(),
      'settings': <String, Object?>{
        for (final MapEntry<String, Object> e in settings.raw.entries)
          if (e.key != SettingsKeys.windowBounds) e.key: e.value,
      },
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  Future<BackupResult> importJson(String text) async {
    Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException catch (e) {
      throw ParseException('备份文件不是合法 JSON：${e.message}');
    }
    if (decoded is! Map) throw ParseException('备份文件结构不正确');
    final Map<String, Object?> root = decoded
        .map((Object? k, Object? v) => MapEntry<String, Object?>('$k', v));
    if ('${root['app']}' != 'KOMO') {
      throw ParseException('这不是 KOMO 的备份文件');
    }
    final int version = (root['format'] as num?)?.toInt() ?? 0;
    if (version > formatVersion) {
      throw ParseException('备份文件版本（$version）高于当前应用支持的版本（$formatVersion）');
    }

    final List<String> warnings = <String>[];
    int libraries = 0;
    int books = 0;
    int sources = 0;
    int progressCount = 0;

    final List<Object?> libraryRows =
        (root['libraries'] as List?) ?? const <Object?>[];
    for (final Object? row in libraryRows) {
      if (row is! Map) continue;
      final Map<String, Object?> map =
          row.map((Object? k, Object? v) => MapEntry<String, Object?>('$k', v));
      try {
        await ref.read(libraryRepositoryProvider).insert(Library.fromMap(map));
        libraries++;
      } catch (e) {
        warnings.add('书库导入失败：$e');
      }
    }

    final List<Object?> bookRows =
        (root['books'] as List?) ?? const <Object?>[];
    for (final Object? row in bookRows) {
      if (row is! Map) continue;
      final Map<String, Object?> map =
          row.map((Object? k, Object? v) => MapEntry<String, Object?>('$k', v));
      try {
        final Book book = Book.fromMap(map);
        await ref.read(bookRepositoryProvider).insert(book);
        books++;
      } catch (e) {
        warnings.add('书籍导入失败：$e');
      }
    }

    final List<Object?> sourceRows =
        (root['sources'] as List?) ?? const <Object?>[];
    for (final Object? row in sourceRows) {
      if (row is! Map) continue;
      final Map<String, Object?> map =
          row.map((Object? k, Object? v) => MapEntry<String, Object?>('$k', v));
      try {
        await ref
            .read(sourceRepositoryProvider)
            .upsert(KomoBookSource.fromMap(map));
        sources++;
      } catch (e) {
        warnings.add('书源导入失败：$e');
      }
    }

    final List<Object?> progressRows =
        (root['progress'] as List?) ?? const <Object?>[];
    for (final Object? row in progressRows) {
      if (row is! Map) continue;
      final Map<String, Object?> map =
          row.map((Object? k, Object? v) => MapEntry<String, Object?>('$k', v));
      try {
        await ref
            .read(progressRepositoryProvider)
            .save(ReadingProgress.fromMap(map));
        progressCount++;
      } catch (e) {
        warnings.add('进度导入失败：$e');
      }
    }

    final Map<String, Object?> settingsMap = (root['settings'] as Map?)?.map(
            (Object? k, Object? v) => MapEntry<String, Object?>('$k', v)) ??
        <String, Object?>{};
    final Map<String, Object?> allowed = <String, Object?>{};
    settingsMap.forEach((String key, Object? value) {
      if (kSettingsDefaults.containsKey(key)) allowed[key] = value;
    });
    if (allowed.isNotEmpty) {
      ref.read(settingsProvider.notifier).setMany(allowed);
      await ref.read(settingsProvider.notifier).flush();
    }

    return BackupResult(
      libraries: libraries,
      books: books,
      sources: sources,
      progress: progressCount,
      settings: allowed.length,
      warnings: warnings,
    );
  }
}

final Provider<BackupService> backupServiceProvider =
    Provider<BackupService>((Ref ref) => BackupService(ref));
