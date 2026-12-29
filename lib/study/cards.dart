import 'dart:math' as math;
import 'dart:ui';

import '../core/model.dart';
import '../core/paint.dart';
import '../core/services.dart';
import '../core/store.dart';
import '../editor/controller.dart';

/// One picture card for each study tape on the page: question with the tape on, answer with it lifted.
Future<int> cardsFromTapes(NoteController c, NotePage p) async {
  final tapes = [for (final e in p.els) if (e is Box && e.kind == BoxKind.tape) e];
  final out = <Flashcard>[];
  for (final t in tapes) {
    final b = t.bounds;
    // Enough around the tape to know what is being asked.
    final want = Rect.fromLTRB(p.infinite ? b.left - 160 : 0, b.top - 80, p.infinite ? b.right + 160 : p.size.width, b.bottom + 60);
    final area = p.infinite ? want : want.intersect(p.rect);
    Future<String> shot(bool lifted) async {
      final els = [for (final e in ordered(p, c.doc.layers)) if (!(lifted && e.id == t.id)) e];
      return c.addImage(await pngOf(await pageImage(p, c.doc.layers, c.assets, area: area, only: els)), 'png');
    }

    out.add(Flashcard(newId(), c.item.name, '', '', note: c.id, image: await shot(false), imageBack: await shot(true)));
  }
  if (out.isNotEmpty) await store.putCards(out);
  return out.length;
}

/// The selected ink as the question of a card; the answer is typed.
Future<void> cardFromSelection(NoteController c, String answer) async {
  final p = c.doc.pages.firstWhere((p) => p.id == c.selectionPage);
  final area = c.selectionBounds!.inflate(16);
  final img = await pageImage(p, c.doc.layers, c.assets, area: area, scale: math.min(3, 1600 / area.longestSide), only: c.selected);
  await store.putCards([
    Flashcard(newId(), c.item.name, '', answer, note: c.id, image: await c.addImage(await pngOf(img), 'png')),
  ]);
}
