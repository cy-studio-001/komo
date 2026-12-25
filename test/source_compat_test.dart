import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:komo/features/source/data/source_http.dart';
import 'package:komo/core/js_runtime/js_sandbox.dart';
import 'package:komo/core/rule_engine/rule_evaluator.dart';
import 'package:komo/core/rule_engine/rule_types.dart';
import 'package:komo/core/utils/errors.dart';
import 'package:komo/features/source/data/source_service.dart';
import 'package:komo/shared/models/book_source.dart';

class _StubHttp extends SourceHttp {
  _StubHttp(this.responses);

  final Map<String, String> responses;
  final List<String> urls = <String>[];
  String? lastMethod;
  String? lastBody;
  String? lastCookieHeader;
  Map<String, String> lastHeaders = const <String, String>{};

  @override
  Future<SourceResponse> get(
    String url, {
    Map<String, String> headers = const <String, String>{},
    Map<String, String>? cookies,
    String? cookieHeader,
    String? charset,
    String method = 'GET',
    Map<String, String>? form,
    String? rawBody,
    int? overrideTimeoutSeconds,
  }) async {
    urls.add(url);
    lastMethod = method;
    lastBody = rawBody;
    lastHeaders = headers;
    lastCookieHeader = cookieHeader;
    final String? body = responses[url];
    if (body == null) {
      return SourceResponse(
        body: 'not found',
        url: url,
        statusCode: 404,
        elapsed: Duration.zero,
        bytes: 0,
      );
    }
    return SourceResponse(
      body: body,
      url: url,
      statusCode: 200,
      elapsed: Duration.zero,
      bytes: 0,
    );
  }
}

class _RecordingHttp extends SourceHttp {
  String? lastUrl;

  @override
  Future<SourceResponse> get(
    String url, {
    Map<String, String> headers = const <String, String>{},
    Map<String, String>? cookies,
    String? cookieHeader,
    String? charset,
    String method = 'GET',
    Map<String, String>? form,
    String? rawBody,
    int? overrideTimeoutSeconds,
  }) async {
    lastUrl = url;
    return SourceResponse(
      body: jsonEncode(<String, Object?>{
        'results': <Object?>[
          <String, Object?>{
            'title': '三体',
            'bookUrl': '/book/1',
            'latestTitle': '第213章',
          },
        ],
      }),
      url: url,
      statusCode: 200,
      elapsed: Duration.zero,
      bytes: 0,
    );
  }
}

KomoBookSource _source(String searchUrl) => KomoBookSource(
      url: 'https://example.com/source',
      name: '测试书源',
      addedAt: DateTime.now(),
      updatedAt: DateTime.now(),
      searchUrl: searchUrl,
      search: SearchRule.fromJson(<String, Object?>{
        'bookList': r'$.results',
        'name': r'$.title',
        'bookUrl': r'$.bookUrl',
        'lastChapter': r'$.latestTitle',
      }),
    );

void main() {
  group('legado 书源兼容', () {
    test('搜索地址支持 <js> 脚本，并把未编码关键词交给脚本', () async {
      final _RecordingHttp http = _RecordingHttp();
      final SourceService service = SourceService(http: http);
      final KomoBookSource source = _source('''
<js>
var v = {};
try { v = JSON.parse(String(source.getVariable() || '{}')); } catch (e) {}
var acc = v.key ? '&access=' + encodeURIComponent(v.key) : '';
'https://example.com/search?key=' + encodeURIComponent(key) + '&page=' + page + acc;
</js>
''');

      final List<SourceBook> books = await service.search(source, '三体');

      expect(books.length, 1);
      expect(books.first.title, '三体');
      expect(http.lastUrl,
          'https://example.com/search?key=%E4%B8%89%E4%BD%93&page=1');
    });

    test('普通模板地址仍然_percent_编码关键词', () async {
      final _RecordingHttp http = _RecordingHttp();
      final SourceService service = SourceService(http: http);
      final KomoBookSource source =
          _source('https://example.com/search?key={{key}}&page={{page}}');

      await service.search(source, '三体');

      expect(http.lastUrl,
          'https://example.com/search?key=%E4%B8%89%E4%BD%93&page=1');
    });

    test('TocRule 接受 legado 3.x 的 chapterList 字段名', () {
      final TocRule rule = TocRule.fromJson(<String, Object?>{
        'chapterList': r'$.chapters',
        'chapterName': r'$.title',
        'chapterUrl': r'$.url',
        'isVip': r'$.vip',
        'isVolume': r'$.isVolume',
      });

      expect(rule.isValid, isTrue);
      expect(rule.list, r'$.chapters');
      expect(rule.name, r'$.title');
      expect(rule.url, r'$.url');
    });

    test('老字段名优先，避免新版字段意外覆盖已配置的书源', () {
      final TocRule rule = TocRule.fromJson(<String, Object?>{
        'list': r'$.old',
        'chapterList': r'$.new',
      });
      expect(rule.list, r'$.old');
    });

    test('正文无 nextContentUrl 时不把整页 JSON 当成下一章地址', () async {
      const String chapterUrl = 'https://example.com/chapter/1';
      final _StubHttp http = _StubHttp(<String, String>{
        chapterUrl: jsonEncode(<String, Object?>{'text': '第一章正文。'}),
      });
      final SourceService service = SourceService(http: http);
      final KomoBookSource source = KomoBookSource(
        url: 'https://example.com/source',
        name: '测试',
        addedAt: DateTime.now(),
        updatedAt: DateTime.now(),
        content: ContentRule.fromJson(<String, Object?>{'content': r'$.text'}),
      );

      final String text = await service.content(source, chapterUrl);

      expect(text, contains('第一章正文'));
      expect(http.urls, <String>[chapterUrl]);
    });

    test('目录规则缺失时从 JSON 响应自动推断章节列表', () async {
      const String tocUrl = 'https://example.com/toc';
      final _StubHttp http = _StubHttp(<String, String>{
        tocUrl: jsonEncode(<String, Object?>{
          'book': <String, Object?>{'title': '三体'},
          'chapters': <Object?>[
            <String, Object?>{
              'title': '第一章',
              'url': '/chapter/1',
              'isVolume': false,
              'vip': false,
            },
            <String, Object?>{
              'title': '第二章',
              'url': '/chapter/2',
              'isVolume': false,
              'vip': true,
            },
          ],
          'total': 2,
        }),
      });
      final SourceService service = SourceService(http: http);
      final KomoBookSource source = KomoBookSource(
        url: 'https://example.com/source',
        name: '旧书源',
        addedAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      expect(source.toc.isValid, isFalse);

      final List<SourceChapter> chapters =
          await service.toc(source, tocUrl, onStep: (_) {});

      expect(chapters.length, 2);
      expect(chapters.first.title, '第一章');
      expect(chapters.first.url, 'https://example.com/chapter/1');
      expect(chapters.first.isVolume, isFalse);
      expect(chapters.first.isVip, isFalse);
      expect(chapters.last.isVip, isTrue);
      expect(http.urls.where((String u) => u == tocUrl).length, 1);
    });

    test('搜索结果按地址去重', () async {
      const String url =
          'https://example.com/search?key=%E4%B8%89%E4%BD%93&page=1';
      final _StubHttp stub = _StubHttp(<String, String>{
        url: jsonEncode(<String, Object?>{
          'results': <Object?>[
            <String, Object?>{'title': '三体', 'bookUrl': '/book/1'},
            <String, Object?>{'title': '三体（重复）', 'bookUrl': '/book/1'},
          ],
        }),
      });
      final SourceService dedupService = SourceService(http: stub);
      final KomoBookSource source = _source(url);

      final List<SourceBook> books = await dedupService.search(source, '三体');

      expect(books.length, 1);
      expect(books.first.title, '三体');
    });

    test('数据库反序列化保留规则里的 null，不产生字面量 null', () {
      final KomoBookSource restored = KomoBookSource.fromMap(<String, Object?>{
        'url': 'https://example.com/src',
        'name': '旧书源',
        'addedAt': 0,
        'updatedAt': 0,
        'searchUrl': 'https://example.com/search?key={{key}}',
        'searchRule': jsonEncode(<String, Object?>{
          'bookList': r'$.results',
          'name': r'$.title',
          'bookUrl': null,
        }),
        'tocRule': jsonEncode(<String, Object?>{
          'list': null,
          'name': null,
          'url': null,
          'isVip': r'$.vip',
        }),
      });

      expect(restored.toc.list, isNull);
      expect(restored.toc.name, isNull);
      expect(restored.toc.isValid, isFalse);
      expect(restored.search.bookUrl, isNull);
      expect(restored.toc.isVip, r'$.vip');
    });

    test('历史脏值字符串 null 被当作未配置', () {
      final TocRule rule = TocRule.fromJson(<String, Object?>{
        'list': 'null',
        'name': 'null',
        'url': 'null',
      });
      expect(rule.isValid, isFalse);
      expect(
        TocRule.fromJson(<String, Object?>{'list': ' null '}).isValid,
        isFalse,
      );
      expect(
        TocRule.fromJson(<String, Object?>{'list': r'$.chapters'}).isValid,
        isTrue,
      );
    });
  });

  group('legado 搜索请求', () {
    const String searchBody =
        '{"results":[{"title":"三体","bookUrl":"/book/1"}]}';

    test('url,{options} 解析为 POST + 原始 body', () async {
      final _StubHttp http = _StubHttp(<String, String>{
        'https://s.com/search.php': searchBody,
      });
      final SourceService service = SourceService(http: http);
      final KomoBookSource source = _source(
        'https://s.com/search.php,{"method":"POST","body":"s={{key}}&submit=",'
        '"charset":"UTF-8","headers":{"Content-Type":"application/x-www-form-urlencoded"}}',
      );

      await service.search(source, '三体');

      expect(http.lastMethod, 'POST');
      expect(http.lastBody, 's=%E4%B8%89%E4%BD%93&submit=');
      expect(http.lastHeaders['Content-Type'],
          'application/x-www-form-urlencoded');
    });

    test('相对 searchUrl 相对书源地址解析', () async {
      final _StubHttp http = _StubHttp(<String, String>{
        'https://example.com/modules/search.php?q=%E4%B8%89%E4%BD%93':
            searchBody,
      });
      final SourceService service = SourceService(http: http);
      final KomoBookSource source = _source('modules/search.php?q={{key}}');

      await service.search(source, '三体');

      expect(http.urls.single,
          'https://example.com/modules/search.php?q=%E4%B8%89%E4%BD%93');
    });

    test('@js 形式的 searchUrl 求值为真实地址', () async {
      final _StubHttp http = _StubHttp(<String, String>{
        'https://s.com/api/search?k=%E4%B8%89%E4%BD%93&page=1': searchBody,
      });
      final SourceService service = SourceService(http: http);
      final KomoBookSource source = _source(
        "@js:'https://s.com/api/search?k='+encodeURIComponent(key)+'&page='+page",
      );

      await service.search(source, '三体');

      expect(http.urls.single,
          'https://s.com/api/search?k=%E4%B8%89%E4%BD%93&page=1');
    });

    test('详情地址无效时不再抛「只支持 http/https」', () async {
      final _StubHttp http = _StubHttp(<String, String>{});
      final SourceService service = SourceService(http: http);
      final KomoBookSource source = KomoBookSource(
        url: 'https://s.com',
        name: '测试',
        addedAt: DateTime.now(),
        updatedAt: DateTime.now(),
        bookInfo: BookInfoRule.fromJson(<String, Object?>{}),
        toc: TocRule.fromJson(<String, Object?>{'list': r'$.chapters'}),
      );

      final Map<String, String> info = await service.bookInfo(
        source,
        const SourceBook(sourceId: 'x', sourceName: 'x', title: '书', url: ''),
      );
      expect(info['error'], contains('未返回有效的详情页地址'));

      expect(
        () => service.toc(source, ''),
        throwsA(isA<RuleException>()),
      );
    });

    test('选择器 + <js> 先求值选择器再交给脚本后处理', () async {
      final RuleEvaluator evaluator = RuleEvaluator(js: JsSandbox());
      const String html = '<div class="row"><a href="/book/1">书</a></div>';
      const RuleNode root = RuleNode(text: html, html: html);
      final List<RuleNode> nodes = await evaluator.select(
        'a@href\n<js>String(result) + "?from=list"</js>',
        root,
        const RuleEnv(baseUrl: 'https://s.com'),
      );
      expect(nodes.first.text, 'https://s.com/book/1?from=list');
    });
  });

  group('目录与正文结构推断', () {
    test('目录规则 0 命中时按链接分组推断章节容器', () async {
      const String tocUrl = 'https://s.com/book/1';
      const String html = '''
        <html><body>
          <div class="nav"><a href="/">首页</a><a href="/sort/1/">分类</a></div>
          <div id="list">
            <a href="/read/1.html">第1章 开始</a>
            <a href="/read/2.html">第2章 继续</a>
            <a href="/read/3.html">第3章 转折</a>
            <a href="/read/4.html">第4章 结束</a>
          </div>
        </body></html>
      ''';
      final _StubHttp http = _StubHttp(<String, String>{tocUrl: html});
      final SourceService service = SourceService(http: http);
      final KomoBookSource source = KomoBookSource(
        url: 'https://s.com',
        name: '改版书源',
        addedAt: DateTime.now(),
        updatedAt: DateTime.now(),
        toc: TocRule.fromJson(<String, Object?>{
          'list': '#gone .chapter a',
          'name': 'text',
          'url': 'href',
        }),
      );

      final List<SourceChapter> chapters = await service.toc(source, tocUrl);

      expect(chapters.length, 4);
      expect(chapters.first.title, '第1章 开始');
      expect(chapters.first.url, 'https://s.com/read/1.html');
    });

    test('正文规则 0 命中时取文字量最大的主体块', () async {
      const String chapterUrl = 'https://s.com/read/1.html';
      final String body = '正文内容。' * 40;
      final String html = '''
        <html><body>
          <div class="nav">首页 分类 排行</div>
          <div class="content">$body</div>
        </body></html>
      ''';
      final _StubHttp http = _StubHttp(<String, String>{chapterUrl: html});
      final SourceService service = SourceService(http: http);
      final KomoBookSource source = KomoBookSource(
        url: 'https://s.com',
        name: '改版书源',
        addedAt: DateTime.now(),
        updatedAt: DateTime.now(),
        content:
            ContentRule.fromJson(<String, Object?>{'content': '#gone@html'}),
      );

      final String text = await service.content(source, chapterUrl);

      expect(text.length, greaterThan(100));
      expect(text, contains('正文内容'));
    });

    test('javascript: 伪链接不会进入目录', () async {
      const String tocUrl = 'https://s.com/book/1';
      const String html = '''
        <html><body><div id="list">
          <a href="javascript:void(0);">第1章 假的</a>
          <a href="/read/2.html">第2章 真的</a>
          <a href="/read/3.html">第3章 真的</a>
          <a href="/read/4.html">第4章 真的</a>
          <a href="/read/5.html">第5章 真的</a>
        </div></body></html>
      ''';
      final _StubHttp http = _StubHttp(<String, String>{tocUrl: html});
      final SourceService service = SourceService(http: http);
      final KomoBookSource source = KomoBookSource(
        url: 'https://s.com',
        name: '改版书源',
        addedAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      final List<SourceChapter> chapters = await service.toc(source, tocUrl);

      expect(chapters.every((SourceChapter c) => c.url.startsWith('http')),
          isTrue);
    });

    test('ruleToc.formatJs 可改名/过滤 VIP 章节', () async {
      const String tocUrl = 'https://s.com/book/1';
      const String html = '''
        <html><body><ul id="toc">
          <li><a href="/r/1.html">第1章 正文</a></li>
          <li><a href="/r/2.html">第2章 VIP</a></li>
          <li><a href="/r/3.html">第3章 正文</a></li>
        </ul></body></html>
      ''';
      final _StubHttp http = _StubHttp(<String, String>{tocUrl: html});
      final SourceService service = SourceService(http: http);
      final KomoBookSource source = KomoBookSource(
        url: 'https://s.com',
        name: 'formatJs 书源',
        addedAt: DateTime.now(),
        updatedAt: DateTime.now(),
        toc: TocRule.fromJson(<String, Object?>{
          'list': '#toc li a',
          'name': '@text',
          'url': '@href',
          'formatJs': r'''
            result.name = result.name.replace(/\s*(正文|VIP)$/g, '');
            result;
          ''',
        }),
      );

      final List<SourceChapter> chapters = await service.toc(source, tocUrl);

      expect(chapters.length, 3);
      expect(chapters[0].title, '第1章');
      expect(chapters[1].title, '第2章');
    });

    test(r'ruleContent 替换规则支持反向引用', () async {
      const String chapterUrl = 'https://s.com/read/1.html';
      const String html = '''
        <html><body><div id="content">
          <p>第一句正文。</p><p>第二句正文，含 AD广告 字样。</p>
        </div></body></html>
      ''';
      final _StubHttp http = _StubHttp(<String, String>{chapterUrl: html});
      final SourceService service = SourceService(http: http);
      final KomoBookSource source = KomoBookSource(
        url: 'https://s.com',
        name: '正则书源',
        addedAt: DateTime.now(),
        updatedAt: DateTime.now(),
        content: ContentRule.fromJson(<String, Object?>{
          'content': '#content',
          'replaceRegex': r'##AD(广告)##[$1]##',
        }),
      );

      final String text = await service.content(source, chapterUrl);

      expect(text, contains('[广告]'));
      expect(text.contains('AD广告'), isFalse);
    });

    test('书源 cookie 作为 Cookie 请求头透传', () async {
      const String searchUrl = 'https://s.com/search?q={{key}}';
      const String body = '''
        {"results":[{"title":"登录可见","bookUrl":"/b/1"}]}
      ''';
      final _StubHttp http = _StubHttp(<String, String>{
        'https://s.com/search?q=%E4%B8%89%E4%BD%93': body,
      });
      final SourceService service = SourceService(http: http);
      final KomoBookSource source = _source(searchUrl).copyWith(
        cookie: 'session=abc123; uid=7',
      );

      await service.search(source, '三体');

      expect(http.lastCookieHeader, 'session=abc123; uid=7');
    });

    test('loginCheckJs 判定登录态', () async {
      const String loginUrl = 'https://s.com/user/profile';
      final _StubHttp http = _StubHttp(<String, String>{
        loginUrl: '<html>欢迎回来，用户</html>',
      });
      final SourceService service = SourceService(http: http);
      final KomoBookSource source = KomoBookSource(
        url: 'https://s.com',
        name: '登录书源',
        addedAt: DateTime.now(),
        updatedAt: DateTime.now(),
        loginUrl: loginUrl,
        loginCheckJs: "result.indexOf('欢迎回来') >= 0",
        cookie: 'session=abc',
      );

      expect(await service.checkLogin(source), isTrue);
      expect(http.lastCookieHeader, 'session=abc');
    });

    test('搜索规则未给 coverUrl 时，从列表条目的封面图兜底', () async {
      const String html = '''
        <html><body><ul class="list">
          <li class="item">
            <img class="cover" src="/img/abc.jpg" alt="某书">
            <a href="/book/1.html">某书</a>
          </li>
        </ul></body></html>
      ''';
      final _StubHttp http = _StubHttp(<String, String>{
        'https://s.com/search?q=x': html,
      });
      final SourceService service = SourceService(http: http);
      final KomoBookSource source = KomoBookSource(
        url: 'https://s.com',
        name: '无封面规则书源',
        addedAt: DateTime.now(),
        updatedAt: DateTime.now(),
        searchUrl: 'https://s.com/search?q={{key}}',
        search: SearchRule.fromJson(<String, Object?>{
          'bookList': 'ul.list li',
          'name': 'a@text',
          'bookUrl': 'a@href',
        }),
      );

      final List<SourceBook> books = await service.search(source, 'x');

      expect(books.length, 1);
      expect(books.first.coverUrl, 'https://s.com/img/abc.jpg');
    });
  });
}
