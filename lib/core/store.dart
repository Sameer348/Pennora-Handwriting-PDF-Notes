import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:archive/archive_io.dart';
import 'package:flutter/foundation.dart';

import 'model.dart';

int now() => DateTime.now().millisecondsSinceEpoch;

/// Item.ink holds the read text of every page, each behind a mark with the page and what was read.
final inkMark = RegExp('\u0001[^\u0002]*\u0002');

const trashDays = 30;
const _day = 86400000;

/// One flashcard with its place in the review schedule.
class Flashcard {
  const Flashcard(
    this.id,
    this.deck,
    this.front,
    this.back, {
    this.note = '',
    this.image = '',
    this.imageBack = '',
    this.due = 0,
    this.days = 0,
    this.ease = 2.5,
    this.seen = 0,
  });
  final String id, deck, front, back, note;

  /// Pictures of the page with the tape on and lifted, stored in the note's folder.
  final String image, imageBack;
  final int due, seen;
  final double days, ease;

  /// SM-2 style schedule. [grade]: 0 again, 1 hard, 2 good, 3 easy.
  Flashcard review(int grade, int at) {
    final e = (ease + const [-0.2, -0.15, 0.0, 0.15][grade]).clamp(1.3, 3.0);
    final d = switch (grade) {
      0 => 0.0,
      1 => math.max(1.0, days * 1.2),
      2 => days < 1 ? 1.0 : math.max(days + 1, days * e),
      _ => days < 1 ? 4.0 : math.max(days + 2, days * e * 1.3),
    };
    final capped = math.min(d, 365.0);
    return Flashcard(id, deck, front, back,
        note: note,
        image: image,
        imageBack: imageBack,
        ease: e,
        days: capped,
        seen: seen + 1,
        due: at + (grade == 0 ? 600000 : (capped * _day).round()));
  }

  Flashcard edit(String deck, String front, String back) => Flashcard(id, deck, front, back,
      note: note, image: image, imageBack: imageBack, due: due, days: days, ease: ease, seen: seen);

  Map<String, Object?> toJson() => {
    'id': id, 'd': deck, 'f': front, 'b': back, 'n': note, 'i': image, 'j': imageBack, //
    'due': due, 'days': days, 'e': ease, 's': seen,
  };

  static Flashcard? fromJson(Object? r) {
    if (r is! Map || r['id'] is! String || !isSafeId(r['id'] as String)) return null;
    String s(String k) => r[k] is String ? r[k] as String : '';
    num n(String k, num or) => r[k] is num && (r[k] as num).isFinite ? r[k] as num : or;
    final note = s('n'), image = s('i'), back = s('j');
    return Flashcard(r['id'] as String, s('d'), s('f'), s('b'),
        note: isSafeId(note) ? note : '',
        image: isSafeFile(image) ? image : '',
        imageBack: isSafeFile(back) ? back : '',
        due: n('due', 0).toInt(),
        days: n('days', 0).toDouble(),
        ease: n('e', 2.5).toDouble().clamp(1.3, 3),
        seen: n('s', 0).toInt());
  }
}

/// All notes on this device. Every note is a folder with doc.json plus its pictures, PDFs and recordings.
class Store extends ChangeNotifier {
  Store(this.root);
  final Directory root;

  final Map<String, Item> _items = {};
  final Map<String, Flashcard> _cards = {};
  Future<void> _queue = Future.value();

  Iterable<Item> get items => _items.values;
  Iterable<Flashcard> get cards => _cards.values;
  Item? operator [](String id) => _items[id];

  Directory noteDir(String id) {
    if (!isSafeId(id)) throw ArgumentError.value(id, 'id');
    return Directory('${root.path}/notes/$id');
  }

  File file(String note, String name) {
    if (!isSafeFile(name)) throw ArgumentError.value(name, 'name');
    return File('${noteDir(note).path}/$name');
  }

  File get _library => File('${root.path}/library.json');

  Future<void> load() async {
    await Directory('${root.path}/notes').create(recursive: true);
    if (!await _read(_library)) {
      _items.clear();
      _cards.clear();
      if (!await _read(File('${_library.path}.bak'))) await _rebuild();
    }
    final old = [for (final i in items) if (i.deleted != 0 && now() - i.deleted > trashDays * _day) i.id];
    if (old.isNotEmpty) await purge(old);
    notifyListeners();
  }

  Future<bool> _read(File f) async {
    try {
      final j = jsonDecode(await f.readAsString()) as Map;
      for (final i in (j['items'] as List).map(Item.fromJson).nonNulls) {
        _items[i.id] = i;
      }
      for (final c in (j['cards'] as List? ?? const []).map(Flashcard.fromJson).nonNulls) {
        _cards[c.id] = c;
      }
      return true;
    } on Object {
      return false;
    }
  }

  /// The index is gone or unreadable: list the notes again from their folders so nothing is lost.
  Future<void> _rebuild() async {
    await for (final d in Directory('${root.path}/notes').list()) {
      final id = d.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
      if (d is! Directory || !isSafeId(id)) continue;
      try {
        final doc = await open(id);
        final t = (await File('${d.path}/doc.json').lastModified()).millisecondsSinceEpoch;
        _items[id] = Item(id, doc.pages.first.infinite ? ItemKind.board : ItemKind.note, 'Recovered note',
            created: t, modified: t, pages: doc.pages.length, text: doc.plainText);
      } on Object {
        continue;
      }
    }
    if (_items.isNotEmpty) await _saveIndex();
  }

  /// Runs file work one after another, so two saves never write the same file at once.
  Future<T> _locked<T>(Future<T> Function() work) {
    final r = _queue.then((_) => work());
    _queue = r.then((_) {}, onError: (_) {});
    return r;
  }

  /// Writes beside the target and then swaps, so a crash never leaves half a file.
  static Future<void> _write(File f, String text) async {
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(text, flush: true);
    await tmp.rename(f.path);
  }

  Future<void> _saveIndex() {
    notifyListeners();
    return _locked(() async {
      final text = jsonEncode({
        'v': 1,
        'items': [for (final i in items) i.toJson()],
        'cards': [for (final c in cards) c.toJson()],
      });
      if (await _library.exists()) await _library.copy('${_library.path}.bak');
      await _write(_library, text);
    });
  }

  /// Waits until everything asked for so far is on disk.
  Future<void> flush() => _queue;

  // Library

  List<Item> children(String parent) =>
      [for (final i in items) if (i.deleted == 0 && i.parent == parent) i];

  List<Item> get trash => [
    for (final i in items)
      if (i.deleted != 0 && _items[i.parent]?.deleted != i.deleted) i,
  ]..sort((a, b) => b.deleted.compareTo(a.deleted));

  List<Item> search(String q) {
    final words = q.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return [];
    return [
      for (final i in items)
        if (i.deleted == 0)
          if ('${i.name}\n${i.text}\n${i.ink.replaceAll(inkMark, ' ')}\n${i.tags.map((t) => '#$t').join(' ')}'.toLowerCase() case final all
              when words.every(all.contains))
            i,
    ]..sort((a, b) => b.modified.compareTo(a.modified));
  }

  Set<String> _tree(String id) => {
    id,
    for (final i in items)
      if (i.parent == id) ..._tree(i.id),
  };

  Future<Item> create(ItemKind kind, String name, {String parent = '', int color = 0, int icon = 0, NoteDoc? doc}) async {
    final t = now();
    final item = Item(newId(), kind, name,
        parent: parent, color: color, icon: icon, created: t, modified: t, pages: doc?.pages.length ?? 0);
    if (doc != null) {
      await noteDir(item.id).create(recursive: true);
      await _write(File('${noteDir(item.id).path}/doc.json'), jsonEncode(doc.toJson()));
    }
    _items[item.id] = item.copy(text: doc?.plainText);
    await _saveIndex();
    return _items[item.id]!;
  }

  Future<void> update(Item i) {
    _items[i.id] = i;
    return _saveIndex();
  }

  /// False when a folder would end up inside itself.
  bool canMove(String id, String parent) => id != parent && !_tree(id).contains(parent);

  Future<void> move(Iterable<String> ids, String parent) {
    for (final id in ids) {
      final i = _items[id];
      if (i != null && canMove(id, parent)) _items[id] = i.copy(parent: parent);
    }
    return _saveIndex();
  }

  Future<void> reorder(List<String> ids) {
    for (var k = 0; k < ids.length; k++) {
      final i = _items[ids[k]];
      if (i != null) _items[ids[k]] = i.copy(order: k + 1);
    }
    return _saveIndex();
  }

  Future<void> trashItems(Iterable<String> ids) {
    final t = now();
    for (final id in ids.expand(_tree).toSet()) {
      final i = _items[id];
      if (i != null && i.deleted == 0) _items[id] = i.copy(deleted: t);
    }
    return _saveIndex();
  }

  Future<void> restore(String id) {
    final t = _items[id]?.deleted ?? 0;
    for (final k in _tree(id)) {
      final i = _items[k]!;
      if (i.deleted != t) continue;
      final gone = k == id && (_items[i.parent]?.deleted ?? 1) != 0;
      _items[k] = i.copy(deleted: 0, parent: gone ? '' : null);
    }
    return _saveIndex();
  }

  /// Deletes for good.
  Future<void> purge(Iterable<String> ids) async {
    final all = {for (final id in ids) if (_items.containsKey(id)) ..._tree(id)};
    all.removeWhere((id) => _items[id]!.deleted == 0);
    for (final id in all) {
      _items.remove(id);
      _cards.removeWhere((_, c) => c.note == id && c.image.isNotEmpty);
    }
    await _saveIndex();
    await _locked(() async {
      for (final id in all) {
        final d = noteDir(id);
        if (await d.exists()) await d.delete(recursive: true);
      }
    });
  }

  Future<Item> duplicate(Item i) async {
    await flush();
    final doc = await open(i.id);
    final copy = await create(i.kind, '${i.name} copy', parent: i.parent, color: i.color, icon: i.icon, doc: doc);
    await for (final f in noteDir(i.id).list()) {
      final name = f.uri.pathSegments.last;
      if (f is File && name != 'doc.json' && isSafeFile(name)) await f.copy('${noteDir(copy.id).path}/$name');
    }
    return copy;
  }

  // Notes

  Future<NoteDoc> open(String id) async =>
      NoteDoc.fromJson(jsonDecode(await File('${noteDir(id).path}/doc.json').readAsString()));

  static const _versionGap = 10 * 60 * 1000, _versionsKept = 20;

  Future<void> save(String id, NoteDoc doc) async {
    final i = _items[id];
    if (i == null) return;
    _items[id] = i.copy(modified: now(), pages: doc.pages.length, text: doc.plainText);
    await _locked(() async {
      final f = File('${noteDir(id).path}/doc.json');
      final text = await compute(_encode, doc);
      final olds = await versions(id);
      if (await f.exists() && (olds.isEmpty || now() - olds.first > _versionGap)) {
        await Directory('${noteDir(id).path}/versions').create();
        await f.copy('${noteDir(id).path}/versions/${now()}.json');
        for (final v in olds.skip(_versionsKept - 1)) {
          await _version(id, v).delete();
        }
      }
      await _write(f, text);
    });
    await _saveIndex();
  }

  static String _encode(NoteDoc d) => jsonEncode(d.toJson());

  File _version(String id, int at) => File('${noteDir(id).path}/versions/$at.json');

  /// Times of the kept older versions, newest first.
  Future<List<int>> versions(String id) async {
    final d = Directory('${noteDir(id).path}/versions');
    if (!await d.exists()) return [];
    return [
      await for (final f in d.list())
        ?int.tryParse(f.uri.pathSegments.last.split('.').first),
    ]..sort((a, b) => b.compareTo(a));
  }

  Future<NoteDoc> openVersion(String id, int at) async =>
      NoteDoc.fromJson(jsonDecode(await _version(id, at).readAsString()));

  /// Copies a file into the note under a fresh name and returns that name.
  Future<String> addFile(String note, File from, String ext) async {
    final e = ext.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
    final name = '${newId()}.${e.isEmpty ? 'bin' : e}';
    await noteDir(note).create(recursive: true);
    await from.copy(file(note, name).path);
    return name;
  }

  Future<String> addBytes(String note, Uint8List bytes, String ext) async {
    final name = '${newId()}.$ext';
    await noteDir(note).create(recursive: true);
    await file(note, name).writeAsBytes(bytes, flush: true);
    return name;
  }

  // Flashcards

  Future<void> putCards(Iterable<Flashcard> cs) {
    for (final c in cs) {
      _cards[c.id] = c;
    }
    return _saveIndex();
  }

  Future<void> removeCards(Iterable<String> ids) {
    ids.toList().forEach(_cards.remove);
    return _saveIndex();
  }

  // Backup

  /// Packs the given items (everything when null) into one file.
  Future<void> backup(File to, {Set<String>? ids}) => _locked(() async {
    final pick = ids == null ? _items.keys.toSet() : {for (final id in ids) ..._tree(id)};
    final zip = ZipFileEncoder()..create(to.path);
    zip.addArchiveFile(ArchiveFile.string(
      'library.json',
      jsonEncode({
        'v': 1,
        'items': [
          for (final id in pick)
            (ids != null && !pick.contains(_items[id]!.parent) ? _items[id]!.copy(parent: '') : _items[id]!).toJson(),
        ],
        'cards': [for (final c in cards) if (ids == null || pick.contains(c.note)) c.toJson()],
      }),
    ));
    for (final id in pick) {
      final d = noteDir(id);
      if (!await d.exists()) continue;
      await for (final f in d.list()) {
        final name = f.uri.pathSegments.last;
        if (f is File && isSafeFile(name)) await zip.addFile(f, 'notes/$id/$name');
      }
    }
    await zip.close();
  });

  static const _maxEntry = 1 << 30, _maxTotal = 8 << 30;

  /// Adds the notes from a backup. A note that is newer on this device is kept. Returns how many came in.
  Future<int> import(File from) async {
    final input = InputFileStream(from.path);
    try {
      final zip = ZipDecoder().decodeStream(input);
      final index = zip.findFile('library.json');
      if (index == null || index.size > 200 << 20) throw const FormatException('Not a Pennora file');
      final Object? j;
      try {
        j = jsonDecode(utf8.decode(index.readBytes()!));
      } on Object {
        throw const FormatException('Not a Pennora file');
      }
      if (j is! Map || j['items'] is! List) throw const FormatException('Not a Pennora file');
      if (zip.files.fold(0, (n, f) => n + f.size) > _maxTotal) throw const FormatException('File is too large');

      final files = <String, List<ArchiveFile>>{};
      for (final f in zip.files) {
        final p = f.name.split('/');
        if (!f.isFile || p.length != 3 || p[0] != 'notes' || !isSafeId(p[1]) || !isSafeFile(p[2])) continue;
        if (f.size > _maxEntry) throw const FormatException('File is too large');
        (files[p[1]] ??= []).add(f);
      }
      var count = 0;
      final incoming = (j['items'] as List).map(Item.fromJson).nonNulls.toList();
      final known = {..._items.keys, for (final i in incoming) i.id};
      for (final i in incoming) {
        final have = _items[i.id];
        if (have != null && have.modified >= i.modified) {
          // The same note, not older here: just bring it back if it was in the trash.
          if (have.deleted != 0 && i.deleted == 0) {
            _items[i.id] = have.copy(deleted: 0);
            count++;
          }
          continue;
        }
        if (!i.isFolder) {
          final parts = files[i.id] ?? const <ArchiveFile>[];
          final doc = parts.where((f) => f.name.endsWith('/doc.json')).firstOrNull;
          if (doc == null) continue;
          try {
            NoteDoc.fromJson(jsonDecode(utf8.decode(doc.readBytes()!)));
          } on Object {
            continue;
          }
          await _locked(() async {
            await noteDir(i.id).create(recursive: true);
            for (final f in [...parts.where((f) => f != doc), doc]) {
              final target = File('${noteDir(i.id).path}/${f.name.split('/').last}');
              final tmp = '${target.path}.tmp';
              final out = OutputFileStream(tmp);
              f.writeContent(out);
              await out.close();
              await File(tmp).rename(target.path);
            }
          });
        }
        _items[i.id] = known.contains(i.parent) ? i : i.copy(parent: '');
        count++;
      }
      // Never let a damaged file create folders that contain each other.
      for (final id in _items.keys.toList()) {
        final seen = {id};
        for (var p = _items[id]!.parent; p.isNotEmpty; p = _items[p]?.parent ?? '') {
          if (!seen.add(p)) {
            _items[id] = _items[id]!.copy(parent: '');
            break;
          }
        }
      }
      for (final c in (j['cards'] as List? ?? const []).map(Flashcard.fromJson).nonNulls) {
        if ((_cards[c.id]?.seen ?? -1) < c.seen) _cards[c.id] = c;
      }
      await _saveIndex();
      return count;
    } on ArchiveException {
      throw const FormatException('Not a Pennora file');
    } finally {
      await input.close();
    }
  }
}
