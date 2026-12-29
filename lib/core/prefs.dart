import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../editor/controller.dart';

/// Small choices that are remembered on this device.
class Prefs extends ChangeNotifier {
  Prefs(this._p) {
    final pens = _json('pens');
    if (pens is List) {
      final l = pens.map(PenPreset.fromJson).nonNulls.toList();
      if (l.isNotEmpty) this.pens = l;
    }
  }
  final SharedPreferences _p;

  Object? _json(String k) {
    try {
      return jsonDecode(_p.getString(k) ?? 'null');
    } on FormatException {
      return null;
    }
  }

  bool flag(String k, [bool or = false]) => _p.getBool(k) ?? or;
  int number(String k, [int or = 0]) => _p.getInt(k) ?? or;
  String text(String k, [String or = '']) => _p.getString(k) ?? or;
  List<int> numbers(String k) => [for (final s in _p.getStringList(k) ?? const <String>[]) ?int.tryParse(s)];

  void setFlag(String k, bool v) {
    _p.setBool(k, v);
    notifyListeners();
  }

  void setNumber(String k, int v) {
    _p.setInt(k, v);
    notifyListeners();
  }

  void setText(String k, String v) {
    _p.setString(k, v);
    notifyListeners();
  }

  void setNumbers(String k, List<int> v) {
    _p.setStringList(k, [for (final n in v) '$n']);
    notifyListeners();
  }

  List<PenPreset> pens = defaultPens;
  void setPens(List<PenPreset> l) {
    pens = l;
    _p.setString('pens', jsonEncode([for (final p in l) p.toJson()]));
    notifyListeners();
  }

  ThemeMode get theme => ThemeMode.values[number('theme').clamp(0, 2)];
  bool get stylusOnly => flag('stylusOnly');
  bool get holdShapes => flag('holdShapes', true);
  bool get straightMarker => flag('straightMarker');
  bool get twoUp => flag('twoUp');
  bool get autoRead => flag('autoRead', true);
  bool get autoTranscript => flag('autoTranscript', true);

  /// 0 whole strokes, 1 exact, 2 highlighter only.
  int get eraserMode => number('eraserMode').clamp(0, 2);
  double get eraserSize => number('eraserSize', 12).toDouble();

  List<int> get recentColors => numbers('recentColors');
  void useColor(int c) {
    if (recentColors.firstOrNull == c) return;
    setNumbers('recentColors', [c, ...recentColors.where((x) => x != c)].take(12).toList());
  }
}
