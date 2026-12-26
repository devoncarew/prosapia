import 'package:prosapia/src/render.dart';
import 'package:test/test.dart';

void main() {
  test(
    'the dark colours apply when chosen, or by default on a dark device',
    () {
      expect(stylesheet, contains(':root:not([data-theme=light]) {'));
      expect(stylesheet, contains(':root[data-theme=dark] {'));
      expect('--bg: #12161d'.allMatches(stylesheet), hasLength(2));
      // Any other rule for a dark device would ignore the choice.
      expect('prefers-color-scheme'.allMatches(stylesheet), hasLength(1));
    },
  );

  test('a page applies the chosen theme before its styles load', () {
    final page = Renderer.signIn(const {});
    expect(
      page.indexOf('applyTheme();'),
      allOf(greaterThan(0), lessThan(page.indexOf('/style.css'))),
    );
  });
}
