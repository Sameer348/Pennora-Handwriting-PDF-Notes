import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../core/export.dart';
import '../core/model.dart' hide Clip;
import '../core/services.dart';
import '../core/store.dart';
import '../core/theme.dart';
import '../editor/note_sheets.dart';
import '../editor/sheets.dart';
import 'create.dart';

enum Show { all, note, board, pdf, voice, star }

const _shows = {
  Show.all: 'All', Show.note: 'Notes', Show.board: 'Whiteboards', Show.pdf: 'PDFs', Show.voice: 'Recordings', Show.star: 'Favourites', //
};
const _sorts = ['Last changed', 'Name', 'Created', 'My order'];

/// The contents of one folder; the empty id is the top.
class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key, this.folder = ''});
  final String folder;
  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  Show show = Show.all;
  String tag = '';
  final picked = <String>{};
  bool picking = false;

  List<Item> _list() {
    final deep = show != Show.all || tag.isNotEmpty;
    // A filter looks everywhere, not only in this folder.
    final l = [
      for (final i in deep ? store.items.where((i) => i.deleted == 0) : store.children(widget.folder))
        if (tag.isEmpty || i.tags.contains(tag))
          if (switch (show) {
            Show.all => true,
            Show.star => i.pinned,
            Show.note => i.kind == ItemKind.note,
            Show.board => i.kind == ItemKind.board,
            Show.pdf => i.kind == ItemKind.pdf,
            Show.voice => i.kind == ItemKind.voice,
          })
            i,
    ];
    final s = prefs.number('sort').clamp(0, 3);
    l.sort((a, b) {
      if (s != 3 && a.isFolder != b.isFolder) return a.isFolder ? -1 : 1;
      if (s != 3 && a.pinned != b.pinned) return a.pinned ? -1 : 1;
      final d = switch (s) {
        1 => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        2 => b.created.compareTo(a.created),
        // New items have no place yet and come first.
        3 => a.order.compareTo(b.order),
        _ => b.modified.compareTo(a.modified),
      };
      return d != 0 ? d : b.created.compareTo(a.created);
    });
    return l;
  }

  void _open(Item i) {
    if (picking) return setState(() => picked.contains(i.id) ? picked.remove(i.id) : picked.add(i.id));
    if (i.isFolder) {
      Navigator.push(context, MaterialPageRoute<void>(builder: (_) => LibraryPage(folder: i.id)));
    } else {
      openNote(context, i.id);
    }
  }

  Future<void> _trash(Iterable<String> ids) async {
    final l = ids.toList();
    await store.trashItems(l);
    if (!mounted) return;
    setState(() {
      picked.clear();
      picking = false;
    });
    toast(context, l.length == 1 ? 'Moved to trash' : '${l.length} moved to trash', action: 'Undo', onAction: () => l.forEach(store.restore));
  }

  Future<void> _move(Set<String> ids) async {
    final to = await pickFolder(context, ids);
    if (to == null) return;
    await store.move(ids, to);
    if (mounted) {
      setState(() {
        picked.clear();
        picking = false;
      });
    }
  }

  Future<void> _share(Set<String> ids) async {
    final one = ids.length == 1 ? store[ids.first] : null;
    final f = await busy(context, 'Packing', () async {
      final f = await tempFile(await getTemporaryDirectory(), '${fileName(one?.name ?? 'Pennora notes')}.pennora');
      await store.backup(f, ids: ids);
      return f;
    });
    if (f != null && mounted) await share(context, [f]);
  }

  Future<void> _act(String v, Item i) async {
    switch (v) {
      case 'edit':
        await folderSheet(context, item: i);
      case 'star':
        await store.update(i.copy(pinned: !i.pinned));
      case 'tags':
        final t = await askText(context, 'Tags', initial: i.tags.join(', '), hint: 'biology, exam');
        if (t == null) return;
        final l = {for (final s in t.split(RegExp(r'[,#\n]'))) if (s.trim().isNotEmpty) s.trim().toLowerCase()};
        await store.update(store[i.id]!.copy(tags: l.take(12).toList()));
      case 'move':
        await _move({i.id});
      case 'copy':
        await store.duplicate(i);
      case 'remind':
        await pickReminder(context, i);
      case 'share':
        await _share({i.id});
      case 'pick':
        setState(() {
          picking = true;
          picked.add(i.id);
        });
      case 'trash':
        await _trash([i.id]);
    }
  }

  void _menu(Item i) async {
    final v = await sheet<String>(
      context,
      Builder(
        builder: (context) => ListView(shrinkWrap: true, padding: const EdgeInsets.only(bottom: 20), children: [
          SheetTitle(i.name),
          for (final (v, icon, t) in [
            ('edit', Icons.palette_rounded, 'Name and colour'),
            ('star', i.pinned ? Icons.star_rounded : Icons.star_outline_rounded, i.pinned ? 'Remove from favourites' : 'Add to favourites'),
            ('tags', Icons.sell_rounded, i.tags.isEmpty ? 'Tags' : 'Tags: ${i.tags.join(', ')}'),
            ('move', Icons.drive_file_move_rounded, 'Move to folder'),
            if (!i.isFolder) ...[
              ('copy', Icons.copy_rounded, 'Duplicate'),
              ('remind', Icons.notifications_rounded, i.remind > now() ? 'Reminder: ${ago(i.remind)}' : 'Reminder'),
            ],
            ('share', Icons.ios_share_rounded, 'Share as Pennora file'),
            ('pick', Icons.check_circle_outline_rounded, 'Select'),
            ('trash', Icons.delete_outline_rounded, 'Move to trash'),
          ])
            ListTile(leading: Icon(icon), title: Text(t, maxLines: 1, overflow: TextOverflow.ellipsis), onTap: () => Navigator.pop(context, v)),
        ]),
      ),
    );
    if (v != null && mounted) await _act(v, store[i.id] ?? i);
  }

  /// Something was dragged onto [on].
  Future<void> _drop(Item from, Item on) async {
    if (on.isFolder) {
      if (!store.canMove(from.id, on.id)) return;
      await store.move([from.id], on.id);
      if (mounted) toast(context, 'Moved to ${on.name}');
      return;
    }
    // Dropping on a note puts it there and switches to the person's own order.
    final ids = [for (final i in _list()) i.id]..remove(from.id);
    ids.insert(ids.indexOf(on.id), from.id);
    prefs.setNumber('sort', 3);
    await store.reorder(ids);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([store, prefs, thumbs]),
    builder: (context, _) {
      final f = widget.folder.isEmpty ? null : store[widget.folder];
      final l = _list(), cs = Theme.of(context).colorScheme, grid = !prefs.flag('list');
      final tags = {for (final i in store.items) if (i.deleted == 0) ...i.tags}.toList()..sort();
      return Scaffold(
        floatingActionButton: picking
            ? null
            : FloatingActionButton(
                heroTag: 'new${widget.folder}',
                tooltip: 'New',
                backgroundColor: glow,
                foregroundColor: Colors.black87,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                onPressed: () => createSheet(context, widget.folder),
                child: const Icon(Icons.add_rounded, size: 30)),
        bottomNavigationBar: !picking
            ? null
            : SafeArea(
                child: Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
                  for (final (n, i, g) in [
                    ('Move', Icons.drive_file_move_rounded, () => _move({...picked})),
                    ('Share', Icons.ios_share_rounded, () => _share({...picked})),
                    ('Trash', Icons.delete_outline_rounded, () => _trash({...picked})),
                  ])
                    TextButton.icon(onPressed: picked.isEmpty ? null : g, icon: Icon(i), label: Text(n)),
                ]),
              ),
        body: CustomScrollView(slivers: [
          SliverAppBar.medium(
            title: Text(picking ? '${picked.length} selected' : f?.name ?? 'Your notes'),
            backgroundColor: cs.surfaceContainerLowest,
            leading: picking
                ? IconButton(
                    tooltip: 'Done',
                    onPressed: () => setState(() {
                          picking = false;
                          picked.clear();
                        }),
                    icon: const Icon(Icons.close_rounded))
                : null,
            actions: [
              if (picking)
                TextButton(onPressed: () => setState(() => picked.addAll([for (final i in l) i.id])), child: const Text('All'))
              else ...[
                IconButton(
                    tooltip: 'Search',
                    onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const SearchPage())),
                    icon: const Icon(Icons.search_rounded)),
                PopupMenuButton<String>(
                  tooltip: 'View',
                  icon: const Icon(Icons.tune_rounded),
                  onSelected: (v) {
                    if (v == 'grid') prefs.setFlag('list', grid);
                    if (v == 'pick') setState(() => picking = true);
                    if (v == 'trash') Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const TrashPage()));
                    if (v == 'edit') folderSheet(context, item: f);
                    if (int.tryParse(v) case final n?) prefs.setNumber('sort', n);
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(value: 'grid', child: Text(grid ? 'Show as list' : 'Show as covers')),
                    const PopupMenuItem(value: 'pick', child: Text('Select')),
                    if (f != null) const PopupMenuItem(value: 'edit', child: Text('Folder name and colour')),
                    const PopupMenuDivider(),
                    for (final (i, s) in _sorts.indexed) CheckedPopupMenuItem(value: '$i', checked: prefs.number('sort') == i, child: Text(s)),
                    const PopupMenuDivider(),
                    const PopupMenuItem(value: 'trash', child: Text('Trash')),
                  ],
                ),
              ],
            ],
          ),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 48,
              child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 16), children: [
                for (final s in _shows.entries)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                        label: Text(s.value),
                        selected: show == s.key && tag.isEmpty,
                        onSelected: (_) => setState(() {
                              show = s.key;
                              tag = '';
                            })),
                  ),
                for (final t in tags)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(label: Text('#$t'), selected: tag == t, onSelected: (_) => setState(() => tag = tag == t ? '' : t)),
                  ),
              ]),
            ),
          ),
          if (l.isEmpty)
            SliverFillRemaining(hasScrollBody: false, child: _Empty(filtered: show != Show.all || tag.isNotEmpty, folder: widget.folder))
          else if (grid)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
              sliver: SliverGrid.builder(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 180, mainAxisSpacing: 18, crossAxisSpacing: 16, childAspectRatio: .66),
                itemCount: l.length,
                itemBuilder: (context, i) => _dragged(l[i], _Tile(l[i], on: picked.contains(l[i].id), picking: picking, onTap: () => _open(l[i]), onMenu: () => _menu(l[i]))),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 100),
              sliver: SliverList.builder(
                itemCount: l.length,
                itemBuilder: (context, i) => _dragged(l[i], ItemRow(l[i], on: picked.contains(l[i].id), onTap: () => _open(l[i]), onMenu: picking ? null : () => _menu(l[i]))),
              ),
            ),
        ]),
      );
    },
  );

  Widget _dragged(Item i, Widget child) => picking
      ? child
      : DragTarget<Item>(
          onWillAcceptWithDetails: (d) => d.data.id != i.id && (!i.isFolder || store.canMove(d.data.id, i.id)),
          onAcceptWithDetails: (d) => _drop(d.data, i),
          builder: (context, over, _) => LongPressDraggable<Item>(
            data: i,
            feedback: Material(
                color: Colors.transparent,
                child: SizedBox(width: 120, height: 170, child: Opacity(opacity: .92, child: i.isFolder ? FolderArt(i) : CoverArt(i)))),
            childWhenDragging: Opacity(opacity: .35, child: child),
            child: AnimatedScale(scale: over.isEmpty ? 1 : 1.04, duration: const Duration(milliseconds: 160), curve: easeOut, child: child),
          ),
        );
}

class _Empty extends StatelessWidget {
  const _Empty({required this.filtered, required this.folder});
  final bool filtered;
  final String folder;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 0, 32, 90),
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        SizedBox(
          width: 150,
          height: 110,
          child: Draw((c, s) {
            // A highlighted scribble on ruled paper.
            final line = Paint()
              ..color = cs.outlineVariant
              ..strokeWidth = 1.5;
            for (var y = 20.0; y < s.height; y += 24) {
              c.drawLine(Offset(0, y), Offset(s.width, y), line);
            }
            c.drawLine(
                const Offset(24, 58),
                const Offset(126, 58),
                Paint()
                  ..color = glow
                  ..strokeWidth = 18);
            final p = Path()..moveTo(26, 62);
            for (var i = 0; i < 6; i++) {
              p.relativeCubicTo(4, -26, 14, -20, 8, 0);
              p.relativeCubicTo(-2, 8, 4, 6, 8, 0);
            }
            c.drawPath(
                p,
                Paint()
                  ..style = PaintingStyle.stroke
                  ..strokeWidth = 3
                  ..strokeCap = StrokeCap.round
                  ..color = cs.primary);
          }, id: cs.brightness),
        ),
        const SizedBox(height: 18),
        Text(filtered ? 'Nothing here' : folder.isEmpty ? 'Write your first page' : 'This folder is empty',
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Text(filtered ? 'No note fits this filter yet.' : 'Start a note, or bring in a PDF to write on.',
            textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
        if (!filtered) ...[
          const SizedBox(height: 18),
          Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center, children: [
            FilledButton(
                onPressed: () async {
                  final i = await newNote(parent: folder);
                  if (context.mounted) await openNote(context, i.id);
                },
                child: const Text('Start writing')),
            OutlinedButton(onPressed: () => importFiles(context, parent: folder), child: const Text('Open a PDF')),
          ]),
        ],
      ]),
    );
  }
}

const _kindIcon = {
  ItemKind.board: Icons.dashboard_customize_rounded, ItemKind.voice: Icons.mic_rounded, ItemKind.pdf: Icons.picture_as_pdf_rounded, //
};

/// A notebook: coloured spine, first page on the front.
class CoverArt extends StatelessWidget {
  const CoverArt(this.i, {super.key});
  final Item i;
  @override
  Widget build(BuildContext context) {
    final color = covers[i.color % covers.length], f = thumbOf(i.id), k = _kindIcon[i.kind];
    return Container(
      decoration: BoxDecoration(
        color: color,
        borderRadius: const BorderRadius.horizontal(left: Radius.circular(6), right: Radius.circular(12)),
        boxShadow: const [BoxShadow(color: Color(0x26000000), blurRadius: 10, offset: Offset(0, 5))],
      ),
      padding: const EdgeInsets.only(left: 11),
      clipBehavior: Clip.antiAlias,
      child: Stack(fit: StackFit.expand, children: [
        ColoredBox(
          color: Colors.white,
          // The file keeps its name, so only a new key makes a changed cover show.
          child: Image.file(f, key: ValueKey(thumbs.value), fit: BoxFit.cover, alignment: Alignment.topCenter, gaplessPlayback: true, errorBuilder: (_, _, _) => const SizedBox()),
        ),
        if (k != null)
          Positioned(
              right: 8,
              bottom: 8,
              child: Container(padding: const EdgeInsets.all(6), decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(10)), child: Icon(k, size: 17, color: color.computeLuminance() > .5 ? Colors.black87 : Colors.white))),
      ]),
    );
  }
}

class FolderArt extends StatelessWidget {
  const FolderArt(this.i, {super.key});
  final Item i;
  @override
  Widget build(BuildContext context) {
    final color = covers[i.color % covers.length], light = color.computeLuminance() > .45;
    return Center(
      child: AspectRatio(
        aspectRatio: 1.16,
        child: Stack(fit: StackFit.expand, children: [
          Draw((c, s) {
            final w = s.width, h = s.height;
            final back = Path()
              ..addRRect(RRect.fromLTRBR(0, h * .1, w, h * .95, const Radius.circular(14)))
              ..addRRect(RRect.fromLTRBR(0, 0, w * .44, h * .4, const Radius.circular(12)));
            c.drawPath(back, Paint()..color = Color.lerp(color, Colors.black, .22)!);
            c.drawRRect(RRect.fromLTRBR(w * .08, h * .14, w * .92, h * .7, const Radius.circular(6)), Paint()..color = const Color(0xFFFDFDFB));
            c.drawRRect(RRect.fromLTRBR(0, h * .26, w, h, const Radius.circular(14)), Paint()..color = color);
          }, id: color),
          Align(
              alignment: const Alignment(0, .3),
              child: Icon(folderIcons[i.icon % folderIcons.length], size: 34, color: light ? Colors.black54 : Colors.white.withValues(alpha: .92))),
        ]),
      ),
    );
  }
}

String _sub(Item i) => i.isFolder
    ? switch (store.children(i.id).length) { 0 => 'Empty', 1 => '1 item', final n => '$n items' }
    : ago(i.modified);

class _Tile extends StatelessWidget {
  const _Tile(this.i, {required this.on, required this.picking, required this.onTap, required this.onMenu});
  final Item i;
  final bool on, picking;
  final VoidCallback onTap, onMenu;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(
        child: Press(
          onTap: onTap,
          label: '${i.isFolder ? 'Folder' : 'Note'} ${i.name}, ${_sub(i)}',
          selected: picking ? on : null,
          child: Stack(fit: StackFit.expand, children: [
            i.isFolder ? FolderArt(i) : CoverArt(i),
            if (i.pinned) const Positioned(right: 8, top: 8, child: Icon(Icons.star_rounded, color: glow, shadows: [Shadow(blurRadius: 4)])),
            if (picking) Positioned(left: 18, top: 8, child: Icon(on ? Icons.check_circle_rounded : Icons.circle_outlined, color: cs.primary, size: 28)),
          ]),
        ),
      ),
      SizedBox(
        height: 52,
        child: Row(children: [
          Expanded(
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(i.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
              Text(_sub(i), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant)),
            ]),
          ),
          if (!picking)
            SizedBox(width: 36, child: IconButton(tooltip: 'Menu for ${i.name}', padding: EdgeInsets.zero, onPressed: onMenu, icon: const Icon(Icons.more_vert_rounded, size: 20))),
        ]),
      ),
    ]);
  }
}

class ItemRow extends StatelessWidget {
  const ItemRow(this.i, {super.key, this.on = false, required this.onTap, this.onMenu, this.sub});
  final Item i;
  final bool on;
  final VoidCallback onTap;
  final VoidCallback? onMenu;
  final Widget? sub;
  @override
  Widget build(BuildContext context) => ListTile(
    selected: on,
    selectedTileColor: Theme.of(context).colorScheme.primaryContainer,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
    leading: SizedBox(width: 46, height: 56, child: i.isFolder ? FittedBox(child: SizedBox(width: 92, height: 80, child: FolderArt(i))) : CoverArt(i)),
    title: Text(i.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
    subtitle: sub ?? Text(_sub(i)),
    onTap: onTap,
    trailing: onMenu == null ? null : IconButton(tooltip: 'Menu for ${i.name}', onPressed: onMenu, icon: const Icon(Icons.more_vert_rounded)),
  );
}

/// Returns the id of the folder, '' for the top.
Future<String?> pickFolder(BuildContext context, Set<String> moving) => sheet<String>(
  context,
  StatefulBuilder(builder: (context, set) {
    Iterable<Widget> level(String parent, int depth) sync* {
      final l = [for (final i in store.children(parent)) if (i.isFolder && !moving.contains(i.id)) i]..sort((a, b) => a.name.compareTo(b.name));
      for (final i in l) {
        yield ListTile(
            contentPadding: EdgeInsets.only(left: 20 + depth * 22.0, right: 16),
            leading: Icon(folderIcons[i.icon % folderIcons.length], color: covers[i.color % covers.length]),
            title: Text(i.name),
            onTap: () => Navigator.pop(context, i.id));
        yield* level(i.id, depth + 1);
      }
    }

    return ListView(shrinkWrap: true, padding: const EdgeInsets.only(bottom: 20), children: [
      SheetTitle('Move to',
          trailing: TextButton.icon(
              onPressed: () async {
                await folderSheet(context);
                set(() {});
              },
              icon: const Icon(Icons.add_rounded),
              label: const Text('Folder'))),
      ListTile(leading: const Icon(Icons.home_rounded), title: const Text('Your notes'), onTap: () => Navigator.pop(context, '')),
      ...level('', 0),
    ]);
  }),
);

/// Search over names, typed text, handwriting, PDFs, recordings and tags.
class SearchPage extends StatefulWidget {
  const SearchPage({super.key});
  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  String q = '';

  Widget? _snippet(Item i) {
    final first = q.trim().toLowerCase().split(RegExp(r'\s+')).first;
    final all = '${i.text}\n${i.ink.replaceAll(inkMark, ' ')}'.replaceAll(RegExp(r'\s+'), ' '), at = all.toLowerCase().indexOf(first);
    if (first.isEmpty || at < 0) return null;
    return Text('${at > 24 ? '…' : ''}${all.substring(math.max(0, at - 24), math.min(all.length, at + 80))}', maxLines: 2, overflow: TextOverflow.ellipsis);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      final l = store.search(q);
      return Scaffold(
        appBar: AppBar(
          titleSpacing: 0,
          title: Padding(
            padding: const EdgeInsets.only(right: 16),
            child: TextField(
                autofocus: true,
                onChanged: (v) => setState(() => q = v),
                decoration: const InputDecoration(hintText: 'Search words, handwriting, #tags', isDense: true)),
          ),
        ),
        body: ListView(padding: const EdgeInsets.all(8), children: [
          if (!inkReady())
            ListTile(
              leading: const Icon(Icons.draw_rounded),
              title: const Text('Search your handwriting too'),
              subtitle: const Text('One download of about 20 MB'),
              onTap: () async {
                if (await readyInk(context) && mounted) setState(() {});
              },
            ),
          if (q.trim().isNotEmpty && l.isEmpty) const Padding(padding: EdgeInsets.all(40), child: Center(child: Text('Nothing found'))),
          for (final i in l)
            ItemRow(i,
                sub: _snippet(i),
                onTap: () => i.isFolder
                    ? Navigator.push(context, MaterialPageRoute<void>(builder: (_) => LibraryPage(folder: i.id)))
                    : openNote(context, i.id)),
        ]),
      );
    },
  );
}

class TrashPage extends StatelessWidget {
  const TrashPage({super.key});

  Future<void> _choose(BuildContext context, Item i) async {
    final back = await sheet<bool>(
      context,
      Builder(
        builder: (context) => ListView(shrinkWrap: true, padding: const EdgeInsets.only(bottom: 20), children: [
          SheetTitle(i.name),
          ListTile(leading: const Icon(Icons.restore_rounded), title: const Text('Bring back'), onTap: () => Navigator.pop(context, true)),
          ListTile(leading: const Icon(Icons.delete_forever_rounded), title: const Text('Delete for good'), onTap: () => Navigator.pop(context, false)),
        ]),
      ),
    );
    if (back == true) await store.restore(i.id);
    if (back == false && context.mounted) await _purge(context, [i]);
  }

  Future<void> _purge(BuildContext context, List<Item> l) async {
    if (await confirm(context, l.length == 1 ? 'Delete "${l.first.name}"?' : 'Delete ${l.length} items?', 'This cannot be undone.', 'Delete')) {
      await store.purge([for (final i in l) i.id]);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      final l = store.trash;
      return Scaffold(
        appBar: AppBar(title: const Text('Trash'), actions: [if (l.isNotEmpty) TextButton(onPressed: () => _purge(context, l), child: const Text('Empty'))]),
        body: l.isEmpty
            ? const Center(child: Text('The trash is empty'))
            : ListView(padding: const EdgeInsets.all(8), children: [
                const Padding(padding: EdgeInsets.fromLTRB(12, 4, 12, 8), child: Text('Items are deleted for good after $trashDays days.')),
                for (final i in l)
                  ItemRow(i,
                      sub: Text('Deleted ${ago(i.deleted)}'),
                      onTap: () => _choose(context, i),
                      onMenu: () => _choose(context, i)),
              ]),
      );
    },
  );
}
