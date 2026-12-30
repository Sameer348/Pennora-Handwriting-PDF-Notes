import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import '../core/ink.dart';
import '../core/model.dart';
import '../core/paint.dart';
import '../core/store.dart';

enum Tool { hand, pen, eraser, lasso, shape, text, tape, laser, link, words }

/// A saved pen: what the pen bar holds.
class PenPreset {
  const PenPreset(this.kind, this.color, this.width, [this.line = LineStyle.solid]);
  final PenKind kind;
  final int color;
  final double width;
  final LineStyle line;
  PenPreset copy({PenKind? kind, int? color, double? width, LineStyle? line}) =>
      PenPreset(kind ?? this.kind, color ?? this.color, width ?? this.width, line ?? this.line);
  List<num> toJson() => [kind.index, color, width, line.index];
  static PenPreset? fromJson(Object? r) => r is List && r.length == 4 && r.every((e) => e is num)
      ? PenPreset(
          PenKind.values[(r[0] as num).toInt().clamp(0, PenKind.values.length - 1)],
          (r[1] as num).toInt(),
          (r[2] as num).toDouble().clamp(.3, 60),
          LineStyle.values[(r[3] as num).toInt().clamp(0, 2)])
      : null;
}

const defaultPens = [
  PenPreset(PenKind.pen, 0xFF1B1F3B, 2.2),
  PenPreset(PenKind.ballpoint, 0xFF1F5FBF, 1.6),
  PenPreset(PenKind.technical, 0xFFD8342B, 1.4),
  PenPreset(PenKind.pencil, 0xFF4A4F57, 1.8),
  PenPreset(PenKind.highlighter, 0xFFFFE14D, 14),
];

/// Everything the editor knows about one open note.
class NoteController extends ChangeNotifier {
  NoteController(this.store, this.id, this._doc) : assets = Assets((n) => store.file(id, n)) {
    layer = _doc.layers.last.id;
    pageId = _doc.pages.first.id;
  }

  final Store store;
  final String id;
  final Assets assets;

  NoteDoc _doc;
  NoteDoc get doc => _doc;
  Item get item => store[id]!;

  final _undo = <NoteDoc>[], _redo = <NoteDoc>[];
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  Tool _tool = Tool.pen;
  Tool get tool => _tool;
  set tool(Tool t) {
    if (t != Tool.eraser && t != Tool.lasso) lastTool = t;
    _tool = t;
    clearSelection();
  }

  Tool lastTool = Tool.pen;
  late int layer;

  /// The page in the middle of the screen.
  late String pageId;
  NotePage get page => _doc.pages.firstWhere((p) => p.id == pageId, orElse: () => _doc.pages.first);
  int get pageIndex => math.max(0, _doc.pages.indexWhere((p) => p.id == pageId));

  Set<String> selection = {};
  String? selectionPage;

  /// Tapes lifted for now.
  final Set<String> open = {};

  /// Milliseconds into the running recording, or -1.
  int Function() recordingAt = () => -1;

  /// While a recording plays, ink written later than this is faded.
  int? playhead;

  /// Called when saving by itself did not work. The changes stay here and are tried again.
  void Function()? onSaveFailed;
  Timer? _saver;
  bool _dirty = false;

  void edit(NoteDoc next, {bool undoable = true}) {
    if (identical(next, _doc)) return;
    if (undoable) {
      _undo.add(_doc);
      if (_undo.length > 200) _undo.removeAt(0);
      _redo.clear();
    }
    _doc = next;
    _dirty = true;
    _saver?.cancel();
    _saver = Timer(const Duration(seconds: 2), () => save().catchError((Object _) => onSaveFailed?.call()));
    notifyListeners();
  }

  void editPage(NotePage p, {bool undoable = true}) => edit(_doc.withPage(p), undoable: undoable);

  void undo() => _step(_undo, _redo);
  void redo() => _step(_redo, _undo);
  void _step(List<NoteDoc> from, List<NoteDoc> to) {
    if (from.isEmpty) return;
    // Recordings are not part of undo: a clip must never vanish because a pen stroke was taken back.
    to.add(_doc);
    final clips = _doc.clips;
    selection = {};
    final next = from.removeLast().copy(clips: clips);
    if (!next.layers.any((l) => l.id == layer)) layer = next.layers.last.id;
    if (!next.pages.any((p) => p.id == pageId)) pageId = next.pages[math.min(pageIndex, next.pages.length - 1)].id;
    edit(next, undoable: false);
  }

  Future<void> save() async {
    _saver?.cancel();
    if (!_dirty) return;
    _dirty = false;
    try {
      await store.save(id, _doc);
    } on Object {
      _dirty = true;
      rethrow;
    }
  }

  // Elements

  bool usable(El e) => _doc.layers.any((l) => l.id == e.layer && l.visible && !l.locked);
  bool get layerLocked => !_doc.layers.any((l) => l.id == layer && l.visible && !l.locked);

  NotePage _pageOf(String id) => _doc.pages.firstWhere((p) => p.id == id);

  void add(String page, Iterable<El> els) {
    final p = _pageOf(page);
    editPage(p.copy(els: [...p.els, ...els]));
  }

  void replace(String page, Map<String, List<El>> by, {bool undoable = true}) {
    if (by.isEmpty) return;
    final p = _pageOf(page);
    editPage(p.copy(els: [for (final e in p.els) ...by[e.id] ?? [e]]), undoable: undoable);
  }

  List<El> get selected {
    final p = _doc.pages.where((p) => p.id == selectionPage).firstOrNull;
    return p == null ? const [] : [for (final e in p.els) if (selection.contains(e.id)) e];
  }

  Rect? get selectionBounds {
    final s = selected;
    if (s.isEmpty) return null;
    return s.skip(1).fold(s.first.bounds, (r, e) => r!.expandToInclude(e.bounds));
  }

  void select(String page, Set<String> ids) {
    selectionPage = page;
    selection = ids;
    notifyListeners();
  }

  /// Something outside the note changed, such as the page on screen.
  void touch() => notifyListeners();

  void clearSelection() {
    selection = {};
    notifyListeners();
  }

  void mapSelected(El Function(El) f, {bool undoable = true}) =>
      replace(selectionPage!, {for (final e in selected) e.id: [f(e)]}, undoable: undoable);

  void deleteSelected() {
    final p = selectionPage;
    if (p == null) return;
    final gone = {for (final e in selected) e.id: <El>[]};
    selection = {};
    replace(p, gone);
  }

  void duplicateSelected() {
    final p = selectionPage!;
    final copies = [
      for (final e in selected) e.transform(Offset.zero, 1, 1, 0, const Offset(18, 18)).withId(newId()),
    ];
    add(p, copies);
    select(p, {for (final e in copies) e.id});
  }

  static List<El> clipboard = [];
  static String clipboardNote = '';

  void copySelected() {
    clipboard = selected;
    clipboardNote = id;
  }

  Future<void> paste(Offset at) async {
    if (clipboard.isEmpty) return;
    final page = pageId;
    final box = clipboard.skip(1).fold(clipboard.first.bounds, (r, e) => r.expandToInclude(e.bounds));
    final els = <El>[];
    for (final e in clipboard) {
      var n = e.transform(Offset.zero, 1, 1, 0, at - box.center).withId(newId()).withLayer(layer);
      if (n is Box && n.kind == BoxKind.image && clipboardNote != id) {
        final f = store.file(clipboardNote, n.data);
        if (!f.existsSync()) continue;
        n = n.copy(data: await store.addFile(id, f, n.data.split('.').last));
      }
      els.add(n);
    }
    add(page, els);
    tool = Tool.lasso;
    select(page, {for (final e in els) e.id});
  }

  /// Sends the selection to the front or back of its layer.
  void restack(bool front) {
    final p = _pageOf(selectionPage!), s = selected;
    final rest = [for (final e in p.els) if (!selection.contains(e.id)) e];
    editPage(p.copy(els: front ? [...rest, ...s] : [...s, ...rest]));
  }

  // Pages

  NotePage blankLike(NotePage p) =>
      NotePage(newId(), p.size, paper: p.paper.startsWith('p-') || p.bgFile != null ? 'lined' : p.paper, paperColor: p.paperColor);

  void insertPages(int at, List<NotePage> pages) {
    edit(_doc.copy(pages: [..._doc.pages.take(at), ...pages, ..._doc.pages.skip(at)]));
    pageId = pages.first.id;
    notifyListeners();
  }

  void deletePages(Set<String> ids) {
    final left = [for (final p in _doc.pages) if (!ids.contains(p.id)) p];
    edit(_doc.copy(pages: left.isEmpty ? [blankLike(_doc.pages.first)] : left));
    if (!_doc.pages.any((p) => p.id == pageId)) pageId = _doc.pages.first.id;
    notifyListeners();
  }

  void duplicatePage(NotePage p) => insertPages(_doc.pages.indexOf(p) + 1, [
    p.copy(id: newId(), els: [for (final e in p.els) e.withId(newId())]),
  ]);

  void movePage(int from, int to) {
    final l = [..._doc.pages];
    l.insert(to, l.removeAt(from));
    edit(_doc.copy(pages: l));
  }

  // Layers

  void setLayers(List<Layer> l) {
    if (!l.any((x) => x.id == layer)) layer = l.last.id;
    edit(_doc.copy(layers: l));
  }

  void deleteLayer(int id) {
    if (_doc.layers.length < 2) return;
    final l = [for (final x in _doc.layers) if (x.id != id) x];
    if (layer == id) layer = l.last.id;
    edit(NoteDoc([
      for (final p in _doc.pages)
        p.els.any((e) => e.layer == id) ? p.copy(els: [for (final e in p.els) if (e.layer != id) e]) : p,
    ], layers: l, clips: _doc.clips));
  }

  void mergeDown(int id) {
    final i = _doc.layers.indexWhere((l) => l.id == id);
    if (i < 1) return;
    final to = _doc.layers[i - 1].id;
    if (layer == id) layer = to;
    edit(NoteDoc([
      for (final p in _doc.pages)
        p.els.any((e) => e.layer == id)
            ? p.copy(els: [
                for (final e in p.els) if (e.layer != id) e,
                for (final e in p.els) if (e.layer == id) e.withLayer(to),
              ])
            : p,
    ], layers: [for (final l in _doc.layers) if (l.id != id) l], clips: _doc.clips));
  }

  // Clips change outside undo.
  void setClips(List<Clip> clips) => edit(_doc.copy(clips: clips), undoable: false);

  Future<String> addImage(Uint8List bytes, String ext) => store.addBytes(id, bytes, ext);

  @override
  void dispose() {
    _saver?.cancel();
    assets.dispose();
    super.dispose();
  }
}

/// Turns raw pen samples into a finished stroke.
Stroke finishStroke(List<double> pts, PenPreset pen, int layer, int at, double scale) => Stroke(
  newId(), layer, simplify(pts, .22 / scale), //
  kind: pen.kind, color: pen.color, width: pen.width, line: pen.line, at: at,
);
