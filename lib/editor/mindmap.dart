import 'dart:math' as math;
import 'dart:ui';

import '../core/model.dart';
import '../core/paint.dart';

class _Node {
  _Node(this.text);
  final String text;
  final kids = <_Node>[];
  int get leaves => kids.isEmpty ? 1 : kids.fold(0, (n, k) => n + k.leaves);
}

const _inks = [0xFFE4572E, 0xFF2F5DA8, 0xFF3F8F4F, 0xFF7A4EA3, 0xFFD6457A, 0xFF17A2B8];

/// Turns an indented list into a mind map. The first line is the middle, indented lines are branches.
List<El> mindMap(String text, Offset center, int layer) {
  final lines = [for (final l in text.replaceAll('\t', '  ').split('\n')) if (l.trim().isNotEmpty) l].take(120).toList();
  if (lines.isEmpty) return [];
  String clean(String s) => s.trim().replaceFirst(RegExp(r'^[-•*]\s*'), '');
  final root = _Node(clean(lines.first)), stack = <(int, _Node)>[(-1, root)];
  for (final l in lines.skip(1)) {
    final depth = l.length - l.trimLeft().length, n = _Node(clean(l));
    while (stack.length > 1 && stack.last.$1 >= depth) {
      stack.removeLast();
    }
    stack.last.$2.kids.add(n);
    stack.add((depth, n));
  }

  final links = <El>[], boxes = <El>[];
  Box box(String s, Offset at, int depth, int color) {
    final size = depth == 0 ? 22.0 : depth == 1 ? 17.0 : 14.0;
    final w = math.min(depth == 0 ? 220.0 : 170.0, s.length * size * .62 + 26);
    final b = fitText(Box(newId(), layer, Rect.fromLTWH(0, 0, w, 10),
        kind: BoxKind.text, data: s, size: size, bold: depth < 2, align: 1, color: depth == 0 ? 0xFFFFFFFF : 0xFF152021,
        fill: depth == 0 ? 0xFF0B5F5C : Color.lerp(const Color(0xFFFFFFFF), Color(color), depth == 1 ? .28 : .13)!.toARGB32()));
    return b.copy(rect: Rect.fromCenter(center: at, width: b.rect.width, height: b.rect.height));
  }

  const row = 50.0, column = 210.0;
  void place(_Node n, Offset from, double top, int side, int depth, int color) {
    final h = n.leaves * row, at = Offset(center.dx + side * column * depth, top + h / 2);
    links.add(Shape(newId(), layer, [from, at], kind: ShapeKind.line, color: color, width: depth == 1 ? 3 : 1.8));
    boxes.add(box(n.text, at, depth, color));
    var y = top;
    for (final k in n.kids) {
      place(k, at, y, side, depth + 1, color);
      y += k.leaves * row;
    }
  }

  // Fill the right side until it holds half of the leaves, the rest goes left.
  final half = root.leaves / 2, right = <_Node>[], left = <_Node>[];
  var n = 0;
  for (final k in root.kids) {
    (n < half ? right : left).add(k);
    n += k.leaves;
  }
  var ink = 0;
  for (final (side, group) in [(1, right), (-1, left)]) {
    var y = center.dy - group.fold(0, (n, k) => n + k.leaves) * row / 2;
    for (final k in group) {
      place(k, center, y, side, 1, _inks[ink++ % _inks.length]);
      y += k.leaves * row;
    }
  }
  return [...links, ...boxes, box(root.text, center, 0, 0)];
}
