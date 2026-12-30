import 'package:flutter/material.dart';

import '../core/model.dart' hide Clip;
import '../core/services.dart';
import '../core/theme.dart';
import 'controller.dart';
import 'sheets.dart';

/// Everything the tool tray can hold, in its first order.
const barTools = <String, (String, IconData)>{
  'pens': ('Pens', Icons.edit_rounded),
  'eraser': ('Eraser', Icons.auto_fix_normal_rounded),
  'lasso': ('Select', Icons.gesture_rounded),
  'text': ('Text', Icons.title_rounded),
  'shape': ('Shapes', Icons.category_rounded),
  'tape': ('Study tape', Icons.style_rounded),
  'image': ('Picture', Icons.image_rounded),
  'sticker': ('Stickers', Icons.emoji_emotions_rounded),
  'words': ('Mark PDF text', Icons.text_fields_rounded),
  'laser': ('Laser pointer', Icons.flare_rounded),
  'ruler': ('Ruler', Icons.straighten_rounded),
  'link': ('Link area', Icons.add_link_rounded),
  'hand': ('Read only', Icons.pan_tool_rounded),
};

/// Tools in the person's own order; hidden ones start with "-".
List<String> barOrder() {
  final saved = prefs.text('bar').split(',').where((s) => barTools.containsKey(s.replaceFirst('-', ''))).toList();
  return [...saved, for (final k in barTools.keys) if (!saved.contains(k) && !saved.contains('-$k')) k];
}

/// One pen standing in the tray. The chosen one is lifted out.
class PenArt extends StatelessWidget {
  const PenArt(this.pen, {super.key, required this.on, required this.onTap, required this.onHold});
  final PenPreset pen;
  final bool on;
  final VoidCallback onTap, onHold;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, dark = cs.brightness == Brightness.dark;
    return Press(
      onTap: onTap,
      onLongPress: onHold,
      selected: on,
      label: '${penNames[pen.kind]}, size ${pen.width}',
      child: SizedBox(
        width: 40,
        height: 60,
        child: ClipRect(
          child: AnimatedSlide(
            offset: Offset(0, on ? .06 : .32),
            duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 220),
            curve: easeOut,
            child: Draw((c, s) => _pen(c, s, pen, dark), id: (pen.kind, pen.color, dark)),
          ),
        ),
      ),
    );
  }
}

void _pen(Canvas c, Size s, PenPreset p, bool dark) {
  final x = s.width / 2, color = Color(p.color);
  final (Color body, Color neck) = switch (p.kind) {
    PenKind.pen => (Color(dark ? 0xFF5F7C80 : 0xFF26373A), const Color(0xFFC9A24B)),
    PenKind.ballpoint => (const Color(0xFFF4F6F6), const Color(0xFFB4BEC0)),
    PenKind.technical => (const Color(0xFF8D9A9D), const Color(0xFFDDE3E4)),
    PenKind.pencil => (const Color(0xFFF2B632), const Color(0xFFEBCFA3)),
    PenKind.art => (const Color(0xFF7A3E2B), const Color(0xFFCBD2D3)),
    PenKind.highlighter => (const Color(0xFFFFFFFF), const Color(0xFF30393B)),
  };
  final fill = Paint();
  const w = 9.0;
  final top = p.kind == PenKind.highlighter ? 17.0 : 21.0;
  // Tip
  final tip = switch (p.kind) {
    PenKind.highlighter => Path()..addPolygon([Offset(x - 5, 17), Offset(x - 5, 7), Offset(x + 5, 3), Offset(x + 5, 17)], true),
    PenKind.art => Path()
      ..moveTo(x, 0)
      ..quadraticBezierTo(x + 8, 11, x + 4, 21)
      ..lineTo(x - 4, 21)
      ..quadraticBezierTo(x - 6, 11, x, 0),
    PenKind.technical => Path()..addRect(Rect.fromLTRB(x - 1.6, 3, x + 1.6, 21)),
    _ => Path()..addPolygon([Offset(x, 1), Offset(x + 7, 21), Offset(x - 7, 21)], true),
  };
  c.drawPath(tip, fill..color = p.kind == PenKind.highlighter || p.kind == PenKind.art ? color : neck);
  if (p.kind == PenKind.pen || p.kind == PenKind.ballpoint || p.kind == PenKind.pencil) {
    c.drawPath(Path()..addPolygon([Offset(x, 1), Offset(x + 2.8, 9), Offset(x - 2.8, 9)], true), fill..color = color);
  }
  if (p.kind == PenKind.pen) c.drawLine(Offset(x, 9), Offset(x, 17), Paint()..color = const Color(0x88000000));
  // Body with a band in the ink colour, so every pen can be told apart at a glance.
  final r = RRect.fromRectAndCorners(Rect.fromLTRB(x - w, top, x + w, s.height + 30), topLeft: const Radius.circular(3), topRight: const Radius.circular(3));
  c.drawRRect(r, fill..color = body);
  c.drawRect(Rect.fromLTRB(x - w, top + 6, x + w, top + 14), fill..color = color);
  c.drawRect(Rect.fromLTRB(x + w - 5, top, x + w - 2, s.height + 30), fill..color = const Color(0x22000000));
  c.drawRRect(
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = dark ? const Color(0x33FFFFFF) : const Color(0x33000000));
}

class ToolTray extends StatelessWidget {
  const ToolTray({
    super.key,
    required this.c,
    required this.pen,
    required this.ruler,
    required this.hasPdf,
    required this.onPen,
    required this.onPenMenu,
    required this.onTool,
    required this.onHold,
  });
  final NoteController c;
  final int pen;
  final bool ruler, hasPdf;
  final ValueChanged<int> onPen, onPenMenu;

  /// Name of a tool in [barTools].
  final ValueChanged<String> onTool, onHold;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final items = <Widget>[];
    for (final t in barOrder()) {
      if (t.startsWith('-') || t == 'words' && !hasPdf) continue;
      if (t == 'pens') {
        for (final (i, p) in prefs.pens.indexed) {
          final on = c.tool == Tool.pen && i == pen;
          items.add(PenArt(p, on: on, onTap: () => on ? onPenMenu(i) : onPen(i), onHold: () => onPenMenu(i)));
        }
        items.add(const SizedBox(width: 6));
        continue;
      }
      final on = t == 'ruler' ? ruler : c.tool.name == t;
      final (name, icon) = barTools[t]!;
      items.add(Press(
        label: name,
        selected: on,
        onTap: () => onTool(t),
        onLongPress: () => onHold(t),
        child: Tooltip(
          message: name,
          triggerMode: TooltipTriggerMode.manual,
          child: SizedBox(
            width: 46,
            height: 60,
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                curve: easeOut,
                width: 42,
                height: 42,
                decoration: BoxDecoration(color: on ? cs.primary : cs.primary.withValues(alpha: 0), borderRadius: BorderRadius.circular(14)),
                child: Icon(icon, size: 23, color: on ? cs.onPrimary : cs.onSurface),
              ),
            ),
          ),
        ),
      ));
    }
    return Material(
      color: cs.surface,
      elevation: 6,
      shadowColor: Colors.black45,
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(mainAxisSize: MainAxisSize.min, children: items),
      ),
    );
  }
}

/// Order and choice of the tools in the tray.
class TraySheet extends StatefulWidget {
  const TraySheet({super.key});
  @override
  State<TraySheet> createState() => _TraySheetState();
}

class _TraySheetState extends State<TraySheet> {
  late List<String> l = barOrder();
  void _save() => setState(() => prefs.setText('bar', l.join(',')));
  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, children: [
    SheetTitle('Your tools',
        trailing: TextButton(
            onPressed: () {
              prefs.setText('bar', '');
              setState(() => l = barOrder());
            },
            child: const Text('Reset'))),
    Flexible(
      child: ReorderableListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 20),
        onReorderItem: (from, to) {
          l.insert(to, l.removeAt(from));
          _save();
        },
        children: [
          for (final (i, t) in l.indexed)
            SwitchListTile(
              key: ValueKey(t.replaceFirst('-', '')),
              secondary: Icon(barTools[t.replaceFirst('-', '')]!.$2),
              title: Text(barTools[t.replaceFirst('-', '')]!.$1),
              value: !t.startsWith('-'),
              // Pens stay: a tray without them has nothing to write with.
              onChanged: t == 'pens'
                  ? null
                  : (v) {
                      l[i] = v ? t.substring(1) : '-$t';
                      _save();
                    },
            ),
        ],
      ),
    ),
  ]);
}
