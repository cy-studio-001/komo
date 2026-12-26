import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import '../parsers/book_parser.dart';
import '../txt_parser/chapter_rule.dart';
import '../txt_parser/encoding.dart';
import '../txt_parser/txt_parser.dart';
import '../utils/errors.dart';

/// EPUB 2/3 解析：OPF 元数据、spine、NCX/nav 目录、XHTML 转文本与封面。
class EpubParser implements BookParser {
  @override
  String get format => 'epub';

  @override
  Future<BookParseResult> parse({
    required String path,
    TextEncoding? encodingOverride,
    ChapterRule rule = const ChapterRule(),
    void Function(int read, int total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final File file = File(path);
    if (!await file.exists()) throw FileMissingException(path);
    final Uint8List bytes = await file.readAsBytes();
    onProgress?.call(bytes.length ~/ 3, bytes.length);

    Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes, verify: false);
    } catch (e) {
      throw ParseException('EPUB 容器损坏，无法解压', path: path, detail: '$e');
    }

    final Map<String, ArchiveFile> entries = <String, ArchiveFile>{};
    for (final ArchiveFile f in archive.files) {
      if (!f.isFile) continue;
      entries[_normalize(f.name)] = f;
    }

    if (entries.containsKey('META-INF/encryption.xml')) {
      throw ParseException('不支持加密 EPUB（检测到 encryption.xml）', path: path);
    }

    final ArchiveFile? container = entries['META-INF/container.xml'];
    if (container == null) {
      throw ParseException('不是有效的 EPUB：缺少 META-INF/container.xml', path: path);
    }
    final XmlDocument containerDoc = XmlDocument.parse(_text(container));
    final XmlElement? rootfile =
        containerDoc.findAllElements('rootfile').firstOrNull;
    final String opfPath = rootfile?.getAttribute('full-path') ?? '';
    if (opfPath.isEmpty) {
      throw ParseException('EPUB 缺少 OPF 描述文件', path: path);
    }
    final String opfDir = p.posix.dirname(_normalize(opfPath));

    final ArchiveFile? opf = entries[_normalize(opfPath)];
    if (opf == null)
      throw ParseException('EPUB 中找不到 OPF 文件：$opfPath', path: path);
    final XmlDocument opfDoc = XmlDocument.parse(_text(opf));

    Iterable<XmlElement> metadataElements(String localName) {
      return opfDoc.findAllElements('metadata').expand(
            (XmlElement m) => m.descendants
                .whereType<XmlElement>()
                .where((XmlElement e) => e.name.local == localName),
          );
    }

    String title = p.basenameWithoutExtension(path);
    String? author;
    String? description;
    String? language;
    for (final XmlElement el in metadataElements('title')) {
      if (el.innerText.trim().isNotEmpty) {
        title = el.innerText.trim();
        break;
      }
    }
    for (final XmlElement el in metadataElements('creator')) {
      if (el.innerText.trim().isNotEmpty) {
        author = el.innerText.trim();
        break;
      }
    }
    for (final XmlElement el in metadataElements('description')) {
      if (el.innerText.trim().isNotEmpty) {
        description = el.innerText.trim();
        break;
      }
    }
    for (final XmlElement el in metadataElements('language')) {
      if (el.innerText.trim().isNotEmpty) {
        language = el.innerText.trim();
        break;
      }
    }

    final Map<String, String> manifestHref = <String, String>{};
    final Map<String, String> manifestType = <String, String>{};
    String? coverHref;
    String? navHref;
    String? ncxId;
    for (final XmlElement item in opfDoc.findAllElements('item')) {
      final String? id = item.getAttribute('id');
      final String? href = item.getAttribute('href');
      final String? type = item.getAttribute('media-type');
      final String props = item.getAttribute('properties') ?? '';
      if (id == null || href == null) continue;
      manifestHref[id] = href;
      manifestType[id] = type ?? '';
      if (props.contains('cover-image')) {
        coverHref ??= href;
      }
      if (props.contains('nav')) navHref ??= href;
    }
    for (final XmlElement meta in opfDoc.findAllElements('meta')) {
      if (meta.getAttribute('name') == 'cover') {
        final String? content = meta.getAttribute('content');
        if (content != null && manifestHref.containsKey(content)) {
          coverHref ??= manifestHref[content];
        }
      }
    }
    for (final XmlElement spine in opfDoc.findAllElements('spine')) {
      ncxId = spine.getAttribute('toc');
    }

    final List<String> spineHrefs = <String>[];
    for (final XmlElement itemref in opfDoc.findAllElements('itemref')) {
      final String? idref = itemref.getAttribute('idref');
      if (idref == null) continue;
      final String? href = manifestHref[idref];
      if (href == null) continue;
      final String type = manifestType[idref] ?? '';
      if (type.isNotEmpty && !type.contains('html')) continue;
      if (itemref.getAttribute('linear') == 'no') continue;
      spineHrefs.add(href);
    }

    final Map<String, String> tocByHref = <String, String>{};
    if (navHref != null) {
      final ArchiveFile? navFile =
          entries[_normalize(p.posix.join(opfDir, navHref))];
      if (navFile != null) {
        _readNav(_text(navFile), tocByHref);
      }
    }
    if (tocByHref.isEmpty && ncxId != null) {
      final String? ncxHref = manifestHref[ncxId];
      if (ncxHref != null) {
        final ArchiveFile? ncxFile =
            entries[_normalize(p.posix.join(opfDir, ncxHref))];
        if (ncxFile != null) _readNcx(_text(ncxFile), tocByHref);
      }
    }

    List<int>? coverBytes;
    if (coverHref != null) {
      final ArchiveFile? coverFile =
          entries[_normalize(p.posix.join(opfDir, coverHref))];
      if (coverFile != null) coverBytes = coverFile.content;
    }

    final StringBuffer text = StringBuffer();
    final List<ParsedChapter> chapters = <ParsedChapter>[];
    final List<String> volumes = <String>[];
    final List<String> warnings = <String>[];
    final ByteDataCounter counter = ByteDataCounter();

    for (int i = 0; i < spineHrefs.length; i++) {
      if (isCancelled?.call() ?? false) throw const ParseCancelled();
      final String href = spineHrefs[i];
      final ArchiveFile? entry =
          entries[_normalize(p.posix.join(opfDir, href))];
      if (entry == null) {
        warnings.add('EPUB 内缺失章节文件 $href，已跳过');
        continue;
      }
      final String rawHtml = _text(entry);
      final String body = _xhtmlToText(rawHtml);
      if (body.trim().isEmpty) continue;

      String chapterTitle = tocByHref[_normalize(href)] ?? '';
      if (chapterTitle.isEmpty) {
        final dom.Document doc = html_parser.parse(rawHtml);
        chapterTitle =
            doc.querySelector('h1, h2, h3, title')?.text.trim() ?? '';
      }
      if (chapterTitle.isEmpty) chapterTitle = '第 ${chapters.length + 1} 节';

      final int charStart = counter.chars;
      final int byteStart = counter.bytes;
      final String block =
          '${chapters.isEmpty ? '' : '\n\n'}$chapterTitle\n\n$body\n';
      text.write(block);
      counter.add(block);

      chapters.add(
        ParsedChapter(
          index: chapters.length,
          title: const ChapterRule().match(chapterTitle)?.title ?? chapterTitle,
          rawTitle: chapterTitle,
          startByte: byteStart,
          endByte: counter.bytes,
          charStart: charStart,
          charCount: counter.chars - charStart,
          isEmpty: body.trim().isEmpty,
        ),
      );
      if (i % 8 == 0)
        onProgress?.call(
            bytes.length ~/ 3 +
                bytes.length * 2 ~/ 3 * i ~/ (spineHrefs.length + 1),
            bytes.length);
    }

    if (chapters.isEmpty) {
      throw ParseException('EPUB 中没有可排版的章节内容', path: path);
    }
    onProgress?.call(bytes.length, bytes.length);

    return BookParseResult(
      format: 'epub',
      title: title,
      author: author,
      description: description,
      language: language,
      coverBytes: coverBytes,
      normalizedTextPath: null,
      normalizedText: text.toString(),
      chapters: chapters,
      totalBytes: counter.bytes,
      totalChars: counter.chars,
      encoding: TextEncoding.utf8,
      encodingConfident: true,
      usedFallback: false,
      fallbackChunkChars: 0,
      warnings: warnings,
      volumes: volumes,
    );
  }

  void _readNav(String xml, Map<String, String> out) {
    try {
      final dom.Document doc = html_parser.parse(xml);
      final dom.Element? nav = doc.querySelector('nav[epub\\:type="toc"]') ??
          doc.querySelector('nav');
      if (nav == null) return;
      for (final dom.Element a in nav.querySelectorAll('a[href]')) {
        final String? href = a.attributes['href'];
        final String label = a.text.trim();
        if (href == null || label.isEmpty) continue;
        final String key = _normalize(href.split('#').first);
        out.putIfAbsent(key, () => label);
      }
    } catch (_) {}
  }

  void _readNcx(String xml, Map<String, String> out) {
    try {
      final XmlDocument doc = XmlDocument.parse(xml);
      for (final XmlElement point in doc.findAllElements('navPoint')) {
        final String? src =
            point.findAllElements('content').firstOrNull?.getAttribute('src');
        final String? label =
            point.findAllElements('text').firstOrNull?.innerText.trim();
        if (src == null || label == null || label.isEmpty) continue;
        out.putIfAbsent(_normalize(src.split('#').first), () => label);
      }
    } catch (_) {}
  }

  String _xhtmlToText(String rawHtml) {
    final dom.Document doc = html_parser.parse(rawHtml);
    for (final String tag in <String>['script', 'style', 'nav', 'head']) {
      for (final dom.Element el in doc.querySelectorAll(tag)) {
        el.remove();
      }
    }
    final dom.Element? root = doc.querySelector('body') ?? doc.documentElement;
    if (root == null) return '';
    for (final dom.Element img in root.querySelectorAll('img')) {
      img.replaceWith(dom.Text('［图片］'));
    }
    for (final dom.Element br in root.querySelectorAll('br')) {
      br.replaceWith(dom.Text('\n'));
    }
    for (final String tag in <String>[
      'p',
      'div',
      'h1',
      'h2',
      'h3',
      'h4',
      'h5',
      'h6',
      'li',
      'blockquote',
      'tr',
      'section',
      'article',
    ]) {
      for (final dom.Element el in root.querySelectorAll(tag)) {
        el.append(dom.Text('\n'));
      }
    }
    final String raw = root.text;
    final List<String> lines = raw
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAll('\u00A0', ' ')
        .split('\n')
        .map((String l) => l.replaceAll(RegExp(r'[ \t]+'), ' ').trim())
        .toList();
    final StringBuffer sb = StringBuffer();
    int blank = 0;
    for (final String line in lines) {
      if (line.isEmpty) {
        blank++;
        if (blank > 1) continue;
      } else {
        blank = 0;
      }
      sb.writeln(line);
    }
    return sb.toString().trim();
  }

  String _text(ArchiveFile file) {
    final List<int> content = file.content as List<int>;
    String s = utf8.decode(content, allowMalformed: true);
    if (s.startsWith('\uFEFF')) s = s.substring(1);
    // 读完即释放解压缓存，避免峰值内存接近整本书大小。
    file.clear();
    return s;
  }

  String _normalize(String path) {
    String out = path.replaceAll('\\', '/');
    while (out.startsWith('./')) {
      out = out.substring(2);
    }
    return out;
  }
}

/// 记录 UTF-8 缓冲区增长的字节数，避免重复编码。
class ByteDataCounter {
  int chars = 0;
  int bytes = 0;

  void add(String s) {
    chars += s.length;
    bytes += utf8.encode(s).length;
  }
}
