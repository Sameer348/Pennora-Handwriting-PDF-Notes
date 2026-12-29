import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:pdfrx/pdfrx.dart';

import '../core/export.dart';
import '../core/model.dart';
import '../core/paper.dart';
import '../core/services.dart';
import '../core/theme.dart';
import '../editor/editor_screen.dart';
import '../editor/sheets.dart';

const a4 = Size(595, 842);

Future<void> openNote(BuildContext context, String id, {String? page, bool record = false}) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => EditorScreen(id, page: page, record: record)));

String _today() {
  final n = DateTime.now();
  return '${n.day} ${months[n.month - 1]}';
}

Future<Item> newNote({String name = '', String parent = '', String paper = 'lined', int paperColor = 0xFFFFFFFF, int color = 0, List<NotePage>? pages, ItemKind kind = ItemKind.note}) async {
  final i = await store.create(kind, name.isEmpty ? 'Note, ${_today()}' : name,
      parent: parent, color: color, doc: NoteDoc(pages ?? [NotePage(newId(), a4, paper: paper, paperColor: paperColor)]));
  await makeThumb(i.id);
  return i;
}

Future<Item> newBoard(String parent) => newNote(
  name: 'Whiteboard, ${_today()}',
  parent: parent,
  color: 2,
  kind: ItemKind.board,
  pages: [NotePage(newId(), a4, paper: 'dots', infinite: true)],
);

/// A planner opens on its overview; every month and day is one tap away.
Future<Item> newPlanner(int year, {String parent = '', int color = 1, bool days = true, int paperColor = 0xFFFFFFFF}) =>
    newNote(name: 'Planner $year', parent: parent, color: color, pages: planner(year, days: days, paperColor: paperColor));

/// Null when the file is not a PDF that can be read.
Future<Item?> newPdf(File from, String name, String parent, {List<String> tags = const []}) async {
  await pdfrxFlutterInitialize();
  final PdfDocument pdf;
  try {
    pdf = await PdfDocument.openFile(from.path);
  } on Object {
    return null;
  }
  try {
    if (pdf.pages.isEmpty) return null;
    // The file is put in place first, the note points at it afterwards.
    final i = await store.create(ItemKind.pdf, name.replaceFirst(RegExp(r'\.pdf$', caseSensitive: false), ''),
        parent: parent, color: 7, doc: NoteDoc([NotePage(newId(), a4)]));
    final file = await store.addFile(i.id, from, 'pdf');
    await store.save(i.id, NoteDoc(await pagesFromPdf(file, pdf)));
    if (tags.isNotEmpty) await store.update(store[i.id]!.copy(tags: tags));
    await closed(i.id);
    return store[i.id];
  } finally {
    await pdf.dispose();
  }
}

/// One page for each picture, in the picture's own shape.
Future<Item?> newFromPictures(List<File> files, String parent) async {
  final i = await store.create(ItemKind.note, 'Pictures, ${_today()}', parent: parent, color: 3, doc: NoteDoc([NotePage(newId(), a4)]));
  final pages = <NotePage>[];
  for (final f in files) {
    try {
      final codec = await ui.instantiateImageCodec(await f.readAsBytes(), targetWidth: 200), img = (await codec.getNextFrame()).image;
      final size = Size(595, 595 * img.height / img.width);
      img.dispose();
      pages.add(NotePage(newId(), size, bgFile: await store.addFile(i.id, f, f.path.split('.').last)));
    } on Object {
      continue;
    }
  }
  if (pages.isEmpty) {
    await store.trashItems([i.id]);
    await store.purge([i.id]);
    return null;
  }
  await store.save(i.id, NoteDoc(pages));
  await closed(i.id);
  return store[i.id];
}

/// Files handed to us by the share sheet, a file manager or the import button.
Future<void> openFiles(BuildContext context, List<String> paths, {String parent = '', List<String> tags = const []}) async {
  if (paths.isEmpty) return;
  final made = <String>[], pictures = <File>[];
  var back = 0, bad = 0;
  await busy(context, 'Opening', () async {
    for (final p in paths) {
      final f = File(p), name = f.uri.pathSegments.last, ext = name.split('.').last.toLowerCase();
      if (const {'png', 'jpg', 'jpeg', 'webp', 'heic', 'gif', 'bmp'}.contains(ext)) {
        pictures.add(f);
      } else if (ext == 'pdf') {
        final i = await newPdf(f, name, parent, tags: tags);
        i == null ? bad++ : made.add(i.id);
      } else {
        try {
          back += await store.import(f);
        } on Object {
          bad++;
        }
      }
    }
    if (pictures.isNotEmpty) {
      final i = await newFromPictures(pictures, parent);
      i == null ? bad++ : made.add(i.id);
    }
  });
  if (!context.mounted) return;
  if (bad > 0) toast(context, bad == 1 ? 'One file could not be opened.' : '$bad files could not be opened.');
  if (back > 0) toast(context, back == 1 ? 'One note added' : '$back notes added');
  if (made.length == 1) await openNote(context, made.single);
}

Future<void> importFiles(BuildContext context, {String parent = '', List<String> tags = const [], bool pdfOnly = false}) async {
  final l = await FilePicker.pickFiles(
      type: pdfOnly ? FileType.custom : FileType.any, allowedExtensions: pdfOnly ? const ['pdf'] : null);
  if (l.isEmpty || !context.mounted) return;
  await openFiles(context, [for (final f in l) ?f.path], parent: parent, tags: tags);
}

/// The big plus button.
Future<void> createSheet(BuildContext context, String parent) async {
  final v = await sheet<String>(
    context,
    Builder(
      builder: (context) => ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 20), children: [
        const Text('  New', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
        const SizedBox(height: 10),
        for (final (v, i, t, s, k) in const [
          ('note', Icons.edit_note_rounded, 'Note', 'Pick paper and cover', 0),
          ('board', Icons.dashboard_customize_rounded, 'Whiteboard', 'A page without edges', 2),
          ('voice', Icons.mic_rounded, 'Voice note', 'Records and writes along', 1),
          ('import', Icons.picture_as_pdf_rounded, 'Import', 'PDF, pictures or a Pennora file', 7),
          ('photos', Icons.photo_library_rounded, 'From photos', 'One page for each picture', 3),
          ('planner', Icons.calendar_month_rounded, 'Planner', 'A year with linked months and days', 4),
          ('folder', Icons.create_new_folder_rounded, 'Folder', '', 5),
        ])
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            leading: Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(color: covers[k], borderRadius: BorderRadius.circular(14)),
                child: Icon(i, color: k == 3 ? Colors.black87 : Colors.white)),
            title: Text(t, style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: s.isEmpty ? null : Text(s),
            onTap: () => Navigator.pop(context, v),
          ),
      ]),
    ),
  );
  if (v == null || !context.mounted) return;
  switch (v) {
    case 'note':
      final made = await sheet<Item>(context, NewNoteSheet(parent));
      if (made != null && context.mounted) await openNote(context, made.id);
    case 'board':
      final i = await newBoard(parent);
      if (context.mounted) await openNote(context, i.id);
    case 'voice':
      final i = await newNote(name: 'Voice note, ${_today()}', parent: parent, color: 1, kind: ItemKind.voice);
      if (context.mounted) await openNote(context, i.id, record: true);
    case 'import':
      await importFiles(context, parent: parent);
    case 'photos':
      final l = await ImagePicker().pickMultiImage(maxWidth: 2600, maxHeight: 2600, requestFullMetadata: false);
      if (l.isNotEmpty && context.mounted) await openFiles(context, [for (final x in l) x.path], parent: parent);
    case 'planner':
      await plannerSheet(context, parent);
    case 'folder':
      await folderSheet(context, parent: parent);
  }
}

Future<void> plannerSheet(BuildContext context, String parent) async {
  final n = DateTime.now(), first = n.month > 10 ? n.year + 1 : n.year;
  var year = first, days = true, paper = paperColors.first;
  final go = await sheet<bool>(
    context,
    StatefulBuilder(
      builder: (context, set) => ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), children: [
        const Text('Planner', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
        const SizedBox(height: 12),
        Wrap(spacing: 8, children: [
          for (var y = n.year; y < n.year + 4; y++) ChoiceChip(label: Text('$y'), selected: y == year, onSelected: (_) => set(() => year = y)),
        ]),
        const SizedBox(height: 10),
        Wrap(children: [for (final k in paperColors) ColorDot(k, size: 28, on: k == paper, onTap: () => set(() => paper = k))]),
        SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('A page for every day'),
            subtitle: const Text('Tap a day in the month to jump to it'),
            value: days,
            onChanged: (v) => set(() => days = v)),
        const SizedBox(height: 8),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Create')),
      ]),
    ),
  );
  if (go != true || !context.mounted) return;
  final i = await busy(context, 'Drawing your planner', () => newPlanner(year, parent: parent, days: days, paperColor: paper));
  if (i != null && context.mounted) await openNote(context, i.id);
}

/// Name, colour and icon of a folder; a new one when [item] is null.
Future<void> folderSheet(BuildContext context, {String parent = '', Item? item}) async {
  final name = TextEditingController(text: item?.name);
  var color = item?.color ?? 0, icon = item?.icon ?? 0;
  final folder = item?.isFolder ?? true;
  final ok = await sheet<bool>(
    context,
    StatefulBuilder(
      builder: (context, set) => ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), children: [
        Text(item == null ? 'New folder' : 'Name and colour', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
        const SizedBox(height: 12),
        TextField(
            controller: name,
            autofocus: item == null,
            maxLength: 120,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(hintText: 'Name', counterText: ''),
            onChanged: (_) => set(() {})),
        const SizedBox(height: 14),
        Wrap(children: [for (final (i, k) in covers.indexed) ColorDot(k.toARGB32(), on: i == color, onTap: () => set(() => color = i))]),
        if (folder) ...[
          const SizedBox(height: 10),
          Wrap(children: [
            for (final (i, k) in folderIcons.indexed)
              IconButton(
                  tooltip: 'Icon ${i + 1}', isSelected: i == icon, onPressed: () => set(() => icon = i), color: i == icon ? covers[color] : null, icon: Icon(k)),
          ]),
        ],
        const SizedBox(height: 14),
        FilledButton(onPressed: name.text.trim().isEmpty ? null : () => Navigator.pop(context, true), child: Text(item == null ? 'Create' : 'Save')),
      ]),
    ),
  );
  final n = name.text.trim();
  if (ok != true || n.isEmpty) return;
  if (item == null) {
    await store.create(ItemKind.folder, n, parent: parent, color: color, icon: icon);
  } else {
    await store.update(store[item.id]!.copy(name: n, color: color, icon: icon));
  }
}

class NewNoteSheet extends StatefulWidget {
  const NewNoteSheet(this.parent, {super.key, this.paper});
  final String parent;
  final String? paper;
  @override
  State<NewNoteSheet> createState() => _NewNoteSheetState();
}

class _NewNoteSheetState extends State<NewNoteSheet> {
  final name = TextEditingController();
  late String paper = widget.paper ?? prefs.text('lastPaper', 'lined');
  int tint = prefs.number('lastTint', paperColors.first), color = 0;
  late String group = papers.where((p) => p.id == paper).firstOrNull?.group ?? paperGroups.first;

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final list = papers.where((p) => p.group == group).toList();
    return ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), children: [
      TextField(
          controller: name,
          maxLength: 120,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(hintText: 'Note, ${_today()}', counterText: '')),
      const SizedBox(height: 12),
      SizedBox(
        height: 44,
        child: ListView(scrollDirection: Axis.horizontal, children: [
          for (final g in paperGroups)
            Padding(padding: const EdgeInsets.only(right: 8), child: ChoiceChip(label: Text(g), selected: g == group, onSelected: (_) => setState(() => group = g))),
        ]),
      ),
      const SizedBox(height: 10),
      SizedBox(
        height: 176,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: list.length,
          separatorBuilder: (_, _) => const SizedBox(width: 12),
          itemBuilder: (_, i) => SizedBox(width: 108, child: PaperTile(list[i], color: tint, on: list[i].id == paper, onTap: () => setState(() => paper = list[i].id))),
        ),
      ),
      const SizedBox(height: 8),
      const Text('Paper colour'),
      Wrap(children: [for (final k in paperColors) ColorDot(k, size: 28, on: k == tint, onTap: () => setState(() => tint = k))]),
      const Text('Cover colour'),
      Wrap(children: [for (final (i, k) in covers.indexed) ColorDot(k.toARGB32(), size: 28, on: i == color, onTap: () => setState(() => color = i))]),
      const SizedBox(height: 14),
      FilledButton(
        onPressed: () async {
          prefs
            ..setText('lastPaper', paper)
            ..setNumber('lastTint', tint);
          final i = await newNote(name: name.text.trim(), parent: widget.parent, paper: paper, paperColor: tint, color: color);
          if (context.mounted) Navigator.pop(context, i);
        },
        child: const Text('Create'),
      ),
    ]);
  }
}
