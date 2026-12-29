import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

/// Draws the app icon in every size: flutter test tool/icon_test.dart
const green = Color(0xFF0B5F5C), yellow = Color(0xFFFFCB3D), cream = Color(0xFFFDFBF4);

/// A "P" written in one stroke over a highlighter mark, in a 100 x 100 field.
void mark(Canvas c, {Color? mono}) {
  if (mono == null) {
    c.save();
    c.translate(50, 63);
    c.rotate(-.1);
    c.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(-34, -9, 68, 18), const Radius.circular(3)), Paint()..color = yellow);
    c.restore();
  }
  final p = Path()
    ..moveTo(39, 80)
    ..cubicTo(40, 62, 42, 42, 44, 25)
    ..cubicTo(56, 14, 76, 18, 74, 35)
    ..cubicTo(72, 51, 55, 56, 42, 52);
  c.drawPath(
      p,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 11.5
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = mono ?? cream);
}

void base(Canvas c, double s) {
  c.drawRect(Rect.fromLTWH(0, 0, s, s),
      Paint()..shader = Gradient.linear(Offset.zero, Offset(s, s), const [Color(0xFF12807A), green, Color(0xFF07403E)], const [0, .5, 1]));
}

Future<void> save(String path, int px, void Function(Canvas) draw) async {
  final r = PictureRecorder(), c = Canvas(r);
  draw(c);
  final img = await r.endRecording().toImage(px, px), d = await img.toByteData(format: ImageByteFormat.png);
  File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(d!.buffer.asUint8List());
}

void main() => test('icons', () async {
  void full(Canvas c, double s) {
    base(c, s);
    c.scale(s / 100);
    mark(c);
  }

  await save('store/icon_1024.png', 1024, (c) => full(c, 1024));
  await save('store/play_icon_512.png', 512, (c) => full(c, 512));
  const res = 'android/app/src/main/res';
  for (final (d, k) in const [('mdpi', 1.0), ('hdpi', 1.5), ('xhdpi', 2.0), ('xxhdpi', 3.0), ('xxxhdpi', 4.0)]) {
    await save('$res/mipmap-$d/ic_launcher.png', (48 * k).round(), (c) {
      final s = 48 * k;
      c.clipRRect(RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, s, s), Radius.circular(s * .22)));
      full(c, s);
    });
    final a = 108 * k;
    await save('$res/mipmap-$d/ic_launcher_background.png', a.round(), (c) => base(c, a));
    for (final (n, m) in const [('foreground', null), ('monochrome', Color(0xFFFFFFFF))]) {
      await save('$res/mipmap-$d/ic_launcher_$n.png', a.round(), (c) {
        c.translate(a * .19, a * .19);
        c.scale(a * .62 / 100);
        mark(c, mono: m);
      });
    }
    await save('$res/drawable-$d/ic_note.png', (24 * k).round(), (c) {
      c.scale(24 * k / 100);
      mark(c, mono: const Color(0xFFFFFFFF));
    });
    await save('$res/drawable-$d/splash.png', (120 * k).round(), (c) {
      c.scale(120 * k / 100);
      mark(c);
    });
  }
  final set = Directory('ios/Runner/Assets.xcassets/AppIcon.appiconset');
  for (final f in set.listSync().whereType<File>().where((f) => f.path.endsWith('.png'))) {
    final m = RegExp(r'App-([\d.]+)x[\d.]+@(\d)x').firstMatch(f.path)!, px = (double.parse(m[1]!) * int.parse(m[2]!)).round();
    await save(f.path, px, (c) => full(c, px.toDouble()));
  }
  for (final (n, k) in const [('LaunchImage', 1), ('LaunchImage@2x', 2), ('LaunchImage@3x', 3)]) {
    await save('ios/Runner/Assets.xcassets/LaunchImage.imageset/$n.png', 120 * k, (c) {
      c.scale(120 * k / 100);
      mark(c);
    });
  }
});
