import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:enough_convert/enough_convert.dart';
import 'package:http/http.dart' as http;

import '../../../core/utils/errors.dart';
import '../../../core/utils/logger.dart';

/// 一次请求记录，供调试面板展示。
class SourceRequestRecord {
  SourceRequestRecord({
    required this.url,
    required this.startedAt,
    this.statusCode,
    this.bytes = 0,
    this.elapsed = Duration.zero,
    this.error,
    this.method = 'GET',
  });

  final String url;
  final DateTime startedAt;
  int? statusCode;
  int bytes;
  Duration elapsed;
  String? error;
  final String method;

  Map<String, Object?> toJson() => <String, Object?>{
        'method': method,
        'url': url,
        'status': statusCode,
        'bytes': bytes,
        'ms': elapsed.inMilliseconds,
        'error': error,
      };
}

class SourceResponse {
  const SourceResponse({
    required this.body,
    required this.url,
    required this.statusCode,
    required this.elapsed,
    required this.bytes,
  });

  final String body;
  final String url;
  final int statusCode;
  final Duration elapsed;
  final int bytes;

  bool get ok => statusCode >= 200 && statusCode < 300;
}

/// 书源 HTTP 层：请求头、编码、超时、重试与节流。
class SourceHttp {
  SourceHttp({
    this.timeout = const Duration(seconds: 15),
    this.retries = 1,
    this.minInterval = const Duration(milliseconds: 300),
  });

  Duration timeout;
  int retries;
  Duration minInterval;

  final List<SourceRequestRecord> records = <SourceRequestRecord>[];
  DateTime _lastRequest = DateTime.fromMillisecondsSinceEpoch(0);

  void clearRecords() => records.clear();

  Future<SourceResponse> get(
    String url, {
    Map<String, String> headers = const <String, String>{},
    Map<String, String>? cookies,
    String? cookieHeader,
    String? charset,
    String method = 'GET',
    Map<String, String>? form,

    /// legado 的 POST body 是原始字符串（`s={{key}}&submit=`），不是 Map。
    String? rawBody,
    int? overrideTimeoutSeconds,
  }) async {
    final Uri? uri = Uri.tryParse(url);
    if (uri == null) throw NetworkException('书源 URL 无效', url: url);
    if (!uri.hasScheme || (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw NetworkException('只支持 http/https 协议', url: url);
    }

    final Duration wait = minInterval - DateTime.now().difference(_lastRequest);
    if (wait > Duration.zero) await Future<void>.delayed(wait);

    final Map<String, String> finalHeaders = <String, String>{
      'User-Agent':
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
              '(KHTML, like Gecko) Chrome/120.0 Safari/537.36',
      'Accept': 'text/html,application/json;q=0.9,*/*;q=0.8',
      ..._sanitizeHeaders(headers),
    };
    if (method == 'POST' && rawBody != null) {
      finalHeaders.putIfAbsent(
        'Content-Type',
        () => 'application/x-www-form-urlencoded',
      );
    }
    if (cookies != null && cookies.isNotEmpty) {
      finalHeaders['Cookie'] = cookies.entries
          .map((MapEntry<String, String> e) => '${e.key}=${e.value}')
          .join('; ');
    }
    if (cookieHeader != null && cookieHeader.trim().isNotEmpty) {
      finalHeaders['Cookie'] = cookieHeader.trim();
    }

    final Duration effectiveTimeout = overrideTimeoutSeconds == null
        ? timeout
        : Duration(seconds: overrideTimeoutSeconds);

    Object? lastError;
    for (int attempt = 0; attempt <= retries; attempt++) {
      final DateTime start = DateTime.now();
      // 节流按发出时刻计算，失败请求也计入间隔。
      _lastRequest = start;
      final SourceRequestRecord record = SourceRequestRecord(
        url: url,
        startedAt: start,
        method: method,
      );
      try {
        final http.Response response = await (method == 'POST'
                ? http.post(uri,
                    headers: finalHeaders,
                    body: rawBody ?? form ?? const <String, String>{})
                : http.get(uri, headers: finalHeaders))
            .timeout(effectiveTimeout);
        final Duration elapsed = DateTime.now().difference(start);
        record
          ..statusCode = response.statusCode
          ..bytes = response.bodyBytes.length;
        records.insert(0, record);
        if (records.length > 60) records.removeLast();

        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw NetworkException(
            '请求失败：HTTP ${response.statusCode}',
            statusCode: response.statusCode,
            url: url,
            elapsed: elapsed,
          );
        }
        final String body = _decode(
            response.bodyBytes, response.headers['content-type'], charset);
        log.d('source',
            'GET $url → ${response.statusCode} ${elapsed.inMilliseconds}ms ${body.length}B');
        return SourceResponse(
          body: body,
          url: url,
          statusCode: response.statusCode,
          elapsed: elapsed,
          bytes: response.bodyBytes.length,
        );
      } on NetworkException catch (e) {
        lastError = e;
        _recordError(record, e, url);
        // 除 429 外，4xx 不重试。
        final int? code = e.statusCode;
        if (code != null && code >= 400 && code < 500 && code != 429) rethrow;
        if (attempt == retries) rethrow;
      } on TimeoutException {
        lastError =
            NetworkException('请求超时（${effectiveTimeout.inSeconds}s）', url: url);
        _recordError(record, lastError, url);
        if (attempt == retries) throw lastError as NetworkException;
      } on SocketException catch (e) {
        lastError =
            NetworkException('网络不可用或域名无法解析', url: url, detail: e.message);
        _recordError(record, lastError, url);
        if (attempt == retries) throw lastError as NetworkException;
      } catch (e) {
        lastError = NetworkException('请求异常', url: url, detail: '$e');
        _recordError(record, lastError, url);
        if (attempt == retries) throw lastError as NetworkException;
      }
      await Future<void>.delayed(Duration(milliseconds: 200 * (attempt + 1)));
    }
    if (lastError is NetworkException) throw lastError;
    throw NetworkException('请求失败', url: url, detail: '$lastError');
  }

  /// 拉取原始字节（如封面图片），不做文本解码。
  Future<List<int>> getBytes(
    String url, {
    Map<String, String> headers = const <String, String>{},
    Duration? overrideTimeout,
  }) async {
    final Uri? uri = Uri.tryParse(url);
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw NetworkException('图片地址无效', url: url);
    }
    final Map<String, String> finalHeaders = <String, String>{
      'User-Agent':
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
              '(KHTML, like Gecko) Chrome/120.0 Safari/537.36',
      'Accept': 'image/avif,image/webp,image/*,*/*;q=0.8',
      ..._sanitizeHeaders(headers),
    };
    try {
      final http.Response response = await http
          .get(uri, headers: finalHeaders)
          .timeout(overrideTimeout ?? timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw NetworkException(
          '图片请求失败：HTTP ${response.statusCode}',
          statusCode: response.statusCode,
          url: url,
        );
      }
      return response.bodyBytes;
    } on NetworkException {
      rethrow;
    } on TimeoutException {
      throw NetworkException('图片请求超时', url: url);
    } on SocketException catch (e) {
      throw NetworkException('图片请求网络错误', url: url, detail: e.message);
    } catch (e) {
      throw NetworkException('图片请求异常', url: url, detail: '$e');
    }
  }

  /// 只读取响应体前 maxBytes 字节，用于只需要 <head> 的请求。
  Future<String> getHead(
    String url, {
    Map<String, String> headers = const <String, String>{},
    int maxBytes = 65536,
    int? overrideTimeoutSeconds,
  }) async {
    final Uri? uri = Uri.tryParse(url);
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw NetworkException('地址无效', url: url);
    }
    final Map<String, String> finalHeaders = <String, String>{
      'User-Agent':
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
              '(KHTML, like Gecko) Chrome/120.0 Safari/537.36',
      'Accept': 'text/html,application/xhtml+xml,*/*;q=0.8',
      'Accept-Encoding': 'identity',
      ..._sanitizeHeaders(headers),
    };
    final Duration t = overrideTimeoutSeconds != null
        ? Duration(seconds: overrideTimeoutSeconds)
        : timeout;
    final http.Client client = http.Client();
    try {
      final http.StreamedResponse resp = await client
          .send(http.Request('GET', uri)..headers.addAll(finalHeaders))
          .timeout(t);
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw NetworkException(
          'HTTP ${resp.statusCode}',
          statusCode: resp.statusCode,
          url: url,
        );
      }
      final List<int> buf = <int>[];
      await for (final List<int> chunk in resp.stream.timeout(t)) {
        buf.addAll(chunk);
        if (buf.length >= maxBytes) break;
        if (buf.length >= 2048) {
          final String probe = utf8.decode(
            buf.length > 8192 ? buf.sublist(buf.length - 8192) : buf,
            allowMalformed: true,
          );
          final bool gotOg = probe.contains('og:image') &&
              (probe.contains('/>') ||
                  probe.contains('</meta>') ||
                  probe.contains("'>") ||
                  probe.contains('">'));
          if (gotOg || probe.contains('</head>')) break;
        }
      }
      return utf8.decode(buf, allowMalformed: true);
    } on NetworkException {
      rethrow;
    } on TimeoutException {
      throw NetworkException('请求超时', url: url);
    } on SocketException catch (e) {
      throw NetworkException('网络错误', url: url, detail: e.message);
    } catch (e) {
      throw NetworkException('请求异常', url: url, detail: '$e');
    } finally {
      client.close();
    }
  }

  static final RegExp _validHeaderName =
      RegExp(r"^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$");

  static Map<String, String> _sanitizeHeaders(Map<String, String> headers) {
    if (headers.isEmpty) return headers;
    final Map<String, String> out = <String, String>{};
    headers.forEach((String name, String value) {
      final String cleaned = name.replaceAll(RegExp(r'["\\]'), '').trim();
      if (cleaned.isEmpty) return;
      if (!_validHeaderName.hasMatch(cleaned)) {
        log.w('source', '丢弃无效请求头：$name');
        return;
      }
      out[cleaned] = value.replaceAll(RegExp(r'[\r\n]'), ' ').trim();
    });
    return out;
  }

  void _recordError(SourceRequestRecord record, Object error, String url) {
    record.error = '$error';
    records.insert(0, record);
    if (records.length > 60) records.removeLast();
    log.w('source', '请求失败 $url', detail: '$error');
  }

  String _decode(List<int> bytes, String? contentType, String? charset) {
    String? encoding = charset ??
        _charsetFromContentType(contentType) ??
        _charsetFromMeta(bytes);
    final String name = (encoding ?? '').toLowerCase();
    if (name.contains('gb') ||
        name.contains('gbk') ||
        name.contains('gb2312')) {
      return _gbk(bytes);
    }
    if (name.contains('big5')) return _big5(bytes);
    String text = utf8.decode(bytes, allowMalformed: true);
    if (text.contains('\uFFFD')) {
      final String gbk = _gbk(bytes);
      if (!gbk.contains('\uFFFD')) return gbk;
    }
    return text;
  }

  String? _charsetFromContentType(String? contentType) {
    if (contentType == null) return null;
    return RegExp(r'charset=([\w-]+)', caseSensitive: false)
        .firstMatch(contentType)
        ?.group(1);
  }

  String? _charsetFromMeta(List<int> bytes) {
    final int limit = bytes.length < 1024 ? bytes.length : 1024;
    final String head = latin1.decode(bytes.sublist(0, limit));
    return RegExp(
      r'''<meta[^>]+charset\s*=\s*["']?\s*([\w-]+)''',
      caseSensitive: false,
    ).firstMatch(head)?.group(1);
  }

  String _gbk(List<int> bytes) {
    try {
      return const GbkCodec().decode(bytes);
    } catch (_) {
      return utf8.decode(bytes, allowMalformed: true);
    }
  }

  String _big5(List<int> bytes) {
    try {
      return const Big5Codec().decode(bytes);
    } catch (_) {
      return utf8.decode(bytes, allowMalformed: true);
    }
  }
}
