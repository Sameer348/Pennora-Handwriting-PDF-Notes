import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:pdfrx/pdfrx.dart';

import 'ink.dart';
import 'model.dart';
import 'paper.dart';
import 'sticker.dart';

/// Decoded pictures and PDF pages of one open note. Tells listeners when something finished loading.
class Assets extends ChangeNotifier {
  Assets(this.fileOf);
  final File Function(String name) fileOf;

  final _images = <String, ui.Image?>{};
  final _pdfs = <String, Future<PdfDocument?>>{};
  final _pages = <String, ({ui.Image image, double scale})>{};
  final _busy = <String>{};
  final _order = <String>[];
  bool _gone = false;

  /// Pictures are kept at this size or below, which is sharp on any screen without filling memory.
  static const maxSide = 2200;

  ui.Image? image(String name) {
    if (!_images.containsKey(name)) unawaited(loadImage(name));
    return _images[name];
  }

  Future<ui.Image?> loadImage(String name) async {
    if (_images[name] != null || !_busy.add(name)) return _images[name];
    _images[name] = null;
    try {
      final buffer = await ui.ImmutableBuffer.fromFilePath(fileOf(name).path);
      final codec = await ui.instantiateImageCodecWithSize(buffer, getTargetSize: (w, h) {
        final k = maxSide / math.max(w, h);
        return k >= 1 ? const ui.TargetImageSize() : ui.TargetImageSize(width: (w * k).round(), height: (h * k).round());
      });
      final frame = await codec.getNextFrame();
      codec.dispose();
      if (_gone) {
        frame.image.dispose();
        return null;
      }
      _images[name] = frame.image;
      notifyListeners();
    } on Object {
      // A missing or damaged picture shows as an empty frame.
    } finally {
      _busy.remove(name);
    }
    return _images[name];
  }

  Future<PdfDocument?> pdf(String name) => _pdfs[name] ??= () async {
    try {
      await pdfrxFlutterInitialize();
      return await PdfDocument.openFile(fileOf(name).path);
    } on Object {
      return null;
    }
  }();

  Future<PdfPage?> pdfPage(NotePage p) async {
    final d = await pdf(p.bgFile!);
    return d == null || p.bgIndex >= d.pages.length ? null : d.pages[p.bgIndex];
  }

  static bool isPdf(String name) => name.endsWith('.pdf');

  /// The picture behind a page. Asks for a sharper one when [scale] (pixels per point) went up.
  ui.Image? background(NotePage p, double scale) {
    final name = p.bgFile!;
    if (!isPdf(name)) return image(name);
    final key = '$name/${p.bgIndex}', have = _pages[key];
    // Round up to steps, so a slow pinch does not render the page again for every frame.
    final want = [1.0, 2.0, 3.0, 4.5].firstWhere((s) => s >= scale, orElse: () => 4.5);
    if (have == null || have.scale < want) unawaited(_render(p, key, want));
    _order
      ..remove(key)
      ..add(key);
    return have?.image;
  }

  Future<ui.Image?> _render(NotePage p, String key, double scale) async {
    if (!_busy.add(key)) return null;
    try {
      final page = await pdfPage(p);
      if (page == null || _gone) return null;
      final k = math.min(scale, 4096 / math.max(page.width, page.height));
      final raw = await page.render(
          fullWidth: page.width * k, fullHeight: page.height * k, backgroundColor: 0xFFFFFFFF);
      if (raw == null) return null;
      final img = await raw.createImage();
      raw.dispose();
      if (_gone) {
        img.dispose();
        return null;
      }
      _pages[key]?.image.dispose();
      _pages[key] = (image: img, scale: scale);
      while (_order.length > 8) {
        _pages.remove(_order.removeAt(0))?.image.dispose();
      }
      notifyListeners();
      return img;
    } on Object {
      return null;
    } finally {
      _busy.remove(key);
    }
  }

  /// Loads everything [p] needs, for exports and thumbnails.
  Future<void> prepare(NotePage p, double scale) async {
    await Future.wait([
      for (final e in p.els)
        if (e is Box && e.kind == BoxKind.image) loadImage(e.data),
      if (p.bgFile != null)
        isPdf(p.bgFile!) ? _prepareBg(p, scale) : loadImage(p.bgFile!),
    ]);
  }

  Future<void> _prepareBg(NotePage p, double scale) async {
    final key = '${p.bgFile}/${p.bgIndex}';
    while (_busy.contains(key)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    if ((_pages[key]?.scale ?? 0) < scale) await _render(p, key, scale);
  }

  @override
  void dispose() {
    _gone = true;
    for (final i in _images.values) {
      i?.dispose();
    }
    for (final p in _pages.values) {
      p.image.dispose();
    }
    for (final d in _pdfs.values) {
      unawaited(d.then((d) => d?.dispose()));
    }
    super.dispose();
  }
}

TextStyle boxStyle(Box b) => TextStyle(
  fontFamily: b.font.isEmpty ? 'Schibsted' : b.font,
  fontSize: b.size,
  height: 1.3,
  color: Color(b.color),
  fontWeight: b.bold ? FontWeight.w700 : FontWeight.w400,
  fontStyle: b.italic ? FontStyle.italic : FontStyle.normal,
  decoration: b.link != null ? TextDecoration.underline : null,
  decorationColor: Color(b.color),
);

const textPad = 6.0;

bool _rtl(String s) {
  final m = RegExp(r'[A-Za-z\u0590-\u08FF\u0900-\u0DFF\u4E00-\u9FFF]').firstMatch(s);
  return m != null && m[0]!.codeUnitAt(0) >= 0x590 && m[0]!.codeUnitAt(0) <= 0x8FF;
}

TextPainter textPainter(Box b) => TextPainter(
  text: TextSpan(text: b.data, style: boxStyle(b)),
  textDirection: _rtl(b.data) ? TextDirection.rtl : TextDirection.ltr,
  textAlign: const [TextAlign.start, TextAlign.center, TextAlign.end][b.align],
)..layout(minWidth: math.max(0, b.rect.width - textPad * 2), maxWidth: math.max(1, b.rect.width - textPad * 2));

/// The box grown or shrunk to hold its text.
Box fitText(Box b) {
  final t = textPainter(b), h = math.max(t.height, b.size * 1.3) + textPad * 2;
  t.dispose();
  return b.copy(rect: Rect.fromLTWH(b.rect.left, b.rect.top, b.rect.width, h));
}

const tapeColors = [0xFFF2B632, 0xFF7CC6BF, 0xFFF29CB7, 0xFF9FB4E8, 0xFF9AA5A8];

/// Draws one element. [open] holds the tapes that are lifted at the moment.
void paintEl(Canvas c, El e, Assets assets, {Set<String> open = const {}, bool links = false, bool dark = false}) {
  switch (e) {
    case Stroke():
      paintStroke(c, e, dark: dark);
    case Shape():
      if (e.fill != null && e.kind != ShapeKind.line && e.kind != ShapeKind.arrow) {
        c.drawPath(e.path, Paint()..color = Color(e.fill!));
      }
      c.drawPath(
          dash(e.path, e.line, e.width),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = e.width
            ..strokeJoin = StrokeJoin.round
            ..strokeCap = StrokeCap.round
            ..color = Color(e.color));
    case Box():
      c.save();
      final m = e.rect.center;
      c.translate(m.dx, m.dy);
      c.rotate(e.angle);
      c.scale(e.flipX ? -1 : 1, e.flipY ? -1 : 1);
      final r = Rect.fromCenter(center: Offset.zero, width: e.rect.width, height: e.rect.height);
      switch (e.kind) {
        case BoxKind.text:
          if (e.fill != null) {
            c.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(6)), Paint()..color = Color(e.fill!));
          }
          final t = textPainter(e);
          t.paint(c, r.topLeft + const Offset(textPad, textPad));
          t.dispose();
        case BoxKind.image:
          final img = assets.image(e.data);
          if (img == null) {
            c.drawRect(r, Paint()..color = const Color(0x1A23474A));
          } else {
            c.drawImageRect(img, Offset.zero & Size(img.width.toDouble(), img.height.toDouble()), r,
                Paint()..filterQuality = FilterQuality.medium);
          }
        case BoxKind.sticker:
          paintSticker(c, r, e.data);
        case BoxKind.tape:
          final lifted = open.contains(e.id), base = Color(e.color);
          c.drawRect(r, Paint()..color = base.withValues(alpha: lifted ? .16 : 1));
          c.save();
          c.clipRect(r);
          final stripe = Paint()
            ..color = (lifted ? base : const Color(0xFFFFFFFF)).withValues(alpha: lifted ? .4 : .28)
            ..strokeWidth = 3;
          for (var x = r.left - r.height; x < r.right; x += 12) {
            c.drawLine(Offset(x, r.bottom), Offset(x + r.height, r.top), stripe);
          }
          c.restore();
        case BoxKind.link:
          if (links) {
            c.drawRRect(
                RRect.fromRectAndRadius(r, const Radius.circular(4)),
                Paint()
                  ..style = PaintingStyle.stroke
                  ..color = const Color(0xFF1F5FBF));
          }
      }
      c.restore();
  }
}

bool isDark(NotePage p) => p.bgFile == null && Color(p.paperColor).computeLuminance() < .3;

/// Everything behind the ink.
void paintBackground(Canvas c, NotePage p, Assets assets, double scale, {Rect? area}) {
  paintPaper(c, p, area: area);
  if (p.bgFile == null) return;
  final img = assets.background(p, scale);
  if (img == null) return;
  c.drawImageRect(img, Offset.zero & Size(img.width.toDouble(), img.height.toDouble()), p.rect,
      Paint()..filterQuality = FilterQuality.medium);
}

/// Elements in drawing order: layer by layer, hidden layers left out. Highlighters go under the ink of their layer.
List<El> ordered(NotePage p, List<Layer> layers) {
  final out = <El>[];
  for (final l in layers) {
    if (!l.visible) continue;
    final mine = p.els.where((e) => e.layer == l.id);
    bool low(El e) => e is Stroke && e.kind == PenKind.highlighter;
    out
      ..addAll(mine.where(low))
      ..addAll(mine.where((e) => !low(e)));
  }
  return out;
}

/// A picture of the page (or of [area] on it).
Future<ui.Image> pageImage(NotePage p, List<Layer> layers, Assets assets,
    {double scale = 2, Rect? area, bool tapes = true, bool background = true, Iterable<El>? only}) async {
  final r = area ?? p.content;
  final k = math.min(scale, 4096 / r.longestSide);
  if (background) await assets.prepare(p, k);
  final rec = ui.PictureRecorder(), c = Canvas(rec);
  c.scale(k);
  c.translate(-r.left, -r.top);
  c.clipRect(r);
  if (background) {
    paintBackground(c, p, assets, k, area: p.infinite ? r : null);
  } else {
    c.drawRect(r, Paint()..color = const Color(0xFFFFFFFF));
  }
  for (final e in only ?? ordered(p, layers)) {
    if (e is Box && e.kind == BoxKind.tape && !tapes) continue;
    paintEl(c, e, assets, dark: isDark(p));
  }
  final pic = rec.endRecording();
  try {
    return await pic.toImage(math.max(1, (r.width * k).round()), math.max(1, (r.height * k).round()));
  } finally {
    pic.dispose();
  }
}

Future<Uint8List> pngOf(ui.Image i) async {
  final d = await i.toByteData(format: ui.ImageByteFormat.png);
  i.dispose();
  return d!.buffer.asUint8List();
}
