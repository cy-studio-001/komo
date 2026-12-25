// 生成 samples/ 下的 12 个 TXT 样例并用真实 TxtParser 解析，输出校验结果表。
//
//   dart run tool/verify_samples.dart
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:enough_convert/enough_convert.dart';
import 'package:komo/core/txt_parser/chapter_rule.dart';
import 'package:komo/core/txt_parser/txt_parser.dart';

const String _body = '　　夜色像一层薄薄的墨，慢慢洇进窗纸。他合上书，听见远处更鼓敲了三下。\n'
    '　　“又是这个时候了。”他低声说了一句，站起身来。\n'
    '　　桌上的灯火抖了一下，映出墙上那道旧痕。\n';

String _chapter(int i) => '第$i章 风起云涌\n$_body$_body';

void main() async {
  final Directory dir = Directory('samples');
  await dir.create(recursive: true);

  final List<MapEntry<String, Uint8List>> samples =
      <MapEntry<String, Uint8List>>[];

  // 1. 标准「第X章」，100 章
  final StringBuffer s1 = StringBuffer();
  for (int i = 1; i <= 100; i++) {
    s1.write(_chapter(i));
  }
  samples.add(MapEntry<String, Uint8List>(
      '01-standard-utf8.txt', _utf8(s1.toString())));

  // 2. 中文/阿拉伯数字混排
  final StringBuffer s2 = StringBuffer();
  for (int i = 1; i <= 12; i++) {
    s2.write('第${i % 2 == 0 ? _cn(i) : '$i'}章 第 $i 节测试\n$_body');
  }
  samples.add(MapEntry<String, Uint8List>(
      '02-mixed-numbers.txt', _utf8(s2.toString())));

  // 3. 分卷 + 章节
  final StringBuffer s3 = StringBuffer('第一卷 少年游\n');
  for (int i = 1; i <= 6; i++) {
    s3.write(_chapter(i));
  }
  s3.write('第二卷 江湖远\n');
  for (int i = 7; i <= 12; i++) {
    s3.write(_chapter(i));
  }
  samples
      .add(MapEntry<String, Uint8List>('03-volumes.txt', _utf8(s3.toString())));

  // 4. 无章节标题 → 按字数切分
  final StringBuffer s4 = StringBuffer();
  for (int i = 0; i < 420; i++) {
    s4.write(_body);
  }
  samples.add(
      MapEntry<String, Uint8List>('04-no-chapters.txt', _utf8(s4.toString())));

  // 5. GBK 编码
  final StringBuffer gbkSource = StringBuffer();
  for (int i = 1; i <= 20; i++) {
    gbkSource.write(_chapter(i));
  }
  samples.add(
    MapEntry<String, Uint8List>(
      '05-gbk.txt',
      Uint8List.fromList(const GbkCodec().encode(gbkSource.toString())),
    ),
  );

  // 6. UTF-8 带 BOM
  final StringBuffer s6 = StringBuffer();
  for (int i = 1; i <= 10; i++) {
    s6.write(_chapter(i));
  }
  samples.add(MapEntry<String, Uint8List>(
    '06-utf8-bom.txt',
    Uint8List.fromList(<int>[0xEF, 0xBB, 0xBF, ...utf8.encode(s6.toString())]),
  ));

  // 7. 目录页 + 正文
  final StringBuffer s7 = StringBuffer('目录\n');
  for (int i = 1; i <= 6; i++) {
    s7.write('第$i章 风起云涌\n');
  }
  s7.write('\n');
  for (int i = 1; i <= 6; i++) {
    s7.write(_chapter(i));
  }
  samples.add(MapEntry<String, Uint8List>(
      '07-toc-then-content.txt', _utf8(s7.toString())));

  // 8. 含特殊符号的标题
  samples.add(MapEntry<String, Uint8List>(
    '08-special-symbols.txt',
    _utf8('第1章 【开端】\n$_body第2章：重逢\n$_body第3章-离别\n$_body'
        '第4章、序曲\n$_body第5章 风起\n$_body'),
  ));

  // 9. 空章（连续两个标题）
  samples.add(MapEntry<String, Uint8List>(
    '09-empty-chapter.txt',
    _utf8('第1章 有内容\n$_body第2章 空章\n第3章 又回来了\n$_body'),
  ));

  // 10. 单个超长章（> 500k 字符）
  final StringBuffer huge = StringBuffer('第1章 超长\n');
  while (huge.length < 520000) {
    huge.write(_body);
  }
  huge.write('第2章 尾声\n$_body');
  samples.add(MapEntry<String, Uint8List>(
      '10-huge-chapter.txt', _utf8(huge.toString())));

  // 11. 英文章节
  samples.add(MapEntry<String, Uint8List>(
    '11-english.txt',
    _utf8(
        'Chapter 1 The Beginning\nHello world.\nChapter 2 The Return\nSecond.\n'
        'SECTION III\nThird.\nPart 4\nFourth.\n'),
  ));

  // 12. 正文提及“第X章”
  samples.add(MapEntry<String, Uint8List>(
    '12-prose-with-references.txt',
    _utf8('第1章 真正的开始\n$_body'
        '他翻开第3章，读到“见第X章”这样的句子，忽然笑了。\n'
        '第三章节课程安排得满满当当，他只好把书塞进抽屉。\n'
        '第2章 后又一夜\n$_body'),
  ));

  stdout
      .writeln('sample | encoding | chapters | volumes | fallback | warnings');
  stdout.writeln('--- | --- | --- | --- | --- | ---');
  int failures = 0;
  for (final MapEntry<String, Uint8List> sample in samples) {
    final File file = File('samples/${sample.key}');
    await file.writeAsBytes(sample.value);
    final TxtParseResult result = await TxtParser().parse(path: file.path);
    final bool ok = _expect(sample.key, result);
    if (!ok) failures++;
    stdout.writeln(
      '${sample.key} | ${result.encoding.label} (${result.encodingConfident ? "confident" : "fallback"}) '
      '| ${result.chapters.length} | ${result.volumes.length} | ${result.usedFallback} '
      '| ${result.warnings.join("；")} ${ok ? "✅" : "❌"}',
    );
  }
  stdout.writeln('\n$failures failure(s) out of ${samples.length}');
  exitCode = failures == 0 ? 0 : 1;
}

bool _expect(String name, TxtParseResult r) {
  switch (name) {
    case '01-standard-utf8.txt':
      return r.chapters.length == 100 && r.encoding.label == 'UTF-8';
    case '02-mixed-numbers.txt':
      return r.chapters.length == 12;
    case '03-volumes.txt':
      return r.chapters.length == 12 && r.volumes.length == 2;
    case '04-no-chapters.txt':
      return r.usedFallback && r.chapters.length > 1;
    case '05-gbk.txt':
      return r.chapters.length == 20 && r.encoding.label == 'GB18030';
    case '06-utf8-bom.txt':
      return r.chapters.length == 10 &&
          r.chapters.first.title.startsWith('第1章');
    case '07-toc-then-content.txt':
      return r.chapters.length == 6;
    case '08-special-symbols.txt':
      return r.chapters.length == 5;
    case '09-empty-chapter.txt':
      return r.chapters.length == 3 && r.chapters[1].isEmpty;
    case '10-huge-chapter.txt':
      return r.chapters.length == 2 && r.chapters.first.charCount > 500000;
    case '11-english.txt':
      return r.chapters.length == 4;
    case '12-prose-with-references.txt':
      return r.chapters.length == 2;
    default:
      return true;
  }
}

Uint8List _utf8(String s) => Uint8List.fromList(utf8.encode(s));

String _cn(int n) {
  const List<String> digits = <String>[
    '零',
    '一',
    '二',
    '三',
    '四',
    '五',
    '六',
    '七',
    '八',
    '九'
  ];
  if (n < 10) return digits[n];
  if (n < 20) return '十${n % 10 == 0 ? '' : digits[n % 10]}';
  return '${digits[n ~/ 10]}十${n % 10 == 0 ? '' : digits[n % 10]}';
}

const ChapterRule defaultRule = ChapterRule();
