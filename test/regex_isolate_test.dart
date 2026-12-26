import 'package:flutter_test/flutter_test.dart';
import 'package:komo/core/js_runtime/js_sandbox.dart';
import 'package:komo/core/rule_engine/regex_isolate.dart';
import 'package:komo/core/rule_engine/rule_evaluator.dart';
import 'package:komo/core/rule_engine/rule_types.dart';
import 'package:komo/core/utils/errors.dart';

void main() {
  final RuleNode riskyInput = RuleNode(text: '${'a' * 40}b');
  const RuleEnv env = RuleEnv(baseUrl: 'https://example.com');

  test('批量替换只启动一个 isolate 且结果与逐条一致', () async {
    const String pattern = r'(\d+)-(\d+)';
    const String replacement = r'$2/$1';
    final List<String> inputs = <String>[
      'a12-34b',
      'no match',
      '1-2 and 30-400',
      '',
      'x9-8' * 50,
    ];

    final int before = debugRegexIsolateSpawnCount;
    final List<String> batch = await regexReplaceManyInIsolate(
      pattern,
      inputs,
      replacement,
    );
    expect(debugRegexIsolateSpawnCount - before, 1);

    final List<String> single = <String>[
      for (final String input in inputs)
        await regexReplaceInIsolate(pattern, input, replacement),
    ];
    expect(batch, single);
    expect(batch[0], 'a34/12b');
    expect(batch[2], '2/1 and 400/30');
  });

  test('批量替换遇到恶意正则仍会超时', () async {
    final Stopwatch watch = Stopwatch()..start();
    await expectLater(
      regexReplaceManyInIsolate(
        r'(a+)+$',
        <String>['${'a' * 40}b', '${'a' * 40}b'],
        'x',
        timeout: const Duration(milliseconds: 300),
      ),
      throwsA(isA<RegexTimeoutException>()),
    );
    watch.stop();
    expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
  });

  test('多节点 removePattern 只启动一次 isolate', () async {
    final RuleEvaluator evaluator = RuleEvaluator(js: JsSandbox());
    const RuleNode root = RuleNode(
      text: '<div><p>a1</p><p>b2</p><p>c3</p></div>',
      html: '<div><p>a1</p><p>b2</p><p>c3</p></div>',
    );
    final int before = debugRegexIsolateSpawnCount;
    final List<RuleNode> nodes =
        await evaluator.select(r'p##\d+##N##', root, env);
    expect(debugRegexIsolateSpawnCount - before, 1);
    expect(nodes.map((RuleNode n) => n.text).toList(), <String>['aN', 'bN', 'cN']);
  });

  test('恶意正则匹配与替换超时并抛出 RuleException', () async {
    final RuleEvaluator evaluator = RuleEvaluator(
      js: JsSandbox(),
      regexTimeout: const Duration(milliseconds: 300),
    );
    final Stopwatch watch = Stopwatch()..start();

    await expectLater(
      evaluator.select(r'@regex:(a+)+$', riskyInput, env),
      throwsA(
        isA<RuleException>().having(
          (RuleException e) => e.message,
          'message',
          contains('正则匹配超时'),
        ),
      ),
    );
    await expectLater(
      evaluator.select(r'##(a+)+$##x##', riskyInput, env),
      throwsA(
        isA<RuleException>().having(
          (RuleException e) => e.message,
          'message',
          contains('正则匹配超时'),
        ),
      ),
    );
    watch.stop();
    expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
  });

  test('正常正则匹配与替换结果不变', () async {
    final RuleEvaluator evaluator = RuleEvaluator(js: JsSandbox());

    final List<RuleNode> groups = await evaluator.select(
      r'@regex:(\d+)-(\d+)',
      const RuleNode(text: 'x12-34y'),
      env,
    );
    expect(groups.map((RuleNode n) => n.text), <String>['12', '34']);

    final List<RuleNode> replaced = await evaluator.select(
      r'##\d+##N##',
      const RuleNode(text: 'a12b34'),
      env,
    );
    expect(replaced.single.text, 'aNbN');

    await expectLater(
      evaluator.select(r'@regex:([', const RuleNode(text: 'abc'), env),
      throwsA(isA<RuleException>().having(
        (RuleException e) => e.message,
        'message',
        contains('正则表达式无效'),
      )),
    );
  });
}
