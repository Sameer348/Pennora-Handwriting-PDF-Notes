import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../core/calc.dart';
import '../core/ink.dart';
import '../core/model.dart' hide Clip;
import '../core/model.dart' as m show Clip;
import '../core/native.dart';
import '../core/paint.dart';
import '../core/reader.dart';
import '../core/services.dart';
import '../core/sticker.dart';
import '../core/store.dart';
import '../core/theme.dart';
import '../study/cards.dart';
import '../study/chat.dart';
import '../study/timer.dart';
import 'audio.dart';
import 'canvas.dart';
import 'controller.dart';
import 'mindmap.dart';
import 'note_sheets.dart';
import 'sheets.dart';
import 'toolbar.dart';

/// What can stand beside or above a note.
enum Side { note, web, video, ai }

/// One open note with all its tools.
class NoteView extends StatefulWidget {
  const NoteView({super.key, required this.id, required this.onOpen, this.onSide, this.onTab, this.onBack, this.page, this.record = false});
  final String id;

  /// Page to start on.
  final String? page;
  final bool record;
  final void Function(String note) onOpen;
  final void Function(Side, {(String, String)? ask})? onSide;
  final VoidCallback? onTab, onBack;
  @override
  State<NoteView> createState() => NoteViewState();
}

class NoteViewState extends State<NoteView> with WidgetsBindingObserver {
  NoteController? _c;
  NoteController get c => _c!;
  bool get ready => _c != null;
  bool _broken = false;
  late NotePlayer player;
  bool _playing = false;
  final _canvas = GlobalKey<CanvasViewState>();
  CanvasViewState get canvas => _canvas.currentState!;

  int pen = 0;
  ShapeMode shape = ShapeMode.auto;
  int tape = tapeColors.first;
  bool ruler = false, zoomLocked = false, clean = false;
  Box? _typing;
  ({String page, String text, List<Rect> rects})? _words;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Native.onPencilTap = _pencilTap;
    prefs.addListener(_redraw);
    _load();
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  void _pencilTap() {
    if (_c == null) return;
    c.tool = c.tool == Tool.eraser ? c.lastTool : Tool.eraser;
  }

  Future<void> _load() async {
    try {
      // The same note may just have been closed elsewhere and still be on its way to disk.
      await store.flush();
      final doc = await store.open(widget.id);
      if (!mounted) return;
      final k = NoteController(store, widget.id, doc);
      k.recordingAt = () => recorder.active && !recorder.paused && _recordsHere ? recorder.ms : -1;
      k.addListener(_redraw);
      k.onSaveFailed = _saveFailed;
      player = NotePlayer(k);
      player.addListener(() {
        if (_playing != (player.clip != null)) setState(() => _playing = !_playing);
      });
      setState(() => _c = k);
      // Planners are found by tapping months and days, which a pen would only mark.
      if (doc.pages.first.paper.startsWith('p-') || store[widget.id]?.kind == ItemKind.pdf && doc.pages.every((p) => p.els.isEmpty)) {
        c.tool = Tool.hand;
      }
      if (widget.record && c.doc.clips.isEmpty) unawaited(toggleRecording());
      if (widget.page case final p?) {
        WidgetsBinding.instance.addPostFrameCallback((_) => goTo(p));
      }
    } on Object catch (e) {
      debugPrint('open: $e');
      if (mounted) setState(() => _broken = true);
    }
  }

  bool get _recordsHere => ready && c.doc.clips.any((k) => k.file == recorder.file);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) _save();
  }

  void _saveFailed() {
    if (mounted) toast(context, 'Could not save. Free some space on this device, your changes are still here.');
  }

  Future<bool> _save() async {
    if (_c == null) return true;
    try {
      _canvas.currentState?.endText();
      await c.save();
    } on Object catch (e) {
      debugPrint('save: $e');
      _saveFailed();
      return false;
    }
    return true;
  }

  /// Ends typing and recording and writes everything. Call before closing; false means keep the note open.
  Future<bool> finish() async {
    if (_c == null) return true;
    if (_recordsHere && recorder.active) await stopRecording();
    if (await _save()) return true;
    return mounted &&
        await confirm(context, 'Close without saving?',
            'The last changes could not be saved, most likely because this device is full. Free some space and try again to keep them.', 'Close');
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    prefs.removeListener(_redraw);
    if (Native.onPencilTap == _pencilTap) Native.onPencilTap = null;
    final k = _c;
    if (k != null) {
      k.removeListener(_redraw);
      player.dispose();
      k.save().then((_) => closed(widget.id), onError: (_) {});
      k.dispose();
    }
    super.dispose();
  }

  void goTo(String page) {
    if (c.doc.pages.any((p) => p.id == page)) _canvas.currentState?.goTo(page);
  }

  NotePage get page => c.page;

  // Links

  void _link(String to) {
    if (to.startsWith('page:')) return goTo(to.substring(5));
    if (to.startsWith('note:')) {
      final id = to.substring(5);
      if ((store[id]?.deleted ?? 1) != 0) return toast(context, 'That note is no longer there.');
      return widget.onOpen(id);
    }
    NotePage? target;
    if (to.startsWith('paper:')) {
      target = c.doc.pages.where((p) => 'paper:${p.paper}/${p.label}' == to).firstOrNull;
    } else if (to.startsWith('pdf:')) {
      target = c.doc.pages.where((p) => 'pdf:${p.bgFile}/${p.bgIndex}' == to).firstOrNull;
    } else {
      openLink(context, to);
      return;
    }
    if (target == null) return toast(context, 'That page is not in this note.');
    goTo(target.id);
  }

  Future<void> _linkArea(String pageId, Rect area) async {
    final to = await pickTarget(context, c);
    if (to == null || !mounted) return;
    c.add(pageId, [Box(newId(), c.layer, area, kind: BoxKind.link, link: to)]);
    toast(context, 'Link added. Tap it in read only mode.');
  }

  // Placing things

  Offset get _middle => canvas.centerOnPage;

  void _place(List<El> els) {
    if (c.layerLocked) return toast(context, 'This layer is hidden or locked.');
    final p = page.id;
    c.add(p, els);
    c.tool = Tool.lasso;
    c.select(p, {for (final e in els) e.id});
  }

  Future<void> addPicture(Uint8List bytes, {String ext = 'png'}) async {
    final ui.Image img;
    try {
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: 400);
      img = (await codec.getNextFrame()).image;
    } on Object {
      if (mounted) toast(context, 'This picture cannot be opened.');
      return;
    }
    final ratio = img.width / img.height;
    img.dispose();
    final name = await c.addImage(bytes, ext);
    if (!mounted) return;
    final room = page.infinite ? const Size(420, 420) : Size(page.size.width * .6, page.size.height * .5);
    final w = math.min(room.width, room.height * ratio);
    _place([Box(newId(), c.layer, Rect.fromCenter(center: _middle, width: w, height: w / ratio), kind: BoxKind.image, data: name)]);
  }

  static String _ext(String name) {
    final e = name.split('.').last.toLowerCase();
    return const {'png', 'jpg', 'jpeg', 'webp', 'gif', 'heic', 'bmp'}.contains(e) ? e : 'jpg';
  }

  Future<void> _photo(ImageSource from) async {
    try {
      final f = await ImagePicker().pickImage(source: from, maxWidth: 3000, maxHeight: 3000, requestFullMetadata: false);
      if (f != null) await addPicture(await f.readAsBytes(), ext: _ext(f.name));
    } on PlatformException {
      if (mounted) toast(context, 'Allow the camera or photos for Pennora in your phone settings.');
    }
  }

  /// Several pictures side by side on a fresh page.
  Future<void> _collage() async {
    final l = await ImagePicker().pickMultiImage(maxWidth: 2200, maxHeight: 2200, limit: 12, requestFullMetadata: false);
    if (l.isEmpty || !mounted) return;
    final p = page.infinite ? page : c.blankLike(page).copy(paper: 'blank');
    final cols = l.length < 3 ? 1 : l.length < 9 ? 2 : 3, rows = (l.length / cols).ceil();
    final area = page.infinite ? _middle - const Offset(280, 380) & const Size(560, 760) : p.rect.deflate(24);
    final cell = Size(area.width / cols, area.height / rows), els = <El>[];
    for (final (i, f) in l.indexed) {
      final bytes = await f.readAsBytes();
      final img = (await (await ui.instantiateImageCodec(bytes, targetWidth: 200)).getNextFrame()).image;
      final room = Size(cell.width - 12, cell.height - 12), k = math.min(room.width / img.width, room.height / img.height);
      final at = area.topLeft + Offset((i % cols + .5) * cell.width, (i ~/ cols + .5) * cell.height);
      els.add(Box(newId(), c.layer, Rect.fromCenter(center: at, width: img.width * k, height: img.height * k),
          kind: BoxKind.image, data: await c.addImage(bytes, _ext(f.name))));
      img.dispose();
    }
    if (!mounted) return;
    if (page.infinite) return _place(els);
    c.insertPages(c.pageIndex + 1, [p.copy(els: els)]);
    goTo(p.id);
  }

  Future<void> _addPdf() async {
    final f = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: ['pdf']);
    if (f?.path == null || !mounted) return;
    final pages = await busy(context, 'Adding the PDF', () => importPdf(context, c.id, File(f!.path!), c.assets));
    if (!mounted) return;
    if (pages == null || pages.isEmpty) return toast(context, 'This PDF cannot be opened.');
    c.insertPages(c.pageIndex + 1, pages);
    goTo(pages.first.id);
  }

  Future<void> _sticker() async {
    final s = await sheet<String>(context, const StickerSheet());
    if (s == null || !mounted) return;
    final r = stickerAspect(s), h = r > 2 ? 34.0 : 90.0;
    _place([Box(newId(), c.layer, Rect.fromCenter(center: _middle, width: h * r, height: h), kind: BoxKind.sticker, data: s)]);
  }

  void insertText(String text, {String font = ''}) {
    final t = text.trim();
    if (t.isEmpty) return;
    final w = page.infinite ? 420.0 : page.size.width - 72;
    final at = _middle;
    _place([
      fitText(Box(newId(), c.layer, Rect.fromLTWH(page.infinite ? at.dx - w / 2 : 36, at.dy - 60, w, 20),
          kind: BoxKind.text, data: t, font: font, size: 15, color: isDark(page) ? 0xFFF2F5F5 : 0xFF1B1F3B)),
    ]);
  }

  Future<void> _mindMap() async {
    final t = await askText(context, 'Mind map', lines: 8, ok: 'Draw it', hint: 'Plants\n  Roots\n    Take in water\n  Leaves\n    Make sugar');
    if (t == null || t.isEmpty || !mounted) return;
    final els = mindMap(t, _middle, c.layer);
    if (els.isEmpty) return;
    if (page.infinite) return _place(els);
    // Maps are wide: shrink to the page.
    final b = els.skip(1).fold(els.first.bounds, (r, e) => r.expandToInclude(e.bounds)), room = page.rect.deflate(20);
    final k = math.min(1.0, math.min(room.width / b.width, room.height / b.height));
    final to = Offset(room.center.dx, _middle.dy.clamp(room.top + b.height * k / 2, math.max(room.top + b.height * k / 2, room.bottom - b.height * k / 2)));
    _place([for (final e in els) e.transform(b.center, k, k, 0, to - b.center)]);
  }

  Future<void> _insert() async {
    final v = await sheet<String>(context, InsertSheet(canPaste: NoteController.clipboard.isNotEmpty, sides: widget.onSide != null));
    if (v == null || !mounted) return;
    switch (v) {
      case 'photo':
        await _photo(ImageSource.gallery);
      case 'camera':
        await _photo(ImageSource.camera);
      case 'collage':
        await _collage();
      case 'pdf':
        await _addPdf();
      case 'page':
        await _addPage(c.pageIndex + 1);
      case 'sticker':
        await _sticker();
      case 'map':
        await _mindMap();
      case 'date':
        final n = DateTime.now();
        insertText('${weekdays[n.weekday - 1]}, ${n.day} ${months[n.month - 1]} ${n.year}');
      case 'paste':
        await c.paste(_middle);
      case 'clip':
        insertText((await Clipboard.getData('text/plain'))?.text ?? '');
      case 'link':
        final to = await pickTarget(context, c);
        if (to == null || !mounted) return;
        final name = await askText(context, 'Text for the link', initial: targetName(to, c));
        if (name == null || name.isEmpty || !mounted) return;
        _place([
          fitText(Box(newId(), c.layer, Rect.fromCenter(center: _middle, width: 260, height: 20),
              kind: BoxKind.text, data: name, link: to, color: 0xFF1F5FBF)),
        ]);
      case 'video':
        widget.onSide!(Side.video);
      case 'web':
        widget.onSide!(Side.web);
      case 'record':
        await toggleRecording();
    }
  }

  Future<void> _addPage(int at) async {
    final r = await sheet<(String, int)>(context, PaperSheet(title: 'New page', paper: page.paper, color: page.paperColor, ok: 'Add'));
    if (r == null || !mounted) return;
    final p = NotePage(newId(), page.bgFile == null ? page.size : const Size(595, 842), paper: r.$1, paperColor: r.$2);
    c.insertPages(at, [p]);
    goTo(p.id);
  }

  // Recording

  Future<void> toggleRecording() async {
    if (recorder.active) {
      if (_recordsHere) return stopRecording();
      return toast(context, 'Another note is still recording.');
    }
    await player.close();
    if (!mounted) return;
    final name = '${newId()}.wav';
    try {
      final ok = await recorder.start(store.file(c.id, name),
          lang: prefs.text('speech', readLanguage), transcript: prefs.autoTranscript);
      if (!mounted) return;
      if (!ok) return toast(context, 'Allow the microphone for Pennora in your phone settings.');
      // Listed right away: if the app is closed by force the sound is still in the note.
      c.setClips([...c.doc.clips, m.Clip(name, 'Recording ${c.doc.clips.length + 1}', 0, recorder.created)]);
      await c.save();
    } on Object {
      if (mounted) toast(context, 'The microphone is busy. Close other apps that use it and try again.');
    }
  }

  Future<void> stopRecording() async {
    final file = recorder.file;
    final old = c.doc.clips.where((k) => k.file == file).firstOrNull;
    final done = await recorder.stop(old?.name ?? 'Recording');
    c.setClips([for (final k in c.doc.clips) if (k.file != file) k, done]);
    await c.save();
  }

  void _inkTap(Stroke s) {
    for (final k in c.doc.clips) {
      final len = lengthOf(k, store.file(c.id, k.file));
      if (s.at >= k.created && s.at <= k.created + len && !(recorder.active && recorder.file == k.file)) {
        // Start a little early: people write after they hear.
        player.open(k, from: math.max(0, s.at - k.created - 3000));
        return;
      }
    }
  }

  void _clips() => sheet<void>(
    context,
    ClipsSheet(player, onInsert: insertText, onAsk: (t) => ask('Summarise this recording and list what I should remember.', t)),
  );

  Future<void> _speechLanguage() async {
    final l = await pickLanguage(context, 'Spoken language', prefs.text('speech', readLanguage));
    if (l == null || !mounted) return;
    prefs.setText('speech', l);
    if (recorder.active) await recorder.changeLanguage(l);
  }

  // AI

  Future<({List<Picture> images, String text})> _forAi(Share what) async {
    if (what == Share.none) return (images: const <Picture>[], text: '');
    final pages = what == Share.page ? [page] : c.doc.pages, texts = <String>[], images = <Picture>[];
    final read = {for (final (mark, t) in inkPages(c.item.ink)) mark.split(':').first: t};
    var letters = 0;
    for (final (i, p) in pages.indexed) {
      final typed = [for (final e in p.els) if (e is Box && e.kind == BoxKind.text) e.data];
      if (p.bgFile != null && Assets.isPdf(p.bgFile!)) {
        typed.insert(0, (await (await c.assets.pdfPage(p))?.loadText())?.fullText ?? '');
      }
      if (what == Share.note && read[p.id] != null) typed.add(read[p.id]!);
      final t = typed.where((s) => s.trim().isNotEmpty).join('\n');
      if (t.isNotEmpty && letters < 300000) {
        texts.add('Page ${i + 1}:\n$t');
        letters += t.length;
      }
      // Pictures show what text cannot: handwriting, drawings, formulas.
      if ((p.els.any((e) => e is! Box || e.kind == BoxKind.image) || p.bgFile != null && t.isEmpty) && images.length < 8) {
        final r = p.content, img = await pageImage(p, c.doc.layers, c.assets, scale: math.min(2, 1500 / r.longestSide), tapes: false);
        images.add((type: 'image/png', data: base64Of(await pngOf(img))));
      }
    }
    return (images: images, text: texts.join('\n\n'));
  }

  ChatSource get source => ChatSource(name: c.item.name, noteId: c.id, read: _forAi, insert: insertText);

  void ask(String question, String extra) {
    if (widget.onSide != null && MediaQuery.sizeOf(context).width >= 700) {
      widget.onSide!(Side.ai, ask: (question, extra));
    } else {
      openChat(context, source, ask: (question, extra));
    }
  }

  // Selection

  List<Stroke> get _inkSelected => c.selected.whereType<Stroke>().where((s) => s.kind != PenKind.highlighter).toList();

  Future<void> _toText() async {
    final ink = _inkSelected, box = c.selectionBounds, on = c.selectionPage;
    if (ink.isEmpty || box == null || on == null || !await readyInk(context) || !mounted) return;
    final text = await busy(context, 'Reading your writing', () => readStrokes(ink, readLanguage, c.assets));
    if (!mounted) return;
    if (text == null || text.trim().isEmpty) {
      return toast(context, 'Could not read this. Check the handwriting language in Settings.');
    }
    final r = await sheet<TextResult>(context, TextSheet(text));
    if (r == null || !mounted || !c.doc.pages.any((p) => p.id == on)) return;
    if (r.how == 'copy') {
      await Clipboard.setData(ClipboardData(text: r.text));
      if (mounted) toast(context, 'Copied');
      return;
    }
    // Typed text takes the height of the writing it stands for.
    final lines = math.max(1, inkLines(ink).length), size = (box.height / lines / 1.45).clamp(10.0, 46.0);
    final room = page.infinite ? box.width * 1.4 : page.size.width - box.left - 8;
    final b = fitText(Box(newId(), ink.first.layer, Rect.fromLTWH(box.left - textPad, box.top - textPad, math.max(60, math.min(room, box.width * 1.35 + 30)), 20),
        kind: BoxKind.text, data: r.text, font: r.font, size: size, color: ink.first.color));
    final p = c.doc.pages.firstWhere((p) => p.id == on), gone = {for (final s in ink) s.id};
    c.clearSelection();
    if (r.how == 'replace') {
      c.editPage(p.copy(els: [for (final e in p.els) if (!gone.contains(e.id)) e, b]));
    } else {
      c.add(on, [b.copy(rect: b.rect.shift(Offset(0, box.height + 14)))]);
    }
  }

  Future<void> _solve() async {
    final sel = c.selected, box = c.selectionBounds, on = c.selectionPage;
    if (box == null || on == null) return;
    var text = [for (final e in sel) if (e is Box && e.kind == BoxKind.text) e.data].join(' ');
    if (text.isEmpty) {
      if (!await readyInk(context) || !mounted) return;
      text = await busy(context, 'Reading the sum', () => readStrokes(_inkSelected, 'en-US', c.assets)) ?? '';
      if (!mounted) return;
    }
    final answer = solve(text);
    if (answer == null) {
      final go = await confirm(context, 'This needs more than a calculator',
          text.isEmpty ? 'The writing could not be read as a sum. Ask the AI helper instead?' : 'It reads "$text". Ask the AI helper to solve it?', 'Ask AI');
      if (go && mounted) ask('Solve this step by step.', text);
      return;
    }
    final size = (box.height * .7).clamp(14.0, 44.0), first = sel.first;
    final shown = text.trimRight().endsWith('=') || answer.contains('=') ? answer : '= $answer';
    c.add(on, [
      fitText(Box(newId(), first.layer, Rect.fromLTWH(box.right + 4, box.center.dy - size * .9, shown.length * size * .55 + 24, 20),
          kind: BoxKind.text, data: shown, font: 'Caveat', size: size, color: 0xFFD8342B)),
    ]);
    toast(context, '${text.trim()}  $shown');
  }

  Future<void> _selectionMore() async {
    final s = c.selected;
    final v = await sheet<String>(context, SelectionSheet(selected: s, layers: c.doc.layers));
    if (v == null || !mounted || c.selection.isEmpty) return;
    final b = c.selectionBounds!.center;
    switch (v) {
      case 'text':
        await _toText();
      case 'solve':
        await _solve();
      case 'flipX' || 'flipY':
        final x = v == 'flipX' ? -1.0 : 1.0, y = v == 'flipX' ? 1.0 : -1.0;
        c.mapSelected((e) {
          final t = e.transform(b, x, y, 0, Offset.zero);
          return t is Box ? t.copy(flipX: x < 0 ? !t.flipX : null, flipY: y < 0 ? !t.flipY : null, angle: -t.angle) : t;
        });
      case 'turn':
        c.mapSelected((e) => e.transform(b, 1, 1, math.pi / 2, Offset.zero));
      case 'front':
        c.restack(true);
      case 'back':
        c.restack(false);
      case 'link':
        final to = await pickTarget(context, c);
        if (to != null) c.mapSelected((e) => e is Box ? e.copy(link: to) : e);
      case 'unlink':
        c.mapSelected((e) => e is Box ? e.copy(noLink: true) : e);
      case 'card':
        final a = await askText(context, 'Answer on the back', lines: 2, ok: 'Make card');
        if (a == null || a.isEmpty) return;
        await cardFromSelection(c, a);
        if (mounted) toast(context, 'Card added to "${c.item.name}"');
      case 'ask':
        final img = await pageImage(c.doc.pages.firstWhere((p) => p.id == c.selectionPage), c.doc.layers, c.assets,
            area: c.selectionBounds!.inflate(12), scale: 2, only: c.selected);
        final data = base64Of(await pngOf(img));
        if (!mounted) return;
        await openChat(
            context,
            ChatSource(name: c.item.name, noteId: '${c.id}-part', insert: insertText,
                read: (w) async => w == Share.none ? (images: const <Picture>[], text: '') : (images: [(type: 'image/png', data: data)], text: '')),
            ask: ('Explain this.', ''));
      case 'share':
        final p = c.doc.pages.firstWhere((p) => p.id == c.selectionPage);
        final f = await sharePng(await pageImage(p, c.doc.layers, c.assets, area: c.selectionBounds!.inflate(12), scale: 3, only: s), c.item.name);
        if (mounted) await share(context, [f]);
      case _ when v.startsWith('layer:'):
        final l = int.parse(v.substring(6));
        c.mapSelected((e) => e.withLayer(l));
    }
  }

  Future<void> _recolor() async {
    final first = c.selected.first;
    final start = switch (first) { Stroke(:final color) || Shape(:final color) || Box(:final color) => color };
    var step = true;
    await sheet<void>(
      context,
      StatefulBuilder(
        builder: (context, set) => ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 0, 20, 24), children: [
          const Text('Colour', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          ColorPick(
              color: start,
              onPick: (v) {
                // One undo step for the whole visit, however far the slider moves.
                c.mapSelected((e) => switch (e) {
                  Stroke() => e.copy(color: v),
                  Shape() => e.copy(color: v, fill: e.fill == null ? null : Color(v).withValues(alpha: .22).toARGB32()),
                  Box() => e.copy(color: v),
                }, undoable: step);
                step = false;
              }),
          if (c.selected.any((e) => e is Stroke || e is Shape)) ...[
            const SizedBox(height: 8),
            Row(children: [
              const Text('Thickness'),
              const Spacer(),
              for (final (k, i) in const [(.8, Icons.remove_rounded), (1.25, Icons.add_rounded)])
                IconButton.filledTonal(
                    tooltip: k < 1 ? 'Thinner' : 'Thicker',
                    icon: Icon(i),
                    onPressed: () => c.mapSelected((e) => switch (e) {
                      Stroke() => e.copy(width: (e.width * k).clamp(.3, 60)),
                      Shape() => e.copy(width: (e.width * k).clamp(.3, 60)),
                      _ => e,
                    })),
            ]),
          ],
        ]),
      ),
    );
  }

  Widget? _selectionMenu(double width, double h) {
    final at = _canvas.currentState?.selectionOnScreen;
    if (at == null || c.selection.isEmpty) return null;
    final s = c.selected, one = s.length == 1 ? s.first : null;
    final items = <(String, IconData, VoidCallback)>[
      if (one is Box && one.kind == BoxKind.text) ('Edit text', Icons.edit_rounded, () => canvas.editText(c.selectionPage!, one)),
      if (_inkSelected.isNotEmpty) ('To text', Icons.text_format_rounded, _toText),
      ('Copy', Icons.copy_rounded, () {
        c.copySelected();
        toast(context, 'Copied. Paste it from the + menu, in any note.');
      }),
      ('Duplicate', Icons.control_point_duplicate_rounded, c.duplicateSelected),
      if (s.any((e) => e is! Box || e.kind == BoxKind.text || e.kind == BoxKind.tape)) ('Colour', Icons.palette_rounded, _recolor),
      ('Delete', Icons.delete_outline_rounded, c.deleteSelected),
      ('More', Icons.more_horiz_rounded, _selectionMore),
    ];
    final w = items.length * 44.0 + 12;
    final above = at.top - 112 > 70;
    final top = above ? at.top - 104 : math.min(at.bottom + 14, h - 190);
    return Positioned(
      left: (at.center.dx - w / 2).clamp(8, math.max(8, width - w - 8)),
      top: math.max(70, top),
      child: _Pop(
        child: Material(
          color: Theme.of(context).colorScheme.inverseSurface,
          borderRadius: BorderRadius.circular(16),
          elevation: 6,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              for (final (name, icon, f) in items)
                SizedBox(
                    width: 44,
                    height: 48,
                    child: IconButton(
                        tooltip: name, padding: EdgeInsets.zero, color: Theme.of(context).colorScheme.onInverseSurface, icon: Icon(icon, size: 21), onPressed: f)),
            ]),
          ),
        ),
      ),
    );
  }

  // Words from a PDF

  Future<void> _wordAct(String v) async {
    final w = _words!;
    switch (v) {
      case 'copy':
        await Clipboard.setData(ClipboardData(text: w.text));
        if (mounted) toast(context, 'Copied');
      case 'mark' || 'line':
        final marker = prefs.pens.where((p) => p.kind == PenKind.highlighter).firstOrNull ?? defaultPens.last;
        c.add(w.page, [
          for (final r in w.rects)
            Stroke(newId(), c.layer,
                Float32List.fromList(v == 'mark' ? [r.left, r.center.dy, .5, r.right, r.center.dy, .5] : [r.left, r.bottom + 1, .5, r.right, r.bottom + 1, .5]),
                kind: v == 'mark' ? PenKind.highlighter : PenKind.technical,
                color: v == 'mark' ? marker.color : 0xFFD8342B,
                width: v == 'mark' ? r.height * 1.1 : 1.4),
        ]);
        canvas.clearWords();
      case 'define':
        if (!await Native.define(w.text) && mounted) toast(context, 'No dictionary on this device knows this.');
      case 'translate':
        await translateText(context, w.text, onInsert: insertText);
      case 'card':
        final a = await askText(context, 'Answer on the back', lines: 2, ok: 'Make card');
        if (a == null || a.isEmpty) return;
        await store.putCards([Flashcard(newId(), c.item.name, w.text, a, note: c.id)]);
        if (mounted) toast(context, 'Card added to "${c.item.name}"');
      case 'ask':
        ask('Explain this passage.', w.text);
    }
  }

  // Menu

  Future<void> _more() async {
    final v = await sheet<String>(context, MoreSheet(c, zoomLocked: zoomLocked, sides: widget.onSide != null, tabs: widget.onTab != null));
    if (v == null || !mounted) return;
    switch (v) {
      case 'paper':
        final r = await sheet<(String, int)>(context,
            PaperSheet(board: page.infinite, paper: page.paper, color: page.paperColor, title: 'Paper for this page'));
        if (r != null) c.editPage(page.copy(paper: r.$1, paperColor: r.$2, label: ''));
      case 'layers':
        await sheet<void>(context, LayerSheet(c));
      case 'mark':
        c.editPage(page.copy(bookmarked: !page.bookmarked));
      case 'search':
        await _search();
      case 'tapes':
        final n = await busy(context, 'Making cards', () => cardsFromTapes(c, page));
        if (mounted) toast(context, (n ?? 0) == 0 ? 'Put study tape over the answers first.' : '$n cards added to "${c.item.name}"');
      case 'cover':
        final ids = {for (final e in page.els) if (e is Box && e.kind == BoxKind.tape) e.id};
        ids.every(c.open.contains) ? c.open.removeAll(ids) : c.open.addAll(ids);
        c.touch();
      case 'export':
        await _export(c.doc.pages);
      case 'history':
        final doc = await sheet<NoteDoc>(context, HistorySheet(c));
        if (doc != null) {
          c.edit(doc.copy(clips: c.doc.clips));
          if (mounted) toast(context, 'Older version is back', action: 'Undo', onAction: c.undo);
        }
      case 'clips':
        _clips();
      case 'tray':
        await sheet<void>(context, const TraySheet());
      case 'clean':
        setState(() => clean = true);
      case 'lock':
        setState(() => zoomLocked = !zoomLocked);
      case 'fit':
        canvas.fitWidth();
      case _ when v.startsWith('zoom:'):
        canvas.zoomTo(double.parse(v.substring(5)));
      case 'twoUp':
        prefs.setFlag('twoUp', !prefs.twoUp);
        WidgetsBinding.instance.addPostFrameCallback((_) => canvas.fitWidth());
      case 'exam' || 'focus':
        await sheet<void>(context, TimerSheet(exam: v == 'exam'));
      case 'tab':
        widget.onTab!();
      case 'side:note':
        widget.onSide!(Side.note);
      case 'side:web':
        widget.onSide!(Side.web);
      case 'side:video':
        widget.onSide!(Side.video);
      case 'name':
        await _rename();
      case 'star':
        await store.update(c.item.copy(pinned: !c.item.pinned));
      case 'remind':
        await pickReminder(context, c.item);
    }
  }

  Future<void> _rename() async {
    final n = await askText(context, 'Name', initial: c.item.name);
    if (n != null && n.isNotEmpty) {
      await store.update(c.item.copy(name: n));
      _redraw();
    }
  }

  Future<void> _export(List<NotePage> pages) async {
    await c.save();
    if (mounted) await sheet<void>(context, ExportSheet(c, pages));
  }

  Future<void> _search() async {
    final id = await sheet<String>(context, FindSheet(c));
    if (id != null) goTo(id);
  }

  void _pages() => sheet<void>(
    context,
    SizedBox(
      height: MediaQuery.sizeOf(context).height * .8,
      child: PagesSheet(c,
          onOpen: (id) {
            Navigator.pop(context);
            goTo(id);
          },
          onAdd: _addPage,
          onExport: _export),
    ),
  );

  // Tools

  void _tool(String t) {
    _canvas.currentState?.endText();
    switch (t) {
      case 'ruler':
        setState(() => ruler = !ruler);
      case 'image':
        _photo(ImageSource.gallery);
      case 'sticker':
        _sticker();
      case 'eraser' when c.tool == Tool.eraser:
        _hold(t);
      default:
        c.tool = Tool.values.byName(t);
    }
  }

  void _hold(String t) {
    HapticFeedback.selectionClick();
    if (t == 'eraser') {
      sheet<void>(context, EraserSheet(onClearPage: () {
        c.editPage(page.copy(els: [for (final e in page.els) if (!c.usable(e)) e]));
        toast(context, 'Page cleared', action: 'Undo', onAction: c.undo);
      }));
    } else {
      sheet<void>(context, const TraySheet());
    }
  }

  Box _newText(Rect r) => Box(newId(), c.layer, r,
      kind: BoxKind.text,
      font: prefs.text('textFont'),
      size: prefs.number('textSize', 16).toDouble(),
      bold: prefs.flag('textBold'),
      italic: prefs.flag('textItalic'),
      align: prefs.number('textAlign').clamp(0, 2),
      color: prefs.number('textColor', isDark(page) ? 0xFFF2F5F5 : 0xFF1B1F3B));

  void _style(Box Function(Box) f, void Function() remember) {
    remember();
    canvas.restyle(f);
  }

  Widget? _options() {
    final cs = Theme.of(context).colorScheme;
    Widget strip(List<Widget> l) => Material(
      color: cs.surface,
      elevation: 3,
      shadowColor: Colors.black38,
      borderRadius: BorderRadius.circular(18),
      child: SingleChildScrollView(
          scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 6), child: Row(mainAxisSize: MainAxisSize.min, children: l)),
    );
    Widget toggle(String name, IconData icon, bool on, VoidCallback f) =>
        IconButton(tooltip: name, isSelected: on, onPressed: f, icon: Icon(icon), color: on ? cs.primary : null);
    if (_words != null) {
      return strip([
        for (final (v, n, i) in const [
          ('mark', 'Highlight', Icons.border_color_rounded), ('line', 'Underline', Icons.format_underlined_rounded), //
          ('copy', 'Copy', Icons.copy_rounded), ('translate', 'Translate', Icons.translate_rounded),
          ('define', 'Look up', Icons.menu_book_rounded), ('card', 'Flashcard', Icons.style_rounded), ('ask', 'Ask AI', Icons.auto_awesome_rounded),
        ])
          TextButton.icon(onPressed: () => _wordAct(v), icon: Icon(i, size: 19), label: Text(n)),
      ]);
    }
    if (c.tool == Tool.text || _typing != null) {
      final b = _typing ?? _newText(Rect.zero);
      return strip([
        PopupMenuButton<String>(
          tooltip: 'Font',
          onSelected: (f) => _style((b) => b.copy(font: f), () => prefs.setText('textFont', f)),
          itemBuilder: (_) => [for (final f in noteFonts.entries) PopupMenuItem(value: f.key, child: Text(f.value, style: TextStyle(fontFamily: f.key)))],
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
            child: Row(children: [Text(noteFonts[b.font] ?? 'Clean', style: TextStyle(fontFamily: b.font.isEmpty ? null : b.font)), const Icon(Icons.arrow_drop_down_rounded)]),
          ),
        ),
        for (final (d, n, i) in const [(-2, 'Smaller', Icons.text_decrease_rounded), (2, 'Larger', Icons.text_increase_rounded)])
          IconButton(
              tooltip: n,
              icon: Icon(i),
              onPressed: () {
                final s = (b.size + d).clamp(8, 96).toDouble();
                _style((b) => b.copy(size: s), () => prefs.setNumber('textSize', s.round()));
              }),
        toggle('Bold', Icons.format_bold_rounded, b.bold, () => _style((x) => x.copy(bold: !b.bold), () => prefs.setFlag('textBold', !b.bold))),
        toggle('Italic', Icons.format_italic_rounded, b.italic, () => _style((x) => x.copy(italic: !b.italic), () => prefs.setFlag('textItalic', !b.italic))),
        IconButton(
            tooltip: 'Align',
            icon: Icon(const [Icons.format_align_left_rounded, Icons.format_align_center_rounded, Icons.format_align_right_rounded][b.align]),
            onPressed: () => _style((x) => x.copy(align: (b.align + 1) % 3), () => prefs.setNumber('textAlign', (b.align + 1) % 3))),
        for (final k in palettes.values.first.take(6))
          ColorDot(k, size: 24, on: b.color == k, onTap: () => _style((x) => x.copy(color: k), () => prefs.setNumber('textColor', k))),
        if (_typing != null) ...[
          toggle('Marked background', Icons.format_color_fill_rounded, b.fill != null,
              () => canvas.restyle((x) => b.fill == null ? x.copy(fill: 0xFFFFEDB8) : x.copy(noFill: true))),
          TextButton(onPressed: canvas.endText, child: const Text('Done')),
        ],
      ]);
    }
    if (c.tool == Tool.shape) {
      return strip([
        for (final (s, n, i) in const [
          (ShapeMode.auto, 'Draw freely, it becomes neat', Icons.auto_fix_high_rounded), (ShapeMode.line, 'Line', Icons.horizontal_rule_rounded), //
          (ShapeMode.arrow, 'Arrow', Icons.arrow_right_alt_rounded), (ShapeMode.box, 'Rectangle', Icons.crop_square_rounded),
          (ShapeMode.ellipse, 'Ellipse', Icons.circle_outlined), (ShapeMode.triangle, 'Triangle', Icons.change_history_rounded),
        ])
          toggle(n, i, shape == s, () => setState(() => shape = s)),
        toggle('Fill', Icons.format_color_fill_rounded, prefs.flag('fillShapes'), () => prefs.setFlag('fillShapes', !prefs.flag('fillShapes'))),
        for (final k in palettes.values.first.take(5))
          ColorDot(k, size: 24, on: _pen.color == k, onTap: () => prefs.setPens([...prefs.pens]..[_penIndex] = _pen.copy(color: k))),
      ]);
    }
    if (c.tool == Tool.tape) {
      return strip([
        const SizedBox(width: 6),
        for (final k in tapeColors) ColorDot(k, size: 24, on: tape == k, onTap: () => setState(() => tape = k)),
        TextButton(
            onPressed: () {
              final ids = {for (final e in page.els) if (e is Box && e.kind == BoxKind.tape) e.id};
              ids.every(c.open.contains) ? c.open.removeAll(ids) : c.open.addAll(ids);
              c.touch();
            },
            child: const Text('Lift or cover all')),
        TextButton(
            onPressed: () async {
              final n = await cardsFromTapes(c, page);
              if (mounted) toast(context, n == 0 ? 'Put tape over the answers first.' : '$n cards added to "${c.item.name}"');
            },
            child: const Text('Make cards')),
      ]);
    }
    return null;
  }

  int get _penIndex => pen.clamp(0, prefs.pens.length - 1);
  PenPreset get _pen => prefs.pens[_penIndex];

  @override
  Widget build(BuildContext context) {
    if (_broken) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('This note could not be opened. An older version may still be fine.', textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton(onPressed: _rescue, child: const Text('Open the last good version')),
            TextButton(onPressed: widget.onBack, child: const Text('Back')),
          ]),
        ),
      );
    }
    if (_c == null) return const Center(child: CircularProgressIndicator());
    final cs = Theme.of(context).colorScheme;
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 600, options = clean ? null : _options();
      final hasPdf = c.doc.pages.any((p) => p.bgFile != null && Assets.isPdf(p.bgFile!));
      Widget top(String name, IconData icon, VoidCallback? f, {bool on = false}) =>
          IconButton(tooltip: name, onPressed: f, icon: Icon(icon, size: 23), color: on ? cs.error : null, visualDensity: VisualDensity.compact);
      return Stack(children: [
        Positioned.fill(
          child: CanvasView(
            key: _canvas,
            c: c,
            prefs: prefs,
            pen: _pen,
            shape: shape,
            tapeColor: tape,
            newText: _newText,
            onLink: _link,
            onLinkArea: _linkArea,
            onWords: (w) => setState(() => _words = w),
            onInkTap: _inkTap,
            onEditing: (b) => setState(() => _typing = b),
            ruler: ruler,
            zoomLocked: zoomLocked,
            topInset: clean ? 0 : 60 + (_playing ? 60 : 0) + (recorder.active && _recordsHere ? 60 : 0),
          ),
        ),
        ?_selectionMenu(box.maxWidth, box.maxHeight),
        if (clean)
          Positioned(
            right: 12,
            top: 12,
            child: IconButton.filledTonal(tooltip: 'Show tools', onPressed: () => setState(() => clean = false), icon: const Icon(Icons.fullscreen_exit_rounded)),
          )
        else ...[
          Positioned(
            left: 8,
            right: 8,
            top: 6,
            child: Column(children: [
              Material(
                color: cs.surface,
                elevation: 3,
                shadowColor: Colors.black38,
                borderRadius: BorderRadius.circular(18),
                child: SizedBox(
                  height: 50,
                  child: Row(children: [
                    const SizedBox(width: 4),
                    if (widget.onBack != null) top('Back', Icons.arrow_back_rounded, widget.onBack),
                    Expanded(
                      child: Press(
                        onTap: _pages,
                        label: '${c.item.name}, page ${c.pageIndex + 1} of ${c.doc.pages.length}. Show pages',
                        child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(c.item.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                          if (!page.infinite)
                            Text('Page ${c.pageIndex + 1} of ${c.doc.pages.length}',
                                maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                        ]),
                      ),
                    ),
                    top('Undo', Icons.undo_rounded, c.canUndo ? c.undo : null),
                    top('Redo', Icons.redo_rounded, c.canRedo ? c.redo : null),
                    if (wide) ...[
                      top('Find in this note', Icons.search_rounded, _search),
                      top('Record', Icons.mic_rounded, toggleRecording, on: recorder.active && _recordsHere),
                    ],
                    top('Ask AI', Icons.auto_awesome_rounded, () => ask('', '')),
                    top('Insert', Icons.add_circle_outline_rounded, _insert),
                    top('More', Icons.more_vert_rounded, _more),
                    const SizedBox(width: 2),
                  ]),
                ),
              ),
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: ListenableBuilder(
                  listenable: recorder,
                  builder: (context, _) =>
                      recorder.active && _recordsHere ? RecordBar(onStop: stopRecording, onLanguage: _speechLanguage) : const SizedBox.shrink(),
                ),
              ),
              ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: PlayerBar(player, onText: _clips)),
              const Padding(padding: EdgeInsets.only(top: 6), child: TimerPill()),
            ]),
          ),
          Positioned(
            left: 8,
            right: 8,
            bottom: 8,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              ?options,
              const SizedBox(height: 8),
              // While typing, the keyboard needs the room.
              if (_typing == null)
                ToolTray(
                  c: c,
                  pen: _penIndex,
                  ruler: ruler,
                  hasPdf: hasPdf,
                  onPen: (i) {
                    _canvas.currentState?.endText();
                    pen = i;
                    c.tool = Tool.pen;
                    prefs.useColor(prefs.pens[i].color);
                  },
                  onPenMenu: (i) {
                    pen = i;
                    c.tool = Tool.pen;
                    sheet<void>(context, PenSheet(index: i));
                  },
                  onTool: _tool,
                  onHold: _hold,
                ),
            ]),
          ),
        ],
      ]);
    });
  }

  Future<void> _rescue() async {
    for (final v in await store.versions(widget.id)) {
      try {
        final doc = await store.openVersion(widget.id, v);
        await store.save(widget.id, doc);
        if (!mounted) return;
        setState(() => _broken = false);
        return await _load();
      } on Object {
        continue;
      }
    }
    if (mounted) toast(context, 'No older version could be opened.');
  }
}

/// Appears from slightly smaller, never from nothing.
class _Pop extends StatelessWidget {
  const _Pop({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 150),
    curve: easeOut,
    builder: (context, t, child) => Opacity(opacity: t, child: Transform.scale(scale: .95 + .05 * t, child: child)),
    child: child,
  );
}
