import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:komo/core/txt_parser/chapter_preview_isolate.dart';
import 'package:komo/core/txt_parser/chapter_rule.dart';
import 'package:komo/core/txt_parser/encoding.dart';

/// 改造前 UI isolate 内的同步扫描，作为结果对照基准。
Future<ChapterPreviewResult> _syncPreview({
  required String path,
  required TextEncoding encoding,
  required String? customPattern,
  required List<String> customFlags,
  required int maxBytes,
}) async {
  final File file = File(path);
  final RandomAccessFile raf = await file.open(mode: FileMode.read);
  final int length = await raf.length();
  final int readLength = length < maxBytes ? length : maxBytes;
  final Uint8List bytes = await raf.read(readLength);
  await raf.close();
  final String text = EncodingDetector.decodeFragment(bytes, encoding);
  final ChapterRule rule = ChapterRule(
    customPattern: customPattern,
    customFlags: customFlags,
  );
  final List<String> hits = <String>[];
  int count = 0;
  for (final String line in text.split(RegExp(r'\r\n|\r|\n'))) {
    final ChapterLineMatch? match = rule.match(line);
    if (match == null) continue;
    count++;
    if (hits.length < 12) {
      hits.add(
          '${match.kind == ChapterLineKind.volume ? '卷' : '章'} · ${match.title}');
    }
  }
  return ChapterPreviewResult(
    hits: hits,
    count: count,
    isCustomInvalid: rule.isCustomInvalid,
  );
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('komo_chapter_preview_');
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

  test('恶意自定义正则预览超时并终止 isolate', () async {
    final File file = File('${tempDir.path}/evil.txt');
    await file.writeAsString('${'a' * 40}b\n正文内容\n');

    final Stopwatch watch = Stopwatch()..start();
    await expectLater(
      runChapterPreviewInIsolate(
        path: file.path,
        encodingId: 'utf8',
        customPattern: r'(a+)+$',
        customFlags: const <String>[],
        maxBytes: kChapterPreviewMaxBytes,
        timeout: const Duration(milliseconds: 300),
      ),
      throwsA(isA<ChapterPreviewTimeoutException>().having(
        (ChapterPreviewTimeoutException e) => e.toString(),
        'toString',
        '预览超时（正则过于复杂），已终止',
      )),
    );
    watch.stop();
    expect(watch.elapsed, lessThan(const Duration(seconds: 3)));

    // 超时后再次正常预览应成功（界面仍可交互的等价验证）。
    final File normal = File('${tempDir.path}/normal.txt');
    await normal.writeAsString('第一章 开始\n正文\n第二章 继续\n正文\n');
    final ChapterPreviewResult result = await runChapterPreviewInIsolate(
      path: normal.path,
      encodingId: 'utf8',
      customPattern: r'^第(\d+)章',
      customFlags: const <String>[],
      maxBytes: kChapterPreviewMaxBytes,
      timeout: const Duration(seconds: 5),
    );
    expect(result.count, 2);
    expect(result.hits, <String>['章 · 第一章 开始', '章 · 第二章 继续']);
    expect(result.isCustomInvalid, isFalse);
  });

  test('隔离预览结果与同步扫描逐项一致', () async {
    final File file = File('${tempDir.path}/book.txt');
    final StringBuffer content = StringBuffer();
    for (int i = 1; i <= 20; i++) {
      content.write('第$i章 标题$i\n\n这是第$i章的正文内容。\n\n');
    }
    await file.writeAsString(content.toString());

    for (final String? pattern in <String?>[null, r'^第(\d+)章']) {
      const TextEncoding encoding = TextEncoding.utf8;
      final ChapterPreviewResult sync = await _syncPreview(
        path: file.path,
        encoding: encoding,
        customPattern: pattern,
        customFlags: const <String>[],
        maxBytes: kChapterPreviewMaxBytes,
      );
      final ChapterPreviewResult isolated = await runChapterPreviewInIsolate(
        path: file.path,
        encodingId: encoding.id,
        customPattern: pattern,
        customFlags: const <String>[],
        maxBytes: kChapterPreviewMaxBytes,
      );
      expect(isolated.count, sync.count);
      expect(isolated.count, 20);
      expect(isolated.hits, sync.hits);
      expect(isolated.hits.length, 12);
      expect(isolated.isCustomInvalid, sync.isCustomInvalid);
    }

    // 非法正则的标记在隔离路径与同步路径一致。
    final ChapterPreviewResult invalidSync = await _syncPreview(
      path: file.path,
      encoding: TextEncoding.utf8,
      customPattern: '[',
      customFlags: const <String>[],
      maxBytes: kChapterPreviewMaxBytes,
    );
    final ChapterPreviewResult invalidIsolated =
        await runChapterPreviewInIsolate(
      path: file.path,
      encodingId: 'utf8',
      customPattern: '[',
      customFlags: const <String>[],
      maxBytes: kChapterPreviewMaxBytes,
    );
    expect(invalidIsolated.isCustomInvalid, isTrue);
    expect(invalidIsolated.isCustomInvalid, invalidSync.isCustomInvalid);
    expect(invalidIsolated.count, invalidSync.count);
    expect(invalidIsolated.hits, invalidSync.hits);
  });

  test('取消旧预览后再启动，同时存活 isolate 不超过 1 个', () async {
    final File file = File('${tempDir.path}/evil.txt');
    await file.writeAsString('${'a' * 40}b\n正文内容\n');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(debugChapterPreviewActiveCount, 0);
    debugChapterPreviewMaxActive = 0;

    for (int i = 0; i < 5; i++) {
      final ChapterPreviewSession session = await startChapterPreviewInIsolate(
        path: file.path,
        encodingId: 'utf8',
        customPattern: r'(a+)+$',
        customFlags: const <String>[],
        maxBytes: kChapterPreviewMaxBytes,
        timeout: const Duration(seconds: 5),
      );
      expect(debugChapterPreviewActiveCount, 1);
      final Future<void> cancelled = expectLater(
        session.result,
        throwsA(isA<ChapterPreviewCancelledException>()),
      );
      session.cancel();
      expect(debugChapterPreviewActiveCount, 0);
      await cancelled;
    }
    expect(debugChapterPreviewMaxActive, 1);

    final ChapterPreviewResult result = await runChapterPreviewInIsolate(
      path: file.path,
      encodingId: 'utf8',
      customPattern: r'^正文',
      customFlags: const <String>[],
      maxBytes: kChapterPreviewMaxBytes,
    );
    expect(result.count, 1);
    expect(result.hits.single, '章 · 正文');
  });

  test('同一 ChapterRule 实例只编译一次自定义正则', () {
    final int before = debugChapterRuleCompileCount;
    const ChapterRule rule = ChapterRule(
      customPattern: r'^第(\d+)章',
      customFlags: <String>['i'],
    );
    expect(rule.match('第1章 开始'), isNotNull);
    expect(rule.match('第2章 继续'), isNotNull);
    expect(rule.match('正文'), isNull);
    expect(debugChapterRuleCompileCount - before, 1);
    expect(rule.isCustomInvalid, isFalse);
    expect(debugChapterRuleCompileCount - before, 1);

    const ChapterRule invalid = ChapterRule(customPattern: '[');
    expect(invalid.match('abc'), isNull);
    expect(invalid.match('def'), isNull);
    expect(invalid.isCustomInvalid, isTrue);
    expect(debugChapterRuleCompileCount - before, 2);

    const ChapterRule constRule = ChapterRule(customPattern: r'^x');
    expect(constRule.match('x1'), isNotNull);
    expect(constRule.match('y1'), isNull);

    const ChapterRule ci =
        ChapterRule(customPattern: 'abc', customFlags: <String>['i']);
    expect(ci.match('ABC'), isNotNull);
    const ChapterRule cs = ChapterRule(customPattern: 'abc');
    expect(cs.match('ABC'), isNull);
  });
}
