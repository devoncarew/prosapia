import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'diff.dart';
import 'page_edits.dart' show pageDirectoryFor;
import 'page_format.dart';
import 'photo_metadata.dart';
import 'research.dart';
import 'server.dart' show itemIdTaken, newId;
import 'staging.dart';
import 'store.dart';
import 'tree.dart';

/// A page's new text, ready to show as a diff and then to save.
class PageEdit {
  PageEdit._(this.page, this.after, this.issues);

  /// The page as it is now.
  final Page page;

  /// Its new text, in the normal form the website saves.
  final String after;

  /// What the new text has wrong that the page did not before: a line that
  /// cannot be read, or a reference to nothing, such as a `#NEW-…`
  /// placeholder not yet replaced.
  final List<String> issues;

  /// Whether the new text differs from the page.
  bool get changed => after != formatPage(page.source);

  /// The page with its new text, as it will be saved.
  Page get draft => page is WikiPage
      ? WikiPage.fromSource(page.id, page.directory, after)
      : Person.fromSource(page.id, page.directory, after);

  /// The change line by line: `-` taken out, `+` put in, and [context]
  /// unchanged lines around each change.
  String diff({int context = 2}) =>
      unifiedDiff(formatPage(page.source), after, context: context);

  /// [page] with its text replaced by [source].
  static PageEdit replace(Research research, Page page, String source) =>
      _of(research, page, formatPage(source.replaceAll('\r\n', '\n')));

  /// [page] with [section] added to the end of its story, before its
  /// `## Notes` section if it has one. A `## Notes` section is added to the
  /// page's own, below what it already has.
  static PageEdit append(Research research, Page page, String section) {
    final source = page.source.replaceAll('\r\n', '\n').trimRight();
    var text = section.replaceAll('\r\n', '\n').trim();
    final notes = _notesHeading.allMatches(source).lastOrNull;
    final String after;
    if (notes == null) {
      after = '$source\n\n$text\n';
    } else if (_notesHeading.matchAsPrefix(text) case final m?) {
      text = text.substring(m.end).trim();
      // A list continues the list the notes end with.
      final gap =
          _listItem.hasMatch(source.split('\n').last) &&
              _listItem.hasMatch(text)
          ? '\n'
          : '\n\n';
      after = text.isEmpty ? '$source\n' : '$source$gap$text\n';
    } else {
      after =
          '${source.substring(0, notes.start).trimRight()}\n\n$text\n\n'
          '${source.substring(notes.start)}\n';
    }
    return _of(research, page, formatPage(after));
  }

  static final _notesHeading = RegExp(r'^## Notes[ \t]*$', multiLine: true);
  static final _listItem = RegExp(r'^\s*([-*+]|\d+[.)])\s');

  static PageEdit _of(Research research, Page page, String after) {
    final before = research.issuesOf(page).toSet();
    final edit = PageEdit._(page, after, const []);
    return PageEdit._(page, after, [
      for (final issue in research.issuesOf(edit.draft))
        if (!before.contains(issue)) issue,
    ]);
  }

  /// Saves the new text as one change by [author], unless the page has
  /// moved on from [basedOn]: then nothing is written and the result says
  /// so.
  Future<SaveResult> save(
    TreeStore store, {
    required int basedOn,
    required Member author,
    required String summary,
    String? helpedBy,
  }) => store.savePerson(
    draft,
    basedOn: basedOn,
    author: author,
    summary: summary,
    helpedBy: helpedBy,
    // The summary is written with the change, by whoever helped write it.
    summaryBy: helpedBy,
  );
}

/// A new page about a family or a thing, such as a company or a house.
class NewPage {
  NewPage._(this.page);

  /// The page as it will be saved, with its new id.
  final WikiPage page;

  /// What its text has wrong, such as no `Title:` line.
  List<String> get issues => page.issues;

  /// A page with [source] as its text, which starts with a `Title:` line,
  /// and a new id.
  static NewPage read(Research research, String source) {
    final text = formatPage(source.replaceAll('\r\n', '\n'));
    final id = newId(WikiPage.prefix, (id) => itemIdTaken(research.tree, id));
    final title = WikiPage.fromSource(id, '', text).title;
    return NewPage._(
      WikiPage.fromSource(id, pageDirectoryFor(title, id), text),
    );
  }

  /// Saves the page as one change by [author], with [helpedBy] the model
  /// that helped.
  Future<SaveResult> save(
    TreeStore store, {
    required Member author,
    String? summary,
    String? helpedBy,
  }) => store.savePerson(
    page,
    basedOn: 0,
    author: author,
    summary: summary ?? 'Start a page: ${page.title}',
    helpedBy: helpedBy,
    summaryBy: helpedBy,
  );
}

/// A new item: a record's details, and its file if it has one.
class NewItem {
  NewItem._(
    this.details,
    this.link,
    this.found,
    this.file,
    this.kind,
    this.back,
    this.backKind,
  );

  /// Reads an item's details from [json]: `title` (required), `date`,
  /// `place`, `transcription`, `notes`, `link`, `found`, and `people`, a list
  /// of page ids or references. [file] is a JPEG, PNG, TIFF, HEIC or PDF;
  /// [back], the back of a photo or postcard, needs [file] as its front.
  /// Throws a [FormatException] saying what is wrong.
  static NewItem read(
    Research research,
    Map<String, Object?> json, {
    File? file,
    File? back,
  }) {
    _checkKeys(json);
    String? text(String key) => _text(json, key);
    final title = text('title');
    if (title == null) throw const FormatException('An item needs a title.');
    final people = _people(research, json['people']);
    String kindOf(File file) {
      if (!file.existsSync()) {
        throw FormatException('No such file: ${file.path}');
      }
      final head = file.openSync();
      final kind = Staging.kindOf(head.readSync(64));
      head.closeSync();
      if (kind == null) {
        throw FormatException(
          '${file.path} is not a JPEG, PNG, TIFF, HEIC or PDF.',
        );
      }
      return kind;
    }

    final kind = file == null ? null : kindOf(file);
    final backKind = back == null ? null : kindOf(back);
    if (back != null) {
      if (file == null) {
        throw const FormatException('A back needs a file for the front.');
      }
      if (backKind == 'pdf' || kind == 'pdf') {
        throw const FormatException('Only a photo has a back, not a PDF.');
      }
    }
    return NewItem._(
      PhotoDetails(
        title: title,
        date: text('date'),
        place: text('place'),
        transcription: text('transcription'),
        notes: text('notes'),
        people: people,
      ),
      text('link'),
      text('found'),
      file,
      kind,
      back,
      backKind,
    );
  }

  final PhotoDetails details;
  final String? link, found;
  final File? file;

  /// The back of the photo in [file], if it has one.
  final File? back;

  /// The kind of [back], as for [kind].
  final String? backKind;

  /// The kind of [file]: `jpg`, `png`, `tif`, `heic` or `pdf`.
  final String? kind;

  /// What will be saved, for the owner to check.
  Map<String, Object?> toJson() => {
    'title': details.title,
    'date': ?details.date,
    'place': ?details.place,
    'people': [for (final p in details.people) '${p.name} (${p.id})'],
    'transcription': ?details.transcription,
    'notes': ?details.notes,
    'link': ?link,
    'found': ?found,
    if (file != null) 'file': '${file!.path} ($kind)',
    if (back != null) 'back': back!.path,
  };

  /// Adds the item to the tree as one change by [author], with [helpedBy]
  /// the model that helped, and returns it with its new id. A file is
  /// stored as the website stores an upload: a JPEG, HEIC or PDF as it is,
  /// anything else as a JPEG, with the details written into it.
  Future<Media> save(
    TreeStore store,
    Tree tree, {
    required Member author,
    String? summary,
    String? helpedBy,
  }) async {
    final id = newId('m', (id) => itemIdTaken(tree, id));
    final Media item;
    final writes = <MediaWrite>[];
    if (file == null) {
      item = Media(id, isBack: false, extension: '', location: '')
        ..title = details.title
        ..date = details.date
        ..place = details.place
        ..transcription = details.transcription
        ..notes = details.notes;
      item.people.addAll(details.people.map((p) => p.id));
      writes.add(MediaWrite(item, null));
    } else {
      // The front and its back are stored as the website stores them: two
      // files with the same id, the back's with -back after it.
      for (final (source, kind, isBack) in [
        (file!, kind, false),
        if (back != null) (back!, backKind, true),
      ]) {
        final work = Directory.systemTemp.createTempSync('prosapia_item');
        final staged = source.copySync(p.join(work.path, 'upload.$kind'));
        final archival = await Staging(work.path).archival(staged);
        final extension = switch (p.extension(archival.path).substring(1)) {
          'heic' => 'heic',
          'pdf' => 'pdf',
          _ => 'jpg',
        };
        writes.add(
          await prepareMedia(
            archival,
            Media(id, isBack: isBack, extension: extension, location: ''),
            details,
          ),
        );
      }
      item = writes.first.media;
    }
    item
      ..link = link
      ..found = found;
    await store.saveMedia(
      writes,
      author: author,
      helpedBy: helpedBy,
      summary:
          summary ??
          'Add a ${switch (item.kind) {
            'source' => 'source',
            'document' => 'document',
            _ => 'photo',
          }}: ${details.title}',
    );
    return item;
  }
}

/// The details an item has.
const itemKeys = [
  'title',
  'date',
  'place',
  'people',
  'transcription',
  'notes',
  'link',
  'found',
];

void _checkKeys(Map<String, Object?> json) {
  for (final key in json.keys) {
    if (!itemKeys.contains(key)) {
      throw FormatException(
        '"$key" is not a detail of an item. Use: ${itemKeys.join(', ')}.',
      );
    }
  }
}

/// [json]'s [key] as text, or null if it is empty or missing.
String? _text(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value != null && value is! String) {
    throw FormatException('"$key" should be text.');
  }
  final s = (value as String?)?.trim() ?? '';
  return s.isEmpty ? null : s;
}

/// The people [refs] names, each a page id or reference.
List<({String id, String name})> _people(Research research, Object? refs) {
  if (refs != null && refs is! List) {
    throw const FormatException('"people" should be a list.');
  }
  return [
    for (final ref in (refs as List?) ?? const [])
      switch (research.pageOf('$ref')) {
        final Person p => (id: p.id, name: p.name),
        _ => throw FormatException('No person in the tree matches $ref.'),
      },
  ];
}

/// New details for an item already in the tree: those given replace what
/// it has, an empty one clears it, and the rest are kept.
class ItemEdit {
  ItemEdit._(this.research, this.item, this.details, this.link, this.found);

  /// [item] with the details in [json] changed: any of `title`, `date`,
  /// `place`, `transcription`, `notes`, `link`, `found`, and `people` (the
  /// whole list). Throws a [FormatException] saying what is wrong.
  static ItemEdit read(
    Research research,
    Media item,
    Map<String, Object?> json,
  ) {
    _checkKeys(json);
    String? text(String key, String? now) =>
        json.containsKey(key) ? _text(json, key) : now;
    final title = text('title', item.title);
    if (title == null) throw const FormatException('An item needs a title.');
    return ItemEdit._(
      research,
      item,
      PhotoDetails(
        title: title,
        date: text('date', item.date),
        place: text('place', item.place),
        transcription: text('transcription', item.transcription),
        notes: text('notes', item.notes),
        people: json.containsKey('people')
            ? _people(research, json['people'])
            : [
                for (final id in item.people)
                  (id: id, name: research.tree.people[id]?.name ?? id),
              ],
        set: item.set,
        setIndex: item.setIndex,
      ),
      text('link', item.link),
      text('found', item.found),
    );
  }

  final Research research;
  final Media item;
  final PhotoDetails details;
  final String? link, found;

  Map<String, Object?> _now() => {
    'title': item.title,
    'date': item.date,
    'place': item.place,
    'people': [for (final id in item.people) _person(id)],
    'transcription': item.transcription,
    'notes': item.notes,
    'link': item.link,
    'found': item.found,
  };

  Map<String, Object?> _next() => {
    'title': details.title,
    'date': details.date,
    'place': details.place,
    'people': [for (final p in details.people) '${p.name} (${p.id})'],
    'transcription': details.transcription,
    'notes': details.notes,
    'link': link,
    'found': found,
  };

  String _person(String id) =>
      '${research.tree.people[id]?.name ?? 'someone not in the tree'} ($id)';

  /// Each detail that changes, as it is and as it will be.
  Map<String, ({Object? from, Object? to})> get changes {
    final now = _now(), next = _next();
    return {
      for (final key in itemKeys)
        if (jsonEncode(now[key]) != jsonEncode(next[key]))
          key: (from: now[key], to: next[key]),
    };
  }

  bool get changed => changes.isNotEmpty;

  /// Saves the new details as one change by [author], as the website does:
  /// written into the item's file, and its back's, when it has one.
  Future<void> save(
    TreeStore store, {
    required Member author,
    String? summary,
    String? helpedBy,
  }) async {
    final back = research.tree.media['${item.id}-back'];
    final writes = [
      for (final m in [item, ?back])
        m.hasFile
            ? await prepareMedia(
                await store.localFile(m),
                Media(
                  m.id,
                  isBack: m.isBack,
                  extension: m.extension,
                  location: m.location,
                ),
                details,
              )
            : MediaWrite(
                Media(m.id, isBack: m.isBack, extension: '', location: '')
                  ..title = details.title
                  ..date = details.date
                  ..place = details.place
                  ..transcription = details.transcription
                  ..notes = details.notes
                  ..set = details.set
                  ..setIndex = details.setIndex
                  ..people.addAll(details.people.map((p) => p.id)),
                null,
              ),
    ];
    for (final w in writes) {
      w.media
        ..link = link
        ..found = found;
    }
    await store.saveMedia(
      writes,
      author: author,
      summary: summary ?? 'Change the details of ${details.title}',
      helpedBy: helpedBy,
    );
  }
}

/// [before] and [after] compared line by line, as `-`, `+` and ` ` lines,
/// with [context] unchanged lines around each change and `…` between.
String unifiedDiff(String before, String after, {int context = 2}) {
  final lines = diffLines(before.trimRight(), after.trimRight());
  final near = List.filled(lines.length, false);
  for (var i = 0; i < lines.length; i++) {
    if (lines[i].kind == DiffKind.same) continue;
    for (var j = i - context; j <= i + context; j++) {
      if (j >= 0 && j < lines.length) near[j] = true;
    }
  }
  final out = <String>[];
  var skipped = false;
  for (var i = 0; i < lines.length; i++) {
    if (!near[i]) {
      skipped = true;
      continue;
    }
    if (skipped && out.isNotEmpty) out.add('…');
    skipped = false;
    final (kind: kind, text: text) = lines[i];
    out.add(switch (kind) {
      DiffKind.same => ' $text',
      DiffKind.removed => '-$text',
      DiffKind.added => '+$text',
    });
  }
  return out.join('\n');
}
