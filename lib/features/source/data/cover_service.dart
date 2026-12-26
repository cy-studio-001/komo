import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../core/storage/repositories/book_repository.dart';
import '../../../core/storage/repositories/providers.dart';
import '../../../core/utils/errors.dart';
import '../../../core/utils/logger.dart';
import '../../../core/utils/url_guard.dart';
import '../../../shared/models/book.dart';
import '../../../shared/models/book_source.dart';
import 'source_http.dart';
import 'source_service.dart';

/// 书源封面下载与缓存：按 URL 哈希复用、magic-byte 校验、换 Referer 重试、原子写入。
class CoverService {
  CoverService({SourceHttp? http, Directory? directory})
      : _http = http ??
            SourceHttp(
              timeout: const Duration(seconds: 6),
              retries: 0,
              minInterval: Duration.zero,
            ),
        _directory = directory;

  final SourceHttp _http;

  final Directory? _directory;

  static const int _maxBytes = 4 * 1024 * 1024;

  static final Map<String, Future<String?>> _inflight =
      <String, Future<String?>>{};

  Future<String?> fetch({
    required String coverUrl,
    Map<String, String> headers = const <String, String>{},
    String? referer,
    String? pageUrl,
  }) async {
    final String url = _absoluteUrl(pageUrl, coverUrl);
    if (url.isEmpty) return null;
    if (!UrlGuard.isAllowed(url)) {
      log.w('source', '封面地址不受信任，已忽略：$url');
      return null;
    }

    final Future<String?>? running = _inflight[url];
    if (running != null) return running;

    final Future<String?> task = _download(
      url,
      headers: headers,
      referer: referer,
    );
    _inflight[url] = task;
    try {
      return await task;
    } finally {
      _inflight.remove(url);
    }
  }

  Future<String?> _download(
    String url, {
    required Map<String, String> headers,
    String? referer,
  }) async {
    final String hash =
        sha1.convert(utf8.encode(url)).toString().substring(0, 16);
    final Directory dir = await _coverDir();

    for (final String ext in const <String>[
      'jpg',
      'png',
      'webp',
      'gif',
      'bmp'
    ]) {
      final File cached = File(p.join(dir.path, '$hash.$ext'));
      if (cached.existsSync() && cached.lengthSync() > 10) {
        return cached.path;
      }
    }

    final String origin = _originOf(url);
    final List<String?> refererAttempts = <String?>[
      if (referer != null && referer.trim().isNotEmpty) referer.trim(),
      if (origin.isNotEmpty) origin,
      null,
    ];

    List<int>? bytes;
    Object? lastError;
    for (final String? attempt in refererAttempts) {
      final Map<String, String> reqHeaders = <String, String>{...headers};
      if (attempt != null) reqHeaders['Referer'] = attempt;
      try {
        bytes = await _http.getBytes(url, headers: reqHeaders);
        break;
      } on NetworkException catch (e) {
        lastError = e;
        final int? code = e.statusCode;
        final bool authLike = code == 401 || code == 403;
        if (!authLike) break;
      }
    }
    if (bytes == null) {
      log.w('source', '封面下载失败：$url', detail: '$lastError');
      return null;
    }

    if (bytes.isEmpty || bytes.length > _maxBytes) return null;
    final String? ext = _imageExtension(bytes);
    if (ext == null) {
      log.w('source', '封面不是有效图片，已跳过：$url');
      return null;
    }

    final String target = p.join(dir.path, '$hash.$ext');
    final File tmp = File('$target.tmp');
    try {
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(target);
      return target;
    } catch (e) {
      log.w('source', '封面写入失败：$target', detail: '$e');
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      return null;
    }
  }

  Directory? _resolvedDir;

  Future<Directory> _coverDir() async {
    final Directory? cached = _resolvedDir;
    if (cached != null) return cached;
    final Directory? injected = _directory;
    if (injected != null) {
      await injected.create(recursive: true);
      _resolvedDir = injected;
      return injected;
    }
    final Directory base = await getApplicationSupportDirectory();
    final Directory dir = Directory(p.join(base.path, 'komo', 'covers'));
    await dir.create(recursive: true);
    _resolvedDir = dir;
    return dir;
  }

  /// 封面缓存总字节数（含残留的 .tmp 半截文件）。
  Future<int> cacheSize() async {
    final Directory dir = await _coverDir();
    int total = 0;
    await for (final FileSystemEntity entity in dir.list()) {
      if (entity is File) {
        try {
          total += await entity.length();
        } catch (_) {}
      }
    }
    return total;
  }

  /// 清理未被书籍引用的封面文件，保留在用文件。
  Future<int> clearUnused(Set<String> keepPaths) async {
    final Directory dir = await _coverDir();
    int removed = 0;
    await for (final FileSystemEntity entity in dir.list()) {
      if (entity is! File) continue;
      if (keepPaths.contains(entity.path)) continue;
      try {
        await entity.delete();
        removed++;
      } catch (_) {}
    }
    return removed;
  }

  static String _originOf(String url) {
    final Uri? uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return '';
    return '${uri.scheme}://${uri.host}/';
  }

  static String _absoluteUrl(String? pageUrl, String raw) {
    final String trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    final Uri? direct = Uri.tryParse(trimmed);
    if (direct != null &&
        (direct.scheme == 'http' || direct.scheme == 'https')) {
      return trimmed;
    }
    final Uri? base = pageUrl == null ? null : Uri.tryParse(pageUrl);
    if (base == null) return '';
    try {
      final String resolved = base.resolve(trimmed).toString();
      final Uri? uri = Uri.tryParse(resolved);
      if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
        return resolved;
      }
    } on FormatException {
      // 非法地址按无封面处理。
    }
    return '';
  }

  static String? _imageExtension(List<int> bytes) {
    if (bytes.length < 12) return null;
    bool startsWith(List<int> magic, [int offset = 0]) {
      if (bytes.length < offset + magic.length) return false;
      for (int i = 0; i < magic.length; i++) {
        if (bytes[offset + i] != magic[i]) return false;
      }
      return true;
    }

    if (startsWith(<int>[0x89, 0x50, 0x4E, 0x47])) return 'png';
    if (startsWith(<int>[0xFF, 0xD8, 0xFF])) return 'jpg';
    if (startsWith(<int>[0x47, 0x49, 0x46, 0x38])) return 'gif';
    if (startsWith(<int>[0x42, 0x4D])) return 'bmp';
    if (startsWith(<int>[0x52, 0x49, 0x46, 0x46]) &&
        bytes.length > 11 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'webp';
    }
    return null;
  }
}

final Provider<CoverService> coverServiceProvider = Provider<CoverService>(
  (Ref ref) => CoverService(),
);

bool _backfillRanThisSession = false;

/// 为缺少封面的旧书源书籍回填封面，每个会话最多执行一次。
Future<int> backfillSourceCovers(WidgetRef ref, {int limit = 6}) async {
  if (_backfillRanThisSession) return 0;
  _backfillRanThisSession = true;

  final List<Book> books;
  try {
    books = await ref.read(bookRepositoryProvider).all(includeMissing: false);
  } catch (_) {
    return 0;
  }

  final List<Book> pending = <Book>[];
  for (final Book b in books) {
    if (b.origin != BookOrigin.source) continue;
    if ((b.originUrl ?? '').isEmpty) continue;
    final String? path = b.coverPath;
    final bool needsCover =
        path == null || path.isEmpty || !await File(path).exists();
    if (!needsCover) continue;
    pending.add(b);
    if (pending.length >= limit) break;
  }
  if (pending.isEmpty) return 0;

  final CoverService covers = ref.read(coverServiceProvider);
  final SourceService sources = ref.read(sourceServiceProvider);
  final BookRepository repo = ref.read(bookRepositoryProvider);
  int updated = 0;

  for (final Book book in pending) {
    final String sourceId = book.originSourceId ?? '';
    if (sourceId.isEmpty) continue;
    KomoBookSource? source;
    try {
      source = await ref.read(sourceRepositoryProvider).byUrl(sourceId);
    } catch (_) {
      continue;
    }
    if (source == null) continue;

    try {
      final Map<String, String> info = await sources.bookInfo(
        source,
        SourceBook(
          sourceId: source.url,
          sourceName: source.name,
          title: book.title,
          author: book.author,
          url: book.originUrl ?? '',
          coverUrl: '',
        ),
      );
      final String coverUrl = info['coverUrl'] ?? '';
      if (coverUrl.isEmpty) continue;
      final String? path = await covers.fetch(
        coverUrl: coverUrl,
        headers: source.header,
        referer: book.originUrl,
        pageUrl: book.originUrl,
      );
      if (path == null) continue;
      await repo.update(book.copyWith(coverPath: path));
      updated++;
    } catch (e) {
      log.w('source', '封面回填失败：${book.title}', detail: '$e');
    }
  }
  return updated;
}

String? imageExtensionForTesting(List<int> bytes) =>
    CoverService._imageExtension(Uint8List.fromList(bytes));
