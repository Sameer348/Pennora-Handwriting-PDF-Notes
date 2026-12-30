import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:pennora/core/ink.dart';
import 'package:pennora/core/model.dart';

void main() {
  testWidgets('straight strokes of every pen can be seen', (t) => t.runAsync(() async {
    for (final kind in PenKind.values) {
      for (final (dx, dy) in [(80.0, 0.0), (0.0, 80.0), (80.0, 5.0)]) {
        final s = Stroke('s', 0, Float32List.fromList([10, 10, .5, 10 + dx / 2, 10 + dy / 2, .5, 10 + dx, 10 + dy, .5]),
            kind: kind, color: 0xFF000000, width: 10);
        final r = PictureRecorder(), c = Canvas(r);
        c.drawColor(const Color(0xFFFFFFFF), BlendMode.src);
        paintStroke(c, s);
        final img = await r.endRecording().toImage(100, 100);
        final px = (await img.toByteData())!;
        final x = 10 + dx ~/ 2, y = 10 + dy ~/ 2;
        expect(px.getUint8((y * 100 + x) * 4), lessThan(200), reason: '$kind $dx,$dy');
      }
    }
  }));
}
