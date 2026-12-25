import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:enough_convert/enough_convert.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/repositories/providers.dart';
import '../../../core/storage/repositories/source_repository.dart';
import '../../../core/utils/errors.dart';
import '../../../shared/models/book_source.dart';
import 'legado_mapper.dart';
import 'source_http.dart';

class RepositoryEntry {
  const RepositoryEntry({
    required this.name,
    required this.url,
    this.group = '',
    this.version = 0,
    this.description = '',
    this.tags = const <String>[],
  });

  final String name;
  final String url;
  final String group;
  final int version;
  final String description;
  final List<String> tags;
}

/// 书源导入（文件/剪贴板/URL/仓库）与导出。
class SourceImportService {
  SourceImportService({
    required this.sources,
    required this.http,
  });

  final SourceRepository sources;
  final SourceHttp http;
  final LegadoBookSourceMapper _mapper = const LegadoBookSourceMapper();

  Future<SourceImportSummary> importText(
    String text, {
    bool overwrite = false,
  }) async {
    final String trimmed = text.trim();
    if (trimmed.isEmpty) {
      throw ParseException('内容为空，无法导入书源');
    }
    Object? decoded;
    try {
      decoded = jsonDecode(trimmed);
    } on FormatException catch (e) {
      throw ParseException('不是合法的 JSON：${e.message}');
    }
    final List<KomoBookSource> parsed = _mapper.fromJsonList(decoded);
    if (parsed.isEmpty) {
      throw ParseException('未找到有效的书源条目（缺少 bookSourceUrl）');
    }
    return sources.importAll(parsed, overwrite: overwrite);
  }

  Future<SourceImportSummary> importFile(
    String path, {
    bool overwrite = false,
  }) async {
    final File file = File(path);
    if (!await file.exists()) throw FileMissingException(path);
    final Uint8List bytes = await file.readAsBytes();
    String text;
    if (bytes.length >= 3 &&
        bytes[0] == 0xEF &&
        bytes[1] == 0xBB &&
        bytes[2] == 0xBF) {
      text = utf8.decode(bytes.sublist(3), allowMalformed: true);
    } else {
      try {
        text = utf8.decode(bytes);
      } on FormatException {
        try {
          text = const GbkCodec().decode(bytes);
        } catch (_) {
          text = utf8.decode(bytes, allowMalformed: true);
        }
      }
    }
    return importText(text, overwrite: overwrite);
  }

  Future<SourceImportSummary> importUrl(
    String url, {
    bool overwrite = false,
  }) async {
    final SourceResponse response = await http.get(url);
    return importText(response.body, overwrite: overwrite);
  }

  /// 读取 `repository.json` 索引并返回可选项。
  Future<List<RepositoryEntry>> fetchRepository(String url) async {
    final SourceResponse response = await http.get(url);
    Object? decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw ParseException('书源仓库索引不是合法 JSON');
    }
    final List<Object?> entries = _entriesOf(decoded);
    final List<RepositoryEntry> out = <RepositoryEntry>[];
    for (final Object? item in entries) {
      if (item is! Map) continue;
      final Map<String, Object?> map = item
          .map((Object? k, Object? v) => MapEntry<String, Object?>('$k', v));
      final String name =
          '${map['name'] ?? map['bookSourceName'] ?? ''}'.trim();
      final String sourceUrl =
          '${map['url'] ?? map['bookSourceUrl'] ?? ''}'.trim();
      if (name.isEmpty || sourceUrl.isEmpty) continue;
      out.add(
        RepositoryEntry(
          name: name,
          url: sourceUrl,
          group: '${map['group'] ?? map['bookSourceGroup'] ?? ''}',
          version: int.tryParse('${map['version'] ?? 0}') ?? 0,
          description: '${map['description'] ?? ''}',
          tags: (map['tags'] is List)
              ? (map['tags'] as List).map((Object? e) => '$e').toList()
              : const <String>[],
        ),
      );
    }
    if (out.isEmpty) {
      throw ParseException('仓库索引中没有可用的书源条目');
    }
    return out;
  }

  /// 导入选中项；每个条目的 URL 指向单个书源 JSON。
  Future<SourceImportSummary> importRepositoryEntries(
    List<RepositoryEntry> entries, {
    bool overwrite = false,
    void Function(int done, int total)? onProgress,
  }) async {
    final SourceImportSummary total = SourceImportSummary();
    for (int i = 0; i < entries.length; i++) {
      onProgress?.call(i, entries.length);
      try {
        final SourceImportSummary one =
            await importUrl(entries[i].url, overwrite: overwrite);
        total.imported.addAll(one.imported);
        total.duplicated.addAll(one.duplicated);
        total.invalid.addAll(one.invalid);
      } catch (_) {
        total.invalid.add(
          MapEntry<KomoBookSource, List<String>>(
            KomoBookSource(
              url: entries[i].url,
              name: entries[i].name,
              addedAt: DateTime.now(),
              updatedAt: DateTime.now(),
            ),
            <String>['拉取失败：${entries[i].url}'],
          ),
        );
      }
    }
    onProgress?.call(entries.length, entries.length);
    return total;
  }

  Future<String> exportAll({List<String>? onlyUrls}) async {
    final List<KomoBookSource> all = await sources.all();
    final List<KomoBookSource> selected = onlyUrls == null
        ? all
        : all.where((KomoBookSource s) => onlyUrls.contains(s.url)).toList();
    final List<Map<String, Object?>> payload =
        selected.map(_mapper.toJson).toList();
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  List<Object?> _entriesOf(Object? decoded) {
    if (decoded is List) return decoded;
    if (decoded is Map) {
      for (final String key in <String>[
        'sources',
        'data',
        'items',
        'bookSources'
      ]) {
        final Object? value = decoded[key];
        if (value is List) return value;
      }
    }
    return const <Object?>[];
  }
}

final Provider<SourceImportService> sourceImportServiceProvider =
    Provider<SourceImportService>(
  (Ref ref) => SourceImportService(
    sources: ref.watch(sourceRepositoryProvider),
    http: SourceHttp(),
  ),
);
