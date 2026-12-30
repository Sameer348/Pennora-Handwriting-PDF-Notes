import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:pdfrx/pdfrx.dart';

import '../core/ink.dart';
import '../core/model.dart';
import '../core/paint.dart';
import '../core/paper.dart';
import '../core/prefs.dart';
import 'controller.dart';

/// What the shape tool draws.
enum ShapeMode { auto, line, arrow, box, ellipse, triangle }

/// The page area: shows the pages, handles pan and zoom, and turns touches into ink.
class CanvasView extends StatefulWidget {
  const CanvasView({
    super.key,
    required this.c,
    required this.prefs,
    required this.pen,
    required this.shape,
    required this.tapeColor,
    required this.newText,
    required this.onLink,
    required this.onLinkArea,
    required this.onWords,
    required this.onInkTap,
    required this.onEditing,
    this.ruler = false,
    this.zoomLocked = false,
    this.topInset = 0,
  });
  final NoteController c;
  final Prefs prefs;
  final PenPreset pen;
  final ShapeMode shape;
  final int tapeColor;

  /// Style for a new text box.
  final Box Function(Rect rect) newText;
  final void Function(String target) onLink;
  final void Function(String page, Rect area) onLinkArea;

  /// Words picked from a PDF page: the text and where it sits on the page. Null when cleared.
  final void Function(({String page, String text, List<Rect> rects})?) onWords;
  final void Function(Stroke) onInkTap;
  final void Function(Box?) onEditing;
  final bool ruler, zoomLocked;
  final double topInset;

  @override
  State<CanvasView> createState() => CanvasViewState();
}

class _Bump extends ChangeNotifier {
  void now() => notifyListeners();
}

enum _Do { none, pan, draw, erase, lasso, move, scale, turn, shape, tape, laser, area, words, ruler, rulerTurn }

class CanvasViewState extends State<CanvasView> with SingleTickerProviderStateMixin {
  NoteController get c => widget.c;

  double scale = 1;
  Offset offset = Offset.zero;
  Size _size = Size.zero;
  bool _ready = false;

  final _view = _Bump(), _over = _Bump();
  late final AnimationController _fling = AnimationController.unbounded(vsync: this);
  static const gap = 14.0, _pull = 86.0;

  // Page layout in document points.
  List<Rect> _rects = const [];
  List<NotePage>? _laidOut;
  bool _laidTwo = false;
  Rect _all = Rect.zero;

  bool get infinite => c.doc.pages.first.infinite;

  void _layout() {
    final pages = c.doc.pages, two = widget.prefs.twoUp && !infinite;
    if (identical(pages, _laidOut) && two == _laidTwo) return;
    _laidOut = pages;
    _laidTwo = two;
    final widest = pages.fold(0.0, (w, p) => math.max(w, p.size.width));
    final out = <Rect>[];
    var y = 0.0;
    if (two) {
      for (var i = 0; i < pages.length; i += 2) {
        final a = pages[i].size, b = i + 1 < pages.length ? pages[i + 1].size : null;
        out.add(Rect.fromLTWH(widest - a.width, y, a.width, a.height));
        if (b != null) out.add(Rect.fromLTWH(widest + gap / 2, y, b.width, b.height));
        y += math.max(a.height, b?.height ?? 0) + gap;
      }
    } else {
      for (final p in pages) {
        out.add(Rect.fromLTWH((widest - p.size.width) / 2, y, p.size.width, p.size.height));
        y += p.size.height + gap;
      }
    }
    _rects = out;
    _all = out.fold(out.first, (r, e) => r.expandToInclude(e));
  }

  @override
  void initState() {
    super.initState();
    c.addListener(_changed);
    _fling.addListener(_flingTick);
    HardwareKeyboard.instance.addHandler(_key);
  }

  @override
  void didUpdateWidget(CanvasView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A bar that opens at the top pushes the page down instead of covering it.
    if (_ready && !infinite && oldWidget.topInset != widget.topInset) {
      offset = _clamp(offset.dy >= oldWidget.topInset + 7 ? Offset(offset.dx, widget.topInset + 8) : offset);
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_key);
    for (final k in _caches[this]?.values ?? const <_Cached>[]) {
      k.dispose();
    }
    _caches[this] = null;
    c.removeListener(_changed);
    _fling.dispose();
    _hold?.cancel();
    _laserTimer?.cancel();
    _text.dispose();
    _focus.dispose();
    _view.dispose();
    _over.dispose();
    super.dispose();
  }

  bool _key(KeyEvent e) {
    if (e is! KeyDownEvent || _editing != null || !(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    final k = HardwareKeyboard.instance, cmd = k.isControlPressed || k.isMetaPressed;
    if (cmd && e.logicalKey == LogicalKeyboardKey.keyZ) {
      k.isShiftPressed ? c.redo() : c.undo();
      return true;
    }
    if (c.selection.isEmpty) return false;
    if (e.logicalKey == LogicalKeyboardKey.delete || e.logicalKey == LogicalKeyboardKey.backspace) {
      c.deleteSelected();
      return true;
    }
    if (cmd && e.logicalKey == LogicalKeyboardKey.keyC) {
      c.copySelected();
      return true;
    }
    return false;
  }

  void _changed() {
    if (!mounted) return;
    if (c.tool != Tool.words && _words != null) _clearWords();
    final e = _editing;
    if (e != null && !c.doc.pages.any((p) => p.id == e.page)) _editing = null;
    if (_ready) {
      _layout();
      offset = _clamp(offset);
    }
    setState(() {});
  }

  // View

  Offset toDoc(Offset screen) => (screen - offset) / scale;
  Offset toScreen(Offset doc) => doc * scale + offset;
  double get _minScale => infinite ? .1 : math.min(.4, _fitScale * .6);

  double get _fitScale => math.min((_size.width - 16) / math.max(_all.width, 1), 3);

  Offset _clamp(Offset o) {
    if (infinite) return o;
    final w = _all.width * scale, h = _all.height * scale;
    final top = widget.topInset + 8, bottom = _size.height - 110;
    final x = w <= _size.width
        ? (_size.width - w) / 2 - _all.left * scale
        : o.dx.clamp(_size.width - w - 8 - _all.left * scale, 8 - _all.left * scale);
    final y = h <= bottom - top ? top : o.dy.clamp(bottom - h, top);
    return Offset(x, y);
  }

  void _setView(double s, Offset o, {bool free = false}) {
    scale = s.clamp(_minScale, 10);
    offset = free ? o : _clamp(o);
    final mid = toDoc(Offset(_size.width / 2, _size.height * .42));
    var best = 0, far = double.infinity;
    for (var i = 0; i < _rects.length; i++) {
      final r = _rects[i];
      final d = (Offset(mid.dx.clamp(r.left, r.right), mid.dy.clamp(r.top, r.bottom)) - mid).distance;
      if (d < far) {
        far = d;
        best = i;
      }
    }
    final id = c.doc.pages[best].id;
    if (id != c.pageId) {
      c.pageId = id;
      // Only the page number changes; tell listeners after this frame.
      scheduleMicrotask(() {
        if (mounted) c.touch();
      });
    }
    _view.now();
    _over.now();
  }

  void fitWidth() {
    _fling.stop();
    if (infinite) {
      final r = c.page.els.isEmpty ? const Rect.fromLTWH(-300, -300, 600, 600) : c.page.content;
      final s = math.min(_size.width / r.width, (_size.height - 160) / r.height).clamp(.1, 1.5);
      scale = s;
      offset = Offset(_size.width / 2, _size.height / 2) - r.center * s;
      _setView(scale, offset);
    } else {
      final y = toDoc(Offset(0, _size.height / 2)).dy, s = _fitScale;
      _setView(s, Offset(0, _size.height / 2 - y * s));
    }
  }

  void zoomTo(double s) {
    _fling.stop();
    final mid = Offset(_size.width / 2, _size.height / 2), d = toDoc(mid);
    _setView(s, mid - d * s);
  }

  void goTo(String page) {
    _fling.stop();
    _layout();
    final i = c.doc.pages.indexWhere((p) => p.id == page);
    if (i < 0) return;
    c.pageId = page;
    _setView(scale, Offset(offset.dx, widget.topInset + 8 - _rects[i].top * scale));
    if (c.pageId != page) c.pageId = page;
    c.clearSelection();
  }

  /// Middle of the screen on the current page.
  Offset get centerOnPage {
    final i = c.pageIndex, r = _rects[i], p = toDoc(_size.center(Offset.zero)) - r.topLeft;
    return infinite ? p : Offset(p.dx.clamp(40, r.width - 40), p.dy.clamp(40, r.height - 40));
  }

  // Pointers

  final _ptrs = <int, Offset>{};
  _Do _do = _Do.none;
  int _owner = -1;
  int _page = 0;
  bool _penDown = false;
  final _live = <double>[];
  PenPreset? _livePen;
  Offset _downAt = Offset.zero, _lastRaw = Offset.zero;
  int _downTime = 0, _lastTime = 0;
  double _press = .5, _moved = 0;
  int _maxPtrs = 0;
  double _pinch = 1;
  Offset _pinchMid = Offset.zero;
  VelocityTracker? _speed;
  Timer? _hold;
  (ShapeKind, List<Offset>)? _snapped;
  bool _firstEdit = true;
  List<El> _base = const [];
  Rect _baseBox = Rect.zero;
  final _laser = <(Offset, int)>[];
  Timer? _laserTimer;
  int _tapTime = 0;
  Offset _tapAt = Offset.zero;

  Offset _rulerAt = Offset.zero;
  double _rulerAngle = 0;
  static const _rulerHalf = 34.0;

  Offset _local(Offset doc) => doc - _rects[_page].topLeft;
  NotePage get _on => c.doc.pages[_page];

  int? _pageAt(Offset doc) {
    if (infinite) return 0;
    for (var i = 0; i < _rects.length; i++) {
      if (_rects[i].contains(doc)) return i;
    }
    return null;
  }

  void _down(PointerDownEvent e) {
    if (_editing != null) {
      endText();
      return;
    }
    _fling.stop();
    final stylus = e.kind == PointerDeviceKind.stylus || e.kind == PointerDeviceKind.invertedStylus;
    if (stylus && !widget.prefs.flag('sawStylus')) {
      // The first touch of a real pen turns palm rejection on.
      widget.prefs
        ..setFlag('sawStylus', true)
        ..setFlag('stylusOnly', true);
    }
    if (!stylus && _penDown) return; // a resting palm
    _ptrs[e.pointer] = e.localPosition;
    _maxPtrs = math.max(_ptrs.length, _maxPtrs);
    if (_ptrs.length > 1) {
      if (_do != _Do.pan) _cancel();
      _do = _Do.pan;
      _startPinch();
      return;
    }
    _maxPtrs = 1;
    _owner = e.pointer;
    _downAt = _lastRaw = e.localPosition;
    _downTime = _lastTime = e.timeStamp.inMilliseconds;
    _moved = 0;
    _firstEdit = true;
    _snapped = null;
    _speed = VelocityTracker.withKind(e.kind)..addPosition(e.timeStamp, e.localPosition);
    final doc = toDoc(e.localPosition), at = _pageAt(doc);
    _penDown = stylus;

    if (widget.ruler) {
      final r = _rulerLocal(e.localPosition);
      if (r.dy.abs() < _rulerHalf - 8 && !stylus) {
        _do = r.dx.abs() > _size.width * .3 ? _Do.rulerTurn : _Do.ruler;
        return;
      }
    }
    if (at == null || c.tool == Tool.hand || (!stylus && e.kind == PointerDeviceKind.touch && widget.prefs.stylusOnly)) {
      _do = _Do.pan;
      return;
    }
    _page = at;
    final p = _local(doc);
    final eraser = e.kind == PointerDeviceKind.invertedStylus || (stylus && e.buttons & kSecondaryStylusButton != 0);
    if (c.selection.isNotEmpty && c.selectionPage == _on.id) {
      final h = _handle(e.localPosition);
      if (h != _Do.none) {
        _do = h;
        _base = c.selected;
        _baseBox = c.selectionBounds!;
        return;
      }
    }
    if (eraser) return _startErase(p);
    switch (c.tool) {
      case Tool.pen:
        if (c.layerLocked) {
          _do = _Do.pan;
          return;
        }
        _do = _Do.draw;
        _livePen = widget.pen;
        _press = stylus ? _pressure(e) : .45;
        _live
          ..clear()
          ..addAll([..._onRuler(p), _press]);
        _armHold();
      case Tool.eraser:
        _startErase(p);
      case Tool.lasso:
        _do = _Do.lasso;
        _live
          ..clear()
          ..addAll([p.dx, p.dy]);
      case Tool.shape || Tool.tape || Tool.link:
        _do = c.layerLocked
            ? _Do.pan
            : const {Tool.shape: _Do.shape, Tool.tape: _Do.tape, Tool.link: _Do.area}[c.tool]!;
        _live
          ..clear()
          ..addAll([p.dx, p.dy]);
      case Tool.laser:
        _do = _Do.laser;
        _laserTimer ??= Timer.periodic(const Duration(milliseconds: 32), (_) {
          final t = DateTime.now().millisecondsSinceEpoch;
          _laser.removeWhere((l) => t - l.$2 > 1100);
          if (_laser.isEmpty && _do != _Do.laser) {
            _laserTimer?.cancel();
            _laserTimer = null;
          }
          _over.now();
        });
        _laser.add((doc, DateTime.now().millisecondsSinceEpoch));
      case Tool.words:
        _do = _Do.words;
        unawaited(_startWords(p));
      case Tool.text:
        _do = _Do.none;
      case Tool.hand:
        _do = _Do.pan;
    }
    _over.now();
  }

  double _pressure(PointerEvent e) {
    final range = e.pressureMax - e.pressureMin;
    return range <= 0 ? .5 : ((e.pressure - e.pressureMin) / range).clamp(.05, 1);
  }

  void _startErase(Offset p) {
    _do = _Do.erase;
    _eraseAt = p;
    _erase(p);
    _over.now();
  }

  void _armHold() {
    _hold?.cancel();
    if (!widget.prefs.holdShapes || _livePen!.kind == PenKind.highlighter) return;
    _hold = Timer(const Duration(milliseconds: 550), () {
      if (_do != _Do.draw || _live.length < 18) return;
      final s = recognise([for (var i = 0; i < _live.length; i += 3) Offset(_live[i], _live[i + 1])]);
      if (s == null) return;
      HapticFeedback.selectionClick();
      _snapped = s;
      _over.now();
    });
  }

  void _move(PointerMoveEvent e) {
    if (!_ptrs.containsKey(e.pointer)) return;
    final before = _ptrs[e.pointer]!;
    _ptrs[e.pointer] = e.localPosition;
    _moved += e.localDelta.distance;
    if (_ptrs.length > 1 || (_do == _Do.pan && _maxPtrs > 1)) {
      if (_ptrs.length > 1) _pinchMove();
      return;
    }
    if (e.pointer != _owner) return;
    _speed?.addPosition(e.timeStamp, e.localPosition);
    if (_do == _Do.pan) {
      _setView(scale, _drag(offset, e.localPosition - before), free: true);
      return;
    }
    if (_do == _Do.none) return;
    if (_do == _Do.ruler) {
      _rulerAt += e.localPosition - before;
      return _over.now();
    }
    if (_do == _Do.rulerTurn) {
      final a = (before - _rulerAt).direction, b = (e.localPosition - _rulerAt).direction;
      _rulerAngle += b - a;
      return _over.now();
    }
    final doc = toDoc(e.localPosition), p = _local(doc);
    switch (_do) {
      case _Do.draw:
        if (_snapped != null) {
          if ((e.localPosition - _lastRaw).distance < 10) return;
          // Moving on after the snap keeps the shape and stretches it from its first corner.
          final (k, pts) = _snapped!;
          final last = k == ShapeKind.line || k == ShapeKind.arrow;
          if (last) _snapped = (k, [pts.first, p]);
          return _over.now();
        }
        final stylus = e.kind == PointerDeviceKind.stylus;
        final dt = math.max(1, e.timeStamp.inMilliseconds - _lastTime);
        final v = (e.localPosition - _lastRaw).distance / dt;
        final want = stylus ? _pressure(e) : (.72 - v * .22).clamp(.18, .72);
        _press += (want - _press) * (stylus ? .6 : .25);
        if ((e.localPosition - _lastRaw).distance > 3) _armHold();
        _lastRaw = e.localPosition;
        _lastTime = e.timeStamp.inMilliseconds;
        final prev = Offset(_live[_live.length - 3], _live[_live.length - 2]);
        // A little lag smooths out shaky input.
        final q = prev + (p - prev) * (stylus ? .78 : .6);
        if (_livePen!.kind == PenKind.highlighter && widget.prefs.straightMarker) {
          _live
            ..removeRange(3, _live.length)
            ..addAll([p.dx, (p.dy - _live[1]).abs() < 14 / scale ? _live[1] : p.dy, .5]);
        } else {
          _live.addAll([..._onRuler(q), _press]);
        }
      case _Do.erase:
        final from = _eraseAt, d = (p - from).distance, r = widget.prefs.eraserSize / scale;
        final steps = math.max(1, (d / math.max(r, 1)).ceil());
        for (var i = 1; i <= steps; i++) {
          _erase(Offset.lerp(from, p, i / steps)!);
        }
        _eraseAt = p;
      case _Do.lasso:
        _live.addAll([p.dx, p.dy]);
      case _Do.shape || _Do.tape || _Do.area:
        _live
          ..removeRange(2, _live.length)
          ..addAll([p.dx, p.dy]);
      case _Do.laser:
        _laser.add((doc, DateTime.now().millisecondsSinceEpoch));
      case _Do.words:
        _dragWords(p);
      case _Do.move:
        _transform((x) => x.transform(Offset.zero, 1, 1, 0, p - _local(toDoc(_downAt))));
      case _Do.scale:
        final a = _baseBox.topLeft, start = _local(toDoc(_downAt)) - a, now = p - a;
        // Pictures and ink keep their proportions; a single text box only changes width.
        if (_base case [final Box b] when b.kind == BoxKind.text && b.angle == 0) {
          final w = math.max(40.0, b.rect.width + p.dx - _local(toDoc(_downAt)).dx);
          _transform((_) => fitText(b.copy(rect: Rect.fromLTWH(b.rect.left, b.rect.top, w, b.rect.height))));
        } else if (_base case [final Shape s] when s.kind != ShapeKind.line) {
          final sx = (now.dx / math.max(start.dx, 1)).clamp(.05, 20.0), sy = (now.dy / math.max(start.dy, 1)).clamp(.05, 20.0);
          _transform((x) => x.transform(a, sx, sy, 0, Offset.zero));
        } else {
          final k = (now.distance / math.max(start.distance, 1)).clamp(.05, 20.0);
          _transform((x) => x.transform(a, k, k, 0, Offset.zero));
        }
      case _Do.turn:
        final m = _baseBox.center;
        var a = (p - m).direction - (_local(toDoc(_downAt)) - m).direction;
        final step = math.pi / 12, near = (a / step).round() * step;
        if ((a - near).abs() < .035) a = near;
        _turned = a;
        _transform((x) => x.transform(m, 1, 1, a, Offset.zero));
      case _Do.pan || _Do.none || _Do.ruler || _Do.rulerTurn:
    }
    _over.now();
  }

  double? _turned;

  void _transform(El Function(El) f) {
    c.replace(c.selectionPage!, {for (final e in _base) e.id: [f(e)]}, undoable: _firstEdit);
    _firstEdit = false;
  }

  Offset _drag(Offset o, Offset by) {
    final free = o + by, held = _clamp(free);
    // Past the edge the page follows with growing resistance.
    return Offset(held.dx + (free.dx - held.dx) * .5, held.dy + (free.dy - held.dy) * (free.dy < held.dy ? .8 : .5));
  }

  bool get _canPull => !infinite && !c.page.paper.startsWith('p-') && _maxPtrs == 1;
  double get _pulled => infinite ? 0 : math.max(0, _clamp(offset).dy - offset.dy);

  void _startPinch() {
    final p = _ptrs.values.toList();
    _pinchMid = p.reduce((a, b) => a + b) / p.length.toDouble();
    _pinch = math.max(1, (p[0] - p[1]).distance);
  }

  void _pinchMove() {
    final p = _ptrs.values.toList();
    final mid = p.reduce((a, b) => a + b) / p.length.toDouble(), d = math.max(1.0, (p[0] - p[1]).distance);
    final doc = toDoc(_pinchMid);
    final s = widget.zoomLocked ? scale : (scale * d / _pinch).clamp(_minScale, 10.0);
    _pinch = d;
    _pinchMid = mid;
    _setView(s, _drag(mid - doc * s, Offset.zero), free: true);
  }

  void _up(PointerEvent e) {
    if (_ptrs.remove(e.pointer) == null) return;
    final cancelled = e is PointerCancelEvent;
    final quick = e.timeStamp.inMilliseconds - _downTime < 280;
    if (_do == _Do.pan) {
      if (_ptrs.length > 1) return _startPinch();
      if (_ptrs.isNotEmpty) return;
      if (_maxPtrs > 1 && quick && _moved < 24 && !cancelled) {
        _maxPtrs == 2 ? c.undo() : c.redo();
        HapticFeedback.lightImpact();
      } else if (_maxPtrs == 1 && quick && _moved < 12 && !cancelled) {
        _tap(e.localPosition);
      } else {
        _release(e);
      }
      _finish();
      return;
    }
    if (e.pointer != _owner) return;
    _penDown = false;
    if (cancelled) return _cancel();
    final p = _live.length < 2 || _rects.isEmpty ? Offset.zero : _local(toDoc(e.localPosition));
    final tap = _moved < 8 && e.timeStamp.inMilliseconds - _downTime < 350;
    final d = _do;
    _hold?.cancel();
    switch (d) {
      case _Do.draw:
        final tape = tap ? _tapeAt(_local(toDoc(_downAt))) : null;
        if (tape != null) {
          _toggleTape(tape);
        } else if (_snapped != null) {
          final (k, pts) = _snapped!;
          c.add(_on.id, [
            Shape(newId(), c.layer, pts, kind: k, color: _livePen!.color, width: _livePen!.width, line: _livePen!.line),
          ]);
        } else {
          c.add(_on.id, [finishStroke(_live, _livePen!, c.layer, c.recordingAt(), scale)]);
          widget.prefs.useColor(_livePen!.color);
        }
      case _Do.lasso:
        if (tap) {
          final hit = _topAt(_local(toDoc(_downAt)));
          hit == null ? c.clearSelection() : c.select(_on.id, {hit.id});
        } else {
          c.select(_on.id, lassoHits([for (var i = 0; i < _live.length; i += 2) Offset(_live[i], _live[i + 1])],
              _on.els.where(c.usable)));
        }
      case _Do.shape when !tap:
        final s = _shapeFrom(Offset(_live[0], _live[1]), p);
        if (s != null) c.add(_on.id, [s]);
      case _Do.tape:
        final hit = tap ? _tapeAt(p) : null;
        if (hit != null) {
          _toggleTape(hit);
        } else if (!tap) {
          c.add(_on.id, [_tapeFrom(Offset(_live[0], _live[1]), p)]);
        }
      case _Do.area when !tap:
        final r = Rect.fromPoints(Offset(_live[0], _live[1]), p);
        if (r.shortestSide > 6) widget.onLinkArea(_on.id, r);
      case _Do.words:
        final w = _words;
        if (tap || w == null || w.text.isEmpty) {
          _clearWords();
        } else {
          widget.onWords((page: w.page, text: w.text, rects: w.rects));
        }
      case _Do.none when tap:
        _textTap(e.localPosition);
      case _Do.move when tap:
        // A tap on selected text opens it for typing.
        if (_base case [final Box b] when b.kind == BoxKind.text) {
          editText(_on.id, b);
        } else {
          c.clearSelection();
        }
      default:
    }
    _finish();
  }

  void _finish() {
    _do = _Do.none;
    _live.clear();
    _snapped = null;
    _turned = null;
    _penDown = false;
    _view.now();
    _over.now();
  }

  void _cancel() {
    _hold?.cancel();
    if (!_firstEdit) c.undo();
    _firstEdit = true;
    _finish();
  }

  void _release(PointerEvent e) {
    if (_canPull && _pulled > _pull) {
      HapticFeedback.mediumImpact();
      final last = c.doc.pages.last;
      c.insertPages(c.doc.pages.length, [c.blankLike(last)]);
      goTo(c.doc.pages.last.id);
      return;
    }
    final v = _maxPtrs == 1 ? _speed?.getVelocity().pixelsPerSecond ?? Offset.zero : Offset.zero;
    _flingFrom = offset;
    _flingTo = _clamp(offset);
    if (_flingTo != offset) {
      // Spring back inside the edges.
      _flingV = Offset.zero;
      _fling.value = 0;
      unawaited(_fling.animateTo(1, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic));
    } else if (v.distance > 120) {
      _flingV = v;
      _fling.value = 0;
      unawaited(_fling.animateWith(FrictionSimulation(.04, 0, v.distance)));
    }
  }

  Offset _flingFrom = Offset.zero, _flingTo = Offset.zero, _flingV = Offset.zero;
  void _flingTick() {
    if (_flingV == Offset.zero) {
      _setView(scale, Offset.lerp(_flingFrom, _flingTo, _fling.value)!, free: true);
    } else {
      final o = _flingFrom + _flingV / _flingV.distance * _fling.value;
      _setView(scale, o);
      if ((_clamp(o) - o).distance > 1 && (_clamp(o) - o).dy != 0) _fling.stop();
    }
  }

  void _signal(PointerSignalEvent e) {
    if (e is! PointerScrollEvent) return;
    if (HardwareKeyboard.instance.isControlPressed && !widget.zoomLocked) {
      final d = toDoc(e.localPosition), s = (scale * math.exp(-e.scrollDelta.dy / 400)).clamp(_minScale, 10.0);
      _setView(s, e.localPosition - d * s);
    } else {
      _setView(scale, offset - e.scrollDelta);
    }
  }

  // Taps

  El? _topAt(Offset p) {
    for (final e in ordered(_on, c.doc.layers).reversed) {
      if (c.usable(e) && e.hit(p, 8 / scale)) return e;
    }
    return null;
  }

  Box? _tapeAt(Offset p) => ordered(_on, c.doc.layers)
      .whereType<Box>()
      .where((b) => b.kind == BoxKind.tape && b.hit(p, 2))
      .lastOrNull;

  void _toggleTape(Box t) {
    HapticFeedback.selectionClick();
    c.open.contains(t.id) ? c.open.remove(t.id) : c.open.add(t.id);
    c.clearSelection();
  }

  void _tap(Offset at) {
    final i = _pageAt(toDoc(at));
    final now = DateTime.now().millisecondsSinceEpoch;
    final twice = now - _tapTime < 320 && (at - _tapAt).distance < 40;
    _tapTime = twice ? 0 : now;
    _tapAt = at;
    if (i == null) return;
    _page = i;
    final p = _local(toDoc(at));
    final tape = _tapeAt(p);
    if (tape != null) return _toggleTape(tape);
    for (final e in ordered(_on, c.doc.layers).reversed) {
      if (e is Box && e.link != null && e.hit(p, 4)) return widget.onLink(e.link!);
    }
    for (final (r, to) in paperLinks(_on)) {
      if (r.contains(p)) return widget.onLink('paper:$to');
    }
    if (twice && !widget.zoomLocked) {
      if (scale > _fitScale * 1.4) return fitWidth();
      final d = toDoc(at), s = _fitScale * 2;
      return _setView(s, at - d * s);
    }
    for (final e in _on.els) {
      if (e is Stroke && e.at >= 0 && e.hit(p, 6 / scale)) return widget.onInkTap(e);
    }
    _pdfLink(i, p);
  }

  Future<void> _pdfLink(int i, Offset p) async {
    final page = c.doc.pages[i];
    if (page.bgFile == null || !Assets.isPdf(page.bgFile!)) return;
    final pdf = await c.assets.pdfPage(page);
    if (pdf == null) return;
    for (final l in await pdf.loadLinks(compact: true)) {
      if (!l.rects.any((r) => r.toRect(page: pdf, scaledPageSize: page.size).inflate(3).contains(p))) continue;
      if (!mounted) return;
      if (l.url != null) return widget.onLink(l.url.toString());
      if (l.dest != null) return widget.onLink('pdf:${page.bgFile}/${l.dest!.pageNumber - 1}');
    }
  }

  // Tools

  Offset _eraseAt = Offset.zero;

  void _erase(Offset p) {
    final r = widget.prefs.eraserSize / 2 / scale, mode = widget.prefs.eraserMode, by = <String, List<El>>{};
    for (final e in _on.els) {
      if (!c.usable(e)) continue;
      if (mode == 2 && !(e is Stroke && e.kind == PenKind.highlighter)) continue;
      if (e is Stroke) {
        if (mode == 1) {
          final parts = eraseAt(e, p, r);
          if (parts != null) by[e.id] = parts;
        } else if (e.hit(p, r)) {
          by[e.id] = [];
        }
      } else if (e is Shape ? e.hit(p, r) : e is Box && e.kind == BoxKind.tape && e.hit(p, r)) {
        by[e.id] = [];
      }
    }
    if (by.isEmpty) return;
    c.replace(_on.id, by, undoable: _firstEdit);
    _firstEdit = false;
  }

  Shape? _shapeFrom(Offset a, Offset b) {
    final pen = widget.pen;
    var mode = widget.shape;
    if ((b - a).distance < 6 / scale) return null;
    if (mode == ShapeMode.auto) mode = ShapeMode.box;
    final d = b - a;
    var end = b;
    if (mode == ShapeMode.line || mode == ShapeMode.arrow) {
      final step = math.pi / 12, near = (d.direction / step).round() * step;
      if ((d.direction - near).abs() < .05) end = a + Offset.fromDirection(near, d.distance);
    } else if ((d.dx.abs() - d.dy.abs()).abs() < 10 / scale) {
      final s = math.max(d.dx.abs(), d.dy.abs());
      end = a + Offset(s * d.dx.sign, s * d.dy.sign);
    }
    final r = Rect.fromPoints(a, end), box = [r.topLeft, r.topRight, r.bottomRight, r.bottomLeft];
    return Shape(
      newId(),
      c.layer,
      switch (mode) {
        ShapeMode.line || ShapeMode.arrow => [a, end],
        ShapeMode.triangle => [r.topCenter, r.bottomRight, r.bottomLeft],
        _ => box,
      },
      kind: switch (mode) {
        ShapeMode.line => ShapeKind.line,
        ShapeMode.arrow => ShapeKind.arrow,
        ShapeMode.ellipse => ShapeKind.ellipse,
        _ => ShapeKind.polygon,
      },
      color: pen.kind == PenKind.highlighter ? 0xFF1B1F3B : pen.color,
      width: math.min(pen.width, 8),
      fill: widget.prefs.flag('fillShapes') ? Color(pen.color).withValues(alpha: .22).toARGB32() : null,
      line: pen.line,
    );
  }

  Box _tapeFrom(Offset a, Offset b) {
    var d = b - a;
    if (d.direction.abs() < .12 || (d.direction.abs() - math.pi).abs() < .12) d = Offset(d.dx, 0);
    return Box(newId(), c.layer, Rect.fromCenter(center: a + d / 2, width: math.max(d.distance, 12), height: 24),
        kind: BoxKind.tape, angle: d.dx < 0 ? d.direction + math.pi : d.direction, color: widget.tapeColor);
  }

  // Selection frame

  Rect? get _frame {
    final b = c.selectionBounds, i = c.doc.pages.indexWhere((p) => p.id == c.selectionPage);
    if (b == null || i < 0 || i >= _rects.length) return null;
    final r = b.shift(_rects[i].topLeft);
    return Rect.fromPoints(toScreen(r.topLeft), toScreen(r.bottomRight)).inflate(8);
  }

  /// Where the selection sits on screen, for the menu beside it.
  Rect? get selectionOnScreen => _do == _Do.none ? _frame : null;

  _Do _handle(Offset at) {
    final f = _frame;
    if (f == null) return _Do.none;
    if ((at - f.bottomRight).distance < 26) return _Do.scale;
    if ((at - f.topCenter + const Offset(0, 30)).distance < 26) return _Do.turn;
    return f.contains(at) ? _Do.move : _Do.none;
  }

  // Ruler

  Offset _rulerLocal(Offset s) {
    final d = s - _rulerAt, k = math.cos(-_rulerAngle), n = math.sin(-_rulerAngle);
    return Offset(d.dx * k - d.dy * n, d.dx * n + d.dy * k);
  }

  bool? _rulerSide;

  /// Pulls a page point onto the ruler's edge when the pen started beside it.
  List<double> _onRuler(Offset p) {
    if (!widget.ruler) return [p.dx, p.dy];
    final l = _rulerLocal(toScreen(p + _rects[_page].topLeft));
    if (_live.isEmpty || _do != _Do.draw || _live.length < 3) {
      _rulerSide = (l.dy.abs() - _rulerHalf).abs() < 26 ? l.dy > 0 : null;
    }
    if (_rulerSide == null) return [p.dx, p.dy];
    final edge = Offset(l.dx, _rulerSide! ? _rulerHalf + 1 : -_rulerHalf - 1);
    final k = math.cos(_rulerAngle), n = math.sin(_rulerAngle);
    final q = _local(toDoc(_rulerAt + Offset(edge.dx * k - edge.dy * n, edge.dx * n + edge.dy * k)));
    return [q.dx, q.dy];
  }

  // PDF words

  ({String page, PdfPageText source, List<Rect> chars, int from, int to})? _words2;
  ({String page, String text, List<Rect> rects})? _words;
  Offset _wordsFrom = Offset.zero;

  Future<void> _startWords(Offset p) async {
    final page = _on;
    _words = null;
    _words2 = null;
    _wordsFrom = p;
    if (page.bgFile == null || !Assets.isPdf(page.bgFile!)) return;
    final pdf = await c.assets.pdfPage(page);
    if (pdf == null) return;
    final t = await pdf.loadStructuredText();
    if (!mounted || t.fullText.isEmpty) return;
    _words2 = (
      page: page.id,
      source: t,
      chars: [for (final r in t.charRects) r.toRect(page: pdf, scaledPageSize: page.size)],
      from: -1,
      to: -1,
    );
  }

  void _dragWords(Offset p) {
    final w = _words2;
    if (w == null) return;
    int near(Offset q) {
      var best = 0, d = double.infinity;
      for (var i = 0; i < w.chars.length; i++) {
        final r = w.chars[i];
        if (r.isEmpty) continue;
        // Being on the right line matters more than being near sideways.
        final dy = q.dy < r.top ? r.top - q.dy : math.max(0.0, q.dy - r.bottom);
        final dx = q.dx < r.left ? r.left - q.dx : math.max(0.0, q.dx - r.right);
        final v = dy * 6 + dx;
        if (v < d) {
          d = v;
          best = i;
        }
      }
      return best;
    }

    var a = near(_wordsFrom), b = near(p);
    if (a > b) (a, b) = (b, a);
    final s = w.source.fullText;
    bool letter(int i) => i >= 0 && i < s.length && s[i].trim().isNotEmpty;
    while (letter(a - 1)) {
      a--;
    }
    while (letter(b + 1)) {
      b++;
    }
    final rects = <Rect>[];
    for (var i = a; i <= b && i < w.chars.length; i++) {
      final r = w.chars[i];
      if (r.isEmpty) continue;
      if (rects.isNotEmpty && (rects.last.center.dy - r.center.dy).abs() < r.height * .6 && r.left > rects.last.left - 2) {
        rects.last = rects.last.expandToInclude(r);
      } else {
        rects.add(r);
      }
    }
    _words = (page: w.page, text: s.substring(a, math.min(b + 1, s.length)).trim(), rects: rects);
  }

  void _clearWords() {
    _words = null;
    widget.onWords(null);
    _over.now();
  }

  void clearWords() => _clearWords();

  // Typing

  ({String page, Box box, bool fresh})? _editing;
  final _text = TextEditingController();
  final _focus = FocusNode();
  bool get editing => _editing != null;

  void _textTap(Offset at) {
    if (c.tool != Tool.text || c.layerLocked) return;
    final p = _local(toDoc(at));
    final hit = _topAt(p);
    if (hit is Box && hit.kind == BoxKind.text) return editText(_on.id, hit);
    final room = infinite ? 320.0 : math.max(80.0, _on.size.width - p.dx - 16);
    final box = widget.newText(Rect.fromLTWH(p.dx, p.dy - 12, math.min(room, 320), 30));
    editText(_on.id, box, fresh: true);
  }

  void editText(String page, Box b, {bool fresh = false}) {
    c.clearSelection();
    _editing = (page: page, box: b, fresh: fresh);
    _text.text = b.data;
    _focus.requestFocus();
    widget.onEditing(b);
    setState(() {});
    // Keep the box above the keyboard.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _editing == null) return;
      final i = c.doc.pages.indexWhere((p) => p.id == page);
      final y = toScreen(b.rect.topLeft + _rects[i].topLeft).dy, limit = _size.height * .3;
      if (y > limit) _setView(scale, offset - Offset(0, y - limit), free: true);
    });
  }

  /// Restyles the text being typed.
  void restyle(Box Function(Box) f) {
    final e = _editing;
    if (e == null) return;
    setState(() => _editing = (page: e.page, box: f(e.box), fresh: e.fresh));
    widget.onEditing(_editing!.box);
  }

  void endText() {
    final e = _editing;
    if (e == null) return;
    _editing = null;
    _focus.unfocus();
    final t = _text.text.trimRight();
    if (e.fresh) {
      if (t.isNotEmpty) c.add(e.page, [fitText(e.box.copy(data: t))]);
    } else {
      final next = fitText(e.box.copy(data: t));
      final old = c.doc.pages.firstWhere((p) => p.id == e.page).els.where((x) => x.id == e.box.id).firstOrNull;
      if (old != null && '${old.toJson()}' != '${next.toJson()}') {
        c.replace(e.page, {e.box.id: t.isEmpty ? [] : [next]});
      }
    }
    widget.onEditing(null);
    offset = _clamp(offset);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    final size = box.biggest;
    _layout();
    if (size != _size) {
      final old = _size;
      _size = size;
      if (!_ready) {
        _ready = true;
        _rulerAt = Offset(size.width / 2, size.height * .45);
        if (infinite) {
          scale = 1;
          offset = size.center(Offset.zero);
          if (c.page.els.isNotEmpty) WidgetsBinding.instance.addPostFrameCallback((_) => fitWidth());
        } else {
          scale = _fitScale;
          offset = _clamp(Offset(0, widget.topInset + 8));
        }
      } else if (old.width != size.width && !infinite) {
        final y = -offset.dy / scale;
        scale = _fitScale;
        offset = _clamp(Offset(0, -y * scale));
      }
    }
    final cs = Theme.of(context).colorScheme, dpr = MediaQuery.devicePixelRatioOf(context);
    final e = _editing;
    Widget? field;
    if (e != null) {
      final i = c.doc.pages.indexWhere((p) => p.id == e.page);
      field = AnimatedBuilder(
        animation: _view,
        builder: (context, child) {
          final at = toScreen(e.box.rect.topLeft + _rects[i].topLeft);
          return Positioned(
            left: at.dx,
            top: at.dy,
            width: e.box.rect.width,
            child: Transform.scale(scale: scale, alignment: Alignment.topLeft, child: child),
          );
        },
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: e.box.fill == null ? null : Color(e.box.fill!),
            border: Border.all(color: cs.primary, width: 1 / scale),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Padding(
            padding: const EdgeInsets.all(textPad),
            child: TextField(
              controller: _text,
              focusNode: _focus,
              maxLines: null,
              keyboardType: TextInputType.multiline,
              textCapitalization: TextCapitalization.sentences,
              style: boxStyle(e.box),
              textAlign: const [TextAlign.start, TextAlign.center, TextAlign.end][e.box.align],
              cursorColor: cs.primary,
              decoration: const InputDecoration.collapsed(hintText: 'Type here').copyWith(filled: false),
            ),
          ),
        ),
      );
    }
    return ClipRect(
      child: Stack(children: [
        Positioned.fill(
          child: Semantics(
            label: 'Page ${c.pageIndex + 1} of ${c.doc.pages.length}',
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: _down,
              onPointerMove: _move,
              onPointerUp: _up,
              onPointerCancel: _up,
              onPointerSignal: _signal,
              child: Stack(fit: StackFit.expand, children: [
                RepaintBoundary(child: CustomPaint(painter: _BasePainter(this, cs, dpr))),
                RepaintBoundary(child: CustomPaint(painter: _OverPainter(this, cs))),
              ]),
            ),
          ),
        ),
        ?field,
      ]),
    );
  });
}

class _Cached {
  _Cached(this.page, this.key, this.picture);
  final NotePage page;
  final Object key;
  final ui.Picture picture;
  ui.Image? image;
  void dispose() {
    picture.dispose();
    image?.dispose();
  }
}

final _caches = Expando<Map<String, _Cached>>();

class _BasePainter extends CustomPainter {
  _BasePainter(this.s, this.cs, this.dpr)
    : pages = s.c.doc.pages,
      super(repaint: Listenable.merge([s._view, s.c.assets, s.c]));
  final CanvasViewState s;
  final ColorScheme cs;
  final double dpr;
  final List<NotePage> pages;

  @override
  void paint(Canvas canvas, Size size) {
    final c = s.c, view = Rect.fromPoints(s.toDoc(Offset.zero), s.toDoc(size.bottomRight(Offset.zero)));
    final cache = _caches[s] ??= {};
    if (s._rects.length != c.doc.pages.length) return;
    canvas.drawRect(Offset.zero & size, Paint()..color = cs.surfaceContainerLowest);
    canvas.save();
    canvas.translate(s.offset.dx, s.offset.dy);
    canvas.scale(s.scale);
    final seen = <String>{};
    for (var i = 0; i < s._rects.length; i++) {
      final p = c.doc.pages[i], r = p.infinite ? view : s._rects[i];
      if (!r.overlaps(view)) continue;
      seen.add(p.id);
      canvas.save();
      if (p.infinite) {
        paintBackground(canvas, p, c.assets, 1, area: view);
        final hide = s._editing?.box.id;
        for (final e in ordered(p, c.doc.layers)) {
          if (e.id != hide && e.bounds.overlaps(view)) {
            paintEl(canvas, e, c.assets, open: c.open, links: c.tool == Tool.link, dark: isDark(p));
          }
        }
        canvas.restore();
        continue;
      }
      canvas.drawRect(r.inflate(.6 / s.scale), Paint()..color = cs.outlineVariant);
      canvas.translate(r.left, r.top);
      canvas.clipRect(p.rect);
      // Pictures that arrive later and tapes that open must draw the page again.
      final key = Object.hash(identityHashCode(c.doc.layers), Object.hashAllUnordered(c.open), s._editing?.box.id,
          c.tool == Tool.link, c.playhead == null ? 0 : c.playhead! ~/ 250,
          Object.hashAll([for (final e in p.els) if (e is Box && e.kind == BoxKind.image) c.assets.image(e.data) != null]));
      var k = cache[p.id];
      if (k == null || !identical(k.page, p) || k.key != key) {
        k?.dispose();
        final rec = ui.PictureRecorder();
        _ink(Canvas(rec), p);
        k = cache[p.id] = _Cached(p, key, rec.endRecording());
      }
      final moving = s._do == _Do.pan || s._fling.isAnimating;
      if (moving && p.els.length > 250) {
        // shortcut: busy pages show a picture while moving, sharp ink returns when the finger lifts.
        final px = math.min(s.scale * dpr, 2400 / p.size.longestSide);
        if (k.image == null) {
          final rec = ui.PictureRecorder(), cc = Canvas(rec)..scale(px);
          paintBackground(cc, p, c.assets, s.scale * dpr);
          cc.drawPicture(k.picture);
          final pic = rec.endRecording();
          k.image = pic.toImageSync((p.size.width * px).ceil(), (p.size.height * px).ceil());
          pic.dispose();
        }
        final m = k.image!;
        canvas.drawImageRect(m, Rect.fromLTWH(0, 0, m.width.toDouble(), m.height.toDouble()), p.rect,
            Paint()..filterQuality = FilterQuality.medium);
      } else {
        if (!moving) {
          k.image?.dispose();
          k.image = null;
        }
        paintBackground(canvas, p, c.assets, s.scale * dpr);
        canvas.drawPicture(k.picture);
      }
      canvas.restore();
    }
    canvas.restore();
    cache.removeWhere((id, k) {
      if (seen.contains(id)) return false;
      k.dispose();
      return true;
    });
    if (s._canPull && s._do == _Do.pan && s._pulled > 8) {
      final ready = s._pulled > CanvasViewState._pull;
      final t = TextPainter(
        text: TextSpan(
            text: ready ? 'Let go to add a page' : 'Pull up to add a page',
            style: TextStyle(
                fontFamily: 'Schibsted', fontWeight: FontWeight.w700, color: ready ? cs.primary : cs.onSurfaceVariant)),
        textDirection: TextDirection.ltr,
      )..layout();
      t.paint(canvas, Offset((size.width - t.width) / 2, s.toScreen(s._all.bottomCenter).dy + 24));
      t.dispose();
    }
  }

  void _ink(Canvas canvas, NotePage p) {
    final c = s.c, dark = isDark(p), head = c.playhead, hide = s._editing?.box.id;
    for (final e in ordered(p, c.doc.layers)) {
      if (e.id == hide) continue;
      final later = head != null && e is Stroke && e.at > head;
      if (later) canvas.saveLayer(e.bounds.inflate(4), Paint()..color = const Color(0x30000000));
      paintEl(canvas, e, c.assets, open: c.open, links: c.tool == Tool.link, dark: dark);
      if (later) canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_BasePainter old) => true;
}

class _OverPainter extends CustomPainter {
  _OverPainter(this.s, this.cs) : super(repaint: s._over);
  final CanvasViewState s;
  final ColorScheme cs;

  @override
  void paint(Canvas canvas, Size size) {
    if (s._rects.isEmpty) return;
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6 / s.scale
      ..color = cs.primary;
    canvas.save();
    canvas.translate(s.offset.dx, s.offset.dy);
    canvas.scale(s.scale);
    final page = s._page < s._rects.length ? s._page : 0;
    canvas.save();
    if (!s.infinite) canvas.clipRect(s._rects[page]);
    canvas.translate(s._rects[page].left, s._rects[page].top);
    final l = s._live;
    switch (s._do) {
      case _Do.draw when l.length >= 3:
        final pen = s._livePen!;
        if (s._snapped case (final k, final pts)) {
          paintEl(canvas, Shape('x', 0, pts, kind: k, color: pen.color, width: pen.width, line: pen.line), s.c.assets);
        } else {
          paintStroke(
              canvas,
              Stroke('x', 0, Float32List.fromList(l), kind: pen.kind, color: pen.color, width: pen.width, line: pen.line),
              dark: true);
        }
      case _Do.lasso when l.length >= 4:
        final p = Path()..addPolygon([for (var i = 0; i < l.length; i += 2) Offset(l[i], l[i + 1])], false);
        canvas.drawPath(p, Paint()..color = cs.primary.withValues(alpha: .08));
        canvas.drawPath(dash(p, LineStyle.dashed, 1.6 / s.scale), line);
      case _Do.shape when l.length >= 4:
        final sh = s._shapeFrom(Offset(l[0], l[1]), Offset(l[2], l[3]));
        if (sh != null) paintEl(canvas, sh, s.c.assets);
      case _Do.tape when l.length >= 4:
        paintEl(canvas, s._tapeFrom(Offset(l[0], l[1]), Offset(l[2], l[3])), s.c.assets);
      case _Do.area when l.length >= 4:
        final r = Rect.fromPoints(Offset(l[0], l[1]), Offset(l[2], l[3]));
        canvas.drawRect(r, Paint()..color = cs.primary.withValues(alpha: .12));
        canvas.drawRect(r, line);
      case _Do.erase:
        canvas.drawCircle(s._eraseAt, s.widget.prefs.eraserSize / 2 / s.scale, line..color = cs.onSurfaceVariant);
      default:
    }
    canvas.restore();

    final w = s._words;
    if (w != null) {
      final i = s.c.doc.pages.indexWhere((p) => p.id == w.page);
      if (i >= 0) {
        for (final r in w.rects) {
          canvas.drawRect(r.shift(s._rects[i].topLeft), Paint()..color = cs.primary.withValues(alpha: .28));
        }
      }
    }
    if (s._laser.length > 1) {
      final now = DateTime.now().millisecondsSinceEpoch;
      for (var i = 1; i < s._laser.length; i++) {
        final (a, _) = s._laser[i - 1];
        final (b, t) = s._laser[i];
        if ((b - a).distance > 200 / s.scale) continue;
        final life = (1 - (now - t) / 1100).clamp(0.0, 1.0);
        for (final (width, color) in [(9.0, const Color(0x66FF3B30)), (3.5, const Color(0xFFFF3B30))]) {
          canvas.drawLine(
              a,
              b,
              Paint()
                ..strokeCap = StrokeCap.round
                ..strokeWidth = width * life / s.scale
                ..color = color);
        }
      }
    }
    canvas.restore();

    final f = s._frame;
    if (f != null) {
      final p = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = cs.primary;
      canvas.drawPath(dash(Path()..addRect(f), LineStyle.dashed, 1.5), p);
      final turn = f.topCenter - const Offset(0, 30);
      canvas.drawLine(f.topCenter, turn, p);
      final fill = Paint()..color = cs.surface;
      for (final o in [f.bottomRight, turn]) {
        canvas.drawCircle(o, 9, fill);
        canvas.drawCircle(o, 9, p..strokeWidth = 2);
      }
      if (s._turned != null) _label(canvas, '${(s._turned! * 180 / math.pi).round()}°', turn - const Offset(0, 28));
    }
    if (s.widget.ruler) _ruler(canvas, size);
  }

  void _label(Canvas canvas, String text, Offset at) {
    final t = TextPainter(
      text: TextSpan(
          text: text, style: TextStyle(fontFamily: 'Schibsted', fontWeight: FontWeight.w700, fontSize: 13, color: cs.onPrimary)),
      textDirection: TextDirection.ltr,
    )..layout();
    canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromCenter(center: at, width: t.width + 18, height: 24), const Radius.circular(12)),
        Paint()..color = cs.primary);
    t.paint(canvas, at - Offset(t.width / 2, t.height / 2));
    t.dispose();
  }

  void _ruler(Canvas canvas, Size size) {
    const h = CanvasViewState._rulerHalf;
    final half = size.longestSide;
    canvas.save();
    canvas.translate(s._rulerAt.dx, s._rulerAt.dy);
    canvas.rotate(s._rulerAngle);
    final r = Rect.fromLTRB(-half, -h, half, h);
    canvas.drawRect(r, Paint()..color = cs.surfaceContainerHigh.withValues(alpha: .88));
    final p = Paint()
      ..color = cs.onSurfaceVariant
      ..strokeWidth = 1;
    canvas.drawLine(r.topLeft, r.topRight, p);
    canvas.drawLine(r.bottomLeft, r.bottomRight, p);
    for (var i = 0; i * 8.0 < half; i++) {
      final len = i % 10 == 0 ? 14.0 : (i % 5 == 0 ? 10.0 : 6.0);
      for (final x in [i * 8.0, -i * 8.0]) {
        canvas.drawLine(Offset(x, -h), Offset(x, -h + len), p);
        canvas.drawLine(Offset(x, h), Offset(x, h - len), p);
      }
    }
    var deg = (s._rulerAngle * 180 / math.pi).round() % 180;
    if (deg > 90) deg -= 180;
    _label(canvas, '${deg.abs()}°', Offset.zero);
    for (final x in [-size.width * .36, size.width * .36]) {
      canvas.drawCircle(Offset(x, 0), 11, Paint()..color = cs.primary.withValues(alpha: .25));
      canvas.drawCircle(Offset(x, 0), 5, Paint()..color = cs.primary);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_OverPainter old) => true;
}
