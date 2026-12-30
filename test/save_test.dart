import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pennora/core/model.dart';
import 'package:pennora/core/prefs.dart';
import 'package:pennora/core/services.dart';
import 'package:pennora/core/store.dart';
import 'package:pennora/core/theme.dart';
import 'package:pennora/editor/controller.dart';
import 'package:pennora/study/chat.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'demo.dart';

class Full extends Store {
  Full(super.root);
  bool full = false;
  @override
  Future<void> save(String id, NoteDoc doc) => full ? Future.error(const FileSystemException('No space left')) : super.save(id, doc);
}

void main() {
  test('a failed save is told, keeps the changes and works later; undo keeps recordings', () async {
    final dir = Directory.systemTemp.createTempSync('pennora');
    final s = Full(dir);
    await s.load();
    final i = await s.create(ItemKind.note, 'x', doc: NoteDoc([maths()]));
    final c = NoteController(s, i.id, await s.open(i.id));
    var told = 0;
    c.onSaveFailed = () => told++;
    final n = c.page.els.length;
    s.full = true;
    c.add(c.pageId, [write('new', Offset.zero, 80)]);
    await Future<void>.delayed(const Duration(milliseconds: 2300));
    expect(told, 1);
    await expectLater(c.save(), throwsA(isA<FileSystemException>()));
    s.full = false;
    await c.save();
    expect((await s.open(i.id)).pages.first.els, hasLength(n + 1));

    c.setClips(const [Clip('a.wav', 'a', 1000, 1)]);
    c.undo();
    expect(c.page.els, hasLength(n));
    expect(c.doc.clips, hasLength(1));
    await c.save();
    c.dispose();
    dir.deleteSync(recursive: true);
  });

  testWidgets('closing the chat while a page is read keeps the earlier talk', (t) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (c) async => c.method == 'read' ? 'some-key' : null);
    SharedPreferences.setMockInitialValues({});
    await t.runAsync(() async => prefs = Prefs(await SharedPreferences.getInstance()));
    prefs.setFlag('aiAgreed', true);
    final source = ChatSource(name: 'x', noteId: 'n', read: (_) => Future.delayed(const Duration(seconds: 1), () => throw const FormatException()));
    Widget app(Widget w) => MaterialApp(theme: appTheme(Brightness.light), home: Scaffold(body: w));
    await t.pumpWidget(app(AiChat(source)));
    await t.pumpAndSettle();
    await t.tap(find.text('Summarise'));
    await t.pump();
    await t.pumpWidget(app(const SizedBox()));
    await t.pump(const Duration(seconds: 2));
    expect(t.takeException(), isNull);

    await t.pumpWidget(app(AiChat(source)));
    await t.pumpAndSettle();
    await t.tap(find.text('Summarise'));
    await t.pump(const Duration(seconds: 2));
    expect(find.textContaining('could not be read'), findsOneWidget);
  });
}
