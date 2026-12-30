import 'package:flutter_test/flutter_test.dart';
import 'package:pennora/editor/sheets.dart';

void main() => test('colours have plain names', () {
  expect([for (final c in [0xFFFFFFFF, 0xFF000000, 0xFF1F5FBF, 0xFFD8342B, 0xFF3F8F4F, 0xFFFFF8E7]) colorName(c)],
      ['White', 'Black', 'blue', 'red', 'green', 'Light yellow']);
});
