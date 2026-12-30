import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../core/export.dart';
import '../core/model.dart';
import '../core/native.dart';
import '../core/paint.dart';
import '../core/reader.dart';
import '../core/services.dart';
import '../core/theme.dart';
import '../study/timer.dart';
import 'controller.dart';
import 'sheets.dart';

String base64Of(Uint8List b) => base64Encode(b);

Future<File> sharePng(ui.Image img, String name) async {
  final f = await tempFile(await getTemporaryDirectory(), '${fileName(name)}.png');
  return f.writeAsBytes(await pngOf(img));
}

/// Copies a PDF into the note and returns its pages. Empty when it cannot be read.
Future<List<NotePage>> importPdf(BuildContext context, String note, File from, Assets assets) async {
  final name = await store.addFile(note, from, 'pdf');
  final pdf = await assets.pdf(name);
  if (pdf == null || pdf.pages.isEmpty) {
    final f = store.file(note, name);
    if (await f.exists()) await f.delete();
    return [];
  }
  return pagesFromPdf(name, pdf);
}

/// A list of actions in a sheet. Returns the name of the chosen one.
class _Acts extends StatelessWidget {
  const _Acts(this.items);
  final List<(String, IconData, String)> items;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GridView.extent(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      maxCrossAxisExtent: 104,
      childAspectRatio: .98,
      children: [
        for (final (v, i, n) in items)
          Press(
            label: n,
            onTap: () => Navigator.pop(context, v),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Container(
                width: 50,
                height: 50,
                decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(16)),
                child: Icon(i, color: cs.primary),
              ),
              const SizedBox(height: 6),
              Text(n, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, height: 1.15)),
            ]),
          ),
      ],
    );
  }
}

Widget _group(String s) => Padding(
  padding: const EdgeInsets.fromLTRB(22, 14, 22, 6),
  child: Text(s, style: const TextStyle(fontWeight: FontWeight.w700)),
);

class InsertSheet extends StatelessWidget {
  const InsertSheet({super.key, required this.canPaste, required this.sides});
  final bool canPaste, sides;
  @override
  Widget build(BuildContext context) => ListView(shrinkWrap: true, padding: const EdgeInsets.only(bottom: 20), children: [
    const SheetTitle('Add to this note'),
    _Acts([
      ('record', Icons.mic_rounded, 'Record'),
      ('photo', Icons.image_rounded, 'Photo'),
      ('camera', Icons.photo_camera_rounded, 'Camera'),
      ('collage', Icons.grid_view_rounded, 'Several photos'),
      ('page', Icons.note_add_rounded, 'Page'),
      ('pdf', Icons.picture_as_pdf_rounded, 'PDF pages'),
      ('sticker', Icons.emoji_emotions_rounded, 'Sticker'),
      ('map', Icons.account_tree_rounded, 'Mind map'),
      ('link', Icons.link_rounded, 'Link'),
      ('date', Icons.today_rounded, 'Today'),
      if (canPaste) ('paste', Icons.content_paste_rounded, 'Paste'),
      ('clip', Icons.content_paste_go_rounded, 'Paste text'),
      if (sides) ...[('video', Icons.smart_display_rounded, 'Video beside'), ('web', Icons.public_rounded, 'Web beside')],
    ]),
  ]);
}

class SelectionSheet extends StatelessWidget {
  const SelectionSheet({super.key, required this.selected, required this.layers});
  final List<El> selected;
  final List<Layer> layers;
  @override
  Widget build(BuildContext context) {
    final box = selected.whereType<Box>();
    return ListView(shrinkWrap: true, padding: const EdgeInsets.only(bottom: 20), children: [
      const SheetTitle('Selection'),
      _Acts([
        if (selected.any((e) => e is Stroke)) ('text', Icons.text_format_rounded, 'To text or font'),
        ('solve', Icons.calculate_rounded, 'Solve the sum'),
        ('ask', Icons.auto_awesome_rounded, 'Ask AI'),
        ('card', Icons.style_rounded, 'Flashcard'),
        ('flipX', Icons.flip_rounded, 'Mirror'),
        ('flipY', Icons.flip_camera_android_rounded, 'Upside down'),
        ('turn', Icons.rotate_90_degrees_cw_rounded, 'Turn'),
        ('front', Icons.flip_to_front_rounded, 'To front'),
        ('back', Icons.flip_to_back_rounded, 'To back'),
        if (box.isNotEmpty) ('link', Icons.link_rounded, 'Link'),
        if (box.any((b) => b.link != null)) ('unlink', Icons.link_off_rounded, 'Remove link'),
        ('share', Icons.ios_share_rounded, 'Share picture'),
      ]),
      if (layers.length > 1) ...[
        _group('Move to layer'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Wrap(spacing: 8, children: [
            for (final l in layers) ActionChip(label: Text(l.name), onPressed: () => Navigator.pop(context, 'layer:${l.id}')),
          ]),
        ),
      ],
    ]);
  }
}

class MoreSheet extends StatelessWidget {
  const MoreSheet(this.c, {super.key, required this.zoomLocked, required this.sides, required this.tabs});
  final NoteController c;
  final bool zoomLocked, sides, tabs;
  @override
  Widget build(BuildContext context) {
    final p = c.page, taped = p.els.any((e) => e is Box && e.kind == BoxKind.tape);
    return ListView(shrinkWrap: true, padding: const EdgeInsets.only(bottom: 24), children: [
      SheetTitle(c.item.name),
      _Acts([
        ('export', Icons.ios_share_rounded, 'Export'),
        ('search', Icons.search_rounded, 'Find'),
        ('name', Icons.drive_file_rename_outline_rounded, 'Rename'),
        ('star', c.item.pinned ? Icons.star_rounded : Icons.star_outline_rounded, c.item.pinned ? 'Unfavourite' : 'Favourite'),
        ('remind', Icons.notifications_rounded, 'Reminder'),
        ('clips', Icons.graphic_eq_rounded, 'Recordings'),
        ('history', Icons.history_rounded, 'Versions'),
      ]),
      _group('This page'),
      _Acts([
        ('paper', Icons.article_rounded, 'Paper'),
        ('mark', p.bookmarked ? Icons.bookmark_rounded : Icons.bookmark_outline_rounded, p.bookmarked ? 'Unmark' : 'Bookmark'),
        ('layers', Icons.layers_rounded, 'Layers'),
        if (taped) ...[('cover', Icons.visibility_rounded, 'Lift or cover tape'), ('tapes', Icons.style_rounded, 'Cards from tape')],
      ]),
      _group('View'),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Wrap(spacing: 8, children: [
          ActionChip(label: const Text('Fit'), onPressed: () => Navigator.pop(context, 'fit')),
          for (final z in const ['0.5', '1', '1.5', '2', '4'])
            ActionChip(label: Text('${(double.parse(z) * 100).round()}%'), onPressed: () => Navigator.pop(context, 'zoom:$z')),
          FilterChip(label: const Text('Lock zoom'), selected: zoomLocked, onSelected: (_) => Navigator.pop(context, 'lock')),
          if (!p.infinite)
            FilterChip(label: const Text('Two pages'), selected: prefs.twoUp, onSelected: (_) => Navigator.pop(context, 'twoUp')),
        ]),
      ),
      const SizedBox(height: 8),
      _Acts([
        ('clean', Icons.fullscreen_rounded, 'Hide tools'),
        ('tray', Icons.tune_rounded, 'Your tools'),
        if (tabs) ('tab', Icons.tab_rounded, 'New tab'),
        if (sides) ...[
          ('side:note', Icons.vertical_split_rounded, 'Note beside'),
          ('side:video', Icons.smart_display_rounded, 'Video beside'),
          ('side:web', Icons.public_rounded, 'Web beside'),
        ],
        ('focus', Icons.timer_rounded, 'Focus timer'),
        ('exam', Icons.assignment_rounded, 'Exam timer'),
      ]),
    ]);
  }
}

typedef TextResult = ({String how, String text, String font});

/// Handwriting that was read: correct it, choose a font, put it back.
class TextSheet extends StatefulWidget {
  const TextSheet(this.text, {super.key});
  final String text;
  @override
  State<TextSheet> createState() => _TextSheetState();
}

class _TextSheetState extends State<TextSheet> {
  late final _t = TextEditingController(text: widget.text);
  String font = prefs.text('inkFont', 'Kalam');
  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  void _done(String how) {
    prefs.setText('inkFont', font);
    Navigator.pop<TextResult>(context, (how: how, text: _t.text.trim(), font: font));
  }

  @override
  Widget build(BuildContext context) => ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), children: [
    const Text('Your writing as text', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
    const SizedBox(height: 12),
    TextField(controller: _t, minLines: 2, maxLines: 8, style: TextStyle(fontFamily: font, fontSize: 20)),
    const SizedBox(height: 12),
    Wrap(spacing: 8, children: [
      for (final f in noteFonts.entries)
        ChoiceChip(
            label: Text(f.value, style: TextStyle(fontFamily: f.key)), selected: font == f.key, onSelected: (_) => setState(() => font = f.key)),
    ]),
    const SizedBox(height: 14),
    FilledButton(onPressed: () => _done('replace'), child: const Text('Replace my writing')),
    const SizedBox(height: 8),
    Row(children: [
      Expanded(child: OutlinedButton(onPressed: () => _done('below'), child: const Text('Put below'))),
      const SizedBox(width: 8),
      Expanded(child: OutlinedButton(onPressed: () => _done('copy'), child: const Text('Copy'))),
    ]),
  ]);
}

class ExportSheet extends StatefulWidget {
  const ExportSheet(this.c, this.pages, {super.key});
  final NoteController c;
  final List<NotePage> pages;
  @override
  State<ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends State<ExportSheet> {
  String how = 'pdf';
  bool ink = true, tape = false, all = true;
  double? done;
  NoteController get c => widget.c;

  Future<List<File>> _make() async {
    final pages = all ? widget.pages : [c.page], name = fileName(c.item.name), tmp = await getTemporaryDirectory();
    if (how == 'note') {
      final f = await tempFile(tmp, '$name.pennora');
      await store.backup(f, ids: {c.id});
      return [f];
    }
    if (how == 'png') {
      final out = <File>[];
      for (final (i, p) in pages.indexed) {
        if (mounted) setState(() => done = i / pages.length);
        final img = await pageImage(p, c.doc.layers, c.assets, scale: 3, tapes: tape, only: ink ? null : const []);
        final f = await tempFile(tmp, pages.length == 1 ? '$name.png' : '$name ${i + 1}.png');
        out.add(await f.writeAsBytes(await pngOf(img)));
      }
      return out;
    }
    final f = await tempFile(tmp, '$name.pdf');
    await f.writeAsBytes(await exportPdf(c.doc, pages, c.assets,
        title: c.item.name, tapes: tape, annotations: ink, flat: how == 'flat', progress: (v) => mounted ? setState(() => done = v) : null));
    return [f];
  }

  Future<void> _go(bool save) async {
    setState(() => done = 0);
    try {
      final files = await _make();
      if (!mounted) return;
      if (!save) {
        await share(context, files);
      } else {
        for (final f in files) {
          final to = await FilePicker.saveFile(
              fileName: f.uri.pathSegments.last,
              bytes: await f.readAsBytes(),
              mimeType: f.path.endsWith('.pdf') ? 'application/pdf' : f.path.endsWith('.png') ? 'image/png' : 'application/octet-stream');
          if (to == null) break;
        }
      }
      if (mounted) Navigator.pop(context);
    } on Object catch (e) {
      debugPrint('export: $e');
      if (mounted) toast(context, 'The export did not work. Free some space and try again.');
    } finally {
      if (mounted) setState(() => done = null);
    }
  }

  @override
  Widget build(BuildContext context) => ListView(shrinkWrap: true, padding: const EdgeInsets.only(bottom: 20), children: [
    const SheetTitle('Export'),
    RadioGroup<String>(
      groupValue: how,
      onChanged: (v) => setState(() => how = v!),
      child: Column(children: [
        for (final (v, t, s) in const [
          ('pdf', 'PDF', 'Sharp ink, text you can search, working links'),
          ('flat', 'PDF as pictures', 'Looks the same everywhere, nothing can be changed'),
          ('png', 'Pictures', 'One PNG for each page'),
          ('note', 'Pennora file', 'Everything, to open again in Pennora'),
        ])
          RadioListTile(value: v, title: Text(t), subtitle: Text(s)),
      ]),
    ),
    if (how != 'note') ...[
      if (widget.pages.length > 1)
        SwitchListTile(title: Text('All ${widget.pages.length} pages'), value: all, onChanged: (v) => setState(() => all = v)),
      SwitchListTile(title: const Text('With my notes and drawings'), value: ink, onChanged: (v) => setState(() => ink = v)),
      if (ink) SwitchListTile(title: const Text('Keep study tape on'), value: tape, onChanged: (v) => setState(() => tape = v)),
    ],
    Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      child: done != null
          ? LinearProgressIndicator(value: done == 0 ? null : done, borderRadius: BorderRadius.circular(8), minHeight: 8)
          : Row(children: [
              Expanded(child: OutlinedButton(onPressed: () => _go(true), child: const Text('Save to files'))),
              const SizedBox(width: 10),
              Expanded(child: FilledButton(onPressed: () => _go(false), child: const Text('Share'))),
            ]),
    ),
  ]);
}

/// Older versions of the note. Returns the one to bring back.
class HistorySheet extends StatelessWidget {
  const HistorySheet(this.c, {super.key});
  final NoteController c;
  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: c.save().then((_) => store.versions(c.id)),
    builder: (context, s) {
      final l = s.data;
      return Column(mainAxisSize: MainAxisSize.min, children: [
        const SheetTitle('Older versions'),
        if (l == null)
          const Padding(padding: EdgeInsets.all(30), child: CircularProgressIndicator())
        else if (l.isEmpty)
          const Padding(padding: EdgeInsets.fromLTRB(24, 0, 24, 40), child: Text('Pennora keeps a copy every ten minutes while you work. The first one will show up here.')),
        Flexible(
          child: ListView(shrinkWrap: true, children: [
            for (final v in l ?? const <int>[])
              FutureBuilder(
                future: store.openVersion(c.id, v),
                builder: (context, d) => ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
                  leading: SizedBox(width: 44, height: 60, child: d.hasData ? PageThumb(d.data!.pages.first, d.data!.layers, c.assets) : null),
                  title: Text(ago(v)),
                  subtitle: Text(d.hasData ? '${d.data!.pages.length} pages' : ''),
                  trailing: TextButton(onPressed: d.hasData ? () => Navigator.pop(context, d.data) : null, child: const Text('Bring back')),
                ),
              ),
          ]),
        ),
      ]);
    },
  );
}

/// Finds typed text, handwriting and PDF text in this note. Returns the page.
class FindSheet extends StatefulWidget {
  const FindSheet(this.c, {super.key});
  final NoteController c;
  @override
  State<FindSheet> createState() => _FindSheetState();
}

class _FindSheetState extends State<FindSheet> {
  String q = '';
  Map<String, String>? texts;

  @override
  void initState() {
    super.initState();
    _read();
  }

  Future<void> _read() async {
    final c = widget.c;
    await c.save();
    await indexNote(store, c.id, readLanguage, ink: inkReady());
    final read = {for (final (mark, t) in inkPages(store[c.id]?.ink ?? '')) mark.split(':').first: t}, out = <String, String>{};
    for (final p in c.doc.pages) {
      final pdf = p.bgFile != null && Assets.isPdf(p.bgFile!) ? (await (await c.assets.pdfPage(p))?.loadText())?.fullText ?? '' : '';
      out[p.id] = [
        p.title,
        for (final e in p.els) if (e is Box && e.kind == BoxKind.text) e.data,
        read[p.id] ?? '',
        pdf,
      ].join('\n').replaceAll(RegExp(r'\s+'), ' ');
    }
    if (mounted) setState(() => texts = out);
  }

  @override
  Widget build(BuildContext context) {
    final find = q.toLowerCase().trim(), cs = Theme.of(context).colorScheme;
    final hits = <(int, String, String, int)>[
      if (find.isNotEmpty)
        for (final (i, p) in widget.c.doc.pages.indexed)
          if (texts?[p.id] case final t?)
            if (t.toLowerCase().indexOf(find) case final at when at >= 0) (i, p.id, t, at),
    ];
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * .7,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(
              autofocus: true,
              onChanged: (v) => setState(() => q = v),
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Find in this note')),
        ),
        if (texts == null) const LinearProgressIndicator(),
        if (!inkReady())
          ListTile(
            leading: const Icon(Icons.draw_rounded),
            title: const Text('Search handwriting too'),
            trailing: const Icon(Icons.download_rounded),
            onTap: () async {
              if (await readyInk(context) && mounted) {
                setState(() => texts = null);
                await _read();
              }
            },
          ),
        Expanded(
          child: find.isNotEmpty && hits.isEmpty && texts != null
              ? const Center(child: Text('Nothing found'))
              : ListView(children: [
                  for (final (i, id, t, at) in hits)
                    ListTile(
                      leading: CircleAvatar(backgroundColor: cs.primaryContainer, foregroundColor: cs.onPrimaryContainer, child: Text('${i + 1}')),
                      title: Text.rich(
                        TextSpan(children: [
                          TextSpan(text: '${at > 30 ? '…' : ''}${t.substring(at > 30 ? at - 30 : 0, at)}'),
                          TextSpan(
                              text: t.substring(at, (at + find.length).clamp(0, t.length)),
                              style: TextStyle(fontWeight: FontWeight.w700, backgroundColor: cs.secondaryContainer, color: cs.onSecondaryContainer)),
                          TextSpan(text: t.substring((at + find.length).clamp(0, t.length), (at + find.length + 60).clamp(0, t.length))),
                        ]),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () => Navigator.pop(context, id),
                    ),
                ]),
        ),
      ]),
    );
  }
}

/// Starts a study session or an exam.
class TimerSheet extends StatefulWidget {
  const TimerSheet({super.key, this.exam = false});
  final bool exam;
  @override
  State<TimerSheet> createState() => _TimerSheetState();
}

class _TimerSheetState extends State<TimerSheet> {
  late int minutes = widget.exam ? 60 : prefs.number('focusMin', 25), rest = prefs.number('breakMin', 5), rounds = prefs.number('rounds', 4);
  String sound = prefs.text('sound', 'none');
  @override
  Widget build(BuildContext context) {
    Widget row(String name, int v, int step, int min, int max, void Function(int) set) => ListTile(
      title: Text(name),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        IconButton.filledTonal(tooltip: 'Less', onPressed: v > min ? () => setState(() => set((v - step).clamp(min, max))) : null, icon: const Icon(Icons.remove_rounded)),
        SizedBox(width: 56, child: Text('$v', textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700))),
        IconButton.filledTonal(tooltip: 'More', onPressed: v < max ? () => setState(() => set((v + step).clamp(min, max))) : null, icon: const Icon(Icons.add_rounded)),
      ]),
    );
    return ListView(shrinkWrap: true, padding: const EdgeInsets.only(bottom: 20), children: [
      SheetTitle(widget.exam ? 'Exam timer' : 'Focus timer'),
      row(widget.exam ? 'Minutes for the exam' : 'Minutes of work', minutes, 5, 5, 300, (v) => minutes = v),
      if (!widget.exam) ...[
        row('Minutes of rest', rest, 1, 1, 60, (v) => rest = v),
        row('Rounds', rounds, 1, 1, 12, (v) => rounds = v),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Wrap(spacing: 8, children: [
            for (final s in sounds.entries)
              ChoiceChip(label: Text(s.value), selected: sound == s.key, onSelected: (_) => setState(() => sound = s.key)),
          ]),
        ),
      ],
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
        child: FilledButton(
          onPressed: () {
            if (!widget.exam) {
              prefs
                ..setNumber('focusMin', minutes)
                ..setNumber('breakMin', rest)
                ..setNumber('rounds', rounds)
                ..setText('sound', sound);
            }
            timer.start(minutes: minutes, rounds: widget.exam ? 1 : rounds, exam: widget.exam, sound: widget.exam ? 'none' : sound);
            Navigator.pop(context);
          },
          child: const Text('Start'),
        ),
      ),
    ]);
  }
}

/// Lets the person choose a note. [folders] shows folders instead.
Future<Item?> pickNote(BuildContext context, String title, {Set<String> not = const {}}) {
  var q = '';
  return sheet<Item>(
    context,
    StatefulBuilder(builder: (context, set) {
      final all = [
        for (final i in q.trim().isEmpty ? store.items : store.search(q))
          if (!i.isFolder && i.deleted == 0 && !not.contains(i.id)) i,
      ]..sort((a, b) => b.modified.compareTo(a.modified));
      return SizedBox(
        height: MediaQuery.sizeOf(context).height * .7,
        child: Column(children: [
          SheetTitle(title),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: TextField(onChanged: (v) => set(() => q = v), decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Search')),
          ),
          Expanded(
            child: all.isEmpty
                ? const Center(child: Text('No other notes here yet'))
                : ListView(children: [
                    for (final i in all)
                      ListTile(
                          leading: Container(width: 26, height: 34, decoration: BoxDecoration(color: covers[i.color % covers.length], borderRadius: BorderRadius.circular(5))),
                          title: Text(i.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text(ago(i.modified)),
                          onTap: () => Navigator.pop(context, i)),
                  ]),
          ),
        ]),
      );
    }),
  );
}

/// Where a link should lead: a web address, a page here or another note.
Future<String?> pickTarget(BuildContext context, NoteController c) async {
  final v = await sheet<String>(
    context,
    ListView(shrinkWrap: true, padding: const EdgeInsets.only(bottom: 20), children: [
      const SheetTitle('Link to'),
      for (final (v, i, t) in const [('web', Icons.public_rounded, 'A web address'), ('page', Icons.article_rounded, 'A page in this note'), ('note', Icons.description_rounded, 'Another note')])
        Builder(builder: (context) => ListTile(leading: Icon(i), title: Text(t), onTap: () => Navigator.pop(context, v))),
    ]),
  );
  if (v == null || !context.mounted) return null;
  if (v == 'web') {
    final t = await askText(context, 'Web address', hint: 'example.com', ok: 'Link');
    if (t == null || t.isEmpty) return null;
    final u = Uri.tryParse(t.contains('://') || t.startsWith('mailto:') ? t : 'https://$t');
    if (u != null && (u.scheme == 'mailto' || const {'http', 'https'}.contains(u.scheme) && u.host.contains('.'))) return '$u';
    if (context.mounted) toast(context, 'That is not a web address.');
    return null;
  }
  if (v == 'note') {
    final n = await pickNote(context, 'Link to a note', not: {c.id});
    return n == null ? null : 'note:${n.id}';
  }
  final t = await askText(context, 'Page number (1 to ${c.doc.pages.length})', ok: 'Link');
  final n = int.tryParse(t ?? '');
  if (n != null && n >= 1 && n <= c.doc.pages.length) return 'page:${c.doc.pages[n - 1].id}';
  if (t != null && context.mounted) toast(context, 'There is no such page.');
  return null;
}

String targetName(String to, NoteController c) {
  if (to.startsWith('note:')) return store[to.substring(5)]?.name ?? 'Note';
  if (to.startsWith('page:')) return 'Page ${c.doc.pages.indexWhere((p) => p.id == to.substring(5)) + 1}';
  return Uri.tryParse(to)?.host ?? to;
}

Future<void> translateText(BuildContext context, String text, {void Function(String)? onInsert}) async {
  final to = Platform.isIOS ? 'en-US' : await pickLanguage(context, 'Translate into', prefs.text('translate', 'en-US'));
  if (to == null || !context.mounted) return;
  prefs.setText('translate', to);
  final out = await busy(context, 'Translating. The first time a language has to be downloaded.', () => Native.translate(text, to));
  // iOS shows its own sheet and hands back nothing.
  if (!context.mounted || Platform.isIOS && out == '') return;
  if (out == null) return toast(context, 'Could not translate this. Check the internet for the first use of a language.');
  await showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(languages[to]!),
      content: SingleChildScrollView(child: SelectableText(out)),
      actions: [
        TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: out));
              Navigator.pop(context);
            },
            child: const Text('Copy')),
        if (onInsert != null)
          FilledButton(
              onPressed: () {
                Navigator.pop(context);
                onInsert(out);
              },
              child: const Text('Put on page')),
      ],
    ),
  );
}

Future<void> pickReminder(BuildContext context, Item i) async {
  if (i.remind > DateTime.now().millisecondsSinceEpoch) {
    final v = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Reminder'),
        content: Text('Set for ${ago(i.remind)}.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Remove')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Change')),
        ],
      ),
    );
    if (v == false) await forget(i);
    if (v != true) return;
    if (!context.mounted) return;
  }
  final now = DateTime.now();
  final d = await showDatePicker(context: context, firstDate: now, lastDate: DateTime(now.year + 5), initialDate: now);
  if (d == null || !context.mounted) return;
  final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: (now.hour + 1) % 24, minute: 0));
  if (t == null || !context.mounted) return;
  final at = DateTime(d.year, d.month, d.day, t.hour, t.minute);
  if (!at.isAfter(DateTime.now())) return toast(context, 'That time has already passed.');
  final ok = await remind(store[i.id]!, at), exact = ok && await exactReminders();
  if (context.mounted) toast(context, ok ? 'Reminder set for ${exact ? '' : 'about '}${ago(at.millisecondsSinceEpoch)}' : 'Allow notifications for Pennora in your phone settings.');
}
