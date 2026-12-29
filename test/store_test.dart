import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pennora/core/calc.dart';
import 'package:pennora/core/ink.dart';
import 'package:pennora/core/model.dart';
import 'package:pennora/core/store.dart';

NoteDoc doc(String text) => NoteDoc([
  NotePage(newId(), const Size(100, 100), els: [Box(newId(), 0, const Rect.fromLTWH(0, 0, 9, 9), kind: BoxKind.text, data: text)]),
]);

void main() {
  late Directory tmp;
  late Store s;
  Future<Store> openStore(String name) async {
    final st = Store(Directory('${tmp.path}/$name'));
    await st.load();
    return st;
  }

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('pennora');
    s = await openStore('a');
  });
  tearDown(() => tmp.delete(recursive: true));

  test('a note with shapes that were already drawn on screen can be saved', () async {
    final shape = Shape(newId(), 0, const [Offset(1, 1), Offset(50, 60)], kind: ShapeKind.ellipse, color: 1, width: 2);
    final line = Stroke(newId(), 0, Float32List.fromList([1, 1, .5, 9, 9, .5]), kind: PenKind.pen, color: 1, width: 2);
    // Drawing fills their caches.
    shape.path.getBounds();
    strokePath(line).getBounds();
    final i = await s.create(ItemKind.note, 'Shapes', doc: doc('x'));
    await s.save(i.id, NoteDoc([NotePage(newId(), const Size(100, 100), els: [shape, line])]));
    expect((await s.open(i.id)).pages.first.els.length, 2);
  });

  test('notes are saved, searched and still there after a restart', () async {
    final n = await s.create(ItemKind.note, 'Biology', doc: doc('cell wall'));
    await s.save(n.id, doc('mitochondria'));
    final again = await openStore('a');
    expect(again.search('mito').single.id, n.id);
    expect(again.search('bio MITO').single.id, n.id);
    expect(again.search('cell'), isEmpty);
    expect((await again.open(n.id)).plainText, 'mitochondria');
    final v = await again.versions(n.id);
    expect((await again.openVersion(n.id, v.single)).plainText, 'cell wall');
  });

  test('a broken index falls back to its copy, then to the note folders', () async {
    final n = await s.create(ItemKind.note, 'One', doc: doc('x'));
    await s.update(n.copy(name: 'Two'));
    final lib = File('${tmp.path}/a/library.json');
    await lib.writeAsString('{"items": [');
    expect((await openStore('a'))[n.id]!.name, 'One');
    await lib.writeAsString('');
    await File('${lib.path}.bak').writeAsString('');
    expect((await openStore('a'))[n.id]!.name, 'Recovered note');
  });

  test('trash takes a folder with its notes and gives both back', () async {
    final f = await s.create(ItemKind.folder, 'School');
    final n = await s.create(ItemKind.note, 'Maths', parent: f.id, doc: doc('x'));
    expect(s.canMove(f.id, f.id), false);
    await s.trashItems([f.id]);
    expect(s.children(''), isEmpty);
    expect(s.trash.single.id, f.id);
    await s.restore(f.id);
    expect(s.children(f.id).single.id, n.id);
    await s.purge([f.id]);
    expect(s[f.id], isNotNull, reason: 'only trashed things can be deleted for good');
    await s.trashItems([n.id]);
    await s.trashItems([f.id]);
    await s.restore(n.id);
    expect(s[n.id]!.parent, '');
    await s.purge([f.id]);
    expect(s[f.id], isNull);
    expect(s.noteDir(n.id).existsSync(), true);
  });

  test('folders cannot be moved inside themselves', () async {
    final a = await s.create(ItemKind.folder, 'A');
    final b = await s.create(ItemKind.folder, 'B', parent: a.id);
    await s.move([a.id], b.id);
    expect(s[a.id]!.parent, '');
  });

  test('a backup restores on another device and never replaces newer work', () async {
    final n = await s.create(ItemKind.note, 'Notes', doc: doc('first'));
    final pic = await s.addBytes(n.id, utf8.encode('png'), 'png');
    final zip = File('${tmp.path}/b.pennora');
    await s.backup(zip);
    final other = await openStore('b');
    expect(await other.import(zip), 1);
    expect((await other.open(n.id)).plainText, 'first');
    expect(other.file(n.id, pic).readAsStringSync(), 'png');
    await other.save(n.id, doc('newer'));
    expect(await other.import(zip), 0);
    expect((await other.open(n.id)).plainText, 'newer');
  });

  test('a harmful or broken backup cannot write outside the notes', () async {
    final id = newId();
    final zip = ZipFileEncoder()..create('${tmp.path}/evil.zip');
    zip.addArchiveFile(ArchiveFile.string('library.json', jsonEncode({
      'items': [Item(id, ItemKind.note, 'x', modified: 5, parent: id).toJson()],
    })));
    zip.addArchiveFile(ArchiveFile.string('notes/$id/doc.json', jsonEncode(doc('x').toJson())));
    zip.addArchiveFile(ArchiveFile.string('notes/$id/../../../evil.txt', 'x'));
    zip.addArchiveFile(ArchiveFile.string('../evil.txt', 'x'));
    await zip.close();
    expect(await s.import(File('${tmp.path}/evil.zip')), 1);
    expect(s[id]!.parent, '');
    expect(tmp.listSync(recursive: true).where((f) => f.path.contains('evil.txt')), isEmpty);
    final junk = File('${tmp.path}/junk')..writeAsStringSync('hello');
    await expectLater(s.import(junk), throwsFormatException);
    expect(() => s.file('a', '../x.txt'), throwsArgumentError);
  });

  test('cards come back later the better they are known', () {
    var c = const Flashcard('a', 'd', 'f', 'b');
    c = c.review(2, 0);
    expect(c.days, 1);
    c = c.review(2, 0);
    expect(c.days, greaterThan(1.9));
    final easy = c.review(3, 0).days, hard = c.review(1, 0).days;
    expect(easy, greaterThan(hard));
    expect(c.review(0, 0).due, 600000);
    for (var i = 0; i < 50; i++) {
      c = c.review(3, 0);
    }
    expect(c.days, 365);
  });

  test('sums and equations are solved, other text is left alone', () {
    expect(solve('12 × (3 + 4) ='), '84');
    expect(solve('7x6='), '42');
    expect(solve('1/3='), '0.333333');
    expect(solve('-2^2'), '-4');
    expect(solve('√16+2²='), '8');
    expect(solve('2x + 3 = 11'), 'x = 4');
    expect(solve('x² - 5x + 6 = 0'), 'x = 3 or 2');
    expect(solve('x^2+1=0'), 'no real answer');
    expect(solve('5/0='), isNull);
    expect(solve('hello world'), isNull);
    expect(solve('2026'), isNull);
    expect(solve('${'(' * 5000}1'), isNull);
  });
}
