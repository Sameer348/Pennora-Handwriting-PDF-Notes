import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pennora/settings/legal.dart';

/// The app, the store text and the website say the same. After a change: UPDATE=1 flutter test test/legal_test.dart
String page(String title, List<(String, String)> parts) {
  const e = HtmlEscape(HtmlEscapeMode.element);
  return '''<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>$title | Pennora</title>
<link rel="icon" href="icon.png">
<link rel="stylesheet" href="style.css">
</head>
<body class="text">
<header><a class="logo" href="./"><img src="icon.png" alt="" width="36" height="36">Pennora</a></header>
<main>
<h1>$title</h1>
<p class="date">Last updated: $legalDate</p>
${[for (final (h, t) in parts) '<h2>${e.convert(h)}</h2>\n<p>${e.convert(t)}</p>'].join('\n')}
</main>
<footer><a href="privacy.html">Privacy Policy</a><a href="terms.html">Terms of Use</a></footer>
</body>
</html>
''';
}

void main() {
  final files = {
    'store/privacy_policy.txt':
        'Pennora: Privacy Policy\nLast updated: $legalDate\n\n${[for (final (h, t) in privacyPolicy) '$h\n$t\n'].join('\n')}',
    'docs/privacy.html': page('Privacy Policy', privacyPolicy),
    'docs/terms.html': page('Terms of Use', terms),
  };
  for (final MapEntry(:key, :value) in files.entries) {
    test('$key matches the text in the app', () {
      if (Platform.environment['UPDATE'] == '1') File(key).writeAsStringSync(value);
      expect(File(key).readAsStringSync(), value);
    });
  }

  test('no personal address in the app', () {
    final bad = RegExp('sameer|github\\.io|@gmail', caseSensitive: false);
    for (final d in ['lib', 'assets', 'android/app/src', 'ios/Runner']) {
      for (final f in Directory(d).listSync(recursive: true).whereType<File>()) {
        if (RegExp(r'\.(dart|txt|xml|kt|swift|plist|json|storyboard)$').hasMatch(f.path)) {
          expect(bad.hasMatch(f.readAsStringSync()), isFalse, reason: f.path);
        }
      }
    }
  });
}
