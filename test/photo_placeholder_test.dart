import 'package:prosapia/src/index.dart';
import 'package:prosapia/src/render.dart';
import 'package:prosapia/src/tree.dart';
import 'package:test/test.dart';

void main() {
  String article(String source) {
    final tree = Tree('test');
    tree.media['m-gdcade'] = Media(
      'm-gdcade',
      isBack: false,
      extension: 'jpg',
      location: '',
    );
    final person = Person.fromSource('p-a1a1a1', 'a-a1a1a1', source);
    tree.people[person.id] = person;
    return Renderer(tree, Index.build(tree)).personArticle(person);
  }

  const placeholder = '<div class="no-photo"';

  test('a person without a photo has an outline in its place', () {
    expect(article('Name: A\nBorn: 1890\n'), contains(placeholder));
    // Even when nothing else is known about them.
    expect(article('Name: A\n'), contains(placeholder));
  });

  test('a person with a photo has no outline', () {
    final html = article('Name: A\nPhoto: #m-gdcade\n');
    expect(html, isNot(contains(placeholder)));
    expect(html, contains('/media/m-gdcade/display'));
  });
}
