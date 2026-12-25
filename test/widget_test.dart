import 'package:flutter_test/flutter_test.dart';
import 'package:komo/core/txt_parser/chapter_rule.dart';

void main() {
  const ChapterRule rule = ChapterRule();

  test('recognises standard and mixed numerals', () {
    expect(rule.match('第一章 初见')?.title, contains('第一章'));
    expect(rule.match('第123章 重逢')?.title, contains('123'));
    expect(rule.match('第一百二十三回 大结局')?.kind, ChapterLineKind.chapter);
  });

  test('recognises volume markers', () {
    expect(rule.match('第二卷 风起')?.kind, ChapterLineKind.volume);
  });

  test('special chapter names', () {
    expect(rule.match('楔子')?.isSpecial, isTrue);
    expect(rule.match('番外：那年夏天')?.isSpecial, isTrue);
  });

  test('does not match prose', () {
    expect(rule.match('他翻开第3章，看到了一行字。'), isNull);
    expect(rule.match('第三章节课程安排'), isNull);
    expect(rule.match('第一章……第三章'), isNull);
    expect(rule.match('12345'), isNull);
  });

  test('english formats', () {
    expect(rule.match('Chapter 12 The Return')?.title.toLowerCase(),
        contains('chapter'));
    expect(rule.match('SECTION IV')?.kind, ChapterLineKind.chapter);
  });
}
