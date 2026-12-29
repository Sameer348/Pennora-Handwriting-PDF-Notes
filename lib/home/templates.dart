import 'package:flutter/material.dart';

import '../core/model.dart' hide Clip;
import '../core/paper.dart';
import '../core/services.dart';
import '../core/sticker.dart';
import '../core/theme.dart';
import '../editor/sheets.dart';
import 'create.dart';

/// Papers, planners, stickers, colours and fonts, all free and on the device.
class TemplatesPage extends StatelessWidget {
  const TemplatesPage({super.key});

  Future<void> _use(BuildContext context, String paper) async {
    final i = await sheet<Item>(context, NewNoteSheet('', paper: paper));
    if (i != null && context.mounted) await openNote(context, i.id);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, n = DateTime.now(), year = n.month > 10 ? n.year + 1 : n.year;
    Widget row(String title, double height, List<Widget> l) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(padding: const EdgeInsets.fromLTRB(20, 20, 20, 10), child: Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
      SizedBox(
        height: height,
        child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            itemCount: l.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (_, i) => l[i]),
      ),
    ]);
    return Scaffold(
      body: CustomScrollView(slivers: [
        SliverAppBar.medium(title: const Text('Templates'), backgroundColor: cs.surfaceContainerLowest),
        SliverList.list(children: [
          Press(
            onTap: () => plannerSheet(context, ''),
            label: 'Planner $year with linked months and days',
            child: Container(
              height: 176,
              margin: const EdgeInsets.symmetric(horizontal: 16),
              padding: const EdgeInsets.only(left: 22),
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(color: const Color(0xFFFFE08A), borderRadius: BorderRadius.circular(24)),
              child: Row(children: [
                Expanded(
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Planner $year', style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: Color(0xFF2B2300))),
                    const SizedBox(height: 4),
                    const Text('Tap a month, tap a day, write.', style: TextStyle(color: Color(0xFF4F4200))),
                  ]),
                ),
                Transform.translate(
                  offset: const Offset(8, 26),
                  child: Transform.rotate(
                    angle: .09,
                    child: SizedBox(
                      width: 132,
                      height: 187,
                      child: Draw((c, s) {
                        c.scale(s.width / a4.width);
                        paintPaper(c, NotePage('x', a4, paper: 'p-month', label: '$year-01'));
                      }, id: year),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
              ]),
            ),
          ),
          for (final g in paperGroups)
            row(g, 176, [
              for (final p in papers.where((p) => p.group == g)) SizedBox(width: 108, child: PaperTile(p, onTap: () => _use(context, p.id))),
            ]),
          for (final s in stickerSets.entries)
            row('Stickers: ${s.key}', 64, [
              for (final k in s.value.take(14))
                Semantics(label: k.split(':').take(2).join(' '), child: AspectRatio(aspectRatio: stickerAspect(k).clamp(1, 2.6), child: Center(child: AspectRatio(aspectRatio: stickerAspect(k), child: Draw((c, z) => paintSticker(c, Offset.zero & z, k), id: k))))),
            ]),
          ListenableBuilder(
            listenable: prefs,
            builder: (context, _) => row('Ink palettes', 92, [
              for (final p in palettes.entries)
                Press(
                  onTap: () {
                    prefs.setText('palette', p.key);
                    toast(context, '${p.key} opens first in the colour menu now');
                  },
                  selected: prefs.text('palette', palettes.keys.first) == p.key,
                  label: 'Palette ${p.key}',
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                        color: cs.surface,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: prefs.text('palette', palettes.keys.first) == p.key ? cs.primary : cs.outlineVariant, width: 1.5)),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        for (final k in p.value)
                          Container(width: 24, height: 24, margin: const EdgeInsets.only(right: 4), decoration: BoxDecoration(color: Color(k), shape: BoxShape.circle, border: Border.all(color: cs.outlineVariant))),
                      ]),
                      const Spacer(),
                      Text(p.key, style: const TextStyle(fontWeight: FontWeight.w500)),
                    ]),
                  ),
                ),
            ]),
          ),
          ListenableBuilder(
            listenable: prefs,
            builder: (context, _) => row('Writing fonts', 92, [
              for (final f in noteFonts.entries)
                Press(
                  onTap: () {
                    prefs
                      ..setText('textFont', f.key)
                      ..setText('inkFont', f.key);
                    toast(context, 'New text uses ${f.value} now');
                  },
                  selected: prefs.text('textFont', 'Schibsted') == f.key,
                  label: 'Font ${f.value}',
                  child: Container(
                    width: 132,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                        color: cs.surface,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: prefs.text('textFont', 'Schibsted') == f.key ? cs.primary : cs.outlineVariant, width: 1.5)),
                    child: Text(f.value, style: TextStyle(fontFamily: f.key, fontSize: 25)),
                  ),
                ),
            ]),
          ),
          const SizedBox(height: 40),
        ]),
      ]),
    );
  }
}
