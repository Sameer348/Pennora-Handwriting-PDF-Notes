import 'dart:io';
import 'dart:ui';

import 'package:path_provider/path_provider.dart';

import 'export.dart';
import 'ink.dart';
import 'model.dart';
import 'native.dart';
import 'paint.dart';
import 'store.dart';

Future<String> savePicture(Image img) async {
  final f = File('${(await getTemporaryDirectory()).path}/${newId()}.png');
  await f.writeAsBytes(await pngOf(img));
  return f.path;
}

/// Reads pen strokes as text, line by line.
Future<String> readStrokes(List<Stroke> strokes, String lang, Assets assets) async {
  Future<String> picture(List<Stroke> s) async {
    final box = s.skip(1).fold(s.first.bounds, (r, e) => r.expandToInclude(e.bounds)).inflate(12);
    // Dark ink on white reads best, whatever the pen colour was.
    final dark = [for (final e in s) e.copy(color: 0xFF000000, kind: PenKind.ballpoint)];
    final page = NotePage('x', box.size);
    return savePicture(await pageImage(page, const [Layer(0, '')], assets, scale: 3, area: box, background: false, only: dark));
  }

  if (Platform.isIOS) return Native.readInk(strokes, lang, () => picture(strokes));
  final out = <String>[];
  for (final l in inkLines(strokes)) {
    out.add(await Native.readInk(l, lang, () => picture(l)));
  }
  return out.where((s) => s.isNotEmpty).join('\n');
}

/// Text read from one page: handwriting, plus pictures.
Future<String> readPage(NotePage p, String lang, Assets assets, {bool pictures = true}) async {
  final strokes = p.els.whereType<Stroke>().toList();
  final out = [if (strokes.isNotEmpty) await readStrokes(strokes, lang, assets)];
  if (pictures) {
    for (final n in [
      for (final e in p.els) if (e is Box && e.kind == BoxKind.image) e.data,
      if (p.bgFile != null && !Assets.isPdf(p.bgFile!)) p.bgFile!,
    ]) {
      out.add(await Native.readImage(assets.fileOf(n).path));
    }
  }
  return out.where((s) => s.trim().isNotEmpty).join('\n');
}

/// Makes a note's handwriting, pictures and PDFs searchable. Pages that did not change are not read again.
/// [ink] is false while the handwriting model is missing; pages with ink then wait for a later run.
Future<void> indexNote(Store store, String id, String lang, {bool ink = true}) async {
  final item = store[id];
  if (item == null) return;
  final assets = Assets((n) => store.file(id, n));
  try {
    final doc = await store.open(id);
    final old = {for (final (mark, text) in inkPages(item.ink)) mark: text};
    final out = StringBuffer();
    var read = 0;
    for (final p in doc.pages) {
      final seen = [for (final e in p.els) if (e is Stroke || e is Box && e.kind == BoxKind.image) e.id];
      if (seen.isEmpty && (p.bgFile == null || Assets.isPdf(p.bgFile!))) continue;
      final mark = '${p.id}:${seen.length}${seen.lastOrNull ?? ''}';
      var text = old[mark];
      if (text == null && read < 40 && (ink || !p.els.any((e) => e is Stroke))) {
        read++;
        text = await readPage(p, lang, assets);
      }
      if (text != null) out.write('\u0001$mark\u0002$text\n');
    }
    final pdf = old['pdf'] ?? (doc.pages.any((p) => p.bgFile != null && Assets.isPdf(p.bgFile!)) ? await pdfText(doc, assets) : '');
    if (pdf.isNotEmpty) out.write('\u0001pdf\u0002$pdf');
    final now = store[id];
    if (now != null && now.ink != '$out') await store.update(now.copy(ink: '$out'));
  } on Object {
    // Search simply misses this note until the next try.
  } finally {
    assets.dispose();
  }
}

/// The marks and texts inside [Item.ink].
Iterable<(String, String)> inkPages(String ink) sync* {
  for (final part in ink.split('\u0001').skip(1)) {
    final i = part.indexOf('\u0002');
    if (i > 0) yield (part.substring(0, i), part.substring(i + 1).trimRight());
  }
}
