import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

final _rng = math.Random();

/// Ids become file names, so they only ever contain [a-z0-9].
String newId() =>
    DateTime.now().microsecondsSinceEpoch.toRadixString(36) + _rng.nextInt(1 << 30).toRadixString(36);

final _safeId = RegExp(r'^[a-z0-9]{1,40}$');
bool isSafeId(String id) => _safeId.hasMatch(id);

/// Files that a note may refer to: plain names inside the note's own folder.
final _safeFile = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]{0,60}\.[a-z0-9]{1,5}$');
bool isSafeFile(String name) => _safeFile.hasMatch(name);

double _d(Object? v, [double or = 0]) => v is num && v.isFinite ? v.toDouble() : or;
int _i(Object? v, [int or = 0]) => v is num && v.isFinite ? v.toInt() : or;
double _r(double v) => (v * 100).roundToDouble() / 100;

enum PenKind { pen, ballpoint, technical, pencil, art, highlighter }

enum LineStyle { solid, dashed, dotted }

/// Everything placed on a page. Immutable: an edit makes a new element, so undo is just keeping the old list.
sealed class El {
  const El(this.id, this.layer);
  final String id;
  final int layer;

  Rect get bounds;
  El withLayer(int layer);
  El withId(String id);

  /// Scale about [origin], turn by [angle] about [origin], then move.
  El transform(Offset origin, double sx, double sy, double angle, Offset move);
  Map<String, Object?> toJson();

  bool hit(Offset p, double r) => bounds.inflate(r).contains(p);

  static El? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    if (id is! String || !isSafeId(id)) return null;
    final layer = _i(raw['l']);
    switch (raw['k']) {
      case 's':
        final pts = raw['p'];
        if (pts is! List || pts.length < 3) return null;
        final list = Float32List(pts.length - pts.length % 3);
        for (var i = 0; i < list.length; i++) {
          list[i] = _d(pts[i]);
        }
        return Stroke(
          id,
          layer,
          list,
          kind: PenKind.values[_i(raw['t']).clamp(0, PenKind.values.length - 1)],
          color: _i(raw['c'], 0xFF1B1F3B),
          width: _d(raw['w'], 2).clamp(0.2, 200),
          line: LineStyle.values[_i(raw['d']).clamp(0, 2)],
          at: _i(raw['at'], -1),
        );
      case 'g':
        final pts = raw['p'];
        if (pts is! List || pts.length < 4) return null;
        return Shape(
          id,
          layer,
          [for (var i = 0; i + 1 < pts.length; i += 2) Offset(_d(pts[i]), _d(pts[i + 1]))],
          kind: ShapeKind.values[_i(raw['t']).clamp(0, ShapeKind.values.length - 1)],
          color: _i(raw['c'], 0xFF1B1F3B),
          width: _d(raw['w'], 2).clamp(0.2, 200),
          fill: raw['f'] is num ? _i(raw['f']) : null,
          line: LineStyle.values[_i(raw['d']).clamp(0, 2)],
        );
      case 'b':
        final kind = BoxKind.values[_i(raw['t']).clamp(0, BoxKind.values.length - 1)];
        final data = raw['s'] is String ? raw['s'] as String : '';
        if (kind == BoxKind.image && !isSafeFile(data)) return null;
        return Box(
          id,
          layer,
          Rect.fromLTWH(_d(raw['x']), _d(raw['y']), _d(raw['w'], 10).clamp(1, 1e5), _d(raw['h'], 10).clamp(1, 1e5)),
          kind: kind,
          data: data,
          angle: _d(raw['r']),
          color: _i(raw['c'], 0xFF1B1F3B),
          fill: raw['f'] is num ? _i(raw['f']) : null,
          size: _d(raw['z'], 16).clamp(2, 400),
          font: raw['o'] is String ? raw['o'] as String : '',
          bold: raw['bo'] == 1,
          italic: raw['it'] == 1,
          align: _i(raw['a']).clamp(0, 2),
          flipX: raw['fx'] == 1,
          flipY: raw['fy'] == 1,
          link: raw['u'] is String ? raw['u'] as String : null,
        );
    }
    return null;
  }
}

Offset _apply(Offset p, Offset o, double sx, double sy, double a, Offset m) {
  final dx = (p.dx - o.dx) * sx, dy = (p.dy - o.dy) * sy;
  final c = math.cos(a), s = math.sin(a);
  return Offset(o.dx + dx * c - dy * s + m.dx, o.dy + dx * s + dy * c + m.dy);
}

/// Distance from [p] to the segment [a]-[b].
double segmentDistance(Offset p, Offset a, Offset b) {
  final ab = b - a;
  final len = ab.distanceSquared;
  if (len == 0) return (p - a).distance;
  final t = (((p.dx - a.dx) * ab.dx + (p.dy - a.dy) * ab.dy) / len).clamp(0.0, 1.0);
  return (p - a - ab * t).distance;
}

class Stroke extends El {
  Stroke(
    super.id,
    super.layer,
    this.points, {
    required this.kind,
    required this.color,
    required this.width,
    this.line = LineStyle.solid,
    this.at = -1,
  });

  /// x, y, pressure triples.
  final Float32List points;
  final PenKind kind;
  final int color;
  final double width;
  final LineStyle line;

  /// Position in the page's recording (ms) when this was written, -1 when nothing was recording.
  final int at;

  int get length => points.length ~/ 3;
  Offset point(int i) => Offset(points[i * 3], points[i * 3 + 1]);

  @override
  late final Rect bounds = () {
    var l = double.infinity, t = double.infinity, r = -double.infinity, b = -double.infinity;
    for (var i = 0; i < points.length; i += 3) {
      l = math.min(l, points[i]);
      r = math.max(r, points[i]);
      t = math.min(t, points[i + 1]);
      b = math.max(b, points[i + 1]);
    }
    return Rect.fromLTRB(l, t, r, b).inflate(width / 2);
  }();

  @override
  bool hit(Offset p, double r) {
    final reach = r + width / 2;
    if (!bounds.inflate(r).contains(p)) return false;
    if (length == 1) return (p - point(0)).distance <= reach;
    for (var i = 1; i < length; i++) {
      if (segmentDistance(p, point(i - 1), point(i)) <= reach) return true;
    }
    return false;
  }

  Stroke copy({String? id, int? layer, Float32List? points, int? color, double? width, PenKind? kind}) => Stroke(
    id ?? this.id,
    layer ?? this.layer,
    points ?? this.points,
    kind: kind ?? this.kind,
    color: color ?? this.color,
    width: width ?? this.width,
    line: line,
    at: at,
  );

  @override
  Stroke withLayer(int layer) => copy(layer: layer);
  @override
  Stroke withId(String id) => copy(id: id);

  @override
  Stroke transform(Offset origin, double sx, double sy, double angle, Offset move) {
    final out = Float32List(points.length);
    for (var i = 0; i < points.length; i += 3) {
      final p = _apply(Offset(points[i], points[i + 1]), origin, sx, sy, angle, move);
      out[i] = p.dx;
      out[i + 1] = p.dy;
      out[i + 2] = points[i + 2];
    }
    return copy(points: out, width: width * math.sqrt((sx * sy).abs()));
  }

  @override
  Map<String, Object?> toJson() => {
    'k': 's',
    'id': id,
    'l': layer,
    't': kind.index,
    'c': color,
    'w': _r(width),
    if (line != LineStyle.solid) 'd': line.index,
    if (at >= 0) 'at': at,
    'p': [for (final v in points) _r(v)],
  };
}

enum ShapeKind { line, arrow, polygon, ellipse }

class Shape extends El {
  static final _paths = Expando<Path>();
  Shape(
    super.id,
    super.layer,
    this.points, {
    required this.kind,
    required this.color,
    required this.width,
    this.fill,
    this.line = LineStyle.solid,
  });

  /// The corners. An ellipse keeps the four corners of the box around it, so it can be turned like any polygon.
  final List<Offset> points;
  final ShapeKind kind;
  final int color;
  final double width;
  final int? fill;
  final LineStyle line;

  @override
  late final Rect bounds = () {
    var r = Rect.fromPoints(points.first, points.first);
    for (final p in points) {
      r = r.expandToInclude(Rect.fromPoints(p, p));
    }
    return r.inflate(width / 2);
  }();

  @override
  bool hit(Offset p, double r) {
    if (!bounds.inflate(r).contains(p)) return false;
    if (kind == ShapeKind.ellipse || fill != null) {
      final c = path.contains(p);
      if (fill != null && c) return true;
      if (kind == ShapeKind.ellipse) {
        for (final m in path.computeMetrics()) {
          for (var d = 0.0; d < m.length; d += 4) {
            if ((m.getTangentForOffset(d)!.position - p).distance <= r + width / 2 + 2) return true;
          }
        }
        return false;
      }
    }
    final closed = kind == ShapeKind.polygon;
    for (var i = closed ? 0 : 1; i < points.length; i++) {
      if (segmentDistance(p, points[(i - 1) % points.length], points[i]) <= r + width / 2) return true;
    }
    return false;
  }

  // Kept beside the object: a Path cannot travel to the isolate that writes the note.
  Path get path => _paths[this] ??= () {
    final p = Path();
    if (kind == ShapeKind.ellipse && points.length == 4) {
      const k = 0.5522847498;
      final mid = [for (var i = 0; i < 4; i++) (points[i] + points[(i + 1) % 4]) / 2];
      p.moveTo(mid[0].dx, mid[0].dy);
      for (var i = 0; i < 4; i++) {
        final a = mid[i], b = mid[(i + 1) % 4], corner = points[(i + 1) % 4];
        final c1 = a + (corner - a) * k, c2 = b + (corner - b) * k;
        p.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, b.dx, b.dy);
      }
      return p..close();
    }
    p.addPolygon(points, kind == ShapeKind.polygon);
    if (kind == ShapeKind.arrow && points.length > 1) {
      final tip = points.last, from = points[points.length - 2];
      final a = (tip - from).direction, size = 6 + width * 2.5;
      for (final s in [-1, 1]) {
        final w = tip - Offset.fromDirection(a + s * 0.45, size);
        p
          ..moveTo(tip.dx, tip.dy)
          ..lineTo(w.dx, w.dy);
      }
    }
    return p;
  }();

  Shape copy({String? id, int? layer, List<Offset>? points, int? color, double? width, int? fill}) => Shape(
    id ?? this.id,
    layer ?? this.layer,
    points ?? this.points,
    kind: kind,
    color: color ?? this.color,
    width: width ?? this.width,
    fill: fill ?? this.fill,
    line: line,
  );

  @override
  Shape withLayer(int layer) => copy(layer: layer);
  @override
  Shape withId(String id) => copy(id: id);
  @override
  Shape transform(Offset origin, double sx, double sy, double angle, Offset move) =>
      copy(points: [for (final p in points) _apply(p, origin, sx, sy, angle, move)]);

  @override
  Map<String, Object?> toJson() => {
    'k': 'g',
    'id': id,
    'l': layer,
    't': kind.index,
    'c': color,
    'w': _r(width),
    if (fill != null) 'f': fill,
    if (line != LineStyle.solid) 'd': line.index,
    'p': [
      for (final p in points) ...[_r(p.dx), _r(p.dy)],
    ],
  };
}

enum BoxKind { text, image, tape, sticker, link }

/// A turnable rectangle: text, picture, study tape, sticker or link area.
class Box extends El {
  const Box(
    super.id,
    super.layer,
    this.rect, {
    required this.kind,
    this.data = '',
    this.angle = 0,
    this.color = 0xFF1B1F3B,
    this.fill,
    this.size = 16,
    this.font = '',
    this.bold = false,
    this.italic = false,
    this.align = 0,
    this.flipX = false,
    this.flipY = false,
    this.link,
  });

  final Rect rect;
  final BoxKind kind;

  /// Text, picture file name or sticker name.
  final String data;
  final double angle;
  final int color;
  final int? fill;
  final double size;
  final String font;
  final bool bold, italic, flipX, flipY;
  final int align;

  /// "page:ID", "note:ID" or a web address.
  final String? link;

  Offset toLocal(Offset p) => _apply(p, rect.center, 1, 1, -angle, Offset.zero);

  @override
  Rect get bounds {
    if (angle == 0) return rect;
    final c = [rect.topLeft, rect.topRight, rect.bottomRight, rect.bottomLeft]
        .map((p) => _apply(p, rect.center, 1, 1, angle, Offset.zero))
        .toList();
    var r = Rect.fromPoints(c[0], c[2]);
    for (final p in c) {
      r = r.expandToInclude(Rect.fromPoints(p, p));
    }
    return r;
  }

  @override
  bool hit(Offset p, double r) => rect.inflate(r).contains(toLocal(p));

  Box copy({
    String? id,
    int? layer,
    Rect? rect,
    String? data,
    double? angle,
    int? color,
    int? fill,
    bool noFill = false,
    double? size,
    String? font,
    bool? bold,
    bool? italic,
    int? align,
    bool? flipX,
    bool? flipY,
    String? link,
    bool noLink = false,
  }) => Box(
    id ?? this.id,
    layer ?? this.layer,
    rect ?? this.rect,
    kind: kind,
    data: data ?? this.data,
    angle: angle ?? this.angle,
    color: color ?? this.color,
    fill: noFill ? null : fill ?? this.fill,
    size: size ?? this.size,
    font: font ?? this.font,
    bold: bold ?? this.bold,
    italic: italic ?? this.italic,
    align: align ?? this.align,
    flipX: flipX ?? this.flipX,
    flipY: flipY ?? this.flipY,
    link: noLink ? null : link ?? this.link,
  );

  @override
  Box withLayer(int layer) => copy(layer: layer);
  @override
  Box withId(String id) => copy(id: id);
  @override
  Box transform(Offset origin, double sx, double sy, double angle, Offset move) {
    final c = _apply(rect.center, origin, sx, sy, angle, move);
    return copy(
      rect: Rect.fromCenter(center: c, width: rect.width * sx.abs(), height: rect.height * sy.abs()),
      angle: this.angle + angle,
      size: kind == BoxKind.text ? size * math.sqrt((sx * sy).abs()) : size,
    );
  }

  @override
  Map<String, Object?> toJson() => {
    'k': 'b',
    'id': id,
    'l': layer,
    't': kind.index,
    'x': _r(rect.left),
    'y': _r(rect.top),
    'w': _r(rect.width),
    'h': _r(rect.height),
    if (data.isNotEmpty) 's': data,
    if (angle != 0) 'r': (angle * 1e5).round() / 1e5,
    'c': color,
    if (fill != null) 'f': fill,
    if (kind == BoxKind.text) 'z': _r(size),
    if (font.isNotEmpty) 'o': font,
    if (bold) 'bo': 1,
    if (italic) 'it': 1,
    if (align != 0) 'a': align,
    if (flipX) 'fx': 1,
    if (flipY) 'fy': 1,
    if (link != null) 'u': link,
  };
}

class NotePage {
  const NotePage(
    this.id,
    this.size, {
    this.paper = 'blank',
    this.paperColor = 0xFFFFFFFF,
    this.bgFile,
    this.bgIndex = 0,
    this.els = const [],
    this.title = '',
    this.bookmarked = false,
    this.infinite = false,
    this.label = '',
  });

  final String id;
  final Size size;

  /// Paper template name, see paper.dart. [label] is what planner papers print, such as a month.
  final String paper, label;
  final int paperColor;

  /// PDF (with [bgIndex] as its page) or picture behind the ink.
  final String? bgFile;
  final int bgIndex;
  final List<El> els;
  final String title;
  final bool bookmarked;

  /// Whiteboard without edges.
  final bool infinite;

  NotePage copy({
    String? id,
    Size? size,
    String? paper,
    String? label,
    int? paperColor,
    List<El>? els,
    String? title,
    bool? bookmarked,
  }) => NotePage(
    id ?? this.id,
    size ?? this.size,
    paper: paper ?? this.paper,
    label: label ?? this.label,
    paperColor: paperColor ?? this.paperColor,
    bgFile: bgFile,
    bgIndex: bgIndex,
    els: els ?? this.els,
    title: title ?? this.title,
    bookmarked: bookmarked ?? this.bookmarked,
    infinite: infinite,
  );

  Rect get rect => Offset.zero & size;

  /// The area that holds ink; for a whiteboard this is what gets exported.
  Rect get content {
    if (!infinite) return rect;
    if (els.isEmpty) return rect;
    return els.skip(1).fold(els.first.bounds, (r, e) => r.expandToInclude(e.bounds)).inflate(40);
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'w': size.width,
    'h': size.height,
    'paper': paper,
    if (label.isNotEmpty) 'label': label,
    'color': paperColor,
    if (bgFile != null) 'bg': bgFile,
    if (bgFile != null) 'bgi': bgIndex,
    if (title.isNotEmpty) 'title': title,
    if (bookmarked) 'mark': 1,
    if (infinite) 'inf': 1,
    'els': [for (final e in els) e.toJson()],
  };

  static NotePage? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'], bg = raw['bg'], els = raw['els'];
    if (id is! String || !isSafeId(id)) return null;
    return NotePage(
      id,
      Size(_d(raw['w'], 595).clamp(50, 20000), _d(raw['h'], 842).clamp(50, 20000)),
      paper: raw['paper'] is String ? raw['paper'] as String : 'blank',
      label: raw['label'] is String ? raw['label'] as String : '',
      paperColor: _i(raw['color'], 0xFFFFFFFF),
      bgFile: bg is String && isSafeFile(bg) ? bg : null,
      bgIndex: _i(raw['bgi']).clamp(0, 100000),
      title: raw['title'] is String ? raw['title'] as String : '',
      bookmarked: raw['mark'] == 1,
      infinite: raw['inf'] == 1,
      els: [if (els is List) ...els.map(El.fromJson).nonNulls],
    );
  }
}

class Layer {
  const Layer(this.id, this.name, {this.visible = true, this.locked = false});
  final int id;
  final String name;
  final bool visible, locked;
  Layer copy({String? name, bool? visible, bool? locked}) =>
      Layer(id, name ?? this.name, visible: visible ?? this.visible, locked: locked ?? this.locked);
  Map<String, Object?> toJson() => {'id': id, 'n': name, if (!visible) 'h': 1, if (locked) 'x': 1};
  static Layer? fromJson(Object? r) => r is Map
      ? Layer(_i(r['id']), r['n'] is String ? r['n'] as String : 'Layer', visible: r['h'] != 1, locked: r['x'] == 1)
      : null;
}

class Line {
  const Line(this.at, this.text);

  /// Start in ms.
  final int at;
  final String text;
  Map<String, Object?> toJson() => {'at': at, 't': text};
}

/// A recording inside a note, with its transcript.
class Clip {
  const Clip(this.file, this.name, this.ms, this.created, {this.lines = const []});
  final String file, name;
  final int ms, created;
  final List<Line> lines;
  Clip copy({String? name, List<Line>? lines}) =>
      Clip(file, name ?? this.name, ms, created, lines: lines ?? this.lines);
  Map<String, Object?> toJson() => {
    'f': file,
    'n': name,
    'ms': ms,
    'c': created,
    'l': [for (final l in lines) l.toJson()],
  };
  static Clip? fromJson(Object? r) {
    if (r is! Map || r['f'] is! String || !isSafeFile(r['f'] as String)) return null;
    final l = r['l'];
    return Clip(
      r['f'] as String,
      r['n'] is String ? r['n'] as String : 'Recording',
      _i(r['ms']),
      _i(r['c']),
      lines: [
        if (l is List)
          for (final x in l)
            if (x is Map && x['t'] is String) Line(_i(x['at']), x['t'] as String),
      ],
    );
  }
}

/// The whole content of one note. Immutable, like the pages in it.
class NoteDoc {
  const NoteDoc(this.pages, {this.layers = const [Layer(0, 'Layer 1')], this.clips = const []});
  final List<NotePage> pages;
  final List<Layer> layers;
  final List<Clip> clips;

  NoteDoc copy({List<NotePage>? pages, List<Layer>? layers, List<Clip>? clips}) =>
      NoteDoc(pages ?? this.pages, layers: layers ?? this.layers, clips: clips ?? this.clips);

  NoteDoc withPage(NotePage p) => copy(pages: [for (final q in pages) q.id == p.id ? p : q]);

  Map<String, Object?> toJson() => {
    'v': 1,
    'pages': [for (final p in pages) p.toJson()],
    'layers': [for (final l in layers) l.toJson()],
    'clips': [for (final c in clips) c.toJson()],
  };

  static NoteDoc fromJson(Object? raw) {
    if (raw is! Map || raw['pages'] is! List) throw const FormatException('Not a Pennora note');
    final layers = raw['layers'], clips = raw['clips'];
    final pages = (raw['pages'] as List).map(NotePage.fromJson).nonNulls.toList();
    if (pages.isEmpty) throw const FormatException('This note has no pages');
    final ls = layers is List ? layers.map(Layer.fromJson).nonNulls.toList() : <Layer>[];
    return NoteDoc(
      pages,
      layers: ls.isEmpty ? const [Layer(0, 'Layer 1')] : ls,
      clips: clips is List ? clips.map(Clip.fromJson).nonNulls.toList() : const [],
    );
  }

  /// Typed text, page titles and transcripts, for search.
  String get plainText => [
    for (final p in pages) ...[
      if (p.title.isNotEmpty) p.title,
      for (final e in p.els)
        if (e is Box && e.kind == BoxKind.text) e.data,
    ],
    for (final c in clips) ...[c.name, for (final l in c.lines) l.text],
  ].join('\n');
}

enum ItemKind { folder, note, board, voice, pdf }

/// A row in the library: a folder or a note. The note's content lives in its own folder on disk.
class Item {
  const Item(
    this.id,
    this.kind,
    this.name, {
    this.parent = '',
    this.color = 0,
    this.icon = 0,
    this.created = 0,
    this.modified = 0,
    this.pinned = false,
    this.deleted = 0,
    this.pages = 1,
    this.text = '',
    this.ink = '',
    this.tags = const [],
    this.remind = 0,
    this.order = 0,
  });
  final String id, name, parent;
  final ItemKind kind;

  /// Cover or folder colour and icon, as an index into the palettes in theme.dart.
  final int color, icon;
  final int created, modified, deleted, pages, remind, order;
  final bool pinned;

  /// Searchable text: typed ([text]) and read from handwriting, pictures and PDFs ([ink]).
  final String text, ink;
  final List<String> tags;

  bool get isFolder => kind == ItemKind.folder;

  Item copy({
    String? name,
    String? parent,
    int? color,
    int? icon,
    int? modified,
    bool? pinned,
    int? deleted,
    int? pages,
    String? text,
    String? ink,
    List<String>? tags,
    int? remind,
    int? order,
  }) => Item(
    id,
    kind,
    name ?? this.name,
    parent: parent ?? this.parent,
    color: color ?? this.color,
    icon: icon ?? this.icon,
    created: created,
    modified: modified ?? this.modified,
    pinned: pinned ?? this.pinned,
    deleted: deleted ?? this.deleted,
    pages: pages ?? this.pages,
    text: text ?? this.text,
    ink: ink ?? this.ink,
    tags: tags ?? this.tags,
    remind: remind ?? this.remind,
    order: order ?? this.order,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'k': kind.index,
    'n': name,
    'p': parent,
    'c': color,
    'i': icon,
    'cr': created,
    'mo': modified,
    if (pinned) 'pin': 1,
    if (deleted != 0) 'del': deleted,
    'pg': pages,
    if (text.isNotEmpty) 'tx': text,
    if (ink.isNotEmpty) 'ink': ink,
    if (tags.isNotEmpty) 'tags': tags,
    if (remind != 0) 'rem': remind,
    if (order != 0) 'o': order,
  };

  static Item? fromJson(Object? r) {
    if (r is! Map || r['id'] is! String || !isSafeId(r['id'] as String)) return null;
    String s(String k) => r[k] is String ? r[k] as String : '';
    final parent = s('p'), tags = r['tags'];
    return Item(
      r['id'] as String,
      ItemKind.values[_i(r['k'], 1).clamp(0, ItemKind.values.length - 1)],
      s('n'),
      parent: isSafeId(parent) ? parent : '',
      color: _i(r['c']),
      icon: _i(r['i']),
      created: _i(r['cr']),
      modified: _i(r['mo']),
      pinned: r['pin'] == 1,
      deleted: _i(r['del']),
      pages: _i(r['pg'], 1),
      text: s('tx'),
      ink: s('ink'),
      tags: [if (tags is List) ...tags.whereType<String>()],
      remind: _i(r['rem']),
      order: _i(r['o']),
    );
  }
}
