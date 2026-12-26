/// 外部链接校验：深链与封面加载只接受公网 http/https 地址。
abstract final class UrlGuard {
  static const int maxLength = 2048;

  static const String rejectMessage = '链接地址不受信任，已忽略';

  static bool isAllowed(String? raw) {
    if (raw == null) return false;
    final String text = raw.trim();
    if (text.isEmpty || text.length > maxLength) return false;
    if (RegExp(r'\s').hasMatch(text)) return false;
    final Uri? uri = Uri.tryParse(text);
    if (uri == null) return false;
    final String scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return false;
    if (!uri.hasAuthority || uri.host.isEmpty) return false;
    return !_isPrivateHost(uri.host);
  }

  /// 数字型 IP 的非规范写法（十六进制段、缩写形式）一律拒绝，避免依赖系统解析器行为；
  /// DNS 指向私网（如 127.0.0.1.nip.io）无法用静态检查防御，需解析后再校验 IP，本层不覆盖。
  static bool _isPrivateHost(String host) {
    String h = host.toLowerCase();
    while (h.endsWith('.')) {
      h = h.substring(0, h.length - 1);
    }
    if (h.isEmpty) return true;
    if (h.startsWith('[') && h.endsWith(']')) {
      h = h.substring(1, h.length - 1);
    }
    if (h == 'localhost' || h.endsWith('.localhost') || h.endsWith('.local')) {
      return true;
    }
    // 保守拒绝全部 IPv6 字面量（含 ::1、链路本地与唯一本地地址）。
    if (h.contains(':')) return true;
    if (!h.contains('.')) return true;

    final String? ipv4 = _normalizeIpv4(h);
    if (ipv4 == null) return _isNonCanonicalNumericIp(h);
    final List<int> octets = ipv4.split('.').map(int.parse).toList();
    final int a = octets[0];
    final int b = octets[1];
    if (a == 0 || a == 10 || a == 127) return true;
    if (a == 100 && b >= 64 && b <= 127) return true;
    if (a == 169 && b == 254) return true;
    if (a == 172 && b >= 16 && b <= 31) return true;
    if (a == 192 && b == 168) return true;
    if (a == 192 && b == 0 && octets[2] == 0) return true;
    if (a == 198 && (b == 18 || b == 19)) return true;
    if (a >= 224) return true;
    return false;
  }

  static final RegExp _decimalPart = RegExp(r'^\d+$');
  static final RegExp _hexPart = RegExp(r'^0[xX][0-9a-fA-F]+$');

  /// 1~4 段且每段都是十进制或 `0x` 十六进制（如 `127.1`、`0x7f.0.0.1`）→ 非规范数字型 IP。
  /// 任一段含其它字符（如 `example`、`a1`）则按普通域名处理。
  static bool _isNonCanonicalNumericIp(String host) {
    final List<String> parts = host.split('.');
    if (parts.isEmpty || parts.length > 4) return false;
    for (final String part in parts) {
      if (part.isEmpty) return false;
      if (!_decimalPart.hasMatch(part) && !_hexPart.hasMatch(part)) {
        return false;
      }
    }
    return true;
  }

  /// 返回规范化的 IPv4 点分十进制；不是 IPv4 字面量返回 null，前导零等混淆写法按私网处理。
  static String? _normalizeIpv4(String host) {
    final List<String> parts = host.split('.');
    if (parts.length != 4) return null;
    if (!parts.every((String p) => RegExp(r'^\d+$').hasMatch(p))) {
      return null;
    }
    final List<int> nums = <int>[];
    for (final String part in parts) {
      if (part.length > 3 ||
          (part.length > 1 && part.startsWith('0')) ||
          int.parse(part) > 255) {
        return '0.0.0.0';
      }
      nums.add(int.parse(part));
    }
    return nums.join('.');
  }
}

/// `/sources/book` 深链参数；含不安全地址时解析为 null。
class SourceBookLink {
  const SourceBookLink({
    required this.sourceUrl,
    required this.bookUrl,
    required this.title,
    required this.author,
    required this.coverUrl,
    required this.intro,
    required this.lastChapter,
  });

  final String sourceUrl;
  final String bookUrl;
  final String title;
  final String author;
  final String coverUrl;
  final String intro;
  final String lastChapter;

  static SourceBookLink? parse(Map<String, String> q) {
    final String sourceUrl = q['source'] ?? '';
    final String bookUrl = q['book'] ?? '';
    final String coverUrl = q['cover'] ?? '';
    if (!UrlGuard.isAllowed(sourceUrl) ||
        !UrlGuard.isAllowed(bookUrl) ||
        (coverUrl.trim().isNotEmpty && !UrlGuard.isAllowed(coverUrl))) {
      return null;
    }
    return SourceBookLink(
      sourceUrl: sourceUrl,
      bookUrl: bookUrl,
      title: q['title'] ?? '',
      author: q['author'] ?? '',
      coverUrl: coverUrl,
      intro: q['intro'] ?? '',
      lastChapter: q['last'] ?? '',
    );
  }
}
