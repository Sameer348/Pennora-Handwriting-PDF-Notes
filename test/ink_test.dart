import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:pennora/core/ink.dart';
import 'package:pennora/core/model.dart';

Stroke line(Offset a, Offset b, {int n = 20, PenKind kind = PenKind.pen}) => Stroke(
  newId(),
  0,
  Float32List.fromList([
    for (var i = 0; i < n; i++) ...[a.dx + (b.dx - a.dx) * i / math.max(1, n - 1), a.dy + (b.dy - a.dy) * i / math.max(1, n - 1), 0.5],
  ]),
  kind: kind,
  color: 0xFF000000,
  width: 2,
);

List<Offset> walk(List<Offset> corners, {double wobble = 1.5}) {
  final r = math.Random(4), out = <Offset>[];
  for (var i = 1; i < corners.length; i++) {
    for (var k = 0; k < 20; k++) {
      out.add(
        Offset.lerp(corners[i - 1], corners[i], k / 20)! +
            Offset((r.nextDouble() - .5) * wobble, (r.nextDouble() - .5) * wobble),
      );
    }
  }
  return out..add(corners.last);
}

void main() {
  test('every pen makes a drawable outline, even for a dot', () {
    for (final k in PenKind.values) {
      expect(strokePath(line(Offset.zero, const Offset(100, 40), kind: k)).getBounds().width, greaterThan(90));
      expect(strokePath(line(const Offset(5, 5), const Offset(5, 5), n: 1, kind: k)).getBounds().isFinite, true);
    }
  });

  test('simplify keeps the ends and drops points on a straight line', () {
    final s = line(Offset.zero, const Offset(100, 0), n: 20);
    final p = simplify(s.points, 0.1);
    expect(p.length, 6);
    expect(p[3], 100);
  });

  test('the eraser splits a stroke in two and leaves far strokes alone', () {
    final s = Stroke(newId(), 0, Float32List.fromList([0, 0, .5, 100, 0, .5]),
        kind: PenKind.pen, color: 0, width: 2);
    final parts = eraseAt(s, const Offset(50, 0), 5)!;
    expect(parts.length, 2);
    expect(parts[0].bounds.right, lessThan(47));
    expect(parts[1].bounds.left, greaterThan(53));
    expect(eraseAt(s, const Offset(50, 40), 5), isNull);
  });

  test('lasso picks what is inside', () {
    final a = line(const Offset(10, 10), const Offset(20, 20)), b = line(const Offset(200, 10), const Offset(220, 20));
    expect(lassoHits([Offset.zero, const Offset(50, 0), const Offset(50, 50), const Offset(0, 50)], [a, b]), {a.id});
  });

  test('rough drawings become clean shapes', () {
    expect(recognise(walk([Offset.zero, const Offset(200, 6)]))!.$1, ShapeKind.line);
    final box = recognise(walk([Offset.zero, const Offset(200, 4), const Offset(198, 100), const Offset(2, 98), const Offset(1, 2)]))!;
    expect((box.$1, box.$2.length), (ShapeKind.polygon, 4));
    expect(box.$2[0].dy, box.$2[1].dy);
    final tri = recognise(walk([const Offset(100, 0), const Offset(200, 160), const Offset(0, 160), const Offset(100, 0)]))!;
    expect((tri.$1, tri.$2.length), (ShapeKind.polygon, 3));
    final circle = recognise([for (var i = 0; i <= 60; i++) Offset(100 + 80 * math.cos(i * math.pi / 30), 100 + 78 * math.sin(i * math.pi / 30))])!;
    expect(circle.$1, ShapeKind.ellipse);
    expect(recognise([for (var i = 0; i < 80; i++) Offset(i * 3.0, 30 * math.sin(i / 4))]), isNull);
  });

  test('a square drawn by hand is not taken for a circle', () {
    final s = recognise(walk([Offset.zero, const Offset(100, 2), const Offset(99, 100), const Offset(1, 99), const Offset(0, 1)], wobble: 3))!;
    expect((s.$1, s.$2.length), (ShapeKind.polygon, 4));
  });

  test('notes survive saving and loading, and bad data is refused', () {
    final doc = NoteDoc(
      [
        NotePage(newId(), const Size(595, 842), els: [
          line(Offset.zero, const Offset(9, 9)),
          Shape(newId(), 0, const [Offset.zero, Offset(5, 5)], kind: ShapeKind.arrow, color: 1, width: 2, fill: 7),
          Box(newId(), 0, const Rect.fromLTWH(1, 2, 30, 40), kind: BoxKind.text, data: 'Salam', angle: 1, bold: true),
        ]),
      ],
      clips: const [Clip('a1.wav', 'Class', 9000, 1, lines: [Line(10, 'hello')])],
    );
    final back = NoteDoc.fromJson(doc.toJson());
    expect(back.toJson(), doc.toJson());
    expect(back.plainText, contains('Salam'));
    expect(back.plainText, contains('hello'));
    expect(() => NoteDoc.fromJson({'pages': []}), throwsFormatException);
    expect(() => NoteDoc.fromJson('x'), throwsFormatException);
    final evil = NotePage.fromJson({'id': 'a', 'bg': '../../secret.pdf', 'els': [{'k': 'b', 'id': 'b', 't': 1, 's': '../x.png'}]})!;
    expect(evil.bgFile, isNull);
    expect(evil.els, isEmpty);
  });

  test('transform turns and scales a box about a point', () {
    final b = Box(newId(), 0, const Rect.fromLTWH(0, 0, 10, 10), kind: BoxKind.image, data: 'a.png');
    final t = b.transform(Offset.zero, 2, 2, math.pi / 2, const Offset(100, 0));
    expect(t.rect.center.dx, closeTo(90, .001));
    expect(t.rect.center.dy, closeTo(10, .001));
    expect(t.rect.width, 20);
  });

  test('print letters stay on one line, separate lines stay apart', () {
    List<Stroke> hello(double top) => [
      for (final (a, b, c, d) in const [
        (60, 0, 60, 70), (60, 35, 90, 35), (90, 0, 90, 70), (115, 0, 115, 70), (115, 0, 145, 0), (115, 35, 140, 35), (115, 70, 145, 70), //
        (165, 0, 165, 70), (165, 70, 192, 70), (210, 0, 210, 70), (210, 70, 238, 70), (260, 0, 285, 0), (285, 0, 285, 70), (285, 70, 260, 70), (260, 70, 260, 0),
      ])
        Stroke('$top$a$b$c$d', 0, Float32List.fromList([a + .0, top + b, .5, c + .0, top + d, .5]), kind: PenKind.pen, color: 0xFF000000, width: 2),
    ];
    expect(inkLines(hello(0)), hasLength(1));
    expect([for (final l in inkLines([...hello(100), ...hello(0), ...hello(200)])) l.length], [15, 15, 15]);
  });
}
