import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:enough_convert/enough_convert.dart';

/// 支持的文本编码。
enum TextEncoding {
  utf8('utf8', 'UTF-8'),
  gbk('gbk', 'GBK'),
  gb18030('gb18030', 'GB18030'),
  big5('big5', 'BIG5'),
  utf16le('utf16le', 'UTF-16 LE'),
  utf16be('utf16be', 'UTF-16 BE');

  const TextEncoding(this.id, this.label);

  final String id;
  final String label;

  static TextEncoding fromId(String? id) => TextEncoding.values.firstWhere(
        (TextEncoding e) => e.id == id,
        orElse: () => TextEncoding.utf8,
      );
}

/// 文件头探测结果。
class EncodingDetection {
  const EncodingDetection({
    required this.encoding,
    required this.confident,
    this.bomLength = 0,
    this.note,
  });

  final TextEncoding encoding;

  /// 回退到带替换符的 UTF-8 时为 false。
  final bool confident;
  final int bomLength;
  final String? note;
}

abstract final class EncodingDetector {
  static const int headerSize = 64 * 1024;

  /// 编码检测顺序：BOM → 严格 UTF-8 → GB18030 → BIG5 → UTF-8 容错。
  static EncodingDetection detect(Uint8List header) {
    final EncodingDetection? bom = _detectBom(header);
    if (bom != null) return bom;

    if (_isValidUtf8(header)) {
      return const EncodingDetection(
        encoding: TextEncoding.utf8,
        confident: true,
      );
    }
    if (_decodesCleanly(header, TextEncoding.gb18030)) {
      return const EncodingDetection(
        encoding: TextEncoding.gb18030,
        confident: true,
        note: '按 GB18030 解码',
      );
    }
    if (_decodesCleanly(header, TextEncoding.big5)) {
      return const EncodingDetection(
        encoding: TextEncoding.big5,
        confident: true,
        note: '按 BIG5 解码',
      );
    }
    return const EncodingDetection(
      encoding: TextEncoding.utf8,
      confident: false,
      note: '编码可能不正确，可手动切换',
    );
  }

  static Future<EncodingDetection> detectFile(String path) async {
    final File file = File(path);
    final RandomAccessFile raf = await file.open(mode: FileMode.read);
    try {
      final int length = await raf.length();
      final Uint8List header =
          await raf.read(length < headerSize ? length : headerSize);
      return detect(header);
    } finally {
      await raf.close();
    }
  }

  static EncodingDetection? _detectBom(Uint8List bytes) {
    if (bytes.length >= 3 &&
        bytes[0] == 0xEF &&
        bytes[1] == 0xBB &&
        bytes[2] == 0xBF) {
      return const EncodingDetection(
        encoding: TextEncoding.utf8,
        confident: true,
        bomLength: 3,
        note: 'UTF-8 BOM',
      );
    }
    if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
      return const EncodingDetection(
        encoding: TextEncoding.utf16le,
        confident: true,
        bomLength: 2,
        note: 'UTF-16 LE BOM',
      );
    }
    if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
      return const EncodingDetection(
        encoding: TextEncoding.utf16be,
        confident: true,
        bomLength: 2,
        note: 'UTF-16 BE BOM',
      );
    }
    return null;
  }

  static bool _isValidUtf8(Uint8List bytes) {
    int i = 0;
    final int n = bytes.length;
    while (i < n) {
      final int b = bytes[i];
      if (b < 0x80) {
        i++;
        continue;
      }
      int extra;
      int min;
      int cp;
      if (b >= 0xC2 && b <= 0xDF) {
        extra = 1;
        min = 0x80;
        cp = b & 0x1F;
      } else if (b >= 0xE0 && b <= 0xEF) {
        extra = 2;
        min = 0x800;
        cp = b & 0x0F;
      } else if (b >= 0xF0 && b <= 0xF4) {
        extra = 3;
        min = 0x10000;
        cp = b & 0x07;
      } else {
        return false;
      }
      if (i + extra >= n) return true;
      for (int k = 1; k <= extra; k++) {
        final int c = bytes[i + k];
        if ((c & 0xC0) != 0x80) return false;
        cp = (cp << 6) | (c & 0x3F);
      }
      if (cp < min) return false;
      if (cp > 0x10FFFF) return false;
      if (cp >= 0xD800 && cp <= 0xDFFF) return false;
      i += extra + 1;
    }
    return true;
  }

  static bool _decodesCleanly(Uint8List bytes, TextEncoding encoding) {
    try {
      decodeFragment(bytes, encoding, allowMalformed: false);
      return true;
    } on FormatException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// 解码字节片段，可容忍末尾被截断的多字节字符。
  static String decodeFragment(
    Uint8List bytes,
    TextEncoding encoding, {
    bool allowMalformed = true,
  }) {
    switch (encoding) {
      case TextEncoding.utf8:
        return utf8.decode(bytes, allowMalformed: allowMalformed);
      case TextEncoding.gbk:
      case TextEncoding.gb18030:
        try {
          return const GbkCodec().decode(bytes);
        } catch (_) {
          return utf8.decode(bytes, allowMalformed: true);
        }
      case TextEncoding.big5:
        try {
          return const Big5Codec().decode(bytes);
        } catch (_) {
          return utf8.decode(bytes, allowMalformed: true);
        }
      case TextEncoding.utf16le:
        return _decodeUtf16(bytes, littleEndian: true);
      case TextEncoding.utf16be:
        return _decodeUtf16(bytes, littleEndian: false);
    }
  }

  static String _decodeUtf16(Uint8List bytes, {required bool littleEndian}) {
    final int even = bytes.length - (bytes.length % 2);
    final StringBuffer sb = StringBuffer();
    for (int i = 0; i < even; i += 2) {
      final int unit = littleEndian
          ? bytes[i] | (bytes[i + 1] << 8)
          : (bytes[i] << 8) | bytes[i + 1];
      if (unit >= 0xD800 && unit <= 0xDBFF && i + 3 < even) {
        final int low = littleEndian
            ? bytes[i + 2] | (bytes[i + 3] << 8)
            : (bytes[i + 2] << 8) | bytes[i + 3];
        if (low >= 0xDC00 && low <= 0xDFFF) {
          sb.writeCharCode(
            0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00),
          );
          i += 2;
          continue;
        }
      }
      sb.writeCharCode(unit);
    }
    return sb.toString();
  }

  static bool isUtf16(TextEncoding e) =>
      e == TextEncoding.utf16le || e == TextEncoding.utf16be;
}
