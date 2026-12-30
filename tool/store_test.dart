import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pennora/core/model.dart' show PenKind;
import 'package:pennora/core/theme.dart';
import 'package:pennora/editor/controller.dart';
import 'package:pennora/editor/toolbar.dart';

import '../test/screens_test.dart' show loadFonts;

/// Designs the store pictures from the photographs in build/cap: flutter test tool/store_test.dart
const deep = Color(0xFF07403E), cream = Color(0xFFFDFBF4), night = Color(0xFF101516), coral = Color(0xFFE4572E);
final caps = <String, ui.Image>{};

class Sheet extends CustomPainter {
  const Sheet({this.paper = cream, this.line = const Color(0xFFC9DCEC), this.margin = const Color(0xFFE9A3A3), this.dots = false, this.u = 1});
  final Color paper, line, margin;
  final bool dots;
  final double u;
  @override
  void paint(Canvas c, Size s) {
    c.drawRect(Offset.zero & s, Paint()..color = paper);
    final p = Paint()..color = line..strokeWidth = 2.4 * u;
    final g = 62 * u;
    if (dots) {
      for (var y = g / 2; y < s.height; y += g) {
        for (var x = g / 2; x < s.width; x += g) {
          c.drawCircle(Offset(x, y), 3.4 * u, p);
        }
      }
      return;
    }
    for (var y = g * 2.2; y < s.height; y += g) {
      c.drawLine(Offset(0, y), Offset(s.width, y), p);
    }
    c.drawLine(Offset(84 * u, 0), Offset(84 * u, s.height), p..color = margin);
  }

  @override
  bool shouldRepaint(Sheet o) => false;
}

/// A neutral device: a dark rim around the screen, no maker's marks.
class Device extends StatelessWidget {
  const Device(this.cap, {super.key, required this.width, this.angle = 0, this.rim = const Color(0xFF14191A)});
  final Color rim;
  final String cap;
  final double width, angle;
  @override
  Widget build(BuildContext context) {
    final i = caps[cap]!, tab = i.width / i.height > .6, edge = width * (tab ? .022 : .03), r = width * (tab ? .045 : .12);
    return Transform.rotate(
      angle: angle,
      child: Container(
        width: width,
        padding: EdgeInsets.all(edge),
        decoration: BoxDecoration(
            color: rim,
            borderRadius: BorderRadius.circular(r),
            boxShadow: [BoxShadow(color: const Color(0x55000000), blurRadius: width * .09, offset: Offset(0, width * .05))]),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(r - edge),
          child: AspectRatio(aspectRatio: i.width / i.height, child: RawImage(image: i, fit: BoxFit.cover, filterQuality: FilterQuality.medium)),
        ),
      ),
    );
  }
}

/// A piece of a screen, enlarged.
class Piece extends StatelessWidget {
  const Piece(this.cap, this.part, {super.key, required this.width, this.angle = 0, this.radius = .05});
  final String cap;

  /// Left, top, right, bottom as shares of the screen.
  final Rect part;
  final double width, angle, radius;
  @override
  Widget build(BuildContext context) {
    final i = caps[cap]!, w = i.width * part.width, h = i.height * part.height;
    return Transform.rotate(
      angle: angle,
      child: Container(
        width: width,
        height: width * h / w,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(width * radius),
            boxShadow: [BoxShadow(color: const Color(0x44000000), blurRadius: width * .07, offset: Offset(0, width * .03))]),
        child: CustomPaint(painter: _Crop(i, Rect.fromLTWH(i.width * part.left, i.height * part.top, w, h))),
      ),
    );
  }
}

class _Crop extends CustomPainter {
  const _Crop(this.i, this.src);
  final ui.Image i;
  final Rect src;
  @override
  void paint(Canvas c, Size s) => c.drawImageRect(i, src, Offset.zero & s, Paint()..filterQuality = FilterQuality.medium);
  @override
  bool shouldRepaint(_Crop o) => false;
}

class Say extends StatelessWidget {
  const Say(this.big, this.small, {super.key, required this.u, this.color = cream, this.hand = false, this.size = 104, this.width = 900});
  final String big, small;
  final double u, size, width;
  final Color color;
  final bool hand;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: width * u,
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text(big,
          style: TextStyle(
              fontFamily: hand ? 'Caveat' : 'Schibsted', fontSize: size * u, height: hand ? .86 : 1.02, fontWeight: hand ? FontWeight.w400 : FontWeight.w700, letterSpacing: hand ? 0 : -size * u * .025, color: color)),
      SizedBox(height: (hand ? size * .2 : 24) * u),
      Text(small, style: TextStyle(fontFamily: 'Schibsted', fontSize: 42 * u, height: 1.3, fontWeight: FontWeight.w500, color: color.withValues(alpha: .88))),
    ]),
  );
}

Widget pen(PenKind k, int color, double h, double angle) => Transform.rotate(
  angle: angle,
  child: SizedBox(
    height: h,
    child: FittedBox(child: IgnorePointer(child: PenArt(PenPreset(k, color, 3), on: true, onTap: () {}, onHold: () {}))),
  ),
);

/// All scenes for one size. [t] is true for tablets.
List<(String, Widget)> scenes(Size s, bool t) {
  final w = s.width, h = s.height, u = t ? w / 1500 : math.min(w / 1080, h / 1920), d = t ? 'tablet' : 'phone';
  final dw = t ? w * .74 : math.min(w * .78, h * .43);
  Widget on(Color c, List<Widget> l, {Gradient? g}) => DecoratedBox(decoration: BoxDecoration(color: c, gradient: g), child: Stack(clipBehavior: Clip.hardEdge, children: l));
  final x = 84 * u, top = 110 * u;
  return [
    (
      '1_write',
      on(ink, g: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF12807A), ink, deep]), [
        Positioned(left: x, top: top, child: Say('Write it\nby hand', 'Pens that follow your pressure and speed', u: u, hand: true, size: 230)),
        Positioned(left: w * .16, top: h * .37, child: Device('editor_$d', width: dw * 1.04, angle: -.09)),
        for (final (i, k, c) in const [(0, PenKind.pen, 0xFF0B5F5C), (1, PenKind.pencil, 0xFFE4572E), (2, PenKind.highlighter, 0xFFFFE14D)])
          Positioned(right: (40 + i * 170) * u, bottom: (-150 - i * 60) * u, child: pen(k, c, 560 * u, .12 - i * .1)),
      ]),
    ),
    (
      '2_record',
      on(glow, [
        Positioned(left: w * .11, top: -h * .13, child: Device('player_$d', width: dw)),
        Positioned(right: -w * .04, top: h * (t ? .33 : .36), child: Piece('transcript_$d', t ? const Rect.fromLTRB(.195, .66, .805, 1) : const Rect.fromLTRB(0, .52, 1, .985), width: w * (t ? .62 : .8), angle: .04)),
        Positioned(left: x, bottom: top, child: Say('Record the lecture', 'Tap a line and hear that moment again', u: u, color: const Color(0xFF241C00))),
      ]),
    ),
    (
      '3_cards',
      on(cream, [
        Positioned.fill(child: CustomPaint(painter: Sheet(u: u))),
        Positioned(left: 130 * u, top: top, child: Say('Remember it for the exam', 'Flashcards come back right before you forget', u: u, color: ink, width: 860)),
        Positioned(left: -w * .16, top: h * .46, child: Device('study_$d', width: dw * .92, angle: -.07)),
        Positioned(right: -w * .1, top: h * .39, child: Device('review_$d', width: dw * .92, angle: .06)),
      ]),
    ),
    (
      '4_search',
      on(coral, [
        Positioned(right: -w * .12, top: h * .3, child: Device('search_$d', width: dw * 1.05)),
        Positioned(left: x, top: top, child: Say('Find any word you wrote', 'Handwriting, pictures and PDFs, read on your device', u: u)),
        Positioned(left: w * .05, bottom: h * .06, child: Piece('editor_$d', t ? const Rect.fromLTRB(.04, .125, .98, .355) : const Rect.fromLTRB(.02, .13, .98, .335), width: w * .82, angle: -.05)),
      ]),
    ),
    (
      '5_board',
      on(const Color(0xFF4A2E70), [
        Positioned(left: -w * .3, top: h * (t ? -.05 : .1), child: Piece('map_tablet', Rect.fromLTRB(0, .27, 1, t ? .71 : .75), width: w * 1.6, angle: -.06, radius: .02)),
        Positioned(left: x, bottom: top, child: Say('A whiteboard without edges', 'Type a list and it becomes a mind map', u: u)),
      ]),
    ),
    (
      '6_planner',
      on(const Color(0xFFDDE8F6), [
        Positioned(left: x, top: top, child: Say('Plan your 2027', 'Tap a month, tap a day, start writing', u: u, color: const Color(0xFF1B2F55), size: 118)),
        Positioned(left: w * .3, top: h * .28, child: Device('month_$d', width: dw * .98, angle: .07)),
        Positioned(left: -w * .22, top: h * .5, child: Device('planner_$d', width: dw * .8, angle: -.08)),
      ]),
    ),
    (
      '7_private',
      on(night, [
        Positioned(left: x, top: top, child: Say('No account.\nNo ads.\nNo tracking.', 'Your notes stay on your device', u: u, size: 132)),
        Positioned(left: (w - dw * 1.1) / 2, top: h * .45, child: Device('dark_$d', width: dw * 1.1, rim: const Color(0xFF465254))),
      ]),
    ),
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  testWidgets('store pictures', (t) async {
    debugDisableShadows = false;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.runAsync(() async {
      for (final f in Directory('build/cap').listSync().whereType<File>()) {
        final codec = await ui.instantiateImageCodec(f.readAsBytesSync());
        caps[f.uri.pathSegments.last.replaceAll('.png', '')] = (await codec.getNextFrame()).image;
      }
    });
    final only = Platform.environment['ONLY'];
    Future<void> save(Widget w, Size s, String path) async {
      if (only != null && !path.contains(only)) return;
      t.view.physicalSize = s;
      await t.pumpWidget(RepaintBoundary(
        key: const ValueKey('shot'),
        child: MaterialApp(debugShowCheckedModeBanner: false, theme: appTheme(Brightness.light), home: Material(child: SizedBox.expand(child: w))),
      ));
      await t.pump(const Duration(seconds: 1));
      await t.runAsync(() async {
        final img = await t.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('shot'))).toImage();
        final d = await img.toByteData(format: ui.ImageByteFormat.png);
        File('store/$path.png')
          ..createSync(recursive: true)
          ..writeAsBytesSync(d!.buffer.asUint8List());
      });
    }

    for (final (dir, size, tab) in const [
      ('play_phone', Size(1080, 1920), false),
      ('iphone_69', Size(1320, 2868), false),
      ('play_tablet', Size(1600, 2560), true),
      ('ipad_13', Size(2064, 2752), true),
    ]) {
      for (final (n, w) in scenes(size, tab)) {
        await save(w, size, 'screenshots/$dir/$n');
      }
    }
    await save(
        Stack(children: [
          Positioned.fill(child: CustomPaint(painter: const Sheet(u: .62))),
          Positioned(left: 96, top: 108, child: Say('Write it by hand.\nFind it later.', 'Handwriting, PDF\nand study notes', u: 1, hand: true, size: 80, width: 540, color: ink)),
          Positioned(left: 620, top: 60, child: Device('editor_phone', width: 270, angle: .1)),
          Positioned(left: 560, top: 250, child: pen(PenKind.pen, 0xFF0B5F5C, 330, -.5)),
          Positioned(left: 512, top: 330, child: pen(PenKind.highlighter, 0xFFFFE14D, 300, -.62)),
        ]),
        const Size(1024, 500),
        'feature_graphic_1024x500');
    debugDisableShadows = true;
  });
}
