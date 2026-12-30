import 'package:flutter/material.dart';

import '../core/ink.dart';
import '../core/model.dart';
import '../core/native.dart';
import '../core/paint.dart';
import '../core/paper.dart';
import '../core/services.dart';
import '../core/sticker.dart';
import '../core/theme.dart';
import 'controller.dart';

class SheetTitle extends StatelessWidget {
  const SheetTitle(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 0, 12, 12),
    child: Row(children: [
      Expanded(child: Text(text, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700))),
      ?trailing,
    ]),
  );
}

class _Paint extends CustomPainter {
  _Paint(this.f, [this.key]);
  final void Function(Canvas, Size) f;
  final Object? key;
  @override
  void paint(Canvas c, Size s) => f(c, s);
  @override
  bool shouldRepaint(_Paint old) => old.key != key || key == null;
}

/// A drawing in the size of its box.
class Draw extends StatelessWidget {
  const Draw(this.f, {super.key, this.id});
  final void Function(Canvas, Size) f;

  /// When given, the drawing is only made again if this changes.
  final Object? id;
  @override
  Widget build(BuildContext context) => CustomPaint(painter: _Paint(f, id), size: Size.infinite);
}

/// A plain name for screen readers.
String colorName(int color) {
  final h = HSLColor.fromColor(Color(0xFF000000 | color)), l = h.lightness;
  if (l > .96) return 'White';
  if (l < .16) return 'Black';
  final tone = l < .36 ? 'Dark ' : l > .8 ? 'Light ' : '';
  if (h.saturation < .14) return '${tone}grey';
  const names = [(14, 'red'), (42, 'orange'), (68, 'yellow'), (160, 'green'), (198, 'teal'), (250, 'blue'), (290, 'purple'), (340, 'pink'), (361, 'red')];
  return '$tone${names.firstWhere((n) => h.hue < n.$1).$2}';
}

class ColorDot extends StatelessWidget {
  const ColorDot(this.color, {super.key, required this.on, required this.onTap, this.size = 34});
  final int color;
  final bool on;
  final VoidCallback onTap;
  final double size;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Press(
      onTap: onTap,
      selected: on,
      label: colorName(color),
      child: SizedBox.square(
        dimension: size + 10,
        child: Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: easeOut,
            width: size,
            height: size,
            padding: EdgeInsets.all(on ? 3 : 0),
            decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: on ? cs.primary : Colors.transparent, width: 2.5)),
            child: DecoratedBox(
              decoration: BoxDecoration(shape: BoxShape.circle, color: Color(color), border: Border.all(color: cs.outlineVariant)),
            ),
          ),
        ),
      ),
    );
  }
}

/// Palettes, recent colours and a free picker.
class ColorPick extends StatefulWidget {
  const ColorPick({super.key, required this.color, required this.onPick});
  final int color;
  final ValueChanged<int> onPick;
  @override
  State<ColorPick> createState() => _ColorPickState();
}

class _ColorPickState extends State<ColorPick> {
  late HSVColor _hsv = HSVColor.fromColor(Color(widget.color));
  bool _free = false;

  void _set(HSVColor c) {
    setState(() => _hsv = c);
    widget.onPick(c.toColor().toARGB32());
  }

  @override
  Widget build(BuildContext context) {
    Widget row(List<int> l) => Wrap(children: [
      for (final c in l) ColorDot(c, on: c == widget.color, onTap: () => _set(HSVColor.fromColor(Color(c)))),
    ]);
    final name = prefs.text('palette', palettes.keys.first), recent = prefs.recentColors;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(
        height: 44,
        child: ListView(scrollDirection: Axis.horizontal, children: [
          for (final n in [...palettes.keys, 'Custom'])
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(n),
                selected: _free ? n == 'Custom' : n == name,
                onSelected: (_) {
                  if (n != 'Custom') prefs.setText('palette', n);
                  setState(() => _free = n == 'Custom');
                },
              ),
            ),
        ]),
      ),
      const SizedBox(height: 6),
      if (!_free) row(palettes[name] ?? palettes.values.first) else ...[
        for (final (label, max, value, make) in [
          ('Hue', 360.0, _hsv.hue, (double v) => _hsv.withHue(v)),
          ('Strength', 1.0, _hsv.saturation, (double v) => _hsv.withSaturation(v)),
          ('Light', 1.0, _hsv.value, (double v) => _hsv.withValue(v)),
        ])
          Row(children: [
            SizedBox(width: 70, child: Text(label)),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                    activeTrackColor: _hsv.toColor(), thumbColor: _hsv.toColor()),
                child: Slider(value: value.clamp(0, max), max: max, label: label, onChanged: (v) => _set(make(v))),
              ),
            ),
          ]),
      ],
      if (recent.isNotEmpty && !_free) ...[
        const Padding(padding: EdgeInsets.only(top: 6), child: Text('Recent')),
        row(recent.take(8).toList()),
      ],
    ]);
  }
}

const penNames = {
  PenKind.pen: 'Fountain pen',
  PenKind.ballpoint: 'Ballpoint',
  PenKind.technical: 'Technical pen',
  PenKind.pencil: 'Pencil',
  PenKind.art: 'Art pen',
  PenKind.highlighter: 'Highlighter',
};

Stroke sampleStroke(PenPreset p, Size s) {
  final pts = <double>[];
  for (var i = 0; i <= 60; i++) {
    final t = i / 60;
    pts.addAll([
      s.width * (.06 + .88 * t),
      s.height * (.5 + .26 * (t < .5 ? 1 : -1) * 4 * (t % .5) * (1 - 2 * (t % .5)) * 1.0),
      .3 + .5 * (1 - (2 * t - 1).abs()),
    ]);
  }
  return finishStroke(pts, p, 0, -1, 4);
}

class PenSheet extends StatefulWidget {
  const PenSheet({super.key, required this.index});
  final int index;
  @override
  State<PenSheet> createState() => _PenSheetState();
}

class _PenSheetState extends State<PenSheet> {
  late PenPreset p = prefs.pens[widget.index];
  void _set(PenPreset n) {
    setState(() => p = n);
    prefs.setPens([...prefs.pens]..[widget.index] = n);
  }

  @override
  Widget build(BuildContext context) {
    final marker = p.kind == PenKind.highlighter;
    return ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 0, 20, 24), children: [
      SizedBox(
        height: 72,
        child: Draw((c, s) => paintStroke(c, sampleStroke(p, s))),
      ),
      const SizedBox(height: 10),
      Wrap(spacing: 8, runSpacing: 4, children: [
        for (final k in PenKind.values)
          ChoiceChip(
            label: Text(penNames[k]!),
            selected: p.kind == k,
            onSelected: (_) => _set(p.copy(
                kind: k,
                width: (k == PenKind.highlighter) == marker ? null : (k == PenKind.highlighter ? 14 : 2),
                color: (k == PenKind.highlighter) == marker ? null : (k == PenKind.highlighter ? 0xFFFFE14D : 0xFF1B1F3B))),
          ),
      ]),
      const SizedBox(height: 8),
      Row(children: [
        const SizedBox(width: 52, child: Text('Size')),
        Expanded(
          child: Slider(
            value: p.width.clamp(marker ? 4 : .4, marker ? 40 : 12),
            min: marker ? 4 : .4,
            max: marker ? 40 : 12,
            onChanged: (v) => _set(p.copy(width: (v * 10).round() / 10)),
          ),
        ),
        SizedBox(width: 44, child: Text(p.width.toStringAsFixed(1), textAlign: TextAlign.end)),
      ]),
      Row(children: [
        const SizedBox(width: 52, child: Text('Line')),
        Expanded(
          child: SegmentedButton<LineStyle>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: LineStyle.solid, label: Text('Solid')),
              ButtonSegment(value: LineStyle.dashed, label: Text('Dashed')),
              ButtonSegment(value: LineStyle.dotted, label: Text('Dotted')),
            ],
            selected: {p.line},
            onSelectionChanged: (s) => _set(p.copy(line: s.first)),
          ),
        ),
      ]),
      const SizedBox(height: 14),
      ColorPick(color: p.color, onPick: (c) => _set(p.copy(color: c))),
      if (marker)
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Draw straight lines'),
          value: prefs.straightMarker,
          onChanged: (v) => setState(() => prefs.setFlag('straightMarker', v)),
        ),
      const SizedBox(height: 8),
      Row(children: [
        if (prefs.pens.length > 1)
          Expanded(
            child: OutlinedButton(
              onPressed: () {
                prefs.setPens([...prefs.pens]..removeAt(widget.index));
                Navigator.pop(context);
              },
              child: const Text('Remove pen'),
            ),
          ),
        const SizedBox(width: 10),
        if (prefs.pens.length < 12)
          Expanded(
            child: FilledButton.tonal(
              onPressed: () {
                prefs.setPens([...prefs.pens]..insert(widget.index + 1, p));
                Navigator.pop(context);
              },
              child: const Text('Save as new pen'),
            ),
          ),
      ]),
    ]);
  }
}

class EraserSheet extends StatefulWidget {
  const EraserSheet({super.key, required this.onClearPage});
  final VoidCallback onClearPage;
  @override
  State<EraserSheet> createState() => _EraserSheetState();
}

class _EraserSheetState extends State<EraserSheet> {
  @override
  Widget build(BuildContext context) => RadioGroup<int>(
    groupValue: prefs.eraserMode,
    onChanged: (v) => setState(() => prefs.setNumber('eraserMode', v!)),
    child: ListView(shrinkWrap: true, padding: const EdgeInsets.only(bottom: 20), children: [
      const SheetTitle('Eraser'),
      for (final (i, t, s) in const [
        (0, 'Whole strokes', 'Touch a line to remove all of it'),
        (1, 'Exact', 'Removes only what the eraser covers'),
        (2, 'Highlighter only', 'Leaves your writing alone'),
      ])
        RadioListTile(value: i, title: Text(t), subtitle: Text(s)),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Row(children: [
          const Text('Size'),
          Expanded(
            child: Slider(
                value: prefs.eraserSize.clamp(6, 60),
                min: 6,
                max: 60,
                onChanged: (v) => setState(() => prefs.setNumber('eraserSize', v.round()))),
          ),
          CircleAvatar(radius: prefs.eraserSize.clamp(6, 60) / 2, backgroundColor: Theme.of(context).colorScheme.outlineVariant),
        ]),
      ),
      ListTile(
        leading: const Icon(Icons.layers_clear_rounded),
        title: const Text('Clear this page'),
        onTap: () {
          Navigator.pop(context);
          widget.onClearPage();
        },
      ),
    ]),
  );
}

/// Paper choice with a colour. Returns (paper, colour).
class PaperSheet extends StatefulWidget {
  const PaperSheet({super.key, this.title = 'Paper', this.board = false, this.paper = 'lined', this.color = 0xFFFFFFFF, this.ok = 'Use'});
  final String title, paper, ok;
  final bool board;
  final int color;
  @override
  State<PaperSheet> createState() => _PaperSheetState();
}

const paperColors = [0xFFFFFFFF, 0xFFFFF8E7, 0xFFEAF4F1, 0xFFFDEFF2, 0xFFEEF1FB, 0xFF22282A, 0xFF10201F];

class _PaperSheetState extends State<PaperSheet> {
  late String paper = widget.paper;
  late int color = widget.color;
  late String group = papers.where((p) => p.id == paper).firstOrNull?.group ?? paperGroups.first;

  @override
  Widget build(BuildContext context) {
    final list = widget.board
        ? papers.where((p) => const {'blank', 'grid', 'dots'}.contains(p.id)).toList()
        : papers.where((p) => p.group == group).toList();
    return Column(mainAxisSize: MainAxisSize.min, children: [
      SheetTitle(widget.title),
      if (!widget.board)
        SizedBox(
          height: 44,
          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 20), children: [
            for (final g in paperGroups)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(label: Text(g), selected: g == group, onSelected: (_) => setState(() => group = g)),
              ),
          ]),
        ),
      Flexible(
        child: GridView.builder(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 130, mainAxisSpacing: 12, crossAxisSpacing: 12, childAspectRatio: .62),
          itemCount: list.length,
          itemBuilder: (context, i) => PaperTile(list[i], color: color, on: list[i].id == paper, onTap: () => setState(() => paper = list[i].id)),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 0, 20, 16),
        child: Row(children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (final c in paperColors) ColorDot(c, on: c == color, size: 28, onTap: () => setState(() => color = c)),
              ]),
            ),
          ),
          const SizedBox(width: 10),
          FilledButton(onPressed: () => Navigator.pop(context, (paper, color)), child: Text(widget.ok)),
        ]),
      ),
    ]);
  }
}

class PaperTile extends StatelessWidget {
  const PaperTile(this.paper, {super.key, this.color = 0xFFFFFFFF, this.on = false, required this.onTap});
  final Paper paper;
  final int color;
  final bool on;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Press(
      onTap: onTap,
      label: paper.name,
      selected: on,
      child: Column(children: [
        Expanded(
          child: AspectRatio(
            aspectRatio: 595 / 842,
            child: Container(
              foregroundDecoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: on ? cs.primary : cs.outlineVariant, width: on ? 2.5 : 1)),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Draw((c, s) {
                  c.scale(s.width / 595);
                  paintPaper(c, NotePage('x', const Size(595, 842), paper: paper.id, paperColor: color));
                }, id: (paper.id, color)),
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(paper.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
      ]),
    );
  }
}

/// Returns the name of the chosen sticker.
class StickerSheet extends StatefulWidget {
  const StickerSheet({super.key});
  @override
  State<StickerSheet> createState() => _StickerSheetState();
}

class _StickerSheetState extends State<StickerSheet> {
  String set = stickerSets.keys.first;
  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, children: [
    const SheetTitle('Stickers'),
    SizedBox(
      height: 44,
      child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 20), children: [
        for (final g in stickerSets.keys)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(label: Text(g), selected: g == set, onSelected: (_) => setState(() => set = g)),
          ),
      ]),
    ),
    Flexible(child: StickerGrid(set, onPick: (s) => Navigator.pop(context, s))),
  ]);
}

class StickerGrid extends StatelessWidget {
  const StickerGrid(this.set, {super.key, required this.onPick, this.shrink = true});
  final String set;
  final bool shrink;
  final ValueChanged<String> onPick;
  @override
  Widget build(BuildContext context) => GridView(
    shrinkWrap: shrink,
    padding: const EdgeInsets.all(20),
    gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 92, mainAxisSpacing: 14, crossAxisSpacing: 14, childAspectRatio: stickerAspect(stickerSets[set]!.first) > 2 ? 1.8 : 1),
    children: [
      for (final s in stickerSets[set]!)
        Press(
          onTap: () => onPick(s),
          label: s.split(':').take(2).join(' '),
          child: Center(child: AspectRatio(aspectRatio: stickerAspect(s), child: Draw((c, z) => paintSticker(c, Offset.zero & z, s), id: s))),
        ),
    ],
  );
}

class LayerSheet extends StatelessWidget {
  const LayerSheet(this.c, {super.key});
  final NoteController c;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) {
      final layers = c.doc.layers;
      void put(Layer l) => c.setLayers([for (final x in layers) x.id == l.id ? l : x]);
      return Column(mainAxisSize: MainAxisSize.min, children: [
        SheetTitle('Layers',
            trailing: TextButton.icon(
                onPressed: layers.length >= 12
                    ? null
                    : () {
                        final id = layers.fold(0, (m, l) => l.id > m ? l.id : m) + 1;
                        c.layer = id;
                        c.setLayers([...layers, Layer(id, 'Layer ${id + 1}')]);
                      },
                icon: const Icon(Icons.add_rounded),
                label: const Text('Add'))),
        Flexible(
          child: ReorderableListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 20),
            // The list shows the top layer first.
            onReorderItem: (from, to) {
              final l = layers.reversed.toList();
              l.insert(to, l.removeAt(from));
              c.setLayers(l.reversed.toList());
            },
            children: [
              for (final l in layers.reversed)
                ListTile(
                  key: ValueKey(l.id),
                  selected: c.layer == l.id,
                  selectedTileColor: Theme.of(context).colorScheme.primaryContainer,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  title: Text(l.name),
                  subtitle: c.layer == l.id ? const Text('Writing here') : null,
                  onTap: () {
                    c.layer = l.id;
                    c.clearSelection();
                  },
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                        tooltip: l.visible ? 'Hide' : 'Show',
                        icon: Icon(l.visible ? Icons.visibility_rounded : Icons.visibility_off_rounded),
                        onPressed: () => put(l.copy(visible: !l.visible))),
                    IconButton(
                        tooltip: l.locked ? 'Unlock' : 'Lock',
                        icon: Icon(l.locked ? Icons.lock_rounded : Icons.lock_open_rounded),
                        onPressed: () => put(l.copy(locked: !l.locked))),
                    PopupMenuButton<String>(
                      onSelected: (v) async {
                        if (v == 'name') {
                          final n = await askText(context, 'Layer name', initial: l.name);
                          if (n != null && n.isNotEmpty) put(l.copy(name: n));
                        }
                        if (v == 'merge') c.mergeDown(l.id);
                        if (v == 'delete') c.deleteLayer(l.id);
                      },
                      itemBuilder: (_) => [
                        const PopupMenuItem(value: 'name', child: Text('Rename')),
                        if (l != layers.first) const PopupMenuItem(value: 'merge', child: Text('Merge with layer below')),
                        if (layers.length > 1) const PopupMenuItem(value: 'delete', child: Text('Delete layer')),
                      ],
                    ),
                  ]),
                ),
            ],
          ),
        ),
      ]);
    },
  );
}

/// A small live picture of a page.
class PageThumb extends StatelessWidget {
  const PageThumb(this.page, this.layers, this.assets, {super.key});
  final NotePage page;
  final List<Layer> layers;
  final Assets assets;
  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: ListenableBuilder(
      listenable: assets,
      builder: (context, _) => Draw((c, s) {
        final r = page.content, k = s.width / r.width;
        c.clipRect(Offset.zero & s);
        c.scale(k);
        c.translate(-r.left, -r.top);
        paintBackground(c, page, assets, .5, area: page.infinite ? r : null);
        for (final e in ordered(page, layers)) {
          paintEl(c, e, assets, dark: isDark(page));
        }
      }),
    ),
  );
}

/// All pages: open, move, mark, copy, delete.
class PagesSheet extends StatefulWidget {
  const PagesSheet(this.c, {super.key, required this.onOpen, required this.onAdd, required this.onExport});
  final NoteController c;
  final ValueChanged<String> onOpen;
  final Future<void> Function(int at) onAdd;
  final ValueChanged<List<NotePage>> onExport;
  @override
  State<PagesSheet> createState() => _PagesSheetState();
}

class _PagesSheetState extends State<PagesSheet> {
  int tab = 0;
  final picked = <String>{};
  NoteController get c => widget.c;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) {
      final all = c.doc.pages, cs = Theme.of(context).colorScheme;
      final shown = switch (tab) {
        1 => all.where((p) => p.bookmarked).toList(),
        2 => all.where((p) => p.title.isNotEmpty).toList(),
        _ => all,
      };
      return Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: SegmentedButton<int>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: 0, label: Text('Pages')),
              ButtonSegment(value: 1, label: Text('Bookmarks')),
              ButtonSegment(value: 2, label: Text('Outline')),
            ],
            selected: {tab},
            onSelectionChanged: (s) => setState(() => tab = s.first),
          ),
        ),
        if (picked.isNotEmpty)
          Row(children: [
            const SizedBox(width: 20),
            Expanded(child: Text('${picked.length} selected', style: const TextStyle(fontWeight: FontWeight.w700))),
            IconButton(
                tooltip: 'Export',
                icon: const Icon(Icons.ios_share_rounded),
                onPressed: () {
                  Navigator.pop(context);
                  widget.onExport([for (final p in all) if (picked.contains(p.id)) p]);
                }),
            IconButton(
                tooltip: 'Delete',
                icon: const Icon(Icons.delete_outline_rounded),
                onPressed: () {
                  c.deletePages(picked);
                  setState(picked.clear);
                  toast(context, 'Pages deleted', action: 'Undo', onAction: c.undo);
                }),
            IconButton(tooltip: 'Done', icon: const Icon(Icons.close_rounded), onPressed: () => setState(picked.clear)),
            const SizedBox(width: 8),
          ]),
        Expanded(
          child: shown.isEmpty
              ? Center(
                  child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(
                      tab == 1
                          ? 'Bookmark a page from its menu and it shows up here.'
                          : 'Give a page a title from its menu and it becomes part of the outline.',
                      textAlign: TextAlign.center),
                ))
              : tab == 2
              ? ListView(children: [
                  for (final p in shown)
                    ListTile(title: Text(p.title), trailing: Text('${all.indexOf(p) + 1}'), onTap: () => widget.onOpen(p.id)),
                ])
              : GridView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 150, childAspectRatio: .64, crossAxisSpacing: 12, mainAxisSpacing: 12),
                  itemCount: shown.length + (tab == 0 ? 1 : 0),
                  itemBuilder: (context, i) {
                    if (i == shown.length) {
                      return Press(
                        label: 'Add page',
                        onTap: () => widget.onAdd(all.length),
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 32),
                          decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(8)),
                          child: Icon(Icons.add_rounded, size: 32, color: cs.primary),
                        ),
                      );
                    }
                    final p = shown[i], n = all.indexOf(p), on = picked.contains(p.id);
                    final tile = _tile(context, p, n, on, cs);
                    if (tab != 0) return tile;
                    return DragTarget<int>(
                      onWillAcceptWithDetails: (d) => d.data != n,
                      onAcceptWithDetails: (d) => c.movePage(d.data, n),
                      builder: (context, over, _) => LongPressDraggable<int>(
                        data: n,
                        feedback: SizedBox(width: 110, height: 155, child: Opacity(opacity: .9, child: PageThumb(p, c.doc.layers, c.assets))),
                        childWhenDragging: Opacity(opacity: .3, child: tile),
                        child: AnimatedOpacity(
                            opacity: over.isEmpty ? 1 : .5, duration: const Duration(milliseconds: 120), child: tile),
                      ),
                    );
                  },
                ),
        ),
      ]);
    },
  );

  Widget _tile(BuildContext context, NotePage p, int n, bool on, ColorScheme cs) => Column(children: [
    Expanded(
      child: Press(
        label: 'Page ${n + 1}',
        selected: on || p.id == c.pageId,
        onTap: () => picked.isEmpty ? widget.onOpen(p.id) : setState(() => on ? picked.remove(p.id) : picked.add(p.id)),
        child: Center(
          child: AspectRatio(
            aspectRatio: (p.content.width / p.content.height).clamp(.4, 2),
            child: Stack(fit: StackFit.expand, children: [
              PageThumb(p, c.doc.layers, c.assets),
              DecoratedBox(
                  decoration: BoxDecoration(
                      border: Border.all(
                          color: on || p.id == c.pageId ? cs.primary : cs.outlineVariant,
                          width: on || p.id == c.pageId ? 2.5 : 1))),
              if (p.bookmarked)
                Positioned(top: -3, right: 6, child: Icon(Icons.bookmark_rounded, color: covers[1], size: 26)),
              if (on) Positioned(left: 6, top: 6, child: Icon(Icons.check_circle_rounded, color: cs.primary)),
            ]),
          ),
        ),
      ),
    ),
    SizedBox(
      height: 32,
      child: Row(children: [
        Expanded(
            child: Text(p.title.isEmpty ? '${n + 1}' : '${n + 1}  ${p.title}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5))),
        PopupMenuButton<String>(
          padding: EdgeInsets.zero,
          iconSize: 20,
          tooltip: 'Page ${n + 1} menu',
          onSelected: (v) => _act(context, v, p, n),
          itemBuilder: (_) => [
            PopupMenuItem(value: 'mark', child: Text(p.bookmarked ? 'Remove bookmark' : 'Bookmark')),
            const PopupMenuItem(value: 'title', child: Text('Title for the outline')),
            const PopupMenuItem(value: 'pick', child: Text('Select')),
            const PopupMenuItem(value: 'copy', child: Text('Duplicate')),
            const PopupMenuItem(value: 'add', child: Text('Add page after')),
            if (n > 0) const PopupMenuItem(value: 'up', child: Text('Move earlier')),
            if (n < c.doc.pages.length - 1) const PopupMenuItem(value: 'down', child: Text('Move later')),
            const PopupMenuItem(value: 'delete', child: Text('Delete')),
          ],
        ),
      ]),
    ),
  ]);

  Future<void> _act(BuildContext context, String v, NotePage p, int n) async {
    switch (v) {
      case 'mark':
        c.editPage(p.copy(bookmarked: !p.bookmarked));
      case 'title':
        final t = await askText(context, 'Page title', initial: p.title);
        if (t != null) c.editPage(p.copy(title: t));
      case 'pick':
        setState(() => picked.add(p.id));
      case 'copy':
        c.duplicatePage(p);
      case 'add':
        await widget.onAdd(n + 1);
      case 'up':
        c.movePage(n, n - 1);
      case 'down':
        c.movePage(n, n + 1);
      case 'delete':
        c.deletePages({p.id});
        toast(context, 'Page deleted', action: 'Undo', onAction: c.undo);
    }
  }
}

/// Lets the person choose a language. Returns its code.
Future<String?> pickLanguage(BuildContext context, String title, String current) => sheet<String>(
  context,
  ListView(shrinkWrap: true, padding: const EdgeInsets.only(bottom: 20), children: [
    SheetTitle(title),
    for (final l in languages.entries)
      ListTile(
        title: Text(l.value),
        trailing: l.key == current ? Icon(Icons.check_rounded, color: Theme.of(context).colorScheme.primary) : null,
        onTap: () => Navigator.pop(context, l.key),
      ),
  ]),
);
