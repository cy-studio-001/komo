/// 章节标题识别：规则偏保守，避免把正文误判为章节。
library;

/// 测试用：自定义正则的实际编译次数。
int debugChapterRuleCompileCount = 0;

class _CustomPatternCache {
  const _CustomPatternCache(this.key, this.regExp);

  final String key;
  final RegExp? regExp;
}

final Expando<_CustomPatternCache> _customPatternCaches =
    Expando<_CustomPatternCache>('chapterRule.customPattern');

enum ChapterLineKind { none, chapter, volume }

class ChapterLineMatch {
  const ChapterLineMatch({
    required this.kind,
    required this.title,
    required this.rawTitle,
    this.isSpecial = false,
    this.volumeName,
  });

  final ChapterLineKind kind;

  /// 用于显示的标题（如“第1章 初见”）。
  final String title;

  final String rawTitle;

  /// 序章 / 楔子 / 番外 … — no numeric marker.
  final bool isSpecial;

  /// 卷标题的显示名。
  final String? volumeName;
}

class ChapterRule {
  const ChapterRule({
    this.customPattern,
    this.strict = false,
    this.customFlags = const <String>[],
  });

  /// 自定义正则；有捕获组取组 1，否则取整体。
  final String? customPattern;

  /// 严格模式：仅匹配行首锚点标记。
  final bool strict;

  /// 正则标志：`i` 忽略大小写，`m` 多行。
  final List<String> customFlags;

  static const Set<String> specialNames = <String>{
    '序章',
    '序言',
    '序',
    '楔子',
    '引子',
    '前言',
    '引言',
    '后记',
    '尾声',
    '终章',
    '番外',
    '番外篇',
    '完本感言',
    '作者的话',
    '请假条',
    '上架感言',
  };

  /// 更像正文句子而非标题的字符。
  static const String _sentenceEnders = '。．，,；;？！?!…、';

  /// 结尾引号/括号，标题很少以此结尾。
  static const String _closingQuotes = '”’"\'』」）》';

  static const String _prefixPattern = r'^(?:正文|VIP|vip|Vip|最新章节|章节目录)\s*';

  static const String _number = r'[0-9０-９零〇一二三四五六七八九十百千万两]+';

  static const String _chapterUnits = '章节回话篇幕';
  static const String _volumeUnits = '卷部';

  /// 匹配 `第{number}{unit}`，可选分隔符与标题名。
  static final RegExp _cnMarker = RegExp(
    '^第\\s*($_number)\\s*([$_chapterUnits$_volumeUnits])\\s*[：:.、\\-—]?\\s*(.*)\$',
  );

  static final RegExp _englishMarker = RegExp(
    r'^(chapter|section|part)\s+([0-9]+|[ivxlcdm]+)\b\s*[.:\-—、]?\s*(.*)$',
    caseSensitive: false,
  );

  static final RegExp _extraMarker = RegExp(
    '^番外\\s*($_number)?\\s*[：:.、\\-—]?\\s*(.*)\$',
  );

  static final RegExp _pureDigits = RegExp(r'^[0-9０-９\s]+$');
  static final RegExp _pureSymbols =
      RegExp(r'^[\s\p{P}\p{S}]+$', unicode: true);
  static final RegExp _hasContent = RegExp(r'[\u4e00-\u9fffA-Za-z0-9]');

  bool get isCustomInvalid {
    final String? pattern = customPattern;
    if (pattern == null || pattern.trim().isEmpty) return false;
    return _compileCustom() == null;
  }

  RegExp? _compileCustom() {
    final String? pattern = customPattern;
    if (pattern == null || pattern.trim().isEmpty) return null;
    final String key = '${customFlags.contains('i') ? 'i' : ''}'
        '${customFlags.contains('m') ? 'm' : ''}\u0000$pattern';
    final _CustomPatternCache? cached = _customPatternCaches[this];
    if (cached != null && cached.key == key) return cached.regExp;
    RegExp? compiled;
    try {
      debugChapterRuleCompileCount++;
      compiled = RegExp(
        pattern,
        caseSensitive: !customFlags.contains('i'),
        multiLine: customFlags.contains('m'),
      );
    } on FormatException {
      compiled = null;
    }
    _customPatternCaches[this] = _CustomPatternCache(key, compiled);
    return compiled;
  }

  /// [line] 应开启新章或新卷时返回匹配。
  ChapterLineMatch? match(String line) {
    if (customPattern != null && customPattern!.trim().isNotEmpty) {
      final ChapterLineMatch? custom = _matchCustom(line);
      if (custom != null) return custom;
    }

    String text = line.trim();
    if (text.startsWith('\uFEFF')) text = text.substring(1);
    text = _normalizeSpaces(text);
    if (text.isEmpty) return null;
    if (text.runes.length > 60) return null;
    if (_pureDigits.hasMatch(text)) return null;
    if (_pureSymbols.hasMatch(text)) return null;
    if (!_hasContent.hasMatch(text)) return null;
    if (_endsLikeProse(text)) return null;

    if (_countMarkers(text) > 1) return null;

    if (!strict) {
      String stripped = text;
      for (int i = 0; i < 3; i++) {
        final String next = stripped
            .replaceFirst(RegExp(_prefixPattern, caseSensitive: false), '')
            .replaceFirst(RegExp(r'^[【（(\[]\s*'), '')
            .trim();
        if (next == stripped) break;
        stripped = next;
      }
      text = stripped;
      if (text.isEmpty) return null;
    }

    if (!strict && specialNames.contains(text)) {
      return ChapterLineMatch(
        kind: ChapterLineKind.chapter,
        title: text,
        rawTitle: line.trim(),
        isSpecial: true,
      );
    }

    final RegExpMatch? cn = _cnMarker.firstMatch(text);
    if (cn != null) {
      final String number = cn.group(1) ?? '';
      final String unit = cn.group(2) ?? '';
      final String rest = (cn.group(3) ?? '').trim();
      if (rest.isNotEmpty && '$_chapterUnits$_volumeUnits'.contains(rest[0])) {
        return null;
      }
      if (_hasInnerMarker(rest)) return null;
      if (strict && _containsInnerPunctuation(rest)) return null;
      final String title = _cleanTitle('第$number$unit $rest');
      final bool isVolume = _volumeUnits.contains(unit);
      return ChapterLineMatch(
        kind: isVolume ? ChapterLineKind.volume : ChapterLineKind.chapter,
        title: title,
        rawTitle: line.trim(),
        volumeName: isVolume ? title : null,
      );
    }

    final RegExpMatch? en = _englishMarker.firstMatch(text);
    if (en != null) {
      final String rest = (en.group(3) ?? '').trim();
      if (rest.isNotEmpty && !_hasContent.hasMatch(rest) && rest.length > 2) {
        return null;
      }
      final String title =
          _cleanTitle('${_capitalize(en.group(1)!)} ${en.group(2)} $rest');
      return ChapterLineMatch(
        kind: ChapterLineKind.chapter,
        title: title,
        rawTitle: line.trim(),
      );
    }

    if (!strict) {
      final RegExpMatch? extra = _extraMarker.firstMatch(text);
      if (extra != null) {
        final String num = (extra.group(1) ?? '').trim();
        final String rest = (extra.group(2) ?? '').trim();
        final String title =
            _cleanTitle('番外${num.isEmpty ? '' : ' $num'} $rest');
        return ChapterLineMatch(
          kind: ChapterLineKind.chapter,
          title: title,
          rawTitle: line.trim(),
          isSpecial: true,
        );
      }
    }

    return null;
  }

  ChapterLineMatch? _matchCustom(String line) {
    final RegExp? re = _compileCustom();
    if (re == null) return null;
    final RegExpMatch? m = re.firstMatch(line);
    if (m == null) return null;
    final String title =
        (m.groupCount >= 1 ? (m.group(1) ?? '') : m.group(0) ?? '').trim();
    if (title.isEmpty) return null;
    return ChapterLineMatch(
      kind: ChapterLineKind.chapter,
      title: _cleanTitle(title),
      rawTitle: line.trim(),
      isSpecial: true,
    );
  }

  static bool _endsLikeProse(String text) {
    if (text.isEmpty) return false;
    final String last = text[text.length - 1];
    return _sentenceEnders.contains(last) || _closingQuotes.contains(last);
  }

  static bool _containsInnerPunctuation(String s) =>
      s.contains('。') || s.contains('，') || s.contains('？') || s.contains('！');

  static bool _hasInnerMarker(String text) {
    if (text.isEmpty) return false;
    final RegExp marker = RegExp(
      '第\\s*$_number\\s*[$_chapterUnits$_volumeUnits]',
    );
    final int count = marker.allMatches(text).length;
    if (count >= 2) return true;
    if (count == 1 && (text.contains('…') || text.contains('...'))) return true;
    return false;
  }

  static int _countMarkers(String text) {
    int count = 0;
    for (final Match _ in _cnMarker.allMatches(text)) {
      count++;
    }
    for (final Match _ in _englishMarker.allMatches(text)) {
      count++;
    }
    return count;
  }

  static String _normalizeSpaces(String s) =>
      s.replaceAll('\u3000', ' ').replaceAll(RegExp(r'[ \t]+'), ' ');

  static String _cleanTitle(String s) {
    String out = _normalizeSpaces(s);
    out = out.replaceAll(RegExp(r'\s*[：:.、\-—]+\s*$'), '');
    out = out.replaceAll(RegExp(r'^[\s：:.、\-—]+'), '');
    return out.trim();
  }

  static String _capitalize(String s) =>
      s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1).toLowerCase()}';

  static const List<String> supportedFormats = <String>[
    '第{数字}章 / 节 / 回 / 话 / 篇 / 集 / 幕',
    '第{数字}卷 / 部（识别为分卷）',
    '阿拉伯数字与中文数字混用（第一百二十三章）',
    '前缀：正文、VIP、最新章节、章节目录、【、（',
    '后缀分隔：空格、全角空格、冒号、点、顿号、短横线',
    '英文：Chapter / Section / Part + 阿拉伯或罗马数字',
    '特殊名：序章、序言、楔子、引子、前言、后记、尾声、终章、番外…',
    '番外形式：番外一、番外 1、番外：xxx',
  ];
}
