import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart' show Offset, Rect, Size;
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart' as w;
import 'package:pdfrx/pdfrx.dart';

import 'ink.dart';
import 'model.dart';
import 'paint.dart';
import 'paper.dart';

/// Follows [path] with short lines, close enough that the difference cannot be seen in print.
List<List<Offset>> flatten(ui.Path path, {double tolerance = .04}) => [
  for (final m in path.computeMetrics())
    if (m.length > 0)
      () {
        final n = math.max(2, (m.length / .6).ceil().clamp(2, 6000)), raw = <double>[];
        for (var i = 0; i <= n; i++) {
          final p = m.getTangentForOffset(m.length * i / n)!.position;
          raw.addAll([p.dx, p.dy, 0]);
        }
        final s = simplify(raw, tolerance);
        return [for (var i = 0; i < s.length; i += 3) Offset(s[i], s[i + 1])];
      }(),
];

String _latin(String s) => String.fromCharCodes([for (final c in s.runes) if (c >= 32 && c < 256 && (c < 127 || c > 160)) c else 32]);

/// Writes the pages as a PDF: ink stays sharp, links work, and typed and printed text can be searched and copied.
/// [flat] makes every page one picture instead.
Future<Uint8List> exportPdf(NoteDoc doc, List<NotePage> pages, Assets assets,
    {String title = '', bool tapes = false, bool annotations = true, bool flat = false, void Function(double)? progress}) async {
  final out = w.PdfDocument();
  w.PdfInfo(out, title: title.replaceAll(RegExp(r'[^\x20-\x7E]'), ' ').trim(), producer: 'Pennora');
  final hidden = w.PdfFont.helvetica(out);
  final font = w.PdfTtfFont(out, await rootBundle.load('assets/fonts/SchibstedGrotesk_400Regular.ttf'));
  final made = <String, w.PdfPage>{};
  final sizes = {for (final p in pages) p.id: p.content};
  for (final p in pages) {
    final r = sizes[p.id]!;
    made[p.id] = w.PdfPage(out, pageFormat: w.PdfPageFormat(r.width, r.height));
  }
  for (final (n, p) in pages.indexed) {
    progress?.call(n / pages.length);
    final page = made[p.id]!, r = sizes[p.id]!, g = page.getGraphics(), h = r.height;
    double x(double v) => v - r.left;
    double y(double v) => h - (v - r.top);

    Future<void> picture(Future<ui.Image> Function() make, Rect at) async {
      final img = await make();
      final raw = await img.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
      final pi = w.PdfImage(out, image: raw!.buffer.asUint8List(), width: img.width, height: img.height);
      img.dispose();
      g.drawImage(pi, x(at.left), y(at.bottom), at.width, at.height);
    }

    final els = !annotations ? <El>[] : [
      for (final e in ordered(p, doc.layers))
        if (!(e is Box && (e.kind == BoxKind.link || e.kind == BoxKind.tape && !tapes))) e,
    ];
    if (flat) {
      await picture(() => pageImage(p, doc.layers, assets, scale: 2.5, area: r, only: els), r);
    } else {
      final plain = p.paper == 'blank' && p.bgFile == null;
      if (!plain) {
        await picture(() => pageImage(p, doc.layers, assets, scale: 2.5, area: r, only: const []), r);
      } else if (p.paperColor != 0xFFFFFFFF) {
        g.setFillColor(w.PdfColor.fromInt(p.paperColor));
        g.drawRect(0, 0, r.width, h);
        g.fillPath();
      }
      for (final e in els) {
        switch (e) {
          case Stroke() || Shape():
            _vector(g, e, x, y, isDark(p));
          case Box():
            await picture(() async {
              if (e.kind == BoxKind.image) await assets.loadImage(e.data);
              final b = e.bounds.inflate(1), k = math.min(3.0, 3000 / b.longestSide);
              final rec = ui.PictureRecorder(), c = ui.Canvas(rec)
                ..scale(k)
                ..translate(-b.left, -b.top);
              paintEl(c, e, assets);
              final pic = rec.endRecording();
              final img = await pic.toImage(math.max(1, (b.width * k).round()), math.max(1, (b.height * k).round()));
              pic.dispose();
              return img;
            }, e.bounds.inflate(1));
        }
      }
    }

    // Unseen text on top of the pictures, so search and copy work in any PDF reader.
    void unseen(String s, Rect at) {
      final t = _latin(s);
      if (t.trim().isEmpty || at.height < 1) return;
      final width = hidden.stringMetrics(t).width * at.height;
      g.drawString(hidden, at.height, t, x(at.left), y(at.bottom) + at.height * .2,
          mode: w.PdfTextRenderingMode.invisible, scale: width > 0 ? math.min(at.width / width, 10) : null);
    }

    for (final e in els) {
      if (e is! Box || e.kind != BoxKind.text) continue;
      final lines = e.data.split('\n'), lh = e.size * 1.3;
      for (final (i, l) in lines.indexed) {
        unseen(l, Rect.fromLTWH(e.rect.left + textPad, e.rect.top + textPad + i * lh, e.rect.width - 2 * textPad, e.size));
      }
    }

    void link(Rect at, String to) {
      final box = w.PdfRect(x(at.left), y(at.bottom), at.width, at.height);
      final uri = Uri.tryParse(to);
      if (to.startsWith('page:') && made.containsKey(to.substring(5))) {
        w.PdfAnnot(page, w.PdfAnnotNamedLink(rect: box, dest: to.substring(5)));
      } else if (uri != null && const {'http', 'https', 'mailto'}.contains(uri.scheme)) {
        w.PdfAnnot(page, w.PdfAnnotUrlLink(rect: box, url: to));
      }
    }

    if (annotations) {
      for (final e in p.els) {
        if (e is Box && e.link != null) link(e.bounds, e.link!);
      }
    }
    for (final (at, to) in paperLinks(p)) {
      final target = pages.where((q) => '${q.paper}/${q.label}' == to).firstOrNull;
      if (target != null) link(at, 'page:${target.id}');
    }

    final pdf = p.bgFile != null && Assets.isPdf(p.bgFile!) ? await assets.pdfPage(p) : null;
    if (pdf != null) {
      if (!flat) {
        final t = await pdf.loadStructuredText();
        for (final f in t.fragments) {
          unseen(f.text, f.bounds.toRect(page: pdf, scaledPageSize: p.size));
        }
      }
      for (final l in await pdf.loadLinks(compact: true)) {
        final to = l.url?.toString() ??
            switch (pages.where((q) => q.bgFile == p.bgFile && q.bgIndex == (l.dest?.pageNumber ?? 0) - 1).firstOrNull) {
              final q? => 'page:${q.id}',
              null => null,
            };
        if (to == null) continue;
        for (final q in l.rects) {
          link(q.toRect(page: pdf, scaledPageSize: p.size), to);
        }
      }
    }
    if (p.infinite && p.els.isEmpty) g.drawString(font, 14, 'Empty board', 20, h - 30);
    // Let the screen redraw between pages.
    await Future<void>.delayed(Duration.zero);
  }
  final root = out.outline;
  for (final p in pages) {
    out.pdfNames.addDest(p.id, made[p.id]!);
    if (p.title.isNotEmpty) {
      root.add(w.PdfOutline(out, title: p.title, dest: made[p.id]));
    }
  }
  return out.save();
}

void _vector(w.PdfGraphics g, El e, double Function(double) x, double Function(double) y, bool dark) {
  final ui.Path path;
  final bool fill;
  final double width;
  var color = 0, opacity = 1.0;
  var marker = false;
  if (e is Stroke) {
    path = strokePath(e);
    marker = e.kind == PenKind.highlighter;
    fill = !(e.line != LineStyle.solid || marker || e.kind == PenKind.technical);
    width = e.width;
    color = e.color;
    if (marker) opacity = .38;
    if (e.kind == PenKind.pencil) opacity = .72;
  } else if (e is Shape) {
    path = dash(e.path, e.line, e.width);
    fill = false;
    width = e.width;
    color = e.color;
  } else {
    return;
  }
  g.saveContext();
  void trace(ui.Path p, {bool close = false}) {
    for (final l in flatten(p)) {
      g.moveTo(x(l.first.dx), y(l.first.dy));
      for (final q in l.skip(1)) {
        g.lineTo(x(q.dx), y(q.dy));
      }
      if (close) g.closePath();
    }
  }

  if (e is Shape && e.fill != null && e.kind.index >= ShapeKind.polygon.index) {
    g.setGraphicState(w.PdfGraphicState(opacity: (e.fill! >>> 24) / 255));
    g.setFillColor(w.PdfColor.fromInt(e.fill! | 0xFF000000));
    trace(e.path, close: true);
    g.fillPath();
  }
  g.setGraphicState(w.PdfGraphicState(
      opacity: opacity * (color >>> 24) / 255, blendMode: marker && !dark ? w.PdfBlendMode.multiply : w.PdfBlendMode.normal));
  final c = w.PdfColor.fromInt(color | 0xFF000000);
  if (fill) {
    g.setFillColor(c);
    trace(path, close: true);
    g.fillPath();
  } else {
    g.setStrokeColor(c);
    g.setLineWidth(width);
    g.setLineCap(marker ? w.PdfLineCap.butt : w.PdfLineCap.round);
    g.setLineJoin(w.PdfLineJoin.round);
    trace(path);
    g.strokePath();
  }
  g.restoreContext();
}

/// Pages for an imported PDF, with its own outline as page titles.
Future<List<NotePage>> pagesFromPdf(String file, PdfDocument pdf) async {
  final titles = <int, String>{};
  void walk(List<PdfOutlineNode> nodes) {
    for (final n in nodes) {
      final p = n.dest?.pageNumber;
      if (p != null) titles.putIfAbsent(p, () => n.title.trim());
      walk(n.children);
    }
  }

  try {
    walk(await pdf.loadOutline());
  } on Object {
    // Outlines are a nicety; a broken one must not stop the import.
  }
  return [
    for (final p in pdf.pages)
      NotePage(newId(), Size(p.width.clamp(50, 20000), p.height.clamp(50, 20000)),
          bgFile: file, bgIndex: p.pageNumber - 1, title: titles[p.pageNumber] ?? ''),
  ];
}

/// Printed text of all PDFs in a note, for search. Stops at [limit] letters.
Future<String> pdfText(NoteDoc doc, Assets assets, {int limit = 200000}) async {
  final out = StringBuffer();
  for (final f in {for (final p in doc.pages) if (p.bgFile != null && Assets.isPdf(p.bgFile!)) p.bgFile!}) {
    final d = await assets.pdf(f);
    for (final p in d?.pages ?? const <PdfPage>[]) {
      if (out.length > limit) return out.toString();
      out.writeln((await p.loadText())?.fullText ?? '');
    }
  }
  return out.toString();
}

/// A file name that every system accepts.
String fileName(String title) {
  final s = title.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  final t = s.replaceFirst(RegExp(r'^\.+'), '');
  return t.isEmpty ? 'Note' : (t.length > 80 ? t.substring(0, 80).trim() : t);
}

Future<File> tempFile(Directory tmp, String name) async {
  final d = await Directory('${tmp.path}/share-${newId()}').create(recursive: true);
  return File('${d.path}/$name');
}
