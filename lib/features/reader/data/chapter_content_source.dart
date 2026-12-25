import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/repositories/providers.dart';
import '../../../core/storage/repositories/shelf_repository.dart';
import '../../../core/storage/repositories/source_repository.dart';
import '../../../core/txt_parser/encoding.dart';
import '../../../core/txt_parser/txt_parser.dart';
import '../../../core/utils/errors.dart';
import '../../../shared/models/book.dart';
import '../../../shared/models/book_source.dart';
import '../../../shared/models/chapter.dart';
import '../../settings/presentation/settings_controller.dart';
import '../../source/data/source_service.dart';

class ChapterContent {
  const ChapterContent({
    required this.text,
    required this.fromCache,
    this.warning,
  });

  final String text;
  final bool fromCache;
  final String? warning;
}

/// 加载章节正文：本地按字节区间读取，书源书走远程并带缓存。
class ChapterContentSource {
  ChapterContentSource({
    required this.cache,
    required this.sources,
    required this.sourceRepository,
    this.cacheLimitBytes,
  });

  final ChapterCacheRepository cache;
  final SourceService sources;
  final SourceRepository sourceRepository;

  /// 章节缓存上限（字节），来自「资源设置」的缓存上限滑块；null 表示不淘汰。
  final Future<int>? Function()? cacheLimitBytes;

  Future<ChapterContent> load(Book book, Chapter chapter) async {
    if (book.isLocal) return _loadLocal(book, chapter);
    return _loadRemote(book, chapter);
  }

  Future<ChapterContent> _loadLocal(Book book, Chapter chapter) async {
    final String? path = book.localPath;
    if (path == null || path.isEmpty) throw FileMissingException('<未记录文件路径>');
    final File file = File(path);
    if (!await file.exists()) throw FileMissingException(path);
    if (chapter.isEmpty) {
      return const ChapterContent(text: '', fromCache: false, warning: '本章为空');
    }
    final String raw = await TxtParser.readChapterBytes(
      path,
      chapter.startByte,
      chapter.endByte,
      TextEncoding.fromId(book.encoding),
    );
    return ChapterContent(text: normalize(raw), fromCache: false);
  }

  Future<ChapterContent> _loadRemote(Book book, Chapter chapter) async {
    final String? cached = await cache.get(book.id, chapter.index);
    if (cached != null && cached.isNotEmpty) {
      return ChapterContent(text: cached, fromCache: true);
    }
    final String? url = chapter.sourceUrl;
    if (url == null || url.isEmpty) {
      throw RuleException(
        '本章缺少书源地址，无法加载',
        ruleName: 'chapterUrl',
        detail: '请尝试重新拉取目录或更换书源',
      );
    }
    final KomoBookSource? source =
        await sourceRepository.byUrl(book.originSourceId ?? '');
    if (source == null) {
      throw RuleException(
        '书源已删除或不可用，无法加载本章',
        ruleName: 'originSourceId',
        detail: book.originSourceId,
      );
    }
    final String text = await sources.content(
      source,
      url,
      chapterTitle: chapter.title,
    );
    if (text.trim().isEmpty) {
      throw RuleException(
        '正文为空，可能源站反爬或规则失效',
        ruleName: 'ruleContent.content',
        sourceName: source.name,
        url: url,
      );
    }
    await cache.put(book.id, chapter.index, text);
    unawaited(_pruneCache());
    return ChapterContent(text: text, fromCache: false);
  }

  Future<void> _pruneCache() async {
    final Future<int>? Function()? resolver = cacheLimitBytes;
    if (resolver == null) return;
    try {
      final int maxBytes = await resolver() ?? 0;
      if (maxBytes <= 0) return;
      await cache.pruneTo(maxBytes);
    } catch (_) {}
  }

  /// 统一换行、压缩连续空行、去掉缩进噪声。
  static String normalize(String raw) {
    String text = raw
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAll('\uFEFF', '')
        .replaceAll('\u3000', ' ');
    final List<String> lines = text.split('\n');
    final List<String> out = <String>[];
    int blank = 0;
    for (final String line in lines) {
      final String trimmedRight = line.replaceAll(_trailingSpaces, '');
      if (trimmedRight.trim().isEmpty) {
        blank++;
        if (blank > 1) continue;
        out.add('');
      } else {
        blank = 0;
        out.add(trimmedRight.replaceFirst(_leadingIndent, ''));
      }
    }
    while (out.isNotEmpty && out.first.trim().isEmpty) {
      out.removeAt(0);
    }
    while (out.isNotEmpty && out.last.trim().isEmpty) {
      out.removeLast();
    }
    return out.join('\n');
  }
}

// 复用预编译正则。
final RegExp _trailingSpaces = RegExp(r'[ \t]+$');
final RegExp _leadingIndent = RegExp(r'^[ \t]{1,4}(?=\S)');

final Provider<ChapterContentSource> chapterContentSourceProvider =
    Provider<ChapterContentSource>(
  (Ref ref) => ChapterContentSource(
    cache: ref.watch(chapterCacheRepositoryProvider),
    sources: ref.watch(sourceServiceProvider),
    sourceRepository: ref.watch(sourceRepositoryProvider),
    cacheLimitBytes: () async =>
        ref.read(settingsProvider).cacheLimitMb * 1024 * 1024,
  ),
);
