import 'dart:math' as math;

import 'package:flutter/painting.dart';

/// Stickers are drawn in code. A name reads "kind:value:colour".
const stickerInks = <Color>[
  Color(0xFFFFCB3D), Color(0xFFFF8A65), Color(0xFFF48FB1), Color(0xFF9FA8DA), Color(0xFF80CBC4), Color(0xFFA5D6A7), //
];

final stickerSets = <String, List<String>>{
  'Labels': [
    for (final (i, t) in const [
      'Important', 'To do', 'Done', 'Exam', 'Review', 'Homework', 'Question', 'Idea', 'Definition', 'Example', //
      'Formula', 'Remember', 'Deadline', 'Reading', 'Key point', 'Meeting', 'Birthday', 'Holiday',
    ].indexed)
      'label:$t:${i % 6}',
  ],
  'Marks': [
    for (final m in const ['star', 'heart', 'check', 'cross', 'bang', 'ask', 'bolt', 'flag', 'pin', 'sun', 'moon', 'drop'])
      for (final c in const [0, 1, 4]) 'mark:$m:$c',
  ],
  'Washi tape': [
    for (final w in const ['stripes', 'dots', 'plain', 'grid', 'waves'])
      for (var c = 0; c < 6; c++) 'washi:$w:$c',
  ],
  'Notes': [
    for (var c = 0; c < 6; c++) 'note:plain:$c',
    for (var c = 0; c < 6; c++) 'note:lines:$c',
    for (var c = 0; c < 6; c++) 'speech:x:$c',
  ],
  'Arrows': [
    for (final a in const ['right', 'loop', 'down', 'both', 'underline', 'circle', 'bracket'])
      for (final c in const [1, 3, 4]) 'draw:$a:$c',
  ],
  'Emoji': [
    for (final e in '😀 😂 😍 🤔 😴 😭 😎 🥳 👍 👏 🙏 💪 🎉 🔥 ✨ 💡 📚 📝 📌 📅 ⏰ ☕ 🍎 🌱 🌸 🌈 ⚽ 🎵 ✈️ 🏆 🚀 💯'.split(' ')) 'emoji:$e:0',
  ],
};

/// Natural shape of a sticker as width divided by height.
double stickerAspect(String name) => switch (name.split(':').first) {
  'label' => 3,
  'washi' => 5,
  'speech' => 1.5,
  'draw' => name.contains('underline') ? 4 : 1.4,
  _ => 1,
};

void paintSticker(Canvas c, Rect r, String name) {
  final parts = name.split(':');
  if (parts.length != 3) return;
  final base = stickerInks[(int.tryParse(parts[2]) ?? 0).clamp(0, 5)];
  final deep = Color.lerp(base, const Color(0xFF10201F), .72)!;
  final fill = Paint()..color = base;
  final v = parts[1], w = r.width, h = r.height;
  c.save();
  c.translate(r.left, r.top);
  switch (parts[0]) {
    case 'label':
      c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, w, h), Radius.circular(h * .28)), fill);
      _text(c, v, Rect.fromLTWH(w * .06, 0, w * .88, h), h * .5, deep);
    case 'emoji':
      _text(c, v, Rect.fromLTWH(0, 0, w, h), math.min(w, h) * .76, deep);
    case 'washi':
      final torn = Path()..moveTo(0, 0);
      const n = 6;
      torn.lineTo(w, 0);
      for (var i = 1; i <= n * 2; i++) {
        torn.lineTo(i.isOdd ? w - h * .1 : w, h * i / (n * 2));
      }
      torn.lineTo(0, h);
      for (var i = n * 2 - 1; i >= 0; i--) {
        torn.lineTo(i.isOdd ? h * .1 : 0, h * i / (n * 2));
      }
      c.clipPath(torn);
      c.drawRect(Rect.fromLTWH(0, 0, w, h), Paint()..color = base.withValues(alpha: .8));
      final light = Paint()
        ..color = const Color(0x8CFFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = h * .12;
      if (v == 'stripes') {
        for (var x = -h; x < w + h; x += h * .4) {
          c.drawLine(Offset(x, h), Offset(x + h, 0), light);
        }
      } else if (v == 'dots') {
        light.style = PaintingStyle.fill;
        for (var x = h * .2, i = 0; x < w; x += h * .3, i++) {
          c.drawCircle(Offset(x, h * (i.isEven ? .3 : .7)), h * .08, light);
        }
      } else if (v == 'grid') {
        light.strokeWidth = h * .04;
        for (var x = 0.0; x < w; x += h * .25) {
          c.drawLine(Offset(x, 0), Offset(x, h), light);
        }
        for (var y = h * .25; y < h; y += h * .25) {
          c.drawLine(Offset(0, y), Offset(w, y), light);
        }
      } else if (v == 'waves') {
        light.strokeWidth = h * .07;
        for (final y in [.3, .7]) {
          final p = Path()..moveTo(0, h * y);
          for (var x = 0.0; x < w; x += h * .6) {
            p.relativeQuadraticBezierTo(h * .15, -h * .22, h * .3, 0);
            p.relativeQuadraticBezierTo(h * .15, h * .22, h * .3, 0);
          }
          c.drawPath(p, light);
        }
      }
    case 'note':
      final fold = math.min(w, h) * .18;
      c.drawPath(
          Path()..addPolygon([Offset.zero, Offset(w, 0), Offset(w, h - fold), Offset(w - fold, h), Offset(0, h)], true), fill);
      c.drawPath(Path()..addPolygon([Offset(w, h - fold), Offset(w - fold, h - fold), Offset(w - fold, h)], true),
          Paint()..color = Color.lerp(base, deep, .25)!);
      if (v == 'lines') {
        for (var y = h * .25; y < h * .8; y += h * .15) {
          c.drawLine(Offset(w * .1, y), Offset(w * .9, y),
              Paint()
                ..color = deep.withValues(alpha: .3)
                ..strokeWidth = h * .008);
        }
      }
    case 'speech':
      c.drawPath(
          Path()
            ..addRRect(RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, w, h * .8), Radius.circular(h * .2)))
            ..addPolygon([Offset(w * .2, h * .76), Offset(w * .42, h * .76), Offset(w * .2, h)], true),
          fill);
    case 'mark':
      c.scale(w / 100, h / 100);
      _mark(c, v, base, deep);
    case 'draw':
      _drawn(c, v, w, h, Color.lerp(base, deep, .35)!);
  }
  c.restore();
}

void _text(Canvas c, String s, Rect r, double size, Color color) {
  final t = TextPainter(
    text: TextSpan(
        text: s, style: TextStyle(fontFamily: 'Schibsted', fontWeight: FontWeight.w700, fontSize: size, color: color)),
    textDirection: TextDirection.ltr,
    maxLines: 1,
  )..layout();
  final k = math.min(1.0, r.width / math.max(t.width, 1));
  c.save();
  c.translate(r.center.dx, r.center.dy);
  c.scale(k);
  t.paint(c, Offset(-t.width / 2, -t.height / 2));
  c.restore();
  t.dispose();
}

void _mark(Canvas c, String v, Color base, Color deep) {
  final f = Paint()..color = base;
  final line = Paint()
    ..color = deep
    ..style = PaintingStyle.stroke
    ..strokeWidth = 11
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  void disc() => c.drawCircle(const Offset(50, 50), 46, f);
  switch (v) {
    case 'star':
      c.drawPath(
          Path()
            ..addPolygon([
              for (var i = 0; i < 10; i++)
                const Offset(50, 53) + Offset.fromDirection(-math.pi / 2 + i * math.pi / 5, i.isEven ? 48 : 22),
            ], true),
          f);
    case 'heart':
      c.drawPath(
          Path()
            ..moveTo(50, 90)
            ..cubicTo(-14, 48, 12, 2, 50, 30)
            ..cubicTo(88, 2, 114, 48, 50, 90),
          f);
    case 'check':
      disc();
      c.drawPath(Path()..addPolygon(const [Offset(28, 52), Offset(44, 68), Offset(73, 34)], false), line);
    case 'cross':
      disc();
      c.drawLine(const Offset(33, 33), const Offset(67, 67), line);
      c.drawLine(const Offset(67, 33), const Offset(33, 67), line);
    case 'bang' || 'ask':
      disc();
      _text(c, v == 'bang' ? '!' : '?', const Rect.fromLTWH(0, 0, 100, 100), 66, deep);
    case 'bolt':
      c.drawPath(
          Path()
            ..addPolygon(const [Offset(58, 4), Offset(18, 56), Offset(45, 56), Offset(38, 96), Offset(82, 40), Offset(54, 40)],
                true),
          f);
    case 'flag':
      c.drawPath(Path()..addPolygon(const [Offset(26, 10), Offset(88, 30), Offset(26, 54)], true), f);
      c.drawLine(const Offset(24, 10), const Offset(24, 92), line..strokeWidth = 7);
    case 'pin':
      c.drawPath(
          Path()
            ..moveTo(50, 96)
            ..cubicTo(6, 46, 20, 6, 50, 6)
            ..cubicTo(80, 6, 94, 46, 50, 96),
          f);
      c.drawCircle(const Offset(50, 38), 13, Paint()..color = deep);
    case 'sun':
      for (var i = 0; i < 8; i++) {
        c.drawLine(const Offset(50, 50) + Offset.fromDirection(i * math.pi / 4, 34),
            const Offset(50, 50) + Offset.fromDirection(i * math.pi / 4, 44), line..color = base);
      }
      c.drawCircle(const Offset(50, 50), 24, f);
    case 'moon':
      c.drawPath(
          Path.combine(PathOperation.difference, Path()..addOval(const Rect.fromLTWH(8, 8, 84, 84)),
              Path()..addOval(const Rect.fromLTWH(34, 0, 76, 76))),
          f);
    case 'drop':
      c.drawPath(
          Path()
            ..moveTo(50, 5)
            ..cubicTo(100, 62, 80, 96, 50, 96)
            ..cubicTo(20, 96, 0, 62, 50, 5),
          f);
  }
}

void _drawn(Canvas c, String v, double w, double h, Color color) {
  final p = Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = math.min(w, h) * .07
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  void head(Offset tip, double dir) {
    for (final s in const [-1, 1]) {
      c.drawLine(tip, tip - Offset.fromDirection(dir + s * .55, h * .24), p);
    }
  }

  switch (v) {
    case 'right':
      c.drawPath(Path()..moveTo(w * .08, h * .7)..quadraticBezierTo(w * .45, h * .1, w * .9, h * .5), p);
      head(Offset(w * .9, h * .5), .55);
    case 'loop':
      c.drawPath(
          Path()
            ..moveTo(w * .06, h * .75)
            ..cubicTo(w * .7, h * 1.05, w * .7, 0, w * .42, h * .3)
            ..cubicTo(w * .25, h * .6, w * .6, h * .85, w * .92, h * .4),
          p);
      head(Offset(w * .92, h * .4), -.95);
    case 'down':
      c.drawPath(Path()..moveTo(w * .3, h * .06)..quadraticBezierTo(w * .75, h * .4, w * .5, h * .92), p);
      head(Offset(w * .5, h * .92), 2);
    case 'both':
      c.drawLine(Offset(w * .08, h * .5), Offset(w * .92, h * .5), p);
      head(Offset(w * .92, h * .5), 0);
      head(Offset(w * .08, h * .5), math.pi);
    case 'underline':
      c.drawPath(
          Path()
            ..moveTo(w * .03, h * .35)
            ..quadraticBezierTo(w * .5, h * .1, w * .96, h * .3)
            ..quadraticBezierTo(w * .5, h * .4, w * .15, h * .75),
          p..strokeWidth = h * .12);
    case 'circle':
      c.drawPath(
          Path()
            ..moveTo(w * .6, h * .1)
            ..cubicTo(-w * .1, 0, -w * .05, h, w * .5, h * .92)
            ..cubicTo(w * 1.1, h * .85, w * 1.02, h * .05, w * .4, h * .14),
          p);
    case 'bracket':
      c.drawPath(
          Path()
            ..moveTo(w * .6, h * .05)
            ..quadraticBezierTo(w * .4, h * .05, w * .45, h * .3)
            ..quadraticBezierTo(w * .48, h * .5, w * .3, h * .5)
            ..quadraticBezierTo(w * .48, h * .5, w * .45, h * .7)
            ..quadraticBezierTo(w * .4, h * .95, w * .6, h * .95),
          p);
  }
}
