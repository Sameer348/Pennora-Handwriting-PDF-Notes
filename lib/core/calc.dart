import 'dart:math' as math;

/// Works out handwritten sums such as "12 × (3 + 4) =" or "2x + 3 = 11".
/// Returns null when the text is not a sum.
String? solve(String text) {
  final s = text
      .toLowerCase()
      .replaceAll(RegExp(r'[×✕∗]'), '*')
      .replaceAll('÷', '/')
      .replaceAll(RegExp('[−–—]'), '-')
      .replaceAll('²', '^2')
      .replaceAll('³', '^3')
      .replaceAll('π', 'pi')
      .replaceAll(RegExp(r'(?<=\d)\s*,\s*(?=\d{3}\b)'), '')
      .replaceAll(RegExp(r'\s'), '');
  final sides = s.split('=');
  if (sides.length > 2 || sides[0].isEmpty) return null;
  try {
    if (sides.length == 1 || sides[1].isEmpty || sides[1] == '?') {
      // Between digits, a handwritten cross reads as x.
      final sum = sides[0].replaceAll(RegExp(r'(?<=[\d)])x(?=[\d(])'), '*');
      if (!RegExp(r'[-+*/^√]|sqrt').hasMatch(sum) || sum.contains('x')) return null;
      final v = _Parser(sum, 0).run();
      return v.isFinite ? _show(v) : null;
    }
    if (!s.contains('x')) return null;
    double f(double x) => _Parser(sides[0], x).run() - _Parser(sides[1], x).run();
    // a x² + b x + c through three points, checked on a fourth.
    final c = f(0), p = f(1), m = f(-1);
    final a = (p + m) / 2 - c, b = (p - m) / 2;
    if ((f(3) - (9 * a + 3 * b + c)).abs() > 1e-6 * (1 + f(3).abs())) return null;
    if (a.abs() < 1e-9) return b.abs() < 1e-9 ? null : 'x = ${_show(-c / b)}';
    final d = b * b - 4 * a * c;
    if (d < 0) return 'no real answer';
    final r1 = (-b + math.sqrt(d)) / (2 * a), r2 = (-b - math.sqrt(d)) / (2 * a);
    return d < 1e-12 ? 'x = ${_show(r1)}' : 'x = ${_show(r1)} or ${_show(r2)}';
  } on FormatException {
    return null;
  }
}

String _show(double v) {
  final r = v.roundToDouble();
  if ((v - r).abs() < 1e-9 && r.abs() < 1e15) return r.toInt().toString();
  return v.toStringAsFixed(6).replaceFirst(RegExp(r'\.?0+$'), '');
}

class _Parser {
  _Parser(this.s, this.x);
  final String s;
  final double x;
  int i = 0, depth = 0;

  double run() {
    final v = _sum();
    if (i != s.length) throw const FormatException();
    return v;
  }

  bool _eat(String c) {
    if (!s.startsWith(c, i)) return false;
    i += c.length;
    return true;
  }

  double _sum() {
    if (++depth > 100) throw const FormatException();
    var v = _product();
    while (true) {
      if (_eat('+')) {
        v += _product();
      } else if (_eat('-')) {
        v -= _product();
      } else {
        depth--;
        return v;
      }
    }
  }

  double _product() {
    var v = _sign();
    while (true) {
      if (_eat('*')) {
        v *= _sign();
      } else if (_eat('/')) {
        v /= _sign();
      } else if (i < s.length && RegExp(r'[x(√ps]').hasMatch(s[i])) {
        v *= _power(); // 2x, 3(4+1)
      } else {
        return v;
      }
    }
  }

  double _sign() {
    if (++depth > 100) throw const FormatException();
    final v = _eat('-') ? -_sign() : (_eat('+') ? _sign() : _power());
    depth--;
    return v;
  }

  double _power() {
    final b = _atom();
    return _eat('^') ? math.pow(b, _sign()).toDouble() : b;
  }

  double _atom() {
    if (_eat('(')) {
      final v = _sum();
      if (!_eat(')')) throw const FormatException();
      return v;
    }
    if (_eat('√') || _eat('sqrt')) return math.sqrt(_atom());
    if (_eat('pi')) return math.pi;
    if (_eat('x')) return x;
    final m = RegExp(r'\d+(\.\d+)?|\.\d+').matchAsPrefix(s, i);
    if (m == null) throw const FormatException();
    i = m.end;
    final v = double.parse(m[0]!);
    return _eat('%') ? v / 100 : v;
  }
}
