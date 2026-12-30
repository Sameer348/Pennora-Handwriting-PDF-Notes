import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'model.dart';

/// Turns pen input into the outline that gets filled on screen and in exports.
Path strokePath(Stroke s) => _paths[s] ??= _build(s);
final _paths = Expando<Path>();

/// Half the drawn width at point [i], from pressure, speed and pen type.
List<double> _halfWidths(Stroke s) {
  final n = s.length, out = List<double>.filled(n, s.width / 2);
  switch (s.kind) {
    case PenKind.technical || PenKind.highlighter:
      return out;
    case PenKind.ballpoint || PenKind.pencil:
      for (var i = 0; i < n; i++) {
        out[i] *= 0.8 + 0.4 * s.points[i * 3 + 2];
      }
    case PenKind.pen:
      for (var i = 0; i < n; i++) {
        out[i] *= 0.35 + 1.3 * s.points[i * 3 + 2];
      }
      // Ink pens lift gradually: thin the last few points on both ends.
      final taper = math.min(6, n ~/ 3);
      for (var i = 0; i < taper; i++) {
        final k = 0.35 + 0.65 * (i / taper);
        out[i] *= k;
        out[n - 1 - i] *= k;
      }
    case PenKind.art:
      // Flat nib held at 45 degrees: thick across the nib, thin along it.
      for (var i = 0; i < n; i++) {
        final a = s.point(math.max(0, i - 1)), b = s.point(math.min(n - 1, i + 1));
        final across = n < 2 ? 1.0 : math.sin((b - a).direction + math.pi / 4).abs();
        out[i] *= (0.25 + 1.15 * across) * (0.7 + 0.6 * s.points[i * 3 + 2]);
      }
  }
  // Smooth sudden width jumps.
  for (var pass = 0; pass < 2; pass++) {
    for (var i = 1; i < n - 1; i++) {
      out[i] = (out[i - 1] + out[i] * 2 + out[i + 1]) / 4;
    }
  }
  return out;
}

Path _build(Stroke s) {
  final n = s.length;
  if (s.line != LineStyle.solid || s.kind == PenKind.highlighter || s.kind == PenKind.technical) {
    return centerPath(s);
  }
  final w = _halfWidths(s);
  if (n == 1) return Path()..addOval(Rect.fromCircle(center: s.point(0), radius: math.max(w[0], 0.4)));
  final left = <Offset>[], right = <Offset>[];
  for (var i = 0; i < n; i++) {
    final a = s.point(math.max(0, i - 1)), b = s.point(math.min(n - 1, i + 1));
    final d = b - a, len = d.distance;
    final nrm = len == 0 ? const Offset(0, 1) : Offset(-d.dy / len, d.dx / len);
    left.add(s.point(i) + nrm * w[i]);
    right.add(s.point(i) - nrm * w[i]);
  }
  final p = Path()..fillType = PathFillType.nonZero;
  p.moveTo(left[0].dx, left[0].dy);
  void smooth(List<Offset> pts) {
    for (var i = 1; i < pts.length - 1; i++) {
      final m = (pts[i] + pts[i + 1]) / 2;
      p.quadraticBezierTo(pts[i].dx, pts[i].dy, m.dx, m.dy);
    }
    p.lineTo(pts.last.dx, pts.last.dy);
  }

  smooth(left);
  final endR = Radius.circular(math.max(w[n - 1], 0.05)), startR = Radius.circular(math.max(w[0], 0.05));
  p.arcToPoint(right[n - 1], radius: endR, clockwise: false);
  smooth(right.reversed.toList());
  p.arcToPoint(left[0], radius: startR, clockwise: false);
  p.close();
  return p;
}

/// The smoothed middle line of a stroke, used for even-width pens.
Path centerPath(Stroke s) {
  final n = s.length, p = Path(), a = s.point(0);
  p.moveTo(a.dx, a.dy);
  if (n == 1) return p..lineTo(a.dx + 0.01, a.dy);
  for (var i = 1; i < n - 1; i++) {
    final c = s.point(i), m = (c + s.point(i + 1)) / 2;
    p.quadraticBezierTo(c.dx, c.dy, m.dx, m.dy);
  }
  final e = s.point(n - 1);
  p.lineTo(e.dx, e.dy);
  // Blended paint skips a path without height or width, so a perfectly straight marker line would not show.
  if (s.kind == PenKind.highlighter) p.lineTo(e.dx + .05, e.dy + .05);
  return s.line == LineStyle.solid ? p : dash(p, s.line, s.width);
}

Path dash(Path src, LineStyle style, double width) {
  if (style == LineStyle.solid) return src;
  final on = style == LineStyle.dotted ? 0.1 : width * 3 + 3, off = width * 2 + 3;
  final out = Path();
  for (final m in src.computeMetrics()) {
    for (var d = 0.0; d < m.length; d += on + off) {
      out.addPath(m.extractPath(d, math.min(d + on, m.length)), Offset.zero);
    }
  }
  return out;
}

void paintStroke(Canvas c, Stroke s, {bool dark = false}) {
  final paint = Paint()
    ..isAntiAlias = true
    ..color = Color(s.color);
  if (s.kind == PenKind.highlighter) {
    paint
      ..color = Color(s.color).withValues(alpha: 0.38)
      ..blendMode = dark ? BlendMode.srcOver : BlendMode.multiply;
  } else if (s.kind == PenKind.pencil) {
    paint.color = paint.color.withValues(alpha: 0.72);
  }
  if (s.line != LineStyle.solid || s.kind == PenKind.highlighter || s.kind == PenKind.technical) {
    paint
      ..style = PaintingStyle.stroke
      ..strokeWidth = s.width
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = s.kind == PenKind.highlighter && s.line == LineStyle.solid ? StrokeCap.butt : StrokeCap.round;
  }
  c.drawPath(strokePath(s), paint);
}

/// Drops points that add nothing (Ramer-Douglas-Peucker), so notes stay small and quick to draw.
Float32List simplify(List<double> pts, double tolerance) {
  final n = pts.length ~/ 3;
  if (n < 3) return Float32List.fromList(pts);
  final keep = List<bool>.filled(n, false);
  keep[0] = keep[n - 1] = true;
  Offset at(int i) => Offset(pts[i * 3], pts[i * 3 + 1]);
  final stack = [(0, n - 1)];
  while (stack.isNotEmpty) {
    final (a, b) = stack.removeLast();
    var far = -1.0, idx = -1;
    for (var i = a + 1; i < b; i++) {
      final d = segmentDistance(at(i), at(a), at(b));
      if (d > far) {
        far = d;
        idx = i;
      }
    }
    // Long gaps would make pressure changes look flat, so keep a point at least every 24 samples.
    if (idx > 0 && (far > tolerance || b - a > 24)) {
      if (far <= tolerance) idx = (a + b) ~/ 2;
      keep[idx] = true;
      stack
        ..add((a, idx))
        ..add((idx, b));
    }
  }
  final out = <double>[];
  for (var i = 0; i < n; i++) {
    if (keep[i]) out.addAll([pts[i * 3], pts[i * 3 + 1], pts[i * 3 + 2]]);
  }
  return Float32List.fromList(out);
}

/// Removes the part of [s] within [r] of [at]. Returns null when nothing was touched.
List<Stroke>? eraseAt(Stroke s, Offset at, double r) {
  if (!s.hit(at, r)) return null;
  final reach = r + s.width / 4;
  // Add points where the stroke is sparse, so the cut follows the eraser and not the stored points.
  final pts = <double>[];
  for (var i = 0; i < s.length; i++) {
    if (i > 0) {
      final a = s.point(i - 1), b = s.point(i);
      final steps = ((b - a).distance / math.max(r / 2, 0.5)).ceil();
      for (var k = 1; k < steps; k++) {
        final t = k / steps, p = Offset.lerp(a, b, t)!;
        pts.addAll([p.dx, p.dy, lerpDouble(s.points[i * 3 - 1], s.points[i * 3 + 2], t)!]);
      }
    }
    pts.addAll([s.points[i * 3], s.points[i * 3 + 1], s.points[i * 3 + 2]]);
  }
  final parts = <List<double>>[[]];
  for (var i = 0; i < pts.length; i += 3) {
    if ((Offset(pts[i], pts[i + 1]) - at).distance <= reach) {
      if (parts.last.isNotEmpty) parts.add([]);
    } else {
      parts.last.addAll([pts[i], pts[i + 1], pts[i + 2]]);
    }
  }
  return [
    for (final p in parts)
      if (p.length >= 6) s.copy(id: newId(), points: simplify(p, 0.15)),
  ];
}

/// Elements caught by a lasso drawn around them.
Set<String> lassoHits(List<Offset> loop, Iterable<El> els) {
  if (loop.length < 3) return {};
  final path = Path()..addPolygon(loop, true);
  final box = path.getBounds();
  return {
    for (final e in els)
      if (box.overlaps(e.bounds) && _inside(path, e)) e.id,
  };
}

bool _inside(Path path, El e) {
  if (e is Stroke) {
    var inside = 0;
    for (var i = 0; i < e.length; i++) {
      if (path.contains(e.point(i))) inside++;
    }
    return inside * 2 >= e.length;
  }
  final b = e.bounds;
  return path.contains(b.center) || [b.topLeft, b.topRight, b.bottomLeft, b.bottomRight].every(path.contains);
}

/// Recognises a rough drawing as a clean shape, or null when it is not close to one.
/// Returns the kind and its corner points.
(ShapeKind, List<Offset>)? recognise(List<Offset> raw) {
  if (raw.length < 6) return null;
  var length = 0.0;
  for (var i = 1; i < raw.length; i++) {
    length += (raw[i] - raw[i - 1]).distance;
  }
  if (length < 24) return null;
  final gap = (raw.last - raw.first).distance;
  if (gap / length > 0.94) return (ShapeKind.line, _level(raw.first, raw.last));
  if (gap > length * 0.22) {
    // An open line that comes back on itself at the end is an arrow.
    final c = _corners(raw, length * 0.05, false);
    if (c.length >= 3 && c.length <= 5) {
      final shaft = (c[1] - c[0]).distance;
      var head = 0.0;
      for (var i = 2; i < c.length; i++) {
        head = math.max(head, (c[i] - c[1]).distance);
      }
      if (shaft > length * 0.5 && head < shaft * 0.45) return (ShapeKind.arrow, _level(c[0], c[1]));
    }
    return null;
  }
  var box = Rect.fromPoints(raw.first, raw.first);
  for (final p in raw) {
    box = box.expandToInclude(Rect.fromPoints(p, p));
  }
  final corners = _corners(raw, math.max(box.longestSide * 0.09, 3), true);
  // How far the points stay from the ellipse that fits the same box.
  var off = 0.0;
  for (final p in raw) {
    final x = (p.dx - box.center.dx) / math.max(box.width / 2, 1);
    final y = (p.dy - box.center.dy) / math.max(box.height / 2, 1);
    off += (math.sqrt(x * x + y * y) - 1).abs();
  }
  off /= raw.length;
  if (off < 0.075) {
    final r = (box.width - box.height).abs() < box.longestSide * 0.14
        ? Rect.fromCenter(center: box.center, width: box.longestSide, height: box.longestSide)
        : box;
    return (ShapeKind.ellipse, [r.topLeft, r.topRight, r.bottomRight, r.bottomLeft]);
  }
  if (corners.length == 4) {
    // Square up a box that was drawn nearly straight.
    final straight = [
      for (var i = 0; i < 4; i++) _tilt(corners[(i + 1) % 4] - corners[i]),
    ].every((a) => a < 0.21);
    if (straight) {
      final r = (box.width - box.height).abs() < box.longestSide * 0.1
          ? Rect.fromCenter(center: box.center, width: box.longestSide, height: box.longestSide)
          : box;
      return (ShapeKind.polygon, [r.topLeft, r.topRight, r.bottomRight, r.bottomLeft]);
    }
  }
  if (corners.length >= 3 && corners.length <= 6) return (ShapeKind.polygon, corners);
  return off < 0.14 ? (ShapeKind.ellipse, [box.topLeft, box.topRight, box.bottomRight, box.bottomLeft]) : null;
}

/// Angle away from the nearest horizontal or vertical.
double _tilt(Offset d) {
  final a = d.direction.abs() % (math.pi / 2);
  return math.min(a, math.pi / 2 - a);
}

List<Offset> _level(Offset a, Offset b) {
  final d = b - a;
  if (_tilt(d) > 0.07) return [a, b];
  return [a, d.dx.abs() > d.dy.abs() ? Offset(b.dx, a.dy) : Offset(a.dx, b.dy)];
}

List<Offset> _corners(List<Offset> pts, double tolerance, bool closed) {
  List<Offset> rdp(List<Offset> l) {
    if (l.length < 3) return l;
    var far = 0.0, idx = 0;
    for (var i = 1; i < l.length - 1; i++) {
      final d = segmentDistance(l[i], l.first, l.last);
      if (d > far) {
        far = d;
        idx = i;
      }
    }
    if (far <= tolerance) return [l.first, l.last];
    return [...rdp(l.sublist(0, idx + 1)).take(rdp(l.sublist(0, idx + 1)).length - 1), ...rdp(l.sublist(idx))];
  }

  if (!closed) return rdp(pts);
  // Start from the point farthest from the start, so the pen-down point is not forced to be a corner.
  var far = 0;
  for (var i = 0; i < pts.length; i++) {
    if ((pts[i] - pts.first).distance > (pts[far] - pts.first).distance) far = i;
  }
  final turned = [...pts.sublist(far), ...pts.sublist(0, far + 1)];
  var c = rdp(turned);
  c = c.sublist(0, c.length - 1);
  // Merge corners that sit almost on top of each other, and drop ones on a straight side.
  final out = <Offset>[];
  for (final p in c) {
    if (out.isEmpty || (p - out.last).distance > tolerance * 1.6) out.add(p);
  }
  if (out.length > 1 && (out.first - out.last).distance <= tolerance * 1.6) out.removeLast();
  for (var i = 0; i < out.length && out.length > 3;) {
    final a = out[(i - 1 + out.length) % out.length], b = out[(i + 1) % out.length];
    if (segmentDistance(out[i], a, b) < tolerance) {
      out.removeAt(i);
    } else {
      i++;
    }
  }
  return out;
}

/// Strokes grouped into written lines, top to bottom, because recognisers read one line at a time.
List<List<Stroke>> inkLines(Iterable<Stroke> strokes) {
  final all = [for (final s in strokes) if (s.kind != PenKind.highlighter) s];
  if (all.isEmpty) return [];
  final heights = [for (final s in all) s.bounds.height]..sort();
  // The taller strokes tell the letter size; print letters also have many flat bars.
  final usual = math.max(heights[heights.length * 3 ~/ 4], 4.0);
  final lines = <(double, double, List<Stroke>)>[];
  for (final s in [...all]..sort((a, b) => a.bounds.center.dy.compareTo(b.bounds.center.dy))) {
    final y = s.bounds.center.dy, l = lines.lastOrNull;
    // Compare with the running middle of the line, so slanted writing stays together.
    if (l != null && y - l.$1 < usual * .75) {
      final n = l.$3.length;
      lines.last = ((l.$1 * n + y) / (n + 1), l.$2, l.$3..add(s));
    } else {
      lines.add((y, y, [s]));
    }
  }
  return [for (final l in lines) l.$3..sort((a, b) => a.bounds.left.compareTo(b.bounds.left))];
}
