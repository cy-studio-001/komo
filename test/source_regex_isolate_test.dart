import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:komo/core/rule_engine/regex_isolate.dart';
import 'package:komo/core/utils/errors.dart';
import 'package:komo/features/source/data/source_http.dart';
import 'package:komo/features/source/data/source_service.dart';
import 'package:komo/shared/models/book_source.dart';

class _StubHttp extends SourceHttp {
  _StubHttp(this.responses);

  final Map<String, String> responses;

  @override
  Future<SourceResponse> get(
    String url, {
    Map<String, String> headers = const <String, String>{},
    Map<String, String>? cookies,
    String? cookieHeader,
    String? charset,
    String method = 'GET',
    Map<String, String>? form,
    String? rawBody,
    int? overrideTimeoutSeconds,
  }) async {
    final String body = responses[url] ?? '';
    return SourceResponse(
      body: body,
      url: url,
      statusCode: 200,
      elapsed: Duration.zero,
      bytes: 0,
    );
  }
}

/// 改造前的同步实现，作为结果对照基准。
String _legacyApplyReplace(String text, String rule) {
  String out = text;
  final List<String> parts = rule.split('##');
  for (int i = 1; i < parts.length; i += 2) {
    final String pattern = parts[i];
    if (pattern.isEmpty) continue;
    final String replacement = i + 1 < parts.length ? parts[i + 1] : '';
    try {
      final RegExp re = RegExp(pattern, multiLine: true, dotAll: true);
      if (replacement.isEmpty) {
        out = out.replaceAll(re, '');
      } else {
        out = out.replaceAllMapped(re, (Match m) {
          String rep = replacement;
          for (int g = m.groupCount; g >= 0; g--) {
            rep = rep.replaceAll('\$$g', m.group(g) ?? '');
          }
          return rep;
        });
      }
    } catch (_) {}
  }
  return out;
}

KomoBookSource _source(ContentRule content) => KomoBookSource(
      url: 'https://s.com',
      name: '正则测试书源',
      addedAt: DateTime(2026),
      updatedAt: DateTime(2026),
      content: content,
    );

void main() {
  test('规则链在单个 isolate 内顺序应用且与旧实现逐字符一致', () async {
    const String rule =
        r'##(\d+)-(\d+)##$2/$1##\s+## ##[（(]广告[)）]##';
    final List<String> inputs = <String>[
      '12-34   56-78\n（广告）正文  结束',
      'no digits  here（广告）',
      '',
    ];
    final int before = debugRegexIsolateSpawnCount;
    final String first = await regexReplaceChainInIsolate(
      rule,
      inputs.first,
      timeout: const Duration(milliseconds: 500),
    );
    expect(debugRegexIsolateSpawnCount - before, 1);
    expect(first, _legacyApplyReplace(inputs.first, rule));
    for (final String input in inputs.skip(1)) {
      final String actual = await regexReplaceChainInIsolate(
        rule,
        input,
        timeout: const Duration(milliseconds: 500),
      );
      expect(actual, _legacyApplyReplace(input, rule));
    }
    final String chained = await regexReplaceChainInIsolate(
      r'##a##b##b##c##',
      'ab',
      timeout: const Duration(milliseconds: 500),
    );
    expect(chained, 'cc');
  });

  test('无效正则只跳过该组，后续规则继续生效', () async {
    const String rule = '##[####(a+)##X##';
    final int before = debugRegexIsolateSpawnCount;
    final String actual = await regexReplaceChainInIsolate(
      rule,
      'aaa',
      timeout: const Duration(milliseconds: 500),
    );
    expect(debugRegexIsolateSpawnCount - before, 1);
    expect(actual, 'X');
    expect(actual, _legacyApplyReplace('aaa', rule));
  });

  test('规则链遇到恶意正则超时并抛 RegexTimeoutException', () async {
    final Stopwatch watch = Stopwatch()..start();
    await expectLater(
      regexReplaceChainInIsolate(
        r'##(a+)+$##x##',
        '${'a' * 40}b',
        timeout: const Duration(milliseconds: 300),
      ),
      throwsA(isA<RegexTimeoutException>()),
    );
    watch.stop();
    expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
  });

  test('正文 replaceRegex 入口超时抛 RuleException', () async {
    const String chapterUrl = 'https://s.com/read/1.html';
    final String html =
        '<html><body><div id="content"><p>${'a' * 40}b</p></div></body></html>';
    final SourceService service = SourceService(
      http: _StubHttp(<String, String>{chapterUrl: html}),
      regexTimeout: const Duration(milliseconds: 300),
    );
    final KomoBookSource source = _source(
      ContentRule.fromJson(<String, Object?>{
        'content': '#content',
        'replaceRegex': r'##(a+)+$##x##',
      }),
    );
    final Stopwatch watch = Stopwatch()..start();
    await expectLater(
      service.content(source, chapterUrl),
      throwsA(isA<RuleException>().having(
        (RuleException e) => e.message,
        'message',
        contains('正则匹配超时'),
      )),
    );
    watch.stop();
    expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
  });

  test('响应体 sourceRegex 入口超时抛 RuleException', () async {
    const String chapterUrl = 'https://s.com/read/2.html';
    final String html = jsonEncode(<String, Object?>{
      'text': '正文',
      'pad': '${'a' * 40}b',
    });
    final SourceService service = SourceService(
      http: _StubHttp(<String, String>{chapterUrl: html}),
      regexTimeout: const Duration(milliseconds: 300),
    );
    final KomoBookSource source = _source(
      ContentRule.fromJson(<String, Object?>{
        'content': r'$.text',
        'sourceRegex': r'##(a+)+$##x##',
      }),
    );
    final Stopwatch watch = Stopwatch()..start();
    await expectLater(
      service.content(source, chapterUrl),
      throwsA(isA<RuleException>().having(
        (RuleException e) => e.message,
        'message',
        contains('正则匹配超时'),
      )),
    );
    watch.stop();
    expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
  });
}
