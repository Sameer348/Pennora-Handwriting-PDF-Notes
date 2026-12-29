import 'dart:math' as math;

import 'package:flutter/painting.dart';

import 'model.dart';
import 'theme.dart';

/// Page templates, drawn in code so they stay sharp at any zoom.
class Paper {
  const Paper(this.id, this.name, this.group, this._draw);
  final String id, name, group;
  final void Function(_Pen) _draw;
}

const paperGroups = ['Basic', 'Study', 'Planner', 'Work', 'Music & art'];

final papers = <Paper>[
  Paper('blank', 'Blank', 'Basic', (_) {}),
  Paper('lined', 'Lined', 'Basic', (p) => p.rules(p.all, 28)),
  Paper('narrow', 'Narrow lined', 'Basic', (p) => p.rules(p.all, 20)),
  Paper('margin', 'Lined with margin', 'Basic', (p) {
    p.rules(p.all, 28);
    p.line(Offset(72, 0), Offset(72, p.h), p.accent);
  }),
  Paper('grid', 'Grid', 'Basic', (p) => p.grid(p.all, 20)),
  Paper('smallgrid', 'Small grid', 'Basic', (p) => p.grid(p.all, 12)),
  Paper('graph', 'Graph', 'Basic', (p) {
    p.grid(p.all, 10, soft: true);
    p.grid(p.all, 50);
  }),
  Paper('dots', 'Dotted', 'Basic', (p) => p.dots(p.all, 20)),
  Paper('iso', 'Isometric', 'Basic', (p) {
    final step = 24.0, k = math.tan(math.pi / 6) * p.w;
    for (var y = -k; y < p.h + k; y += step) {
      p.line(Offset(0, y), Offset(p.w, y + k));
      p.line(Offset(0, y), Offset(p.w, y - k));
    }
    for (var x = 0.0; x < p.w; x += step * math.cos(math.pi / 6)) {
      p.line(Offset(x, 0), Offset(x, p.h));
    }
  }),
  Paper('hex', 'Hexagon', 'Basic', (p) {
    const r = 14.0;
    final dx = r * math.sqrt(3);
    for (var row = 0; row * r * 1.5 < p.h + r; row++) {
      for (var x = row.isOdd ? dx / 2 : 0.0; x < p.w + dx; x += dx) {
        final c = Offset(x, row * r * 1.5);
        final pts = [for (var i = 3; i < 7; i++) c + Offset.fromDirection(math.pi / 6 + i * math.pi / 3, r)];
        for (var i = 1; i < 4; i++) {
          p.line(pts[i - 1], pts[i]);
        }
      }
    }
  }),
  Paper('cornell', 'Cornell', 'Study', (p) {
    final foot = p.h * .8, side = p.w * .3;
    p.heading('Topic', trailing: 'Date');
    p.rules(Rect.fromLTRB(side, 92, p.w, foot), 26);
    p.line(Offset(0, 92), Offset(p.w, 92), p.accent);
    p.line(Offset(side, 92), Offset(side, foot), p.accent);
    p.line(Offset(0, foot), Offset(p.w, foot), p.accent);
    p.text('Questions', Offset(28, 102));
    p.text('Notes', Offset(side + 14, 102));
    p.text('Summary', Offset(28, foot + 10));
  }),
  Paper('cornellgrid', 'Cornell grid', 'Study', (p) {
    final foot = p.h * .8, side = p.w * .3;
    p.grid(p.all, 18, soft: true);
    p.line(Offset(side, 72), Offset(side, foot), p.accent);
    p.line(Offset(0, 72), Offset(p.w, 72), p.accent);
    p.line(Offset(0, foot), Offset(p.w, foot), p.accent);
  }),
  Paper('twocol', 'Two columns', 'Study', (p) {
    p.heading('Title');
    p.rules(Rect.fromLTRB(28, 92, p.w / 2 - 10, p.h - 28), 26);
    p.rules(Rect.fromLTRB(p.w / 2 + 10, 92, p.w - 28, p.h - 28), 26);
  }),
  Paper('vocab', 'Vocabulary', 'Study', (p) {
    p.heading('Vocabulary', trailing: 'Unit');
    p.table(p.body, ['Word', 'Meaning', 'Example'], 30, widths: [1, 1.3, 1.7]);
  }),
  Paper('concept', 'Concept summary', 'Study', (p) {
    p.heading('Concept');
    final b = p.body, w = (b.width - 14) / 2;
    p.box(Rect.fromLTWH(b.left, b.top, b.width, 120), 'In my own words');
    p.box(Rect.fromLTWH(b.left, b.top + 134, w, 210), 'Example');
    p.box(Rect.fromLTWH(b.left + w + 14, b.top + 134, w, 210), 'Not an example');
    p.box(Rect.fromLTRB(b.left, b.top + 358, b.right, b.bottom), 'Still unclear');
  }),
  Paper('lab', 'Lab report', 'Study', (p) {
    p.heading('Experiment', trailing: 'Date');
    p.stack(p.body, {'Aim': 1, 'Materials': 1.4, 'Method': 2.4, 'Results': 2.4, 'Conclusion': 1.4});
  }),
  Paper('reading', 'Reading log', 'Study', (p) {
    p.heading('Reading log');
    p.table(p.body, ['Date', 'Book', 'Pages', 'Thoughts'], 38, widths: [.7, 1.6, .7, 2]);
  }),
  Paper('mistakes', 'Mistake book', 'Study', (p) {
    p.heading('Mistake book', trailing: 'Subject');
    p.stack(p.body, {'Question': 2, 'My answer': 1.3, 'Right answer': 1.6, 'Why I missed it': 1.2});
  }),
  Paper('revision', 'Revision plan', 'Study', (p) {
    p.heading('Revision plan', trailing: 'Exam date');
    p.table(p.body, ['Topic', '1', '2', '3', '4', 'Sure'], 30, widths: [3, .5, .5, .5, .5, .7]);
  }),
  Paper('answers', 'Answer sheet', 'Study', (p) {
    p.heading('Answers', trailing: 'Score');
    final b = p.body, col = b.width / 2;
    final rows = (b.height / 26).floor();
    for (var i = 0; i < rows * 2; i++) {
      final o = Offset(b.left + (i ~/ rows) * col, b.top + (i % rows) * 26);
      p.text('${i + 1}', o + const Offset(4, 5));
      for (var k = 0; k < 4; k++) {
        final c = o + Offset(52 + k * 40, 13);
        p.circle(c, 9);
        p.text('ABCD'[k], c - const Offset(3.2, 5.5), size: 9);
      }
    }
  }),
  Paper('daily', 'Daily', 'Planner', (p) => _day(p, 'Today')),
  Paper('weekly', 'Weekly', 'Planner', (p) {
    p.heading('This week', trailing: 'Week of');
    final b = p.body, w = (b.width - 12) / 2, h = (b.height - 36) / 4;
    for (var i = 0; i < 8; i++) {
      p.box(Rect.fromLTWH(b.left + (i % 2) * (w + 12), b.top + (i ~/ 2) * (h + 12), w, h),
          i < 7 ? weekdays[i] : 'Next week',
          rules: 22);
    }
  }),
  Paper('monthly', 'Monthly', 'Planner', (p) => _month(p, null)),
  Paper('todo', 'To-do', 'Planner', (p) {
    p.heading('To do', trailing: 'Date');
    p.checks(p.body, 32);
  }),
  Paper('priorities', 'Priorities', 'Planner', (p) {
    p.heading('Priorities');
    final b = p.body, w = (b.width - 12) / 2, h = (b.height - 12) / 2;
    const names = ['Urgent and important', 'Important, not urgent', 'Urgent, not important', 'Neither'];
    for (var i = 0; i < 4; i++) {
      p.box(Rect.fromLTWH(b.left + (i % 2) * (w + 12), b.top + (i ~/ 2) * (h + 12), w, h), names[i]);
    }
  }),
  Paper('habit', 'Habit tracker', 'Planner', (p) => _habits(p, 'Habits', 31)),
  Paper('meals', 'Meal plan', 'Planner', (p) {
    p.heading('Meals');
    p.table(p.body, ['', 'Breakfast', 'Lunch', 'Dinner'], p.body.height / 8 - .1,
        widths: [.9, 1, 1, 1], first: weekdays);
  }),
  Paper('budget', 'Budget', 'Planner', (p) {
    p.heading('Budget', trailing: 'Month');
    p.table(p.body, ['Date', 'Item', 'In', 'Out', 'Left'], 28, widths: [.8, 2.2, .8, .8, .9]);
  }),
  Paper('goals', 'Goals', 'Planner', (p) {
    p.heading('Goals');
    p.stack(p.body, {'What I want': 1, 'Why it matters': 1, 'First steps': 1.6, 'How I will know': 1, 'Progress': 1.4});
  }),
  Paper('journal', 'Journal', 'Planner', (p) {
    p.heading('Journal', trailing: 'Date');
    final b = p.body;
    p.box(Rect.fromLTWH(b.left, b.top, b.width, 110), 'Three good things', rules: 26);
    p.rules(Rect.fromLTRB(b.left, b.top + 126, b.right, b.bottom), 28);
  }),
  Paper('meeting', 'Meeting', 'Work', (p) {
    p.heading('Meeting', trailing: 'Date');
    p.stack(p.body, {'People': .7, 'Agenda': 1.2, 'Notes': 3.4});
    p.checks(Rect.fromLTRB(p.body.left + 10, p.h * .8, p.body.right, p.h - 34), 26);
  }),
  Paper('project', 'Project', 'Work', (p) {
    p.heading('Project', trailing: 'Due');
    p.table(p.body, ['Task', 'Who', 'By', 'Done'], 32, widths: [3, 1, .9, .6]);
  }),
  Paper('kanban', 'Board', 'Work', (p) {
    p.heading('Board');
    final b = p.body, w = (b.width - 24) / 3;
    for (var i = 0; i < 3; i++) {
      p.box(Rect.fromLTWH(b.left + i * (w + 12), b.top, w, b.height), const ['To do', 'Doing', 'Done'][i]);
    }
  }),
  Paper('swot', 'SWOT', 'Work', (p) {
    p.heading('SWOT');
    final b = p.body, w = (b.width - 12) / 2, h = (b.height - 12) / 2;
    for (var i = 0; i < 4; i++) {
      p.box(Rect.fromLTWH(b.left + (i % 2) * (w + 12), b.top + (i ~/ 2) * (h + 12), w, h),
          const ['Strengths', 'Weaknesses', 'Opportunities', 'Threats'][i]);
    }
  }),
  Paper('timeline', 'Timeline', 'Work', (p) {
    p.heading('Timeline');
    final b = p.body, x = p.w * .28;
    p.line(Offset(x, b.top), Offset(x, b.bottom), p.accent);
    for (var y = b.top + 24; y < b.bottom; y += 72) {
      p.circle(Offset(x, y), 5);
      p.line(Offset(x + 14, y + 8), Offset(b.right, y + 8));
      p.line(Offset(b.left, y + 8), Offset(x - 14, y + 8));
    }
  }),
  Paper('staff', 'Music staff', 'Music & art', (p) {
    for (var y = 56.0; y + 32 < p.h - 28; y += 72) {
      for (var i = 0; i < 5; i++) {
        p.line(Offset(28, y + i * 8), Offset(p.w - 28, y + i * 8), p.strong);
      }
    }
  }),
  Paper('tabs', 'Guitar tab', 'Music & art', (p) {
    for (var y = 56.0; y + 50 < p.h - 28; y += 92) {
      for (var i = 0; i < 6; i++) {
        p.line(Offset(46, y + i * 10), Offset(p.w - 28, y + i * 10), p.strong);
        p.text('eBGDAE'[i], Offset(30, y + i * 10 - 6), size: 9);
      }
    }
  }),
  Paper('story', 'Storyboard', 'Music & art', (p) {
    final w = (p.w - 56 - 14) / 2, h = w * 9 / 16;
    for (var y = 28.0; y + h + 60 < p.h; y += h + 74) {
      for (var i = 0; i < 2; i++) {
        final x = 28 + i * (w + 14);
        p.box(Rect.fromLTWH(x, y, w, h), '');
        p.rules(Rect.fromLTWH(x, y + h + 2, w, 56), 18);
      }
    }
  }),
  Paper('letters', 'Handwriting practice', 'Music & art', (p) {
    for (var y = 40.0; y + 36 < p.h; y += 56) {
      p.line(Offset(28, y), Offset(p.w - 28, y));
      p.dashed(Offset(28, y + 18), Offset(p.w - 28, y + 18));
      p.line(Offset(28, y + 36), Offset(p.w - 28, y + 36), p.strong);
    }
  }),
  // Pages of a dated planner; the label holds the date.
  Paper('p-year', '', '', _year),
  Paper('p-month', '', '', (p) => _month(p, _date(p.label))),
  Paper('p-day', '', '', (p) {
    final d = _date(p.label);
    _day(p, '${weekdays[d.weekday - 1]}, ${d.day} ${months[d.month - 1]}', back: true);
  }),
  Paper('p-habit', '', '', (p) {
    final d = _date(p.label);
    _habits(p, '${months[d.month - 1]} habits', DateTime(d.year, d.month + 1, 0).day, back: true);
  }),
];

final _byId = {for (final p in papers) p.id: p};

void paintPaper(Canvas c, NotePage page, {Rect? area}) {
  final r = area ?? page.rect;
  c.drawRect(r, Paint()..color = Color(page.paperColor));
  final p = _byId[page.paper];
  if (p == null || page.bgFile != null) return;
  c.save();
  c.clipRect(r);
  if (page.infinite) {
    // A board has no corner to start from: keep the pattern fixed while the view moves over it.
    const step = 200.0;
    final o = Offset((r.left / step).floor() * step, (r.top / step).floor() * step);
    c.translate(o.dx, o.dy);
    p._draw(_Pen(c, Size(r.right - o.dx, r.bottom - o.dy), page));
  } else {
    p._draw(_Pen(c, page.size, page));
  }
  c.restore();
}

/// Tap areas that a planner page brings with it: the area and the "paper/label" it leads to.
List<(Rect, String)> paperLinks(NotePage p) {
  if (!p.paper.startsWith('p-')) return const [];
  final w = p.size.width;
  if (p.paper == 'p-year') {
    final y = int.tryParse(p.label) ?? 2027;
    return [for (var m = 0; m < 12; m++) (_yearCell(p.size, m), 'p-month/${_key(y, m + 1)}')];
  }
  final d = _date(p.label);
  final up = (Rect.fromLTWH(20, 20, w * .5, 48));
  return switch (p.paper) {
    'p-month' => [
      (up, 'p-year/${d.year}'),
      (Rect.fromLTWH(w - 130, 24, 104, 40), 'p-habit/${_key(d.year, d.month)}'),
      for (var i = 1; i <= DateTime(d.year, d.month + 1, 0).day; i++)
        (_monthCell(p.size, d.weekday - 2 + i), 'p-day/${_key(d.year, d.month)}-${_two(i)}'),
    ],
    _ => [(up, 'p-month/${_key(d.year, d.month)}')],
  };
}

/// Pages for a planner year: overview, then every month with its habit page and days.
List<NotePage> planner(int year, {int paperColor = 0xFFFFFFFF, bool days = true}) => [
  _planned('p-year', '$year', '$year', paperColor),
  for (var m = 1; m <= 12; m++) ...[
    _planned('p-month', _key(year, m), '${months[m - 1]} $year', paperColor),
    _planned('p-habit', _key(year, m), '', paperColor),
    if (days)
      for (var d = 1; d <= DateTime(year, m + 1, 0).day; d++)
        _planned('p-day', '${_key(year, m)}-${_two(d)}', '', paperColor),
  ],
];

NotePage _planned(String paper, String label, String title, int color) =>
    NotePage(newId(), const Size(595, 842), paper: paper, label: label, title: title, paperColor: color);

String _two(int v) => v.toString().padLeft(2, '0');
String _key(int y, int m) => '$y-${_two(m)}';
DateTime _date(String s) => DateTime.tryParse(s.length == 7 ? '$s-01' : s) ?? DateTime(2027);

Rect _yearCell(Size s, int m) {
  final w = (s.width - 56 - 24) / 3, h = (s.height - 92 - 28 - 36) / 4;
  return Rect.fromLTWH(28 + (m % 3) * (w + 12), 92 + (m ~/ 3) * (h + 12), w, h);
}

Rect _monthCell(Size s, int i) {
  final w = (s.width - 56) / 7, h = (s.height - 116 - 150) / 6;
  return Rect.fromLTWH(28 + (i % 7) * w, 116 + (i ~/ 7) * h, w, h);
}

void _year(_Pen p) {
  p.heading(p.label);
  final y = int.tryParse(p.label) ?? 2027;
  for (var m = 0; m < 12; m++) {
    final r = _yearCell(p.size, m), first = DateTime(y, m + 1), cw = (r.width - 16) / 7;
    p.box(r, months[m]);
    for (var d = 1; d <= DateTime(y, m + 2, 0).day; d++) {
      final i = first.weekday - 2 + d;
      p.text('$d', Offset(r.left + 8 + (i % 7) * cw, r.top + 32 + (i ~/ 7) * 18.0), size: 8.5);
    }
  }
}

void _month(_Pen p, DateTime? d) {
  p.heading(d == null ? 'Month' : '${months[d.month - 1]} ${d.year}');
  if (d != null) p.text('Habits  ›', Offset(p.w - 86, 38), size: 12, strong: true);
  final days = d == null ? 0 : DateTime(d.year, d.month + 1, 0).day;
  for (var i = 0; i < 42; i++) {
    final r = _monthCell(p.size, i);
    if (i < 7) p.text(weekdays[i].substring(0, 3), Offset(r.left + 6, r.top - 18), size: 10);
    p.rect(r);
    final n = d == null ? 0 : i - d.weekday + 2;
    if (n >= 1 && n <= days) p.text('$n', r.topLeft + const Offset(6, 5), size: 11, strong: true);
  }
  p.box(Rect.fromLTRB(28, p.h - 136, p.w - 28, p.h - 24), 'Notes', rules: 24);
}

void _day(_Pen p, String title, {bool back = false}) {
  p.heading(title, trailing: back ? null : 'Date');
  final b = p.body, x = b.left + b.width * .52;
  final step = b.height / 17;
  for (var i = 0; i < 17; i++) {
    p.text('${_two(i + 6)}:00', Offset(b.left, b.top + i * step + 4), size: 9);
    p.line(Offset(b.left + 38, b.top + i * step), Offset(x - 14, b.top + i * step));
  }
  final h = b.height;
  p.box(Rect.fromLTWH(x, b.top, b.right - x, h * .2), 'Top three', rules: 26);
  p.box(Rect.fromLTWH(x, b.top + h * .22, b.right - x, h * .4), 'To do');
  p.checks(Rect.fromLTWH(x + 10, b.top + h * .22 + 30, b.right - x - 20, h * .4 - 34), 26);
  p.box(Rect.fromLTWH(x, b.top + h * .64, b.right - x, h * .36), 'Notes', rules: 24);
}

void _habits(_Pen p, String title, int days, {bool back = false}) {
  p.heading(title);
  final b = p.body, name = b.width * .24, w = (b.width - name) / days;
  final rows = ((b.height - 20) / 34).floor();
  for (var d = 0; d < days; d++) {
    p.text('${d + 1}', Offset(b.left + name + d * w + 1.5, b.top + 4), size: 7);
  }
  for (var r = 0; r < rows; r++) {
    final y = b.top + 20 + r * 34;
    p.line(Offset(b.left, y + 24), Offset(b.left + name - 8, y + 24));
    for (var d = 0; d < days; d++) {
      p.rect(Rect.fromLTWH(b.left + name + d * w + 1, y + 7, w - 2, 20));
    }
  }
}

class _Pen {
  _Pen(this.c, this.size, NotePage page)
    : label = page.label,
      _dark = Color(page.paperColor).computeLuminance() < .3;
  final Canvas c;
  final Size size;
  final String label;
  final bool _dark;

  double get w => size.width;
  double get h => size.height;
  Rect get all => Offset.zero & size;
  Rect get body => Rect.fromLTRB(28, 92, w - 28, h - 28);

  Color _tone(double a) => (_dark ? const Color(0xFFE6F0F0) : const Color(0xFF23474A)).withValues(alpha: a);
  Color get soft => _tone(.1);
  Color get normal => _tone(.2);
  Color get strong => _tone(.42);
  Color get accent => (_dark ? const Color(0xFF6FD3CB) : ink).withValues(alpha: .6);

  Paint _p(Color? color) => Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = .8
    ..color = color ?? normal;

  void line(Offset a, Offset b, [Color? color]) => c.drawLine(a, b, _p(color));
  void rect(Rect r) => c.drawRect(r, _p(null));
  void circle(Offset o, double r) => c.drawCircle(o, r, _p(strong));
  void dashed(Offset a, Offset b) {
    for (var x = a.dx; x < b.dx; x += 8) {
      line(Offset(x, a.dy), Offset(x + 4, a.dy));
    }
  }

  void rules(Rect r, double gap) {
    for (var y = r.top + gap; y <= r.bottom; y += gap) {
      line(Offset(r.left, y), Offset(r.right, y));
    }
  }

  void grid(Rect r, double gap, {bool soft = false}) {
    final color = soft ? this.soft : normal;
    for (var x = r.left + gap; x < r.right; x += gap) {
      line(Offset(x, r.top), Offset(x, r.bottom), color);
    }
    for (var y = r.top + gap; y < r.bottom; y += gap) {
      line(Offset(r.left, y), Offset(r.right, y), color);
    }
  }

  void dots(Rect r, double gap) {
    final paint = Paint()..color = strong;
    for (var y = r.top + gap; y < r.bottom; y += gap) {
      for (var x = r.left + gap; x < r.right; x += gap) {
        c.drawCircle(Offset(x, y), 1, paint);
      }
    }
  }

  void text(String s, Offset at, {double size = 11, bool strong = false}) {
    final t = TextPainter(
      text: TextSpan(
        text: s,
        style: TextStyle(
          fontFamily: 'Schibsted',
          fontSize: size,
          fontWeight: strong ? FontWeight.w700 : FontWeight.w500,
          color: _tone(strong ? .85 : .6),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    t.paint(c, at);
    t.dispose();
  }

  void heading(String s, {String? trailing}) {
    text(s, const Offset(28, 32), size: 24, strong: true);
    if (trailing != null) {
      text(trailing, Offset(w - 180, 46));
      line(Offset(w - 180, 76), Offset(w - 28, 76));
    }
  }

  void box(Rect r, String title, {double? rules}) {
    c.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(8)), _p(strong));
    if (title.isNotEmpty) text(title, r.topLeft + const Offset(10, 8), strong: true);
    if (rules != null) this.rules(Rect.fromLTRB(r.left + 10, r.top + 22, r.right - 10, r.bottom - 6), rules);
  }

  void stack(Rect r, Map<String, double> parts) {
    final total = parts.values.reduce((a, b) => a + b), room = r.height - 10 * (parts.length - 1);
    var y = r.top;
    parts.forEach((name, share) {
      final hh = room * share / total;
      box(Rect.fromLTWH(r.left, y, r.width, hh), name);
      y += hh + 10;
    });
  }

  void checks(Rect r, double gap) {
    for (var y = r.top; y + gap <= r.bottom; y += gap) {
      c.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(r.left, y + gap / 2 - 7, 14, 14), const Radius.circular(3)), _p(strong));
      line(Offset(r.left + 24, y + gap - 4), Offset(r.right, y + gap - 4));
    }
  }

  void table(Rect r, List<String> cols, double row, {required List<double> widths, List<String>? first}) {
    final total = widths.reduce((a, b) => a + b);
    final rows = (r.height / row).floor(), bottom = r.top + rows * row;
    var x = r.left;
    for (var i = 0; i < cols.length; i++) {
      line(Offset(x, r.top), Offset(x, bottom));
      text(cols[i], Offset(x + 7, r.top + math.min(row / 2 - 7, 14)), strong: true);
      x += widths[i] / total * r.width;
    }
    line(Offset(r.right, r.top), Offset(r.right, bottom));
    for (var i = 0; i <= rows; i++) {
      line(Offset(r.left, r.top + i * row), Offset(r.right, r.top + i * row), i < 2 ? strong : null);
      if (first != null && i > 0 && i <= first.length) text(first[i - 1], Offset(r.left + 7, r.top + i * row + 8));
    }
  }
}
