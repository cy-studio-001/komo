// 生成 samples/ 下的 EPUB 2 / EPUB 3 / 畸形 EPUB 样例。
//
//   dart run tool/gen_epub_samples.dart
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';

Future<void> main() async {
  final Directory dir = Directory('samples');
  await dir.create(recursive: true);

  await _writeEpub('${dir.path}/13-epub2-ncx.epub', <String, String>{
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
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>EPUB2 样例</dc:title>
    <dc:creator>测试作者</dc:creator>
    <dc:language>zh-CN</dc:language>
    <dc:description>带 NCX 的 EPUB2 样例</dc:description>
  </metadata>
  <manifest>
    <item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
    <item id="ch1" href="text/ch1.xhtml" media-type="application/xhtml+xml"/>
    <item id="ch2" href="text/ch2.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine toc="ncx">
    <itemref idref="ch1"/>
    <itemref idref="ch2"/>
  </spine>
</package>
''',
    'OEBPS/toc.ncx': '''
<?xml version="1.0" encoding="UTF-8"?>
<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
  <navMap>
    <navPoint id="p1" playOrder="1">
      <navLabel><text>第一章 初见</text></navLabel>
      <content src="text/ch1.xhtml"/>
    </navPoint>
    <navPoint id="p2" playOrder="2">
      <navLabel><text>第二章 重逢</text></navLabel>
      <content src="text/ch2.xhtml"/>
    </navPoint>
  </navMap>
</ncx>
''',
    'OEBPS/text/ch1.xhtml': '''
<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>第一章</title></head>
<body><h1>第一章 初见</h1><p>夜色像一层薄薄的墨。</p><p>第一回正文。</p></body></html>
''',
    'OEBPS/text/ch2.xhtml': '''
<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>第二章</title></head>
<body><h1>第二章 重逢</h1><p>第二回正文。</p></body></html>
''',
  });

  await _writeEpub('${dir.path}/14-epub3-nav.epub', <String, String>{
    'mimetype': 'application/epub+zip',
    'META-INF/container.xml': '''
<?xml version="1.0" encoding="UTF-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="OEBPS/package.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>
''',
    'OEBPS/package.opf': '''
<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="bookid">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>EPUB3 样例</dc:title>
    <dc:creator>导航作者</dc:creator>
    <dc:language>zh-CN</dc:language>
    <dc:description>带 nav 的 EPUB3 样例</dc:description>
  </metadata>
  <manifest>
    <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
    <item id="ch1" href="text/ch1.xhtml" media-type="application/xhtml+xml"/>
    <item id="ch2" href="text/ch2.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine>
    <itemref idref="ch1"/>
    <itemref idref="ch2"/>
  </spine>
</package>
''',
    'OEBPS/nav.xhtml': '''
<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
<body>
<nav epub:type="toc"><ol>
<li><a href="text/ch1.xhtml">第一回 启程</a></li>
<li><a href="text/ch2.xhtml">第二回 归途</a></li>
</ol></nav>
</body></html>
''',
    'OEBPS/text/ch1.xhtml': '''
<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>第一回</title></head>
<body><h2>第一回 启程</h2><p>第一回正文。</p><p><img src="../img/pic.png" alt="图"/></p></body></html>
''',
    'OEBPS/text/ch2.xhtml': '''
<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>第二回</title></head>
<body><h2>第二回 归途</h2><p>第二回正文。</p></body></html>
''',
  });

  await _writeEpub('${dir.path}/15-epub-missing-spine.epub', <String, String>{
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
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>缺 spine 的样例</dc:title>
  </metadata>
  <manifest>
    <item id="ch1" href="text/ch1.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
</package>
''',
    'OEBPS/text/ch1.xhtml': '''
<html xmlns="http://www.w3.org/1999/xhtml"><body><p>孤立章节，未被 spine 引用。</p></body></html>
''',
  });

  stdout.writeln('generated 3 EPUB samples under samples/');
}

Future<void> _writeEpub(String path, Map<String, String> files) async {
  final Archive archive = Archive();
  for (final MapEntry<String, String> entry in files.entries) {
    final List<int> bytes = utf8.encode(entry.value);
    archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
  }
  final List<int>? encoded = ZipEncoder().encode(archive);
  if (encoded == null) throw StateError('zip encode failed: $path');
  await File(path).writeAsBytes(encoded);
}
