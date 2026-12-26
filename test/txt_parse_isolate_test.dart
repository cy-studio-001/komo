import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:komo/core/txt_parser/chapter_rule.dart';
import 'package:komo/core/txt_parser/parse_isolate.dart';
import 'package:komo/core/txt_parser/txt_parser.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('komo_txt_parse_');
  });

  tearDown(() async {
    if (!await tempDir.exists()) return;
    // 被 kill 的 isolate 释放文件句柄可能略有延迟（Windows）。
    for (int i = 0; i < 10; i++) {
      try {
        await tempDir.delete(recursive: true);
        return;
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
  });

  test('自定义恶意章节正则超时后终止 isolate 并抛异常', () async {
    final File file = File('${tempDir.path}/evil.txt');
    await file.writeAsString('${'a' * 40}b\n正文内容\n');

    final Stopwatch watch = Stopwatch()..start();
    await expectLater(
      TxtParseIsolate.run(
        path: file.path,
        rule: const ChapterRule(customPattern: r'(a+)+$'),
        timeout: const Duration(milliseconds: 300),
      ),
      throwsA(isA<TxtParseTimeoutException>().having(
        (TxtParseTimeoutException e) => e.toString(),
        'toString',
        contains('解析超时'),
      )),
    );
    watch.stop();
    expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
  });

  test('超时后再次解析正常 TXT 仍能成功', () async {
    final File evil = File('${tempDir.path}/evil.txt');
    await evil.writeAsString('${'a' * 40}b\n正文内容\n');
    final File normal = File('${tempDir.path}/normal.txt');
    await normal.writeAsString('第一章 开始\n\n正文一。\n\n第二章 继续\n\n正文二。\n');

    await expectLater(
      TxtParseIsolate.run(
        path: evil.path,
        rule: const ChapterRule(customPattern: r'(a+)+$'),
        timeout: const Duration(milliseconds: 300),
      ),
      throwsA(isA<TxtParseTimeoutException>()),
    );

    final TxtParseResult result = await TxtParseIsolate.run(
      path: normal.path,
      timeout: const Duration(seconds: 10),
    );
    expect(result.chapters.length, 2);
    expect(result.chapters[0].title, contains('第一章'));
    expect(result.chapters[1].title, contains('第二章'));
  });

  test('样例 TXT 经 isolate 解析的结果与直接解析一致', () async {
    const String path = 'samples/01-standard-utf8.txt';
    final TxtParseResult direct = await TxtParser().parse(path: path);
    final TxtParseResult isolated = await TxtParseIsolate.run(path: path);

    expect(isolated.chapters.length, direct.chapters.length);
    expect(isolated.chapters.length, 100);
    expect(isolated.encoding, direct.encoding);
    expect(isolated.lineCount, direct.lineCount);
    expect(isolated.totalBytes, direct.totalBytes);
    expect(isolated.usedFallback, isFalse);
    expect(
      isolated.chapters.map((ParsedChapter c) => c.title).toList(),
      direct.chapters.map((ParsedChapter c) => c.title).toList(),
    );
    expect(isolated.chapters.first.title, contains('第1章'));
    expect(
      isolated.chapters.map((ParsedChapter c) => c.startByte).toList(),
      direct.chapters.map((ParsedChapter c) => c.startByte).toList(),
    );
  });
}
