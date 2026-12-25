import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../../../core/js_runtime/js_sandbox.dart';
import '../../../core/rule_engine/rule_evaluator.dart';
import '../../../core/rule_engine/rule_types.dart';
import '../../../core/utils/errors.dart';
import '../../../core/utils/logger.dart';
import '../../../shared/models/book_source.dart';
import 'source_http.dart';

class _TocCandidate {
  const _TocCandidate(this.element, this.score, this.depth, this.chapterLike);

  final dom.Element element;
  final int score;
  final int depth;
  final int chapterLike;
}

class _SourceRequest {
  const _SourceRequest({
    required this.url,
    required this.method,
    required this.headers,
    this.body,
    this.charset,
    this.bodyJs,
  });

  final String url;
  final String method;
  final Map<String, String> headers;
  final String? body;
  final String? charset;
  final String? bodyJs;
}

/// 发现目录项（解析自 `exploreUrl`）。
class ExploreCatalogItem {
  const ExploreCatalogItem({required this.title, required this.url});

  final String title;
  final String url;

  bool get supportsPaging => url.contains('{{page}}');
}

class _BookListRules {
  const _BookListRules({
    required this.bookList,
    required this.bookUrl,
    required this.name,
    required this.author,
    required this.intro,
    required this.kind,
    required this.lastChapter,
    required this.updateTime,
    required this.coverUrl,
    required this.wordCount,
  });

  factory _BookListRules.fromSearch(SearchRule r) => _BookListRules(
        bookList: r.bookList,
        bookUrl: r.bookUrl,
        name: r.name,
        author: r.author,
        intro: r.intro,
        kind: r.kind,
        lastChapter: r.lastChapter,
        updateTime: r.updateTime,
        coverUrl: r.coverUrl,
        wordCount: r.wordCount,
      );

  factory _BookListRules.fromExplore(ExploreRule r) => _BookListRules(
        bookList: r.bookList,
        bookUrl: r.bookUrl,
        name: r.name,
        author: r.author,
        intro: r.intro,
        kind: r.kind,
        lastChapter: r.lastChapter,
        updateTime: r.updateTime,
        coverUrl: r.coverUrl,
        wordCount: r.wordCount,
      );

  final String? bookList;
  final String? bookUrl;
  final String? name;
  final String? author;
  final String? intro;
  final String? kind;
  final String? lastChapter;
  final String? updateTime;
  final String? coverUrl;
  final String? wordCount;
}

/// 执行书源：搜索 → 详情 → 目录 → 正文。
class SourceService {
  SourceService({SourceHttp? http, JsSandbox? sandbox})
      : http = http ?? SourceHttp(),
        _sandbox = sandbox ?? JsSandbox() {
    _evaluator = RuleEvaluator(js: _sandbox);
  }

  final SourceHttp http;
  final JsSandbox _sandbox;
  late final RuleEvaluator _evaluator;

  int searchTimeoutSeconds = 15;
  int networkTimeoutSeconds = 15;
  int retryCount = 1;

  RuleEvaluator get evaluator => _evaluator;

  void applyResourceSettings({
    required int searchTimeout,
    required int networkTimeout,
    required int retry,
    required int intervalMs,
  }) {
    searchTimeoutSeconds = searchTimeout;
    networkTimeoutSeconds = networkTimeout;
    retryCount = retry;
    http
      ..timeout = Duration(seconds: networkTimeout)
      ..retries = retry
      ..minInterval = Duration(milliseconds: intervalMs);
  }

  // ---- search ----

  Future<List<SourceBook>> search(
    KomoBookSource source,
    String key, {
    int page = 1,
    void Function(String message)? onStep,
  }) async {
    if (!source.hasSearch) {
      throw RuleException(
        '该书源未配置可用的搜索规则',
        sourceName: source.name,
        ruleName: 'searchUrl',
      );
    }
    final Map<String, Object?> variables = <String, Object?>{};
    final _SourceRequest request =
        await _resolveSearchRequest(source, key, page, variables: variables);
    onStep?.call('请求搜索页：${request.method} ${request.url}');
    return _fetchBooks(
      source,
      _BookListRules.fromSearch(source.search),
      request,
      page,
      variables: variables,
      onStep: onStep,
    );
  }

  /// 解析 exploreUrl 为分类目录：文本行（名称::url）或 JSON，也支持 <js>/@js: 脚本。
  Future<List<ExploreCatalogItem>> exploreCatalog(
    KomoBookSource source,
  ) async {
    final String expression = source.exploreUrl!;
    String produced = '';
    final RegExpMatch? block = _searchJsBlock.firstMatch(expression);
    if (block != null) {
      produced = await _runUrlScript(block.group(1)!, source, '', 1);
    } else if (_jsPrefix.hasMatch(expression)) {
      produced = await _runUrlScript(
        expression.replaceFirst(_jsPrefix, ''),
        source,
        '',
        1,
      );
    }
    final String raw = (produced.isNotEmpty ? produced : expression).trim();
    final List<ExploreCatalogItem> items = <ExploreCatalogItem>[];

    if (raw.startsWith('[') || raw.startsWith('{')) {
      Object? decoded;
      try {
        decoded = jsonDecode(raw);
      } on FormatException {
        try {
          decoded = jsonDecode(
              raw.replaceAllMapped(_trailingComma, (Match m) => m.group(1)!));
        } on FormatException {
          // 去尾逗号后仍无法解析，按空结果处理。
        }
      }
      final List<Object?> list =
          decoded is List ? decoded : <Object?>[if (decoded is Map) decoded];
      for (final Object? entry in list) {
        if (entry is! Map) continue;
        final String url = '${entry['url'] ?? ''}'.trim();
        if (url.isEmpty) continue;
        final String title = '${entry['title'] ?? entry['name'] ?? ''}'.trim();
        items.add(ExploreCatalogItem(
          title: title.isEmpty ? '分类 ${items.length + 1}' : title,
          url: url,
        ));
      }
    }

    if (items.isEmpty) {
      for (final String part in raw.split(RegExp(r'\n|&&'))) {
        final String entry = part.trim();
        if (entry.isEmpty) continue;
        final int sep = entry.indexOf('::');
        final String title = sep > 0 ? entry.substring(0, sep).trim() : '';
        final String url = sep > 0 ? entry.substring(sep + 2).trim() : entry;
        final String resolved = _absoluteUrl(source.url, url);
        if (!_isHttpUrl(resolved)) {
          log.w('source', '发现目录条目无效，已跳过：${title.isEmpty ? entry : title}');
          continue;
        }
        items.add(ExploreCatalogItem(
          title: title.isEmpty ? '分类 ${items.length + 1}' : title,
          url: url,
        ));
      }
    }

    if (items.isEmpty) {
      throw RuleException(
        '发现地址没有可用的分类（exploreUrl 为空或格式不合法）',
        ruleName: 'exploreUrl',
        sourceName: source.name,
      );
    }
    return items;
  }

  /// 拉取发现分类的书籍列表，{{page}} 由 exploreUrl 模板处理。
  Future<List<SourceBook>> explore(
    KomoBookSource source,
    ExploreCatalogItem item, {
    int page = 1,
  }) async {
    if (!source.hasExplore) {
      throw RuleException(
        '该书源未配置发现规则',
        sourceName: source.name,
        ruleName: 'exploreUrl',
      );
    }
    final _SourceRequest request =
        await _requestFromUrl(source, item.url, page, ruleName: 'exploreUrl');
    final Map<String, Object?> variables = <String, Object?>{};
    return _fetchBooks(
      source,
      _BookListRules.fromExplore(source.explore),
      request,
      page,
      listRuleKey: 'ruleExplore',
      variables: variables,
    );
  }

  Future<List<SourceBook>> _fetchBooks(
    KomoBookSource source,
    _BookListRules rules,
    _SourceRequest request,
    int page, {
    String listRuleKey = 'ruleSearch',
    Map<String, Object?>? variables,
    void Function(String message)? onStep,
  }) async {
    SourceResponse response = await http.get(
      request.url,
      headers: request.headers,
      method: request.method,
      rawBody: request.body,
      charset: request.charset,
      cookieHeader: source.cookie,
      overrideTimeoutSeconds: searchTimeoutSeconds,
    );
    if ((request.bodyJs ?? '').isNotEmpty) {
      try {
        final Object? patched = await _sandbox.evaluate(
          script: request.bodyJs!,
          bindings: <String, Object?>{
            'result': response.body,
            'baseUrl': response.url,
          },
          variables: variables,
        );
        if (patched is String && patched.isNotEmpty) {
          response = SourceResponse(
            body: patched,
            url: response.url,
            statusCode: response.statusCode,
            elapsed: response.elapsed,
            bytes: response.bytes,
          );
        }
      } on JsSandboxException catch (e) {
        log.w('source', '搜索 bodyJs 执行失败，使用原始响应：${e.message}');
      }
    }

    final RuleNode root = _rootOf(response.body);
    final RuleEnv pageEnv = RuleEnv(
      baseUrl: response.url,
      key: '',
      page: page,
      searchPage: page,
      sourceName: source.name,
      variables: variables,
      source: <String, Object?>{
        'url': source.url,
        'name': source.name,
      },
    );
    final List<RuleNode> nodes = await _evaluator.select(
      rules.bookList,
      root,
      pageEnv.child(ruleName: '规则·书籍列表'),
    );
    onStep?.call('书籍列表规则命中 ${nodes.length} 个节点');
    if (nodes.isEmpty) {
      throw RuleException(
        '规则未匹配到内容（书籍列表为空）',
        ruleName: '$listRuleKey.bookList',
        sourceName: source.name,
        url: response.url,
      );
    }

    final List<SourceBook> books = <SourceBook>[];
    final Set<String> seen = <String>{};
    int skippedNoUrl = 0;
    for (final RuleNode node in nodes) {
      final String title = await _text(rules.name, node, pageEnv) ?? '';
      if (title.isEmpty) continue;
      String href = await _text(rules.bookUrl, node, pageEnv) ?? '';
      if (href.isNotEmpty) {
        href = _absoluteUrl(response.url, href);
      }
      if (!_isHttpUrl(href)) {
        final String recovered =
            await _recoverBookUrl(node, title, response.url, pageEnv);
        if (_isHttpUrl(recovered)) {
          href = recovered;
        } else {
          skippedNoUrl++;
          continue;
        }
      }
      final String dedupeKey = href.isNotEmpty ? href : 'title:$title';
      if (!seen.add(dedupeKey)) continue;
      String cover = _absoluteUrl(
        response.url,
        await _text(rules.coverUrl, node, pageEnv) ?? '',
      );
      if (cover.isEmpty) {
        cover = await _coverFromListNode(node, response.url);
      }
      books.add(
        SourceBook(
          sourceId: source.url,
          sourceName: source.name,
          title: title,
          author: await _text(rules.author, node, pageEnv) ?? '',
          intro: await _text(rules.intro, node, pageEnv) ?? '',
          kind: await _text(rules.kind, node, pageEnv) ?? '',
          lastChapter: await _text(rules.lastChapter, node, pageEnv) ?? '',
          updateTime: await _text(rules.updateTime, node, pageEnv) ?? '',
          coverUrl: cover,
          wordCount: await _text(rules.wordCount, node, pageEnv) ?? '',
          url: href,
        ),
      );
    }
    if (books.isEmpty) {
      throw RuleException(
        skippedNoUrl > 0
            ? '解析到标题但详情地址无效（$skippedNoUrl 条），请检查书源的 bookUrl 规则'
            : '共 ${nodes.length} 个节点但没有解析出书名',
        ruleName:
            skippedNoUrl > 0 ? '$listRuleKey.bookUrl' : '$listRuleKey.name',
        sourceName: source.name,
        url: response.url,
      );
    }
    if (skippedNoUrl > 0) {
      log.w('source', '《${source.name}》跳过 $skippedNoUrl 条无详情地址的结果');
    }
    return books;
  }

  static final RegExp _searchJsBlock =
      RegExp(r'<js>([\s\S]*?)</js>', caseSensitive: false);

  static final RegExp _jsPrefix = RegExp(r'^\s*@js:', caseSensitive: false);

  /// 移除 JSON 尾逗号（部分书源写法宽松）。
  static final RegExp _trailingComma = RegExp(r',\s*([\]}])');

  /// 拆分 legado 的 "url,{json options}"；仅当 ,{ 后可解析为 JSON 对象时视为选项。
  static (String, Map<String, Object?>?) _splitUrlOptions(String raw) {
    int index = raw.indexOf(',{');
    while (index >= 0) {
      final String candidate = raw.substring(index + 1).trim();
      try {
        final Object? decoded = jsonDecode(candidate);
        if (decoded is Map) {
          return (
            raw.substring(0, index).trim(),
            decoded.map(
                (Object? k, Object? v) => MapEntry<String, Object?>('$k', v)),
          );
        }
      } catch (_) {}
      index = raw.indexOf(',{', index + 2);
    }
    return (raw.trim(), null);
  }

  Future<_SourceRequest> _resolveSearchRequest(
    KomoBookSource source,
    String key,
    int page, {
    Map<String, Object?>? variables,
  }) async {
    final String expression = source.searchUrl!;
    String produced = '';

    final RegExpMatch? block = _searchJsBlock.firstMatch(expression);
    if (block != null) {
      produced = await _runUrlScript(block.group(1)!, source, key, page,
          variables: variables);
    } else if (_jsPrefix.hasMatch(expression)) {
      produced = await _runUrlScript(
        expression.replaceFirst(_jsPrefix, ''),
        source,
        key,
        page,
        variables: variables,
      );
    }

    final String raw = produced.isNotEmpty ? produced : expression;
    return _requestFromUrl(
      source,
      raw,
      page,
      ruleName: 'searchUrl',
      key: Uri.encodeComponent(key),
    );
  }

  Future<_SourceRequest> _requestFromUrl(
    KomoBookSource source,
    String raw,
    int page, {
    required String ruleName,
    String key = '',
  }) async {
    final (String urlTemplate, Map<String, Object?>? options) =
        _splitUrlOptions(raw);

    final RuleEnv env = RuleEnv(
      baseUrl: source.url,
      key: key,
      page: page,
      searchPage: page,
    );
    final String url = _absoluteUrl(
      source.url,
      RuleEvaluator.expandTemplate(urlTemplate, env),
    );
    if (!_isHttpUrl(url)) {
      throw RuleException(
        '地址无效：$url',
        ruleName: ruleName,
        sourceName: source.name,
        url: url,
      );
    }
    final String method =
        '${options?['method'] ?? 'GET'}'.toUpperCase() == 'POST'
            ? 'POST'
            : 'GET';
    final String? bodyTemplate = options?['body'] as String?;
    final String? body = bodyTemplate == null || bodyTemplate.isEmpty
        ? null
        : RuleEvaluator.expandTemplate(bodyTemplate, env);
    final String? charset = options?['charset'] as String?;
    final String? bodyJs = options?['bodyJs'] as String?;
    final Map<String, String> headers = <String, String>{
      ...source.header,
      if (options?['headers'] is Map)
        for (final MapEntry<Object?, Object?> e
            in (options!['headers'] as Map).entries)
          '${e.key}': '${e.value}',
    };

    return _SourceRequest(
      url: url,
      method: method,
      body: body,
      charset: charset,
      headers: headers,
      bodyJs: bodyJs,
    );
  }

  static final RegExp _navChapterTitle = RegExp(
    r'^(首页|上一页|下一页|上页|下页|目录|章节目录|返回|返回目录|加入书架|'
    r'投票推荐|手机|手机版|电脑版|电脑|排行榜|分类|全部分类|全部|开始阅读|'
    r'点击阅读|继续阅读|最新章节|最新|展开|收起|查看更多|登录|注册)$',
  );

  static bool _isNavChapterTitle(String title) {
    final String t = title.trim();
    if (t.isEmpty) return true;
    if (_navChapterTitle.hasMatch(t)) return true;
    return t.length > 60;
  }

  /// 粗略判断地址是否为图片：看扩展名或路径关键词。
  static bool isImageAddress(String url) {
    if (url.isEmpty) return false;
    final Uri? uri = Uri.tryParse(url);
    if (uri == null) return false;
    final String path = uri.path.toLowerCase();
    if (RegExp(r'\.(jpe?g|png|webp|gif|bmp|avif)$').hasMatch(path)) return true;
    if (RegExp(r'\.(s?html?|php|jsp|aspx?|json|xml)$').hasMatch(path)) {
      return false;
    }
    return RegExp(r'(cover|pic|image|photo)', caseSensitive: false)
        .hasMatch(path);
  }

  Future<String> _inferCoverUrl(
    RuleNode root,
    String pageUrl,
    RuleEnv env, {
    String title = '',
  }) async {
    const List<String> metaRules = <String>[
      'meta[property="og:image"]@content',
      'meta[property="og:image:url"]@content',
      'meta[name="twitter:image"]@content',
      'link[rel="image_src"]@href',
    ];
    for (final String rule in metaRules) {
      final String? value = await _text(rule, root, env);
      if (value == null) continue;
      final String absolute = _absoluteUrl(pageUrl, value);
      if (_isHttpUrl(absolute)) return absolute;
    }

    try {
      final List<RuleNode> images = await _evaluator.select(
        'img',
        root,
        env.child(ruleName: '规则·封面兜底'),
      );
      String? weak;
      for (final RuleNode img in images) {
        final String? src = img.attrs['src'];
        if (src == null || src.trim().isEmpty) continue;
        final String absolute = _absoluteUrl(pageUrl, src);
        if (!_isHttpUrl(absolute)) continue;
        final String alt = img.attrs['alt'] ?? '';
        final String cls = '${img.attrs['class'] ?? ''} '
            '${img.attrs['id'] ?? ''}';
        final bool namedLikeBook = title.isNotEmpty &&
            alt.isNotEmpty &&
            (alt.contains(title) || title.contains(alt));
        final bool strong = isImageAddress(absolute) &&
            (namedLikeBook ||
                RegExp(r'(cover|pic|book|封面|img)', caseSensitive: false)
                    .hasMatch(cls));
        if (strong) return absolute;
        weak ??= absolute;
      }
      if (weak != null && images.length == 1) return weak;
    } on KomoException {
      // 规则求值异常按未找到封面处理。
    }
    return '';
  }

  String? _inferContentFromHtml(String html) {
    dom.Document doc;
    try {
      doc = html_parser.parse(html);
    } catch (_) {
      return null;
    }
    const Set<String> skip = <String>{
      'script',
      'style',
      'nav',
      'header',
      'footer',
      'aside',
      'form',
      'noscript',
    };
    dom.Element? best;
    int bestLength = 0;

    void visit(dom.Element el) {
      final String tag = el.localName ?? '';
      if (skip.contains(tag)) return;
      final String text = el.text.trim();
      if (text.length > bestLength && text.length >= 80) {
        best = el;
        bestLength = text.length;
      }
      for (final dom.Element child in el.children) {
        visit(child);
      }
    }

    final dom.Element? root = doc.body ?? doc.documentElement;
    if (root == null) return null;
    visit(root);
    final dom.Element? el = best;
    if (el == null) return null;
    final String text = _htmlToText(el.innerHtml);
    return text.trim().isEmpty ? null : text;
  }

  Future<void> _consumeChapters(
    List<RuleNode> nodes,
    TocRule rule,
    String pageUrl,
    RuleEnv env,
    List<SourceChapter> out,
    Set<String> seenUrls, {
    bool strict = false,
    KomoBookSource? source,
  }) async {
    final String? formatJs = (source?.toc.formatJs ?? '').trim().isEmpty
        ? null
        : source!.toc.formatJs!.trim();
    for (final RuleNode node in nodes) {
      String title = await _text(rule.name, node, env) ?? node.text;
      String href = await _text(rule.url, node, env) ?? '';
      if (title.trim().isEmpty || href.trim().isEmpty) continue;
      if (_isNavChapterTitle(title.trim())) continue;
      if (strict) {
        final bool textLike = RegExp(
          r'第\s*[0-9零一二三四五六七八九十百千两]+\s*[章节回卷集话]',
        ).hasMatch(title.trim());
        final bool hrefLike = RegExp(r'\d{2,}').hasMatch(href);
        if (!textLike && !hrefLike) continue;
      }
      String chapterUrl = RuleEvaluator.resolveUrl(pageUrl, href);
      if (!_isHttpUrl(chapterUrl)) continue;
      final String volumeFlag = await _text(rule.isVolume, node, env) ?? '';
      bool isVolume = _truthy(volumeFlag);
      bool isVip = _truthy(await _text(rule.isVip, node, env));
      String? updateTime = await _text(rule.updateTime, node, env);

      // ruleToc.formatJs：Map 覆盖字段，String 替换标题，false/null 丢弃章节。
      if (formatJs != null) {
        final Map<String, Object?> chapterObj = <String, Object?>{
          'name': title.trim(),
          'title': title.trim(),
          'url': chapterUrl,
          'isVip': isVip,
          'isVolume': isVolume,
          'updateTime': updateTime ?? '',
        };
        try {
          final Object? formatted = await _sandbox.evaluate(
            script: formatJs,
            bindings: <String, Object?>{
              'result': chapterObj,
              'chapter': chapterObj,
              'baseUrl': pageUrl,
              'source': <String, Object?>{
                'url': source?.url ?? '',
                'name': source?.name ?? '',
              },
            },
            variables: env.variables,
          );
          if (formatted == null || formatted == false) continue;
          if (formatted is String) {
            if (formatted.trim().isEmpty) continue;
            title = formatted.trim();
          } else if (formatted is Map) {
            final Map<String, Object?> m = formatted.map(
              (Object? k, Object? v) => MapEntry<String, Object?>('$k', v),
            );
            final Object? n = m['name'] ?? m['title'];
            if (n != null) {
              if (n.toString().trim().isEmpty) continue;
              title = n.toString().trim();
            }
            final Object? u = m['url'];
            if (u != null && u.toString().trim().isNotEmpty) {
              chapterUrl = RuleEvaluator.resolveUrl(pageUrl, u.toString());
              if (!_isHttpUrl(chapterUrl)) continue;
            }
            if (m.containsKey('isVip')) isVip = _truthy('${m['isVip']}');
            if (m.containsKey('isVolume')) {
              isVolume = _truthy('${m['isVolume']}');
            }
            if (m.containsKey('updateTime')) {
              updateTime = m['updateTime']?.toString();
            }
          }
        } on JsSandboxException catch (e) {
          log.w('source', 'formatJs 执行失败，使用原始章节：${e.message}');
        }
      }

      if (!seenUrls.add(chapterUrl)) continue;
      final Uri? curl = Uri.tryParse(chapterUrl);
      if (curl != null && (curl.path.isEmpty || curl.path == '/')) continue;
      out.add(
        SourceChapter(
          title: title.trim(),
          url: chapterUrl,
          isVolume: isVolume,
          isVip: isVip,
          updateTime: updateTime,
        ),
      );
    }
  }

  TocRule? _inferTocRuleFromHtml(String html) {
    dom.Document doc;
    try {
      doc = html_parser.parse(html);
    } catch (_) {
      return null;
    }
    const Set<String> containers = <String>{
      'ul',
      'ol',
      'dl',
      'div',
      'table',
      'tbody',
      'section',
      'article',
      'nav',
    };
    final List<_TocCandidate> candidates = <_TocCandidate>[];

    void visit(dom.Element el, int depth) {
      final String tag = el.localName ?? '';
      if (containers.contains(tag)) {
        final Map<String, int> groups = <String, int>{};
        int chapterLike = 0;
        for (final dom.Element a in el.querySelectorAll('a[href]')) {
          final String href = a.attributes['href'] ?? '';
          final String path = Uri.tryParse(href)?.path ?? href;
          final int slash = path.lastIndexOf('/');
          final String prefix = slash > 0 ? path.substring(0, slash) : path;
          if (RegExp(r'\d').hasMatch(href)) {
            groups[prefix] = (groups[prefix] ?? 0) + 1;
          }
          final bool textLike = RegExp(
            r'第\s*[0-9零一二三四五六七八九十百千两]+\s*[章节回卷集话]',
          ).hasMatch(a.text.trim());
          final bool hrefLike = RegExp(r'\d{2,}').hasMatch(href);
          if (textLike || hrefLike) chapterLike++;
        }
        int score = 0;
        for (final int v in groups.values) {
          if (v > score) score = v;
        }
        if (score >= 4) {
          candidates.add(_TocCandidate(el, score, depth, chapterLike));
        }
      }
      for (final dom.Element child in el.children) {
        visit(child, depth + 1);
      }
    }

    final dom.Element? root = doc.documentElement;
    if (root == null) return null;
    visit(root, 0);
    if (candidates.isEmpty) return null;

    candidates.sort((_TocCandidate a, _TocCandidate b) {
      final int byScore = b.score.compareTo(a.score);
      return byScore != 0 ? byScore : b.depth.compareTo(a.depth);
    });

    dom.Element? container;
    for (final _TocCandidate candidate in candidates) {
      if (_isNavPrefix(candidate.element)) continue;
      if (candidate.chapterLike < 4) continue;
      container = candidate.element;
      break;
    }
    if (container == null) return null;

    final String selector = _cssPathFor(container);
    if (selector.isEmpty) return null;
    return TocRule(
      list: '$selector a',
      name: '@text',
      url: '@href',
    );
  }

  static bool _isNavPrefix(dom.Element container) {
    final Map<String, int> groups = <String, int>{};
    for (final dom.Element a in container.querySelectorAll('a[href]')) {
      final String href = a.attributes['href'] ?? '';
      final String path = Uri.tryParse(href)?.path ?? href;
      final int slash = path.lastIndexOf('/');
      final String prefix = slash > 0 ? path.substring(0, slash) : path;
      if (prefix.isEmpty) continue;
      groups[prefix] = (groups[prefix] ?? 0) + 1;
    }
    if (groups.isEmpty) return true;
    String dominant = '';
    int max = 0;
    for (final MapEntry<String, int> e in groups.entries) {
      if (e.value > max) {
        max = e.value;
        dominant = e.key;
      }
    }
    return RegExp(
      r'/(category|sort|top|list|tag|type|class|booklist|all|full|over|rank|'
      r'search|user|login|vote|comment)(/|$)',
      caseSensitive: false,
    ).hasMatch(dominant);
  }

  static String _cssPathFor(dom.Element el) {
    final String? id = el.attributes['id'];
    if (id != null && id.trim().isNotEmpty) return '#${id.trim()}';
    final String? cls = el.attributes['class'];
    if (cls != null && cls.trim().isNotEmpty) {
      final String first = cls.trim().split(RegExp(r'\s+')).first;
      if (first.isNotEmpty) return '.$first';
    }
    final String tag = el.localName ?? '';
    if (tag.isEmpty || tag == 'body' || tag == 'html') return tag;
    final dom.Element? parent = el.parent;
    if (parent != null) {
      final String? pid = parent.attributes['id'];
      if (pid != null && pid.trim().isNotEmpty) return '#${pid.trim()} $tag';
      final String? pcls = parent.attributes['class'];
      if (pcls != null && pcls.trim().isNotEmpty) {
        final String first = pcls.trim().split(RegExp(r'\s+')).first;
        if (first.isNotEmpty) return '.$first $tag';
      }
    }
    return tag;
  }

  Future<String> _recoverBookUrl(
    RuleNode node,
    String title,
    String baseUrl,
    RuleEnv env,
  ) async {
    try {
      final List<RuleNode> anchors = await _evaluator.select('a', node, env);
      String? firstDetail;
      for (final RuleNode anchor in anchors) {
        final String? raw = anchor.attrs['href'];
        if (raw == null || raw.trim().isEmpty) continue;
        final String resolved = _absoluteUrl(baseUrl, raw);
        if (!_isHttpUrl(resolved)) continue;
        if (!_looksLikeDetailUrl(resolved)) continue;
        firstDetail ??= resolved;
        final String text = anchor.text.trim();
        if (title.isNotEmpty &&
            text.isNotEmpty &&
            (text.contains(title) || title.contains(text))) {
          return resolved;
        }
      }
      return firstDetail ?? '';
    } on KomoException {
      return '';
    }
  }

  static bool _looksLikeDetailUrl(String url) {
    final Uri? uri = Uri.tryParse(url);
    if (uri == null) return false;
    final String path = uri.path;
    if (path.isEmpty || path == '/') return false;
    final String lower = path.toLowerCase();
    if (lower.contains('search') || lower.endsWith('.php')) return false;
    if (RegExp(r'/(book|info|xiaoshuo|novel|txt|read)(/|_)').hasMatch(lower)) {
      return true;
    }
    return RegExp(r'\d{2,}').hasMatch(path);
  }

  static bool _isHttpUrl(String value) {
    final Uri? uri = Uri.tryParse(value.trim());
    return uri != null && (uri.scheme == 'http' || uri.scheme == 'https');
  }

  static String _absoluteUrl(String base, String value) {
    final String trimmed = value.trim();
    if (trimmed.isEmpty) return '';
    if (_isHttpUrl(trimmed)) return trimmed;
    final String resolved = RuleEvaluator.resolveUrl(base, trimmed);
    return resolved;
  }

  Future<String> _runUrlScript(
    String script,
    KomoBookSource source,
    String key,
    int page, {
    Map<String, Object?>? variables,
  }) async {
    try {
      final Object? result = await _sandbox.evaluate(
        script: script,
        bindings: <String, Object?>{
          'key': key,
          'searchPage': page,
          'page': page,
          'baseUrl': source.url,
          'source': <String, Object?>{
            'url': source.url,
            'name': source.name,
            'key': source.url,
          },
        },
        variables: variables,
        timeout: const Duration(seconds: 5),
      );
      return result?.toString().trim() ?? '';
    } on JsSandboxException catch (e) {
      log.w('source', '搜索地址脚本失败，改用模板展开：${e.message}');
      return '';
    }
  }

  // ---- detail ----

  Future<Map<String, String>> bookInfo(
    KomoBookSource source,
    SourceBook book,
  ) async {
    final Map<String, String> info = <String, String>{};
    if (!_isHttpUrl(book.url)) {
      info['error'] = '该书源未返回有效的详情页地址';
      info['tocUrl'] = book.url;
      return info;
    }
    if ((source.bookInfo.init ?? '').isEmpty && (book.url).isEmpty) return info;
    RuleNode root = RuleNode.empty();
    String pageUrl = book.url;
    try {
      if (book.url.isNotEmpty) {
        final SourceResponse response = await http.get(book.url,
            headers: source.header, cookieHeader: source.cookie);
        pageUrl = response.url;
        root = _rootOf(response.body, url: response.url);
      }
      final RuleEnv env = RuleEnv(
        baseUrl: pageUrl,
        sourceName: source.name,
      );
      final List<RuleNode> initNodes = await _evaluator.select(
          source.bookInfo.init, root, env.child(ruleName: '规则·详情初始化'));
      if (initNodes.isNotEmpty) {
        root = initNodes.first;
        pageUrl = root.url ?? pageUrl;
      }
      info['name'] = await _text(source.bookInfo.name, root, env) ?? book.title;
      info['author'] =
          await _text(source.bookInfo.author, root, env) ?? book.author;
      info['intro'] =
          await _text(source.bookInfo.intro, root, env) ?? book.intro;
      info['kind'] = await _text(source.bookInfo.kind, root, env) ?? book.kind;
      final String rawCover =
          await _text(source.bookInfo.coverUrl, root, env) ?? '';
      String cover =
          rawCover.isEmpty ? book.coverUrl : _absoluteUrl(pageUrl, rawCover);
      if (!isImageAddress(cover)) {
        final String inferred = await _inferCoverUrl(
          root,
          pageUrl,
          env,
          title: book.title,
        );
        if (inferred.isNotEmpty) cover = inferred;
      }
      info['coverUrl'] = cover;
      final String rawToc =
          await _text(source.bookInfo.tocUrl, root, env) ?? '';
      info['tocUrl'] =
          rawToc.isEmpty ? book.url : _absoluteUrl(pageUrl, rawToc);
      info['lastChapter'] =
          await _text(source.bookInfo.lastChapter, root, env) ?? '';
      info['wordCount'] =
          await _text(source.bookInfo.wordCount, root, env) ?? '';
    } on KomoException catch (e) {
      log.w('source', '详情解析失败：${book.title}', detail: '$e');
      info['error'] = e.toString();
      info['tocUrl'] ??= book.url;
    }
    return info;
  }

  /// 轻量详情解析：仅取封面（coverUrl + og:image 兜底）。
  Future<String> coverFromDetail(
    KomoBookSource source,
    String bookUrl, {
    String title = '',
    String knownCover = '',
  }) async {
    if (!_isHttpUrl(bookUrl)) return '';
    if (knownCover.isNotEmpty && isImageAddress(knownCover)) return knownCover;
    try {
      String body;
      try {
        body = await http.getHead(
          bookUrl,
          headers: <String, String>{
            ...source.header,
            if (source.cookie.isNotEmpty) 'Cookie': source.cookie,
          },
          maxBytes: 16384,
          overrideTimeoutSeconds: 8,
        );
      } on NetworkException catch (e) {
        if (e.statusCode == 503 || e.statusCode == 429) {
          await Future<void>.delayed(const Duration(milliseconds: 300));
          body = await http.getHead(
            bookUrl,
            headers: <String, String>{
              ...source.header,
              if (source.cookie.isNotEmpty) 'Cookie': source.cookie,
            },
            maxBytes: 16384,
            overrideTimeoutSeconds: 8,
          );
        } else {
          rethrow;
        }
      }
      RuleNode root = _rootOf(body, url: bookUrl);
      String pageUrl = bookUrl;
      final RuleEnv env = RuleEnv(
        baseUrl: bookUrl,
        sourceName: source.name,
      );
      if ((source.bookInfo.init ?? '').isNotEmpty) {
        final List<RuleNode> initNodes = await _evaluator.select(
          source.bookInfo.init,
          root,
          env.child(ruleName: '规则·详情初始化'),
        );
        if (initNodes.isNotEmpty) {
          root = initNodes.first;
          pageUrl = root.url ?? pageUrl;
        }
      }
      if ((source.bookInfo.coverUrl ?? '').isNotEmpty) {
        final String raw =
            await _text(source.bookInfo.coverUrl, root, env) ?? '';
        if (raw.isNotEmpty) {
          final String abs = _absoluteUrl(pageUrl, raw);
          if (isImageAddress(abs)) return abs;
        }
      }
      return await _inferCoverUrl(
        root,
        pageUrl,
        env,
        title: title,
      );
    } on KomoException {
      rethrow;
    }
  }

  Future<String> _coverFromListNode(RuleNode node, String pageUrl) async {
    final String? html = node.html;
    if (html == null || html.isEmpty) return '';
    dom.Document doc;
    try {
      doc = html_parser.parse(html);
    } catch (_) {
      return '';
    }
    final List<dom.Element> imgs = doc.querySelectorAll('img');
    if (imgs.isEmpty) return '';
    String? weak;
    for (final dom.Element img in imgs) {
      final String src =
          img.attributes['data-src'] ?? img.attributes['src'] ?? '';
      if (src.trim().isEmpty) continue;
      if (src.startsWith('data:')) continue;
      final String abs = _absoluteUrl(pageUrl, src);
      if (!_isHttpUrl(abs)) continue;
      final String cls =
          '${img.attributes['class'] ?? ''} ${img.attributes['id'] ?? ''}';
      final bool named =
          RegExp(r'(cover|pic|thumb|book|封面|头像|image)', caseSensitive: false)
              .hasMatch(cls);
      if (named) return abs;
      weak ??= abs;
    }
    if (imgs.length == 1) return weak ?? '';
    return '';
  }

  // ---- table of contents ----

  Future<List<SourceChapter>> toc(
    KomoBookSource source,
    String tocUrl, {
    void Function(String message)? onStep,
  }) async {
    if (!_isHttpUrl(tocUrl)) {
      throw RuleException(
        '目录页地址无效：${tocUrl.isEmpty ? '（空）' : tocUrl}',
        ruleName: 'ruleBookInfo.tocUrl',
        sourceName: source.name,
        url: tocUrl,
      );
    }
    final SourceResponse first = await http.get(tocUrl,
        headers: source.header, cookieHeader: source.cookie);
    TocRule rule = source.toc;
    if (!rule.isValid) {
      onStep?.call('目录规则缺失，尝试从页面自动推断');
      rule = _inferTocRule(source, first, onStep: onStep);
    }
    final List<SourceChapter> out = <SourceChapter>[];
    final Set<String> seenUrls = <String>{};
    final Map<String, Object?> variables = <String, Object?>{};
    bool triedInfer = false;
    String? next = tocUrl;
    int guard = 0;
    while (next != null && next.isNotEmpty && guard < 12) {
      guard++;
      onStep?.call(guard == 1 ? '解析目录页：$next' : '请求目录页：$next');
      final SourceResponse response = guard == 1
          ? first
          : await http.get(next,
              headers: source.header, cookieHeader: source.cookie);
      final RuleNode root = _rootOf(response.body, url: response.url);
      final RuleEnv env = RuleEnv(
        baseUrl: response.url,
        page: guard,
        sourceName: source.name,
        variables: variables,
        source: <String, Object?>{'url': source.url, 'name': source.name},
      );
      List<RuleNode> nodes;
      try {
        nodes = await _evaluator.select(
          rule.list,
          root,
          env.child(ruleName: '规则·章节列表'),
        );
      } on KomoException catch (e) {
        log.w('source', '目录规则执行失败（尝试结构推断）', detail: '$e');
        nodes = const <RuleNode>[];
      }
      if (nodes.isEmpty) {
        final TocRule? inferred = _inferTocRuleFromHtml(response.body);
        if (inferred != null) {
          rule = inferred;
          nodes = await _evaluator.select(
            rule.list,
            root,
            env.child(ruleName: '规则·章节列表（推断）'),
          );
          onStep?.call('目录规则未命中，已按页面结构推断：${rule.list}');
        }
      }
      onStep?.call('目录规则命中 ${nodes.length} 个节点');
      final int before = out.length;
      await _consumeChapters(nodes, rule, response.url, env, out, seenUrls,
          source: source);
      if (out.length == before && !triedInfer) {
        final TocRule? inferred = _inferTocRuleFromHtml(response.body);
        if (inferred != null) {
          triedInfer = true;
          rule = inferred;
          List<RuleNode> retry = <RuleNode>[];
          try {
            retry = await _evaluator.select(
              rule.list,
              root,
              env.child(ruleName: '规则·章节列表（推断）'),
            );
          } on KomoException {
            retry = <RuleNode>[];
          }
          onStep?.call('目录规则未解析出章节，已按页面结构推断：${rule.list}');
          await _consumeChapters(retry, rule, response.url, env, out, seenUrls,
              strict: true, source: source);
        }
      }
      final String nextRule = rule.nextTocUrl ?? '';
      if (nextRule.isEmpty) break;
      final List<RuleNode> nextNodes =
          await _evaluator.select(nextRule, root, env);
      next = nextNodes.isEmpty
          ? null
          : RuleEvaluator.resolveUrl(response.url, nextNodes.first.text);
      if (next == null || next == tocUrl || seenUrls.contains(next)) break;
    }
    if (out.isEmpty) {
      throw RuleException(
        '目录规则未匹配到章节',
        ruleName: 'ruleToc.list',
        sourceName: source.name,
        url: tocUrl,
      );
    }
    return out;
  }

  TocRule _inferTocRule(
    KomoBookSource source,
    SourceResponse response, {
    void Function(String message)? onStep,
  }) {
    final RuleNode root = _rootOf(response.body, url: response.url);
    final Object? json = root.json;
    if (json is Map) {
      Map<String, Object?>? best;
      String? bestKey;
      int bestLength = 0;
      for (final MapEntry<Object?, Object?> entry in json.entries) {
        final Object? value = entry.value;
        if (value is! List || value.isEmpty) continue;
        final Object? first = value.first;
        if (first is! Map) continue;
        final bool hasTitle = first.containsKey('title') ||
            first.containsKey('name') ||
            first.containsKey('chapterName');
        final bool hasUrl = first.containsKey('url') ||
            first.containsKey('link') ||
            first.containsKey('href') ||
            first.containsKey('chapterUrl');
        if (!hasTitle || !hasUrl) continue;
        if (value.length > bestLength) {
          best = first.cast<String, Object?>();
          bestKey = '${entry.key}';
          bestLength = value.length;
        }
      }
      if (best != null && bestKey != null) {
        String pick(List<String> keys) => keys.firstWhere(
              (String k) => best!.containsKey(k),
              orElse: () => keys.first,
            );
        final String nameKey = pick(<String>['title', 'name', 'chapterName']);
        final String urlKey =
            pick(<String>['url', 'link', 'href', 'chapterUrl']);
        final String? volumeKey =
            best.containsKey('isVolume') ? 'isVolume' : null;
        final String? vipKey = best.containsKey('vip') ? 'vip' : null;
        final String? timeKey = best.containsKey('updatedAt')
            ? 'updatedAt'
            : (best.containsKey('updateTime') ? 'updateTime' : null);
        onStep?.call('已推断目录规则：\$.$bestKey（$bestLength 章）');
        return TocRule(
          list: '\$.$bestKey',
          name: '\$.$nameKey',
          url: '\$.$urlKey',
          isVolume: volumeKey == null ? null : '\$.$volumeKey',
          isVip: vipKey == null ? null : '\$.$vipKey',
          updateTime: timeKey == null ? null : '\$.$timeKey',
        );
      }
    }
    final TocRule? fromHtml = _inferTocRuleFromHtml(response.body);
    if (fromHtml != null) {
      onStep?.call('已按页面结构推断目录规则：${fromHtml.list}');
      return fromHtml;
    }
    throw RuleException(
      '该书源未配置目录规则，且无法从页面自动推断',
      ruleName: 'ruleToc.list',
      sourceName: source.name,
      url: response.url,
    );
  }

  // ---- chapter content ----

  Future<String> content(
    KomoBookSource source,
    String chapterUrl, {
    String chapterTitle = '',
  }) async {
    if (!source.content.isValid) {
      throw RuleException(
        '该书源未配置正文规则',
        ruleName: 'ruleContent.content',
        sourceName: source.name,
      );
    }
    if (!_isHttpUrl(chapterUrl)) {
      throw RuleException(
        '章节地址无效：${chapterUrl.isEmpty ? '（空）' : chapterUrl}',
        ruleName: 'ruleToc.url',
        sourceName: source.name,
        url: chapterUrl,
      );
    }
    final StringBuffer buffer = StringBuffer();
    final Map<String, Object?> variables = <String, Object?>{};
    String? next = chapterUrl;
    int guard = 0;
    while (next != null && next.isNotEmpty && guard < 8) {
      guard++;
      final SourceResponse response = await http.get(next,
          headers: source.header, cookieHeader: source.cookie);
      String body = response.body;
      if ((source.content.webJs ?? '').isNotEmpty) {
        try {
          final Object? scriptResult = await _sandbox.evaluate(
            script: source.content.webJs!,
            bindings: <String, Object?>{
              'baseUrl': response.url,
              'result': body,
              'chapter': <String, Object?>{
                'title': chapterTitle,
                'url': response.url
              },
              'source': <String, Object?>{
                'url': source.url,
                'name': source.name
              },
            },
            variables: variables,
          );
          // legado 语义：webJs 的返回值就是处理后的正文，后续选择器对它求值。
          if (scriptResult is String && scriptResult.isNotEmpty) {
            body = scriptResult;
          }
        } on JsSandboxException catch (e) {
          log.w('source', 'webJs 执行失败，已忽略：${e.message}');
        }
      }
      if ((source.content.sourceRegex ?? '').isNotEmpty) {
        body = _applyReplace(body, source.content.sourceRegex!);
      }
      RuleNode root = _rootOf(body, url: response.url);
      final RuleEnv env = RuleEnv(
        baseUrl: response.url,
        page: guard,
        sourceName: source.name,
        vars: <String, String>{'title': chapterTitle},
        variables: variables,
        chapter: <String, Object?>{'title': chapterTitle, 'url': response.url},
        source: <String, Object?>{'url': source.url, 'name': source.name},
      );
      final List<RuleNode> nodes = await _evaluator.select(
        source.content.content,
        root,
        env.child(ruleName: '规则·正文'),
      );
      if (nodes.isEmpty) {
        final String? inferred = _inferContentFromHtml(body);
        if (inferred != null && inferred.trim().length >= 80) {
          buffer.write(inferred);
          buffer.write('\n');
          break;
        }
        throw RuleException(
          '正文规则未匹配到内容',
          ruleName: 'ruleContent.content',
          sourceName: source.name,
          url: response.url,
        );
      }
      for (final RuleNode node in nodes) {
        final String raw = node.html ?? node.text;
        buffer.write(_htmlToText(raw));
        buffer.write('\n');
      }
      // 空规则时显式判空，避免把整页正文当作下一章地址。
      final String nextRule = (source.content.nextContentUrl ?? '').trim();
      if (nextRule.isEmpty) break;
      final List<RuleNode> nextNodes =
          await _evaluator.select(nextRule, root, env);
      if (nextNodes.isEmpty) break;
      final String nextUrl =
          RuleEvaluator.resolveUrl(response.url, nextNodes.first.text);
      if (nextUrl.isEmpty || nextUrl == next || nextUrl == chapterUrl) break;
      next = nextUrl;
    }
    String text = _cleanContent(buffer.toString());
    if ((source.content.replaceRegex ?? '').isNotEmpty) {
      text = _applyReplace(text, source.content.replaceRegex!);
    }
    return text;
  }

  String _applyReplace(String text, String rule) {
    String out = text;
    final List<String> parts = rule.split('##');
    for (int i = 1; i < parts.length; i += 2) {
      final String pattern = parts[i];
      if (pattern.isEmpty) continue;
      final String replacement = i + 1 < parts.length ? parts[i + 1] : '';
      try {
        final RegExp re = RegExp(pattern, multiLine: true, dotAll: true);
        if (replacement.isEmpty) {
          out = out.replaceAll(re, '');
        } else {
          out = out.replaceAllMapped(re, (Match m) {
            String rep = replacement;
            for (int g = m.groupCount; g >= 0; g--) {
              rep = rep.replaceAll('\$$g', m.group(g) ?? '');
            }
            return rep;
          });
        }
      } catch (e) {
        // 无效正则不能无声吞掉：替换规则静默失效是书源调试里最难查的一类问题。
        log.w('source', '替换规则无效，已跳过：$pattern', detail: '$e');
      }
    }
    return out;
  }

  String _cleanContent(String raw) {
    String text = raw
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAll('\u00A0', ' ')
        .replaceAll(RegExp(r'[ \t]+'), ' ');
    final List<String> lines = text
        .split('\n')
        .map((String l) => l.trim())
        .where((String l) => l.isNotEmpty)
        .where((String l) => !RegExp(
              r'^(本章未完|请记住本站|手机版阅读网址|加入书签|上一章|下一章|目录)',
            ).hasMatch(l))
        .toList();
    return lines.join('\n\n');
  }

  // ---- login ----

  /// 用 loginUrl 页面执行 loginCheckJs 校验登录态；true/false 为结果，null 表示未知。
  Future<bool?> checkLogin(KomoBookSource source) async {
    final String? checkJs = source.loginCheckJs?.trim();
    if (checkJs == null || checkJs.isEmpty) return null;
    final String checkUrl = (source.loginUrl ?? '').trim().isEmpty
        ? source.url
        : source.loginUrl!.trim();
    if (!_isHttpUrl(checkUrl)) return null;
    try {
      final SourceResponse response = await http.get(
        checkUrl,
        headers: source.header,
        cookieHeader: source.cookie,
      );
      final Object? verdict = await _sandbox.evaluate(
        script: checkJs,
        bindings: <String, Object?>{
          'result': response.body,
          'baseUrl': response.url,
          'url': response.url,
          'source': <String, Object?>{
            'url': source.url,
            'name': source.name,
            'cookie': source.cookie,
          },
        },
      );
      if (verdict is bool) return verdict;
      if (verdict == null) return null;
      final String text = verdict.toString().trim();
      if (text.isEmpty) return null;
      if (RegExp(r'^(true|1|已登录|登录成功)$').hasMatch(text)) return true;
      if (RegExp(r'^(false|0|未登录|请登录)$').hasMatch(text)) return false;
      return !text.contains('登录');
    } on JsSandboxException catch (e) {
      log.w('source', 'loginCheckJs 执行失败：${e.message}');
      return null;
    } on KomoException catch (e) {
      log.w('source', '登录检查请求失败：${e.message}');
      return null;
    }
  }

  // ---- probe ----

  Future<SourceStatus> probe(KomoBookSource source) async {
    final DateTime start = DateTime.now();
    try {
      final String keyword = (source.search.checkKeyWord ?? '').trim();
      final List<SourceBook> result =
          await search(source, keyword.isEmpty ? '我的' : keyword);
      final int ms = DateTime.now().difference(start).inMilliseconds;
      if (result.isEmpty) return SourceStatus.broken;
      return ms > 8000 ? SourceStatus.limited : SourceStatus.available;
    } on UnsupportedRuleException {
      return SourceStatus.limited;
    } catch (e) {
      log.w('source', '书源探测失败：${source.name}', detail: '$e');
      return SourceStatus.broken;
    }
  }

  RuleNode _rootOf(String body, {String? url}) {
    final String trimmed = body.trimLeft();
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      try {
        final Object? parsed = jsonDecode(trimmed);
        return RuleNode(text: body, json: parsed, url: url);
      } catch (_) {}
    }
    return RuleNode(text: body, html: body, url: url);
  }

  static bool _truthy(String? value) {
    if (value == null) return false;
    final String v = value.trim().toLowerCase();
    return v.isNotEmpty &&
        v != '0' &&
        v != 'false' &&
        v != 'null' &&
        v != 'undefined';
  }

  Future<String?> _text(String? rule, RuleNode node, RuleEnv env) async {
    if (rule == null || rule.trim().isEmpty) return null;
    try {
      return await _evaluator.text(rule, node, env);
    } on KomoException catch (e) {
      log.w('source', '字段规则失败（已跳过）：${env.ruleName ?? ''} $rule', detail: '$e');
      return null;
    }
  }

  String _htmlToText(String html) {
    final dom.Document doc = html_parser.parse(html);
    for (final String tag in <String>['script', 'style']) {
      for (final dom.Element el in doc.querySelectorAll(tag)) {
        el.remove();
      }
    }
    for (final dom.Element br in doc.querySelectorAll('br')) {
      br.replaceWith(dom.Text('\n'));
    }
    for (final String tag in <String>['p', 'div', 'h1', 'h2', 'h3', 'li']) {
      for (final dom.Element el in doc.querySelectorAll(tag)) {
        el.append(dom.Text('\n'));
      }
    }
    final dom.Element? body = doc.body;
    final String text = body?.text ?? '';
    if (text.trim().isNotEmpty) return text;
    return html.replaceAll(RegExp(r'<[^>]+>'), '');
  }
}

final Provider<SourceService> sourceServiceProvider = Provider<SourceService>(
  (Ref ref) => SourceService(),
);
