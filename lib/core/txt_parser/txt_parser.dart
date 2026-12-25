import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../utils/errors.dart';
import 'chapter_rule.dart';
import 'encoding.dart';

/// 目录中的一章。
class ParsedChapter {
  const ParsedChapter({
    required this.index,
    required this.title,
    required this.rawTitle,
    required this.startByte,
    required this.endByte,
    required this.charStart,
    required this.charCount,
    this.volumeTitle,
    this.isEmpty = false,
  });

  final int index;
  final String title;
  final String rawTitle;

  /// 源文件字节偏移，用于按需读取。
  final int startByte;
  final int endByte;

  /// 解码文本内的字符偏移，用于进度映射。
  final int charStart;
  final int charCount;

  final String? volumeTitle;
  final bool isEmpty;
}

class TxtParseResult {
  const TxtParseResult({
    required this.encoding,
    required this.encodingConfident,
    required this.chapters,
    required this.totalBytes,
    required this.totalChars,
    required this.lineCount,
    required this.usedFallback,
    required this.fallbackChunkChars,
    required this.warnings,
    required this.title,
    required this.volumes,
    this.encodingNote,
  });

  final TextEncoding encoding;
  final bool encodingConfident;
  final String? encodingNote;
  final List<ParsedChapter> chapters;
  final int totalBytes;
  final int totalChars;
  final int lineCount;

  /// 未识别到章节标题、按固定字数切分时为 true。
  final bool usedFallback;
  final int fallbackChunkChars;
  final List<String> warnings;
  final String title;

  /// 有序卷名；无卷时为空。
  final List<String> volumes;

  bool get hasVolumes => volumes.isNotEmpty;
}

/// 流式 TXT 解析与章节切分：按块读取，只保留目录与偏移。
class TxtParser {
  TxtParser({
    this.chunkSize = 256 * 1024,
    this.headerProbe = EncodingDetector.headerSize,
  });

  final int chunkSize;
  final int headerProbe;

  static const int defaultFallbackChunkChars = 5000;

  /// 低于此大小不做密度预检，避免采样偏差。
  static const int _densityProbeMinBytes = 1024 * 1024;

  Future<bool> _probeDensity(
    RandomAccessFile raf,
    int total,
    TextEncoding encoding,
    ChapterRule rule,
  ) async {
    const int window = 512 * 1024;
    int start = total ~/ 2;
    if (EncodingDetector.isUtf16(encoding)) {
      start += start & 1; // UTF-16 按码元对齐，避免从半个字符切入
    }
    await raf.setPosition(start);
    final Uint8List chunk = await raf.read(window);
    await raf.setPosition(0);
    if (chunk.isEmpty) return false;

    String text = EncodingDetector.decodeFragment(chunk, encoding);
    final int firstBreak = text.indexOf('\n');
    if (firstBreak >= 0) text = text.substring(firstBreak + 1);

    int lines = 0;
    int hits = 0;
    for (final String raw in text.split('\n')) {
      final String line = raw.replaceAll('\r', '');
      if (line.isEmpty) continue;
      lines++;
      if (rule.match(line) != null) hits++;
    }
    return lines > 40 && hits / lines > 0.30;
  }

  Future<TxtParseResult> parse({
    required String path,
    TextEncoding? encodingOverride,
    ChapterRule rule = const ChapterRule(),
    int fallbackChunkChars = defaultFallbackChunkChars,
    void Function(int read, int total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final File file = File(path);
    if (!await file.exists()) throw FileMissingException(path);
    final int total = await file.length();
    final RandomAccessFile raf = await file.open(mode: FileMode.read);

    try {
      final int probeLen = total < headerProbe ? total : headerProbe;
      final Uint8List header = await raf.read(probeLen);
      final EncodingDetection detected = encodingOverride != null
          ? EncodingDetection(
              encoding: encodingOverride,
              confident: true,
              note: '手动指定 ${encodingOverride.label}',
            )
          : EncodingDetector.detect(header);
      await raf.setPosition(0);

      // 标题行占比超过 30% 时启用严格规则；大文件先采样预判，小文件扫描后兜底。
      ChapterRule effectiveRule = rule;
      if (rule.customPattern == null &&
          total >= _densityProbeMinBytes &&
          await _probeDensity(raf, total, detected.encoding, rule)) {
        effectiveRule = const ChapterRule(strict: true);
      }

      _ScanState state = await _scan(
        raf: raf,
        total: total,
        encoding: detected.encoding,
        rule: effectiveRule,
        fallbackChunkChars: fallbackChunkChars,
        onProgress: onProgress,
        isCancelled: isCancelled,
      );

      if (effectiveRule.strict) {
        state.warnings.add('章节命中密度异常，已自动切换到严格模式');
      } else if (state.lineCount > 40 &&
          state.markerHits / state.lineCount > 0.30 &&
          rule.customPattern == null) {
        await raf.setPosition(0);
        final _ScanState strictState = await _scan(
          raf: raf,
          total: total,
          encoding: detected.encoding,
          rule: const ChapterRule(strict: true),
          fallbackChunkChars: fallbackChunkChars,
          onProgress: onProgress,
          isCancelled: isCancelled,
        );
        if (strictState.chapters.length >= 2) {
          state = strictState;
          state.warnings.add('章节命中密度异常，已自动切换到严格模式');
        }
      }

      final List<ParsedChapter> cleaned = _dropLeadingToc(state.chapters);
      final int tocDropped = state.chapters.length - cleaned.length;
      if (tocDropped > 0) {
        state.warnings.add('已忽略开头 $tocDropped 条目录页条目');
      }

      List<ParsedChapter> chapters;
      bool usedFallback = false;
      final List<String> warnings = List<String>.from(state.warnings);

      if (cleaned.length <= 1) {
        usedFallback = true;
        chapters = _buildFallback(
          state.fallbackBoundaries,
          state.totalChars,
          state.totalBytes,
        );
        warnings.add('未识别到章节，已按每 $fallbackChunkChars 字切分');
      } else {
        chapters = cleaned;
      }

      final List<String> volumes = <String>[];
      for (final ParsedChapter c in chapters) {
        final String? v = c.volumeTitle;
        if (v != null && (volumes.isEmpty || volumes.last != v)) volumes.add(v);
      }

      return TxtParseResult(
        encoding: detected.encoding,
        encodingConfident: detected.confident,
        encodingNote: detected.note,
        chapters: chapters,
        totalBytes: state.totalBytes,
        totalChars: state.totalChars,
        lineCount: state.lineCount,
        usedFallback: usedFallback,
        fallbackChunkChars: fallbackChunkChars,
        warnings: warnings,
        title: p.basenameWithoutExtension(path),
        volumes: volumes,
      );
    } finally {
      await raf.close();
    }
  }

  /// 按存储的字节区间读取一章正文。
  static Future<String> readChapterBytes(
    String path,
    int startByte,
    int endByte,
    TextEncoding encoding,
  ) async {
    final File file = File(path);
    if (!await file.exists()) throw FileMissingException(path);
    final RandomAccessFile raf = await file.open(mode: FileMode.read);
    try {
      final int length = await raf.length();
      final int start = startByte.clamp(0, length);
      final int end = endByte.clamp(start, length);
      if (end <= start) return '';
      await raf.setPosition(start);
      final Uint8List bytes = await raf.read(end - start);
      String text = EncodingDetector.decodeFragment(bytes, encoding);
      if (text.startsWith('\uFEFF')) text = text.substring(1);
      return text;
    } finally {
      await raf.close();
    }
  }

  Future<_ScanState> _scan({
    required RandomAccessFile raf,
    required int total,
    required TextEncoding encoding,
    required ChapterRule rule,
    required int fallbackChunkChars,
    void Function(int read, int total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final _ScanState state = _ScanState(totalBytes: total);
    int volumeCounter = 0;
    String? currentVolume;
    String? pendingTitle;
    String? pendingRaw;
    int pendingStartByte = 0;
    int pendingCharStart = 0;
    int pendingVolume = 0;

    int fallbackChunkStartChar = 0;

    void beginChapter(
      String title,
      String raw,
      int byteStart,
      int charStart,
      int volume,
    ) {
      pendingTitle = title;
      pendingRaw = raw;
      pendingStartByte = byteStart;
      pendingCharStart = charStart;
      pendingVolume = volume;
      state.bodyCharsInChapter = 0;
    }

    void closeChapter(int endByte, int endChar) {
      if (pendingTitle == null) return;
      final int charCount = endChar - pendingCharStart;
      state.chapters.add(
        ParsedChapter(
          index: state.chapters.length,
          title: pendingTitle!,
          rawTitle: pendingRaw ?? pendingTitle!,
          startByte: pendingStartByte,
          endByte: endByte,
          charStart: pendingCharStart,
          charCount: charCount < 0 ? 0 : charCount,
          volumeTitle: pendingVolume == 0 ? null : currentVolume,
          isEmpty: state.bodyCharsInChapter == 0,
        ),
      );
      pendingTitle = null;
    }

    void handleLine(String line, int byteStart, int byteEnd, int charStart) {
      state.lineCount++;
      state.totalChars = charStart + line.length;
      final ChapterLineMatch? m = rule.match(line);
      if (m != null) {
        state.markerHits++;
        closeChapter(byteStart, charStart);
        if (m.kind == ChapterLineKind.volume) {
          volumeCounter++;
          currentVolume = m.volumeName ?? m.title;
          beginChapter(
              m.title, m.rawTitle, byteStart, charStart, volumeCounter);
          return;
        }
        beginChapter(
          m.title,
          m.rawTitle,
          byteStart,
          charStart,
          pendingVolume,
        );
        return;
      }
      final String trimmed = line.trim();
      if (trimmed.isNotEmpty) {
        state.bodyCharsInChapter += trimmed.length;
        state.volumesWithContent = volumeCounter;
      }
      if (charStart - fallbackChunkStartChar >= fallbackChunkChars) {
        state.fallbackBoundaries.add(_Boundary(charStart, byteStart));
        fallbackChunkStartChar = charStart;
      }
    }

    if (EncodingDetector.isUtf16(encoding)) {
      await _scanUtf16(
          raf, encoding, handleLine, onProgress, total, isCancelled);
    } else {
      await _scanBytes(
          raf, encoding, handleLine, onProgress, total, isCancelled);
    }

    closeChapter(state.totalBytes, state.totalChars);

    final List<ParsedChapter> kept = <ParsedChapter>[
      for (final ParsedChapter c in state.chapters)
        if (!(c.volumeTitle != null && c.isEmpty)) c,
    ];
    state.chapters
      ..clear()
      ..addAll(<ParsedChapter>[
        for (int i = 0; i < kept.length; i++)
          ParsedChapter(
            index: i,
            title: kept[i].title,
            rawTitle: kept[i].rawTitle,
            startByte: kept[i].startByte,
            endByte: kept[i].endByte,
            charStart: kept[i].charStart,
            charCount: kept[i].charCount,
            volumeTitle: kept[i].volumeTitle,
            isEmpty: kept[i].isEmpty,
          ),
      ]);
    return state;
  }

  Future<void> _scanBytes(
    RandomAccessFile raf,
    TextEncoding encoding,
    void Function(String line, int byteStart, int byteEnd, int charStart)
        onLine,
    void Function(int, int)? onProgress,
    int total,
    bool Function()? isCancelled,
  ) async {
    Uint8List carry = Uint8List(0);
    int baseOffset = 0;
    int charCursor = 0;
    int lastReport = 0;

    while (true) {
      if (isCancelled?.call() ?? false) throw const ParseCancelled();
      final Uint8List chunk = await raf.read(chunkSize);
      if (chunk.isEmpty) break;
      final Uint8List data = carry.isEmpty
          ? chunk
          : (Uint8List(carry.length + chunk.length)
            ..setRange(0, carry.length, carry)
            ..setRange(carry.length, carry.length + chunk.length, chunk));

      int lineStart = 0;
      int i = 0;
      while (i < data.length) {
        final int b = data[i];
        if (b == 0x0A || b == 0x0D) {
          final int lineEnd = i;
          int next = i + 1;
          if (b == 0x0D && next < data.length && data[next] == 0x0A) next++;
          if (lineEnd > lineStart) {
            final Uint8List lineBytes =
                Uint8List.sublistView(data, lineStart, lineEnd);
            final String line =
                EncodingDetector.decodeFragment(lineBytes, encoding);
            onLine(
                line, baseOffset + lineStart, baseOffset + lineEnd, charCursor);
            charCursor += line.length + 1;
          } else {
            charCursor += 1;
          }
          lineStart = next;
          i = next;
          continue;
        }
        i++;
      }
      carry = Uint8List.fromList(
        Uint8List.sublistView(data, lineStart, data.length),
      );
      baseOffset += lineStart;
      final int read = baseOffset;
      if (onProgress != null && read - lastReport > 1 << 20) {
        lastReport = read;
        onProgress(read, total);
      }
    }
    if (carry.isNotEmpty) {
      final String line = EncodingDetector.decodeFragment(carry, encoding);
      onLine(line, baseOffset, baseOffset + carry.length, charCursor);
    }
    onProgress?.call(total, total);
  }

  Future<void> _scanUtf16(
    RandomAccessFile raf,
    TextEncoding encoding,
    void Function(String line, int byteStart, int byteEnd, int charStart)
        onLine,
    void Function(int, int)? onProgress,
    int total,
    bool Function()? isCancelled,
  ) async {
    int baseOffset = 0;
    int charCursor = 0;
    String carryText = '';
    int carryBytes = 0;
    int lastReport = 0;

    while (true) {
      if (isCancelled?.call() ?? false) throw const ParseCancelled();
      final Uint8List chunk = await raf.read(chunkSize);
      if (chunk.isEmpty) break;
      final String decoded = EncodingDetector.decodeFragment(chunk, encoding);
      final String data = carryText + decoded;
      int lineStart = 0;
      for (int i = 0; i < data.length; i++) {
        final String ch = data[i];
        if (ch == '\n' || ch == '\r') {
          int next = i + 1;
          if (ch == '\r' && next < data.length && data[next] == '\n') next++;
          final String line = data.substring(lineStart, i);
          final int lineByteStart = baseOffset + lineStart * 2;
          final int lineByteEnd = baseOffset + i * 2;
          onLine(line, lineByteStart, lineByteEnd, charCursor);
          charCursor += line.length + 1;
          lineStart = next;
          i = next - 1;
        }
      }
      carryText = data.substring(lineStart);
      carryBytes = carryText.length * 2;
      baseOffset += lineStart * 2;
      if (onProgress != null && baseOffset - lastReport > 1 << 20) {
        lastReport = baseOffset;
        onProgress(baseOffset, total);
      }
    }
    if (carryText.isNotEmpty) {
      onLine(
        carryText,
        baseOffset,
        baseOffset + carryBytes,
        charCursor,
      );
    }
    onProgress?.call(total, total);
  }

  List<ParsedChapter> _buildFallback(
    List<_Boundary> boundaries,
    int totalChars,
    int totalBytes,
  ) {
    final List<ParsedChapter> out = <ParsedChapter>[];
    for (int i = 0; i < boundaries.length; i++) {
      final _Boundary b = boundaries[i];
      final _Boundary? next =
          i + 1 < boundaries.length ? boundaries[i + 1] : null;
      out.add(
        ParsedChapter(
          index: out.length,
          title: '第 ${out.length + 1} 节',
          rawTitle: '（按字数切分）',
          startByte: b.byteOffset,
          endByte: next?.byteOffset ?? totalBytes,
          charStart: b.charOffset,
          charCount: (next?.charOffset ?? totalChars) - b.charOffset,
        ),
      );
    }
    return out;
  }

  List<ParsedChapter> _dropLeadingToc(List<ParsedChapter> chapters) {
    int run = 0;
    while (run < chapters.length && chapters[run].isEmpty) {
      run++;
    }
    if (run < 3) return chapters;
    final List<ParsedChapter> out = chapters.sublist(run);
    return <ParsedChapter>[
      for (int i = 0; i < out.length; i++)
        ParsedChapter(
          index: i,
          title: out[i].title,
          rawTitle: out[i].rawTitle,
          startByte: out[i].startByte,
          endByte: out[i].endByte,
          charStart: out[i].charStart,
          charCount: out[i].charCount,
          volumeTitle: out[i].volumeTitle,
          isEmpty: out[i].isEmpty,
        ),
    ];
  }
}

class ParseCancelled implements Exception {
  const ParseCancelled();
  @override
  String toString() => '解析已取消';
}

class _Boundary {
  const _Boundary(this.charOffset, this.byteOffset);
  final int charOffset;
  final int byteOffset;
}

class _ScanState {
  _ScanState({required this.totalBytes});

  final int totalBytes;
  final List<ParsedChapter> chapters = <ParsedChapter>[];
  final List<_Boundary> fallbackBoundaries = <_Boundary>[];
  final List<String> warnings = <String>[];
  int totalChars = 0;
  int lineCount = 0;
  int markerHits = 0;
  int bodyCharsInChapter = 0;
  int volumesWithContent = 0;
}
