import 'dart:convert';

bool _hasRule(String? rule) {
  final String v = (rule ?? '').trim();
  return v.isNotEmpty && v.toLowerCase() != 'null';
}

/// 书源状态。
enum SourceStatus {
  unchecked('unchecked', '未校验'),
  available('available', '可用'),
  limited('limited', '兼容受限'),
  broken('broken', '失效'),
  disabled('disabled', '已禁用');

  const SourceStatus(this.id, this.label);
  final String id;
  final String label;

  static SourceStatus fromId(String? id) => SourceStatus.values.firstWhere(
        (SourceStatus s) => s.id == id,
        orElse: () => SourceStatus.unchecked,
      );
}

/// 搜索规则（对应 legado 的 `ruleSearch`）。
class SearchRule {
  const SearchRule({
    this.checkKeyWord,
    this.bookList,
    this.name,
    this.author,
    this.intro,
    this.kind,
    this.lastChapter,
    this.updateTime,
    this.bookUrl,
    this.coverUrl,
    this.wordCount,
  });

  final String? checkKeyWord;
  final String? bookList;
  final String? name;
  final String? author;
  final String? intro;
  final String? kind;
  final String? lastChapter;
  final String? updateTime;
  final String? bookUrl;
  final String? coverUrl;
  final String? wordCount;

  bool get isValid => _hasRule(bookList) && _hasRule(bookUrl);

  Map<String, Object?> toJson() => <String, Object?>{
        'checkKeyWord': checkKeyWord,
        'bookList': bookList,
        'name': name,
        'author': author,
        'intro': intro,
        'kind': kind,
        'lastChapter': lastChapter,
        'updateTime': updateTime,
        'bookUrl': bookUrl,
        'coverUrl': coverUrl,
        'wordCount': wordCount,
      };

  factory SearchRule.fromJson(Map<String, Object?>? j) => SearchRule(
        checkKeyWord: j?['checkKeyWord'] as String?,
        bookList: j?['bookList'] as String?,
        name: j?['name'] as String?,
        author: j?['author'] as String?,
        intro: j?['intro'] as String?,
        kind: j?['kind'] as String?,
        lastChapter: j?['lastChapter'] as String?,
        updateTime: j?['updateTime'] as String?,
        bookUrl: j?['bookUrl'] as String?,
        coverUrl: j?['coverUrl'] as String?,
        wordCount: j?['wordCount'] as String?,
      );
}

class BookInfoRule {
  const BookInfoRule({
    this.init,
    this.name,
    this.author,
    this.intro,
    this.kind,
    this.lastChapter,
    this.updateTime,
    this.coverUrl,
    this.tocUrl,
    this.wordCount,
    this.canReName,
  });

  final String? init;
  final String? name;
  final String? author;
  final String? intro;
  final String? kind;
  final String? lastChapter;
  final String? updateTime;
  final String? coverUrl;
  final String? tocUrl;
  final String? wordCount;
  final String? canReName;

  Map<String, Object?> toJson() => <String, Object?>{
        'init': init,
        'name': name,
        'author': author,
        'intro': intro,
        'kind': kind,
        'lastChapter': lastChapter,
        'updateTime': updateTime,
        'coverUrl': coverUrl,
        'tocUrl': tocUrl,
        'wordCount': wordCount,
        'canReName': canReName,
      };

  factory BookInfoRule.fromJson(Map<String, Object?>? j) => BookInfoRule(
        init: j?['init'] as String?,
        name: j?['name'] as String?,
        author: j?['author'] as String?,
        intro: j?['intro'] as String?,
        kind: j?['kind'] as String?,
        lastChapter: j?['lastChapter'] as String?,
        updateTime: j?['updateTime'] as String?,
        coverUrl: j?['coverUrl'] as String?,
        tocUrl: j?['tocUrl'] as String?,
        wordCount: j?['wordCount'] as String?,
        canReName: j?['canReName'] as String?,
      );
}

class TocRule {
  const TocRule({
    this.list,
    this.name,
    this.url,
    this.formatJs,
    this.isVolume,
    this.isVip,
    this.updateTime,
    this.nextTocUrl,
  });

  final String? list;
  final String? name;
  final String? url;
  final String? formatJs;
  final String? isVolume;
  final String? isVip;
  final String? updateTime;
  final String? nextTocUrl;

  bool get isValid => _hasRule(list);

  Map<String, Object?> toJson() => <String, Object?>{
        'list': list,
        'name': name,
        'url': url,
        'formatJs': formatJs,
        'isVolume': isVolume,
        'isVip': isVip,
        'updateTime': updateTime,
        'nextTocUrl': nextTocUrl,
      };

  factory TocRule.fromJson(Map<String, Object?>? j) => TocRule(
        list: (j?['list'] ?? j?['chapterList']) as String?,
        name: (j?['name'] ?? j?['chapterName']) as String?,
        url: (j?['url'] ?? j?['chapterUrl']) as String?,
        formatJs: j?['formatJs'] as String?,
        isVolume: j?['isVolume'] as String?,
        isVip: j?['isVip'] as String?,
        updateTime: j?['updateTime'] as String?,
        nextTocUrl: j?['nextTocUrl'] as String?,
      );
}

class ContentRule {
  const ContentRule({
    this.content,
    this.title,
    this.nextContentUrl,
    this.webJs,
    this.sourceRegex,
    this.replaceRegex,
    this.imageStyle,
  });

  final String? content;
  final String? title;
  final String? nextContentUrl;
  final String? webJs;
  final String? sourceRegex;
  final String? replaceRegex;
  final String? imageStyle;

  bool get isValid => _hasRule(content);

  Map<String, Object?> toJson() => <String, Object?>{
        'content': content,
        'title': title,
        'nextContentUrl': nextContentUrl,
        'webJs': webJs,
        'sourceRegex': sourceRegex,
        'replaceRegex': replaceRegex,
        'imageStyle': imageStyle,
      };

  factory ContentRule.fromJson(Map<String, Object?>? j) => ContentRule(
        content: j?['content'] as String?,
        title: j?['title'] as String?,
        nextContentUrl: j?['nextContentUrl'] as String?,
        webJs: j?['webJs'] as String?,
        sourceRegex: j?['sourceRegex'] as String?,
        replaceRegex: j?['replaceRegex'] as String?,
        imageStyle: j?['imageStyle'] as String?,
      );
}

/// 发现规则；用于探索页和书库推荐。
class ExploreRule {
  const ExploreRule(
      {this.bookList,
      this.url,
      this.name,
      this.author,
      this.intro,
      this.kind,
      this.coverUrl,
      this.lastChapter,
      this.updateTime,
      this.bookUrl,
      this.wordCount});

  final String? bookList;
  final String? url;
  final String? name;
  final String? author;
  final String? intro;
  final String? kind;
  final String? coverUrl;
  final String? lastChapter;
  final String? updateTime;
  final String? bookUrl;
  final String? wordCount;

  Map<String, Object?> toJson() => <String, Object?>{
        'bookList': bookList,
        'url': url,
        'name': name,
        'author': author,
        'intro': intro,
        'kind': kind,
        'coverUrl': coverUrl,
        'lastChapter': lastChapter,
        'updateTime': updateTime,
        'bookUrl': bookUrl,
        'wordCount': wordCount,
      };

  factory ExploreRule.fromJson(Map<String, Object?>? j) => ExploreRule(
        bookList: j?['bookList'] as String?,
        url: j?['url'] as String?,
        name: j?['name'] as String?,
        author: j?['author'] as String?,
        intro: j?['intro'] as String?,
        kind: j?['kind'] as String?,
        coverUrl: j?['coverUrl'] as String?,
        lastChapter: j?['lastChapter'] as String?,
        updateTime: j?['updateTime'] as String?,
        bookUrl: j?['bookUrl'] as String?,
        wordCount: j?['wordCount'] as String?,
      );
}

/// 书源内部模型；legado 原始 JSON 仅在 mapper 中出现。
class KomoBookSource {
  const KomoBookSource({
    required this.url,
    required this.name,
    required this.addedAt,
    required this.updatedAt,
    this.group = '默认',
    this.type = 1,
    this.comment,
    this.enabled = true,
    this.enabledExplore = false,
    this.header = const <String, String>{},
    this.cookie = '',
    this.loginUrl,
    this.loginUi,
    this.loginCheckJs,
    this.searchUrl,
    this.search = const SearchRule(),
    this.exploreUrl,
    this.explore = const ExploreRule(),
    this.bookInfo = const BookInfoRule(),
    this.toc = const TocRule(),
    this.content = const ContentRule(),
    this.status = SourceStatus.unchecked,
    this.limitedFeatures = const <String>[],
    this.lastCheckedAt,
    this.lastError,
    this.respondTime = 0,
    this.weight = 0,
    this.customOrder = 0,
  });

  /// `bookSourceUrl`，同时作为主键。
  final String url;
  final String name;
  final String group;
  final int type;
  final String? comment;
  final bool enabled;
  final bool enabledExplore;
  final Map<String, String> header;

  /// legado 的 `cookie`，每次请求作为 Cookie 头发送。
  final String cookie;
  final String? loginUrl;
  final String? loginUi;
  final String? loginCheckJs;

  final String? searchUrl;
  final SearchRule search;

  final String? exploreUrl;
  final ExploreRule explore;

  final BookInfoRule bookInfo;
  final TocRule toc;
  final ContentRule content;

  final SourceStatus status;
  final List<String> limitedFeatures;
  final DateTime? lastCheckedAt;
  final String? lastError;
  final int respondTime;
  final int weight;
  final int customOrder;
  final DateTime addedAt;
  final DateTime updatedAt;

  String get id => url;

  bool get isUsable => enabled && status != SourceStatus.broken;

  bool get hasSearch => _hasRule(searchUrl) && search.isValid;

  bool get hasExplore => _hasRule(exploreUrl) && _hasRule(explore.bookList);

  /// 导入与编辑共用的校验。
  List<String> validate() {
    final List<String> issues = <String>[];
    if (name.trim().isEmpty) issues.add('缺少书源名称');
    if (url.trim().isEmpty) issues.add('缺少书源 URL');
    if (!hasSearch && !hasExplore) issues.add('至少需要一组搜索或发现规则');
    if (hasSearch && !search.isValid) issues.add('搜索规则缺少书籍列表或详情页 URL');
    if (hasSearch && (search.name ?? '').isEmpty) issues.add('搜索规则缺少书名');
    if ((bookInfo.tocUrl ?? '').isEmpty && !hasExplore && !hasSearch) {
      issues.add('缺少目录页 URL 规则');
    }
    return issues;
  }

  KomoBookSource copyWith({
    String? name,
    String? group,
    String? comment,
    bool? enabled,
    bool? enabledExplore,
    Map<String, String>? header,
    String? cookie,
    String? searchUrl,
    SearchRule? search,
    String? exploreUrl,
    ExploreRule? explore,
    BookInfoRule? bookInfo,
    TocRule? toc,
    ContentRule? content,
    SourceStatus? status,
    List<String>? limitedFeatures,
    DateTime? lastCheckedAt,
    String? lastError,
    int? respondTime,
    int? weight,
    int? customOrder,
  }) {
    return KomoBookSource(
      url: url,
      name: name ?? this.name,
      group: group ?? this.group,
      type: type,
      comment: comment ?? this.comment,
      enabled: enabled ?? this.enabled,
      enabledExplore: enabledExplore ?? this.enabledExplore,
      header: header ?? this.header,
      cookie: cookie ?? this.cookie,
      loginUrl: loginUrl,
      loginUi: loginUi,
      loginCheckJs: loginCheckJs,
      searchUrl: searchUrl ?? this.searchUrl,
      search: search ?? this.search,
      exploreUrl: exploreUrl ?? this.exploreUrl,
      explore: explore ?? this.explore,
      bookInfo: bookInfo ?? this.bookInfo,
      toc: toc ?? this.toc,
      content: content ?? this.content,
      status: status ?? this.status,
      limitedFeatures: limitedFeatures ?? this.limitedFeatures,
      lastCheckedAt: lastCheckedAt ?? this.lastCheckedAt,
      lastError: lastError ?? this.lastError,
      respondTime: respondTime ?? this.respondTime,
      weight: weight ?? this.weight,
      customOrder: customOrder ?? this.customOrder,
      addedAt: addedAt,
      updatedAt: DateTime.now(),
    );
  }

  Map<String, Object?> toMap() => <String, Object?>{
        'url': url,
        'name': name,
        'grp': group,
        'type': type,
        'comment': comment,
        'enabled': enabled ? 1 : 0,
        'enabledExplore': enabledExplore ? 1 : 0,
        'header': jsonEncode(header),
        'cookie': cookie,
        'loginUrl': loginUrl,
        'loginUi': loginUi,
        'loginCheckJs': loginCheckJs,
        'searchUrl': searchUrl,
        'searchRule': jsonEncode(search.toJson()),
        'exploreUrl': exploreUrl,
        'exploreRule': jsonEncode(explore.toJson()),
        'bookInfoRule': jsonEncode(bookInfo.toJson()),
        'tocRule': jsonEncode(toc.toJson()),
        'contentRule': jsonEncode(content.toJson()),
        'status': status.id,
        'limitedFeatures': jsonEncode(limitedFeatures),
        'lastCheckedAt': lastCheckedAt?.millisecondsSinceEpoch,
        'lastError': lastError,
        'respondTime': respondTime,
        'weight': weight,
        'customOrder': customOrder,
        'addedAt': addedAt.millisecondsSinceEpoch,
        'updatedAt': updatedAt.millisecondsSinceEpoch,
      };

  factory KomoBookSource.fromMap(Map<String, Object?> m) => KomoBookSource(
        url: m['url'] as String,
        name: (m['name'] as String?) ?? '',
        group: (m['grp'] as String?) ?? '默认',
        type: (m['type'] as int?) ?? 1,
        comment: m['comment'] as String?,
        enabled: (m['enabled'] as int?) != 0,
        enabledExplore: (m['enabledExplore'] as int?) == 1,
        header: _decodeMap(m['header']),
        cookie: (m['cookie'] as String?) ?? '',
        loginUrl: m['loginUrl'] as String?,
        loginUi: m['loginUi'] as String?,
        loginCheckJs: m['loginCheckJs'] as String?,
        searchUrl: m['searchUrl'] as String?,
        search: SearchRule.fromJson(_decodeRuleMap(m['searchRule'])),
        exploreUrl: m['exploreUrl'] as String?,
        explore: ExploreRule.fromJson(_decodeRuleMap(m['exploreRule'])),
        bookInfo: BookInfoRule.fromJson(_decodeRuleMap(m['bookInfoRule'])),
        toc: TocRule.fromJson(_decodeRuleMap(m['tocRule'])),
        content: ContentRule.fromJson(_decodeRuleMap(m['contentRule'])),
        status: SourceStatus.fromId(m['status'] as String?),
        limitedFeatures: _decodeList(m['limitedFeatures']),
        lastCheckedAt: m['lastCheckedAt'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(m['lastCheckedAt'] as int),
        lastError: m['lastError'] as String?,
        respondTime: (m['respondTime'] as int?) ?? 0,
        weight: (m['weight'] as int?) ?? 0,
        customOrder: (m['customOrder'] as int?) ?? 0,
        addedAt: DateTime.fromMillisecondsSinceEpoch(
          (m['addedAt'] as int?) ?? 0,
        ),
        updatedAt: DateTime.fromMillisecondsSinceEpoch(
          (m['updatedAt'] as int?) ?? 0,
        ),
      );
}

Map<String, String> _decodeMap(Object? raw) {
  if (raw is! String || raw.isEmpty) return const <String, String>{};
  try {
    final Object? decoded = jsonDecode(raw);
    if (decoded is Map) {
      return decoded
          .map((Object? k, Object? v) => MapEntry<String, String>('$k', '$v'));
    }
  } catch (_) {}
  return const <String, String>{};
}

Map<String, Object?> _decodeRuleMap(Object? raw) {
  if (raw is! String || raw.isEmpty) return const <String, Object?>{};
  try {
    final Object? decoded = jsonDecode(raw);
    if (decoded is Map) {
      return decoded.map(
        (Object? k, Object? v) => MapEntry<String, Object?>('$k', v),
      );
    }
  } catch (_) {}
  return const <String, Object?>{};
}

List<String> _decodeList(Object? raw) {
  if (raw is! String || raw.isEmpty) return const <String>[];
  try {
    final Object? decoded = jsonDecode(raw);
    if (decoded is List) return decoded.map((Object? e) => '$e').toList();
  } catch (_) {}
  return const <String>[];
}

/// 书源搜索返回的书籍。
class SourceBook {
  const SourceBook({
    required this.sourceId,
    required this.sourceName,
    required this.title,
    this.author = '',
    this.intro = '',
    this.kind = '',
    this.lastChapter = '',
    this.updateTime = '',
    this.url = '',
    this.coverUrl = '',
    this.wordCount = '',
  });

  final String sourceId;
  final String sourceName;
  final String title;
  final String author;
  final String intro;
  final String kind;
  final String lastChapter;
  final String updateTime;
  final String url;
  final String coverUrl;
  final String wordCount;

  String get key => '$sourceId::$url';
}

/// 书源返回的章节。
class SourceChapter {
  const SourceChapter({
    required this.title,
    required this.url,
    this.isVolume = false,
    this.isVip = false,
    this.updateTime,
  });

  final String title;
  final String url;
  final bool isVolume;
  final bool isVip;
  final String? updateTime;
}
