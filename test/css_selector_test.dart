import 'package:flutter_test/flutter_test.dart';
import 'package:komo/core/rule_engine/css_engine.dart';
import 'package:komo/core/rule_engine/rule_types.dart';

void main() {
  const CssEngine engine = CssEngine();
  const String html = '''
    <table id="bookcon">
      <tr><th>head</th></tr>
      <tr>
        <td>
          <p><a href="/book/1">书一</a></p>
          <p><a href="/author/1">作者一</a></p>
          <p>更新：2024-01-01</p>
          <p><a href="/kind/1">玄幻</a></p>
        </td>
      </tr>
    </table>
    <ul class="list"><li>a</li><li>b</li><li>c</li></ul>
  ''';

  test('nth-of-type fallback picks the right sibling', () async {
    const RuleNode root = RuleNode(text: html, html: html);

    final one = engine.select('p:nth-of-type(1) a@text', root);
    expect(one.length, 1);
    expect(one.first.text, '书一');

    final two = engine.select('p:nth-of-type(2) a@text', root);
    expect(two.first.text, '作者一');

    final href = engine.select('p:nth-of-type(1) a', root);
    expect(href.first.attrs['href'], '/book/1');
  });

  test('first-of-type / last-of-type', () async {
    const RuleNode root = RuleNode(text: html, html: html);
    final first = engine.select('ul.list li:first-of-type@text', root);
    expect(first.first.text, 'a');
    final last = engine.select('ul.list li:last-of-type@text', root);
    expect(last.first.text, 'c');
  });

  test('nth-of-type with expressions', () async {
    const RuleNode root = RuleNode(text: html, html: html);
    final odd = engine.select('ul.list li:nth-of-type(odd)@text', root);
    expect(odd.map((RuleNode n) => n.text), <String>['a', 'c']);
    final gt2 = engine.select('ul.list li:nth-of-type(n+2)@text', root);
    expect(gt2.map((RuleNode n) => n.text), <String>['b', 'c']);
  });

  test('complex selector with :not and descendant still works', () async {
    const RuleNode root = RuleNode(text: html, html: html);
    final rows = engine.select('table#bookcon tr:not(:first-child)', root);
    expect(rows.length, 1);
  });
}
