import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:pennora/core/model.dart';
import 'package:pennora/core/paint.dart';
import 'package:pennora/core/services.dart';
import 'package:pennora/core/store.dart';
import 'package:pennora/editor/mindmap.dart';
import 'package:pennora/home/create.dart';

/// Example notes for pictures and tests. Never part of the app.
Stroke wave(Offset from, double w, {int color = 0xFF1B1F3B, double width = 2, PenKind kind = PenKind.pen, double amp = 7, double turns = 6}) {
  final p = <double>[];
  for (var i = 0; i <= 80; i++) {
    final t = i / 80;
    p.addAll([from.dx + w * t, from.dy + amp * math.sin(t * turns * 2 * math.pi) * (kind == PenKind.highlighter ? 0 : 1), .35 + .4 * math.sin(t * 9).abs()]);
  }
  return Stroke(newId(), 0, Float32List.fromList(p), kind: kind, color: color, width: width);
}

Box write(String s, Offset at, double w, {double size = 20, String font = 'Kalam', int color = 0xFF1B1F3B, bool bold = false, int? fill}) =>
    fitText(Box(newId(), 0, Rect.fromLTWH(at.dx, at.dy, w, 10), kind: BoxKind.text, data: s, size: size, font: font, color: color, bold: bold, fill: fill));

Box sticker(String s, Rect r, [double angle = 0]) => Box(newId(), 0, r, kind: BoxKind.sticker, data: s, angle: angle);

NotePage biology() => NotePage(newId(), a4, paper: 'lined', paperColor: 0xFFFFFFFF, title: 'Photosynthesis', bookmarked: true, els: [
  wave(const Offset(40, 74), 250, kind: PenKind.highlighter, color: 0xFFFFE14D, width: 22),
  write('Photosynthesis', const Offset(34, 46), 330, size: 34, font: 'Caveat', color: 0xFF0B5F5C),
  write('Plants turn light, water and carbon dioxide\ninto sugar and oxygen.', const Offset(36, 104), 460),
  write('water + CO2 + light = sugar + O2', const Offset(60, 178), 420, size: 22, color: 0xFFD8342B),
  Shape(newId(), 0, const [Offset(54, 172), Offset(456, 172), Offset(456, 222), Offset(54, 222)], kind: ShapeKind.polygon, color: 0xFFD8342B, width: 2),
  write('Happens in the', const Offset(36, 244), 170),
  Box(newId(), 0, const Rect.fromLTWH(186, 252, 130, 26), kind: BoxKind.tape, color: tapeColors[1]),
  write('of the leaf cell.', const Offset(322, 244), 190),
  Shape(newId(), 0, const [Offset(90, 340), Offset(310, 340), Offset(310, 480), Offset(90, 480)], kind: ShapeKind.ellipse, color: 0xFF1E8449, width: 3, fill: 0x331E8449),
  Shape(newId(), 0, const [Offset(420, 330), Offset(300, 380)], kind: ShapeKind.arrow, color: 0xFFE67E22, width: 3),
  Shape(newId(), 0, const [Offset(200, 560), Offset(200, 484)], kind: ShapeKind.arrow, color: 0xFF1F5FBF, width: 3),
  Shape(newId(), 0, const [Offset(312, 440), Offset(430, 470)], kind: ShapeKind.arrow, color: 0xFF1E8449, width: 3),
  sticker('mark:sun:0', const Rect.fromLTWH(425, 280, 76, 76)),
  sticker('mark:drop:3', const Rect.fromLTWH(172, 566, 54, 54)),
  write('chloroplast', const Offset(138, 390), 150, color: 0xFF1E8449),
  write('light', const Offset(500, 300), 80, size: 18), write('water', const Offset(232, 574), 90, size: 18), write('sugar', const Offset(436, 458), 90, size: 18),
  sticker('label:Exam:1', const Rect.fromLTWH(440, 44, 108, 36), -.06),
  write('Ask: why are leaves green and not black?', const Offset(36, 660), 460, font: 'Caveat', size: 26, color: 0xFF7D3C98),
  wave(const Offset(40, 704), 330, color: 0xFF7D3C98, width: 1.6, amp: 2, turns: 9),
]);

NotePage maths() => NotePage(newId(), a4, paper: 'grid', els: [
  write('Integrals', const Offset(30, 30), 300, size: 34, font: 'Caveat', color: 0xFF1F5FBF),
  write('∫ 2x dx = x² + C', const Offset(40, 100), 300, size: 26),
  write('12 × (3 + 4) =', const Offset(40, 170), 210, size: 28), write('84', const Offset(236, 168), 80, size: 30, font: 'Caveat', color: 0xFFD8342B),
  Shape(newId(), 0, const [Offset(60, 520), Offset(60, 280)], kind: ShapeKind.arrow, color: 0xFF1B1F3B, width: 2),
  Shape(newId(), 0, const [Offset(60, 520), Offset(420, 520)], kind: ShapeKind.arrow, color: 0xFF1B1F3B, width: 2),
  Stroke(newId(), 0, Float32List.fromList([for (var i = 0; i <= 40; i++) ...[60 + i * 8.0, 520 - i * i * .14, .5]]), kind: PenKind.pen, color: 0xFFE4572E, width: 3),
]);

/// Fills the library and returns ids by name.
Future<Map<String, String>> fill() async {
  final ids = <String, String>{};
  Future<void> add(String name, Future<Item> i) async => ids[name] = (await i).id;
  for (final (n, c, k) in const [('Biology', 5, 3), ('Work', 2, 2), ('Travel', 6, 10)]) {
    ids[n] = (await store.create(ItemKind.folder, n, color: c, icon: k)).id;
  }
  await add('Plants', newNote(name: 'Plants and light', color: 0, pages: [biology(), NotePage(newId(), a4, paper: 'cornell', title: 'Summary')]));
  await add('Calculus', newNote(name: 'Calculus II', color: 1, pages: [maths()]));
  await add('Map', newNote(
      name: 'Essay plan',
      color: 4,
      kind: ItemKind.board,
      pages: [
        NotePage(newId(), a4, paper: 'dots', infinite: true, els: mindMap(
            'City gardens\n  Why\n    Cooler streets\n    More birds\n    Fresh food\n  Where\n    Roofs\n    Old car parks\n    School yards\n  Look at\n    Paris\n    Singapore\n  Who pays\n    The city\n    Neighbours\n    Shops\n  Problems\n    Water\n    Shade\n    Winter\n  Next step\n    Ask Mina\n    Draw a map', Offset.zero, 0)),
      ]));
  await add('Planner', newPlanner(2027, days: false));
  await add('Lab', newNote(name: 'Lab, week 4', color: 5, parent: ids['Biology']!, pages: [biology()]));
  final t = DateTime.now().millisecondsSinceEpoch;
  await store.putCards([
    Flashcard(newId(), 'Biology', 'What do plants need for photosynthesis?', 'Light, water and carbon dioxide', due: t - 1),
    Flashcard(newId(), 'Biology', 'Where does it happen?', 'In the chloroplast', due: t - 1),
    Flashcard(newId(), 'Spanish', 'la biblioteca', 'the library', due: t - 1),
    Flashcard(newId(), 'Spanish', 'aprender', 'to learn', due: t + 86400000 * 3),
  ]);
  await store.update(store[ids['Plants']!]!.copy(pinned: true, tags: ['exam']));
  return ids;
}
