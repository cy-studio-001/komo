import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komo/core/epub_parser/epub_parser.dart';
import 'package:komo/core/txt_parser/txt_parser.dart';
import 'package:komo/core/utils/errors.dart';

Future<void> _writeMinimalEpub(
  String path, {
  String? metadataInner,
}) async {
  final Map<String, String> files = <String, String>{
    'mimetype': 'application/epub+zip',
    'META-INF/container.xml': '''
<?xml version="1.0" encoding="UTF-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>
''',
    'OEBPS/content.opf': '''
<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="2.0" unique-identifier="bookid">
${metadataInner == null ? '' : '  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">\n$metadataInner\n  </metadata>'}
  <manifest>
    <item id="ch1" href="text/ch1.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine>
    <itemref idref="ch1"/>
  </spine>
</package>
''',
    'OEBPS/text/ch1.xhtml': '''
<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>章</title></head>
<body><p>正文内容。</p></body></html>
''',
  };
  final Archive archive = Archive();
  for (final MapEntry<String, String> entry in files.entries) {
    final List<int> bytes = utf8.encode(entry.value);
    archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
  }
  final List<int>? encoded = ZipEncoder().encode(archive);
  if (encoded == null) throw StateError('zip encode failed: $path');
  await File(path).writeAsBytes(encoded);
}

void main() {
  final EpubParser parser = EpubParser();

  test('EPUB2 使用 NCX 目录并按 spine 顺序输出章节', () async {
    final result = await parser.parse(path: 'samples/13-epub2-ncx.epub');
    expect(result.format, 'epub');
    expect(result.title, 'EPUB2 样例');
    expect(result.author, '测试作者');
    expect(result.language, 'zh-CN');
    expect(result.description, '带 NCX 的 EPUB2 样例');
    expect(
      result.chapters.map((ParsedChapter c) => c.title).toList(),
      <String>['第一章 初见', '第二章 重逢'],
    );
    expect(result.chapters.first.startByte, 0);
    expect(result.chapters.first.endByte, lessThan(result.chapters.last.endByte));
    expect(result.warnings, isEmpty);
    final String text = result.normalizedText!;
    expect(text.indexOf('第一回正文'), greaterThanOrEqualTo(0));
    expect(text.indexOf('第一回正文'), lessThan(text.indexOf('第二回正文')));
  });

  test('EPUB3 使用 nav 目录并将图片转为占位文本', () async {
    final result = await parser.parse(path: 'samples/14-epub3-nav.epub');
    expect(result.format, 'epub');
    expect(result.title, 'EPUB3 样例');
    expect(result.author, '导航作者');
    expect(result.language, 'zh-CN');
    expect(result.description, '带 nav 的 EPUB3 样例');
    expect(
      result.chapters.map((ParsedChapter c) => c.title).toList(),
      <String>['第一回 启程', '第二回 归途'],
    );
    expect(result.normalizedText, contains('［图片］'));
    expect(result.normalizedText, contains('第二回正文'));
  });

  test('缺少 spine 的 EPUB 给出可读错误', () async {
    await expectLater(
      parser.parse(path: 'samples/15-epub-missing-spine.epub'),
      throwsA(isA<ParseException>().having(
        (ParseException e) => e.message,
        'message',
        contains('没有可排版的章节内容'),
      )),
    );
  });

  test('损坏的 EPUB 容器给出可读错误', () async {
    final Directory dir =
        await Directory.systemTemp.createTemp('komo_epub_bad_');
    addTearDown(() => dir.delete(recursive: true));
    final File bad = File('${dir.path}/bad.epub');
    await bad.writeAsString('this is not a zip archive');
    await expectLater(
      parser.parse(path: bad.path),
      throwsA(isA<ParseException>().having(
        (ParseException e) => e.message,
        'message',
        contains('EPUB 容器损坏'),
      )),
    );
  });

  test('无前缀的 metadata 元素同样可解析', () async {
    final Directory dir = await Directory.systemTemp.createTemp('komo_epub_plain_');
    addTearDown(() => dir.delete(recursive: true));
    final String path = '${dir.path}/plain.epub';
    await _writeMinimalEpub(
      path,
      metadataInner: '    <title>无前缀书名</title>\n'
          '    <creator>无前缀作者</creator>\n'
          '    <description>无前缀简介</description>\n'
          '    <language>en</language>',
    );
    final result = await parser.parse(path: path);
    expect(result.title, '无前缀书名');
    expect(result.author, '无前缀作者');
    expect(result.description, '无前缀简介');
    expect(result.language, 'en');
    expect(result.chapters, isNotEmpty);
  });

  test('metadata 缺失或为空时标题回退为文件名', () async {
    final Directory dir = await Directory.systemTemp.createTemp('komo_epub_nometa_');
    addTearDown(() => dir.delete(recursive: true));

    final String missingPath = '${dir.path}/no_meta.epub';
    await _writeMinimalEpub(missingPath);
    final missing = await parser.parse(path: missingPath);
    expect(missing.title, 'no_meta');
    expect(missing.author, isNull);
    expect(missing.description, isNull);
    expect(missing.language, isNull);
    expect(missing.chapters, isNotEmpty);

    final String emptyPath = '${dir.path}/empty_meta.epub';
    await _writeMinimalEpub(
      emptyPath,
      metadataInner: '    <dc:title>   </dc:title>\n'
          '    <dc:creator></dc:creator>\n'
          '    <dc:language> </dc:language>',
    );
    final empty = await parser.parse(path: emptyPath);
    expect(empty.title, 'empty_meta');
    expect(empty.author, isNull);
    expect(empty.description, isNull);
    expect(empty.language, isNull);
  });

  test('解析过程中可被取消', () async {
    await expectLater(
      parser.parse(
        path: 'samples/13-epub2-ncx.epub',
        isCancelled: () => true,
      ),
      throwsA(isA<ParseCancelled>()),
    );
  });
}
