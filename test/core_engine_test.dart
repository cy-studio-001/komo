import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:komo/core/js_runtime/js_sandbox.dart';
import 'package:komo/core/pagination/paginator.dart';
import 'package:komo/core/rule_engine/css_engine.dart';
import 'package:komo/core/rule_engine/jsonpath_engine.dart';
import 'package:komo/core/rule_engine/rule_evaluator.dart';
import 'package:komo/core/rule_engine/rule_syntax.dart';
import 'package:komo/core/rule_engine/rule_types.dart';
import 'package:komo/core/txt_parser/encoding.dart';
import 'package:komo/core/utils/errors.dart';

void main() {
  group('JSONPath', () {
    const JsonPathEngine engine = JsonPathEngine();
    final Object? doc = jsonDecode('''
      {"data":{"list":[
        {"name":"甲","author":"A","kind":"玄幻","vip":true},
        {"name":"乙","author":"B","kind":"都市","vip":false},
        {"name":"丙","author":"C","kind":"玄幻","vip":true}
      ],"meta":{"total":3}}}
    ''');

    test(r'$.data.list[*].name', () {
      expect(
          engine.query(r'$.data.list[*].name', doc), <Object?>['甲', '乙', '丙']);
    });

    test(r'$..author (recursive descent)', () {
      expect(engine.query(r'$..author', doc), <Object?>['A', 'B', 'C']);
    });

    test(r'$.data.list[1].name', () {
      expect(engine.query(r'$.data.list[1].name', doc), <Object?>['乙']);
    });

    test('negative index and filter', () {
      expect(engine.query(r'$.data.list[-1].name', doc), <Object?>['丙']);
      expect(
        engine.query(r"$.data.list[?(@.kind=='玄幻')].name", doc),
        <Object?>['甲', '丙'],
      );
    });

    test('invalid json raises a readable error', () {
      expect(
        () => JsonPathEngine.decode('<html>not json</html>',
            ruleName: 'bookList'),
        throwsA(isA<RuleException>()),
      );
    });
  });

  group('CSS engine', () {
    const CssEngine engine = CssEngine();
    const String html = '''
      <html><body>
        <div class="book-list">
          <div class="item"><a href="/b/1" title="一">书名一</a><span class="author">作者一</span></div>
          <div class="item"><a href="/b/2" title="二">书名二</a><span class="author">作者二</span></div>
        </div>
        <ul id="toc"><li><a href="/c/1">第1章</a></li><li><a href="/c/2">第2章</a></li></ul>
      </body></html>
    ''';

    test('selects descendants and reads attributes', () {
      final List<RuleNode> items = engine.select(
          '.book-list .item', const RuleNode(text: html, html: html));
      expect(items.length, 2);
      expect(items.first.text, contains('书名一'));
      expect(items.first.attrs['href'], isNull);
    });

    test('child selector + id selector', () {
      final List<RuleNode> links =
          engine.select('#toc li > a', const RuleNode(text: html, html: html));
      expect(links.length, 2);
      expect(links[1].attrs['href'], '/c/2');
    });

    test('invalid selector raises RuleException', () {
      expect(
        () => engine.select('div[[', const RuleNode(text: html, html: html)),
        throwsA(isA<RuleException>()),
      );
    });
  });

  group('rule syntax', () {
    test('detects engines', () {
      expect(RuleSyntax.detectEngine(r'$.data.list'), RuleEngine.json);
      expect(RuleSyntax.detectEngine('@css:div.item'), RuleEngine.css);
      expect(RuleSyntax.detectEngine('.item a'), RuleEngine.css);
      expect(RuleSyntax.detectEngine('//div[@id="x"]'), RuleEngine.xpath);
      expect(RuleSyntax.detectEngine('正文'), RuleEngine.text);
    });

    test('normalises legado dotted selectors', () {
      expect(RuleSyntax.normalizeLegadoCss('class.book-list'), '.book-list');
      expect(RuleSyntax.normalizeLegadoCss('id.toc'), '#toc');
      expect(RuleSyntax.normalizeLegadoCss('tag.li'), 'li');
    });

    test('parses attribute suffix, index and replace block', () {
      final RuleSpec spec = RuleSyntax.parse(r'.item.0@href');
      expect(spec.attribute, 'href');
      expect(spec.index, 0);
      final RuleSpec replaced = RuleSyntax.parse(r'div##广告##');
      expect(replaced.removePattern, '广告');
    });

    test('splits && and || on the top level only', () {
      expect(RuleSyntax.splitTopLevel(r'a && b || c', '||'),
          <String>[r'a && b', 'c']);
      expect(RuleSyntax.splitTopLevel(r'$.a[?(@.x=="a||b")]', '||'),
          <String>[r'$.a[?(@.x=="a||b")]']);
    });
  });

  group('RuleEvaluator', () {
    final RuleEvaluator evaluator = RuleEvaluator(js: JsSandbox());
    const String html = '''
      <div class="list">
        <div class="item"><a href="/book/1">书名一</a></div>
        <div class="item"><a href="/book/2">书名二</a></div>
      </div>
    ''';

    test('chained && extracts attribute and resolves relative url', () async {
      const RuleNode root =
          RuleNode(text: html, html: html, url: 'https://x.com/list/1');
      final List<RuleNode> nodes = await evaluator.select(
        r'&&.item a@href',
        root,
        const RuleEnv(baseUrl: 'https://x.com/list/1'),
      );
      expect(nodes, isEmpty);

      final List<RuleNode> values = await evaluator.select(
        r'.item a@href',
        root,
        const RuleEnv(baseUrl: 'https://x.com/list/1'),
      );
      expect(values.length, 2);
      expect(values.first.text, 'https://x.com/book/1');
    });

    test('|| returns the first non-empty branch', () async {
      const RuleNode root = RuleNode(text: html, html: html);
      final List<RuleNode> nodes = await evaluator.select(
        r'.missing@text || .item a@text',
        root,
        const RuleEnv(baseUrl: 'https://x.com'),
      );
      expect(nodes.first.text, '书名一');
    });

    test('templates substitute key/page/baseUrl', () async {
      expect(
        RuleEvaluator.expandTemplate(
          'https://s.com/search?q={{key}}&p={{page}}&b={{baseUrl}}',
          const RuleEnv(baseUrl: 'https://s.com', key: '墨', page: 3),
        ),
        'https://s.com/search?q=墨&p=3&b=https://s.com',
      );
    });

    test('JSONPath array result expands into one node per record', () async {
      const String body = '''
        {"results":[
          {"title":"三体","bookUrl":"/book/1","latestTitle":"第213章"},
          {"title":"球状闪电","bookUrl":"/book/2","latestTitle":"第180章"}
        ]}
      ''';
      final RuleNode root = RuleNode(text: body, json: jsonDecode(body));
      const RuleEnv env = RuleEnv(baseUrl: 'https://s.com/search?q=x');

      final List<RuleNode> list = await evaluator.select(
        r'$.results',
        root,
        env.child(ruleName: 'bookList'),
      );
      expect(list.length, 2);

      final String? firstTitle =
          await evaluator.text(r'$.title', list.first, env);
      expect(firstTitle, '三体');
      final String? firstHref =
          await evaluator.text(r'$.bookUrl@href', list.first, env);
      expect(firstHref, 'https://s.com/book/1');

      final List<RuleNode> wildcards = await evaluator.select(
        r'$.results[*]',
        root,
        env,
      );
      expect(wildcards.length, 2);

      final List<RuleNode> single = await evaluator.select(
        r'$.results[0]',
        root,
        env,
      );
      expect(single.length, 1);
      expect(await evaluator.text(r'$.title', single.first, env), '三体');
    });

    test('@content reads the meta content attribute', () async {
      const String page = '''
        <html><head>
          <meta property="og:image" content="https://img.example.com/c.jpg">
        </head><body></body></html>
      ''';
      const RuleNode root = RuleNode(text: page, html: page);
      final List<RuleNode> nodes = await evaluator.select(
        'meta[property="og:image"]@content',
        root,
        const RuleEnv(baseUrl: 'https://book.example.com/1'),
      );
      expect(nodes.first.text, 'https://img.example.com/c.jpg');
    });

    test('XPath selects nodes, attributes and predicates', () async {
      const RuleNode root = RuleNode(text: html, html: html);

      final List<RuleNode> items = await evaluator.select(
        '//div[@class="item"]',
        root,
        const RuleEnv(baseUrl: 'https://x.com'),
      );
      expect(items.length, 2);

      final String? firstTitle = await evaluator.text(
        '//div[@class="item"][1]/a',
        root,
        const RuleEnv(baseUrl: 'https://x.com'),
      );
      expect(firstTitle, '书名一');

      final String? lastHref = await evaluator.text(
        '//a[contains(@href,"/book/2")]',
        root,
        const RuleEnv(baseUrl: 'https://x.com'),
      );
      expect(lastHref, '书名二');

      final String? href = await evaluator.text(
        '//a/@href',
        root,
        const RuleEnv(baseUrl: 'https://x.com/list/1'),
      );
      expect(href, 'https://x.com/book/1');
    });

    test('XPath text() node test and absolute paths', () async {
      const String page = '''
        <html><body><div id="wrap"><p>段落甲</p><p>段落乙</p></div></body></html>
      ''';
      const RuleNode root = RuleNode(text: page, html: page);
      const RuleEnv env = RuleEnv(baseUrl: 'https://x.com');

      final List<RuleNode> texts =
          await evaluator.select('//p/text()', root, env);
      expect(
          texts.map((RuleNode n) => n.text).toList(), <String>['段落甲', '段落乙']);

      final List<RuleNode> abs =
          await evaluator.select('/html/body/div/p', root, env);
      expect(abs.length, 2);
      expect(abs.last.text, '段落乙');
    });

    test('XPath position/contains/attribute predicates', () async {
      const String page = '''
        <html><body><div class="list">
          <a class="book hot" href="/b1">小说一</a>
          <a class="book" href="/b2">小说二</a>
          <a class="ad" href="/ad">广告</a>
        </div></body></html>
      ''';
      const RuleNode root = RuleNode(text: page, html: page);
      const RuleEnv env = RuleEnv(baseUrl: 'https://x.com');

      final List<RuleNode> later = await evaluator.select(
        '//a[position()>1]',
        root,
        env,
      );
      expect(later.map((RuleNode n) => n.text).toList(), <String>['小说二', '广告']);

      final List<RuleNode> books = await evaluator.select(
        '//a[contains(@class,"book")]',
        root,
        env,
      );
      expect(books.length, 2);

      final List<RuleNode> classes =
          await evaluator.select('//a/@class', root, env);
      expect(classes.first.text, 'book hot');
    });

    test('malformed XPath raises a readable error', () async {
      expect(
        () => evaluator.select(
          '//div[@id="x"',
          const RuleNode(text: html, html: html),
          const RuleEnv(baseUrl: 'https://x.com', ruleName: 'bookList'),
        ),
        throwsA(isA<RuleException>()),
      );
    });
  });

  group('JS sandbox', () {
    test('evaluates a string rule against result', () async {
      final JsSandbox js = JsSandbox();
      final Object? value = await js.evaluate(
        script: r"result.replace(/第/g, '').split('#')[0]",
        bindings: <String, Object?>{'result': '第1章#风起'},
      );
      expect(value, '1章');
    });

    test('supports loops, arrays and JSON', () async {
      final JsSandbox js = JsSandbox();
      final Object? value = await js.evaluate(
        script: '''
          var out = [];
          for (var i = 0; i < 3; i++) { out.push(i * 2); }
          var obj = JSON.parse('{"a":1,"b":2}');
          out.join('-') + ':' + (obj.a + obj.b);
        ''',
      );
      expect(value, '0-2-4:3');
    });

    test('polyfills java.md5 and java.base64Encode', () async {
      final JsSandbox js = JsSandbox();
      expect(await js.evaluate(script: "java.md5('abc')"),
          '900150983cd24fb0d6963f7d28e17f72');
      expect(await js.evaluate(script: "java.base64Encode('hi')"), 'aGk=');
    });

    test('infinite loop is stopped by the instruction budget', () async {
      final JsSandbox js = JsSandbox(stepBudget: 20000);
      expect(
        () => js.evaluate(
            script: 'while (true) { }', timeout: const Duration(seconds: 5)),
        throwsA(isA<JsSandboxException>()),
      );
    });

    test('java.ajax reports a readable limitation', () async {
      final JsSandbox js = JsSandbox();
      expect(
        () => js.evaluate(script: "java.ajax('https://example.com')"),
        throwsA(isA<JsSandboxException>()),
      );
    });

    test('java variables persist across evaluations', () async {
      final JsSandbox js = JsSandbox();
      final Map<String, Object?> bag = <String, Object?>{};
      await js.evaluate(
        script: "java.put('token','abc123'); java.putInt('n', 7); 'ok'",
        variables: bag,
      );
      expect(bag['token'], 'abc123');
      expect(bag['n'], 7);
      expect(
        await js.evaluate(
          script: "java.getString('token') + ':' + java.getInt('n')",
          variables: bag,
        ),
        'abc123:7',
      );
      expect(await js.evaluate(script: "java.getInt('n')", variables: bag), 7);
      expect(await js.evaluate(script: "java.getString('n')", variables: bag),
          '7');
      expect(
          await js.evaluate(script: "java.getInt('token')", variables: bag), 0);
      expect(
          await js.evaluate(script: "java.getInt('missing')", variables: bag),
          0);
      expect(
          await js.evaluate(
              script: "java.getString('missing')", variables: bag),
          '');
    });

    test('source.getVariable/putVariable share the same bag', () async {
      final JsSandbox js = JsSandbox();
      final Map<String, Object?> bag = <String, Object?>{};
      await js.evaluate(
        script: "source.putVariable('k','v'); source.getVariable('k')",
        bindings: <String, Object?>{
          'source': <String, Object?>{'url': 'https://x.com'},
        },
        variables: bag,
      );
      expect(bag['k'], 'v');
      expect(
        await js.evaluate(
          script: "source.getVariable('k')",
          bindings: <String, Object?>{
            'source': <String, Object?>{'url': 'https://x.com'},
          },
          variables: bag,
        ),
        'v',
      );
    });

    test('variable bag is sanitised for the isolate boundary', () async {
      final JsSandbox js = JsSandbox();
      final Map<String, Object?> bag = <String, Object?>{};
      await js.evaluate(
        script:
            "java.put('fn', function(){return 1;}); java.put('ok','yes'); 'done'",
        variables: bag,
      );
      expect(bag['ok'], 'yes');
      expect(bag['fn'], isA<String>());
    });

    test('syntax errors surface as a readable exception', () async {
      final JsSandbox js = JsSandbox();
      expect(
        () => js.evaluate(script: 'function ( {'),
        throwsA(isA<JsSandboxException>()),
      );
    });
  });

  group('encoding detection', () {
    test('UTF-8 BOM wins', () {
      final EncodingDetection d = EncodingDetector.detect(
        Uint8List.fromList(<int>[0xEF, 0xBB, 0xBF, ...utf8.encode('第一章')]),
      );
      expect(d.encoding, TextEncoding.utf8);
      expect(d.bomLength, 3);
    });

    test('GBK bytes are not mistaken for UTF-8', () {
      final EncodingDetection d = EncodingDetector.detect(
        Uint8List.fromList(<int>[0xB5, 0xDA, 0xD2, 0xBB, 0xD5, 0xC2]),
      );
      expect(d.encoding, TextEncoding.gb18030);
      expect(
          EncodingDetector.decodeFragment(
            Uint8List.fromList(<int>[0xB5, 0xDA, 0xD2, 0xBB, 0xD5, 0xC2]),
            d.encoding,
          ),
          '第一章');
    });

    test('UTF-16 LE BOM', () {
      final EncodingDetection d = EncodingDetector.detect(
        Uint8List.fromList(<int>[0xFF, 0xFE, 0x2C, 0x7B]),
      );
      expect(d.encoding, TextEncoding.utf16le);
    });
  });

  group('paginator', () {
    test('pages cover the whole chapter without gaps', () {
      final String text =
          List<String>.generate(400, (int i) => '　　这是第$i段测试文字，用来验证分页是否会丢失字符。')
              .join('\n');
      const Paginator paginator = Paginator();
      const PaginationMetrics metrics = PaginationMetrics(
        pageWidth: 320,
        pageHeight: 560,
        fontSize: 18,
        lineHeight: 31.5,
        letterSpacing: 0.4,
        paragraphSpacing: 10,
        firstLineIndent: 36,
        fontId: 'system-400-false',
      );
      final PaginationResult result = paginator.paginate(text, metrics);
      expect(result.pages.length, greaterThan(1));
      expect(result.pages.first.start, 0);
      expect(result.pages.last.end, text.length);
      for (int i = 1; i < result.pages.length; i++) {
        expect(result.pages[i].start, result.pages[i - 1].end);
      }
    });

    test('offset maps back to the containing page', () {
      const PaginationResult result = PaginationResult(
        <PageRange>[
          PageRange(0, 100),
          PageRange(100, 200),
          PageRange(200, 300)
        ],
        300,
      );
      expect(result.pageOfOffset(0), 0);
      expect(result.pageOfOffset(99), 0);
      expect(result.pageOfOffset(100), 1);
      expect(result.pageOfOffset(250), 2);
    });

    test('paragraph gaps cost spacing, not a full line (top-half regression)',
        () {
      final String text =
          List<String>.generate(60, (int i) => '短段落$i，一行。').join('\n');
      const Paginator paginator = Paginator();
      const PaginationMetrics metrics = PaginationMetrics(
        pageWidth: 320,
        pageHeight: 560,
        fontSize: 18,
        lineHeight: 31.5,
        letterSpacing: 0.4,
        paragraphSpacing: 10,
        firstLineIndent: 0,
        fontId: 'system-400-false',
      );
      final PaginationResult result = paginator.paginate(text, metrics);
      expect(result.pages.first.end, greaterThanOrEqualTo(13 * 9));
      expect(result.pages.length, lessThanOrEqualTo(5));
    });

    test('page budget reserves footer and first-page title', () {
      final String text =
          List<String>.generate(60, (int i) => '短段落$i，一行。').join('\n');
      const Paginator paginator = Paginator();
      const PaginationMetrics metrics = PaginationMetrics(
        pageWidth: 320,
        pageHeight: 560,
        fontSize: 18,
        lineHeight: 31.5,
        letterSpacing: 0.4,
        paragraphSpacing: 10,
        firstLineIndent: 0,
        fontId: 'system-400-false',
        reserveTop: 56,
        reserveBottom: 26,
      );
      final PaginationResult result = paginator.paginate(text, metrics);
      expect(result.pages.first.end, 100); // 11 段正文（89 字）+ 11 个换行
      expect(result.pages[1].end - result.pages[1].start,
          greaterThanOrEqualTo(12 * 10 - 1));
      expect(result.pages.length, lessThanOrEqualTo(6));
    });

    test('emoji surrogate pairs count as full width and stay on one page', () {
      final String text = '😀' * 100;
      const Paginator paginator = Paginator();
      const PaginationMetrics metrics = PaginationMetrics(
        pageWidth: 200,
        pageHeight: 100,
        fontSize: 20,
        lineHeight: 20,
        letterSpacing: 0,
        paragraphSpacing: 0,
        firstLineIndent: 0,
        fontId: 'system-400-false',
      );
      final PaginationResult result = paginator.paginate(text, metrics);
      // 每个 emoji 占 1em（20px），每行 10 个，每页 5 行 = 50 个 = 100 码元。
      expect(result.pages.length, 2);
      expect(result.pages.first.length, 100);
      expect(result.pages.last.end, text.length);
    });

    test('cache key invalidates on any typography change', () {
      const PaginationMetrics a = PaginationMetrics(
        pageWidth: 320,
        pageHeight: 560,
        fontSize: 18,
        lineHeight: 31.5,
        letterSpacing: 0.4,
        paragraphSpacing: 10,
        firstLineIndent: 36,
        fontId: 'system',
      );
      final PaginationMetrics b = PaginationMetrics(
        pageWidth: a.pageWidth,
        pageHeight: a.pageHeight,
        fontSize: 20,
        lineHeight: a.lineHeight,
        letterSpacing: a.letterSpacing,
        paragraphSpacing: a.paragraphSpacing,
        firstLineIndent: a.firstLineIndent,
        fontId: a.fontId,
      );
      expect(
        const PageCacheKey(bookId: 'b', chapterIndex: 1, metrics: a),
        isNot(PageCacheKey(bookId: 'b', chapterIndex: 1, metrics: b)),
      );
    });
  });
}
