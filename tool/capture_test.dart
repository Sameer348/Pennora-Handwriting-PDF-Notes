// ignore_for_file: invalid_use_of_visible_for_testing_member, invalid_use_of_protected_member
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pennora/core/model.dart' hide Clip;
import 'package:pennora/core/model.dart' as m show Clip;
import 'package:pennora/core/prefs.dart';
import 'package:pennora/core/recorder.dart';
import 'package:pennora/core/services.dart';
import 'package:pennora/core/store.dart';
import 'package:pennora/core/theme.dart';
import 'package:pennora/editor/controller.dart';
import 'package:pennora/editor/editor_screen.dart';
import 'package:pennora/editor/note_view.dart';
import 'package:pennora/home/create.dart';
import 'package:pennora/home/library.dart';
import 'package:pennora/main.dart';
import 'package:pennora/study/study.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/demo.dart';
import '../test/screens_test.dart' show loadFonts;

/// Photographs real app screens for the store pictures: flutter test tool/capture_test.dart
void main() {
  setUpAll(() async {
    final b = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    b.setMockMethodCallHandler(const MethodChannel('dexterous.com/flutter/local_notifications'), (c) async => c.method == 'initialize' ? true : null);
    b.setMockMethodCallHandler(const MethodChannel('flutter_timezone'), (_) async => 'UTC');
    for (final c in ['pennora/native', 'xyz.luan/audioplayers', 'xyz.luan/audioplayers.global']) {
      b.setMockMethodCallHandler(MethodChannel(c), (call) async {
        final id = call.arguments is Map ? (call.arguments as Map)['playerId'] : null;
        if (id is String) b.setMockStreamHandler(EventChannel('xyz.luan/audioplayers/events/$id'), MockStreamHandler.inline(onListen: (_, _) {}));
        return null;
      });
    }
    b.setMockStreamHandler(const EventChannel('xyz.luan/audioplayers.global/events'), MockStreamHandler.inline(onListen: (_, _) {}));
    await loadFonts();
  });

  for (final (dev, size, ratio, top) in [('phone', const Size(412, 894), 2.6, 38.0), ('tablet', const Size(1032, 1376), 1.6, 26.0)]) {
    testWidgets(dev, (t) async {
      debugDisableShadows = false;
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      t.view.padding = FakeViewPadding(top: top);
      t.view.viewPadding = FakeViewPadding(top: top);
      addTearDown(t.view.reset);
      late Map<String, String> ids;
      final dir = Directory.systemTemp.createTempSync('pennora');
      Future<void> settle([int n = 6]) async {
        for (var i = 0; i < n; i++) {
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
          await t.pump(const Duration(milliseconds: 150));
        }
      }

      Future<void> show(Widget w, {bool dark = false}) async {
        await t.pumpWidget(const SizedBox());
        await t.pumpWidget(RepaintBoundary(
          key: const ValueKey('shot'),
          child: MaterialApp(debugShowCheckedModeBanner: false, theme: appTheme(dark ? Brightness.dark : Brightness.light), home: w),
        ));
        await settle();
      }

      Future<void> shot(String name) => t.runAsync(() async {
        final img = await t.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('shot'))).toImage(pixelRatio: ratio);
        final d = await img.toByteData(format: ui.ImageByteFormat.png);
        File('build/cap/${name}_$dev.png')
          ..createSync(recursive: true)
          ..writeAsBytesSync(d!.buffer.asUint8List());
      });

      await t.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        prefs = Prefs(await SharedPreferences.getInstance());
        prefs
          ..setFlag('ink-en-US', true)
          ..setFlag('ink-en', true)
          ..setText('focusDay', '${DateTime.now().year}-${DateTime.now().month}-${DateTime.now().day}')
          ..setNumber('focusToday', 50)
          ..setNumber('focusAll', 1340);
        store = Store(dir);
        await store.load();
        ids = await fill();
        await newNote(name: 'Dot journal', color: 3, pages: [
          NotePage(newId(), a4, paper: 'dots', els: [
            write('April', const Offset(60, 60), 300, size: 60, font: 'Caveat', color: 0xFFD6457A),
            for (var i = 0; i < 5; i++) sticker('mark:${['sun', 'drop', 'star', 'heart', 'check'][i]}:$i', Rect.fromLTWH(80 + i * 90, 190, 64, 64)),
            write('water the plants\ncall Mina\nlibrary books back', const Offset(80, 320), 420, size: 34, font: 'Caveat'),
          ]),
        ]);
      });

      await show(const Shell());
      await shot('library');
      await t.tap(find.text('Study').last);
      await settle();
      await shot('study');
      await show(const Shell(), dark: true);
      await shot('dark');

      await show(const SearchPage());
      await t.enterText(find.byType(TextField), 'plants');
      await settle(12);
      await shot('search');

      await show(ReviewPage([for (final c in store.cards) if (c.deck == 'Biology') c]));
      await t.tap(find.text('Show answer'));
      await settle();
      await shot('review');

      await show(EditorScreen(ids['Plants']!));
      await shot('editor');
      var view = t.state<NoteViewState>(find.byType(NoteView));
      await t.runAsync(() async {
        const file = 'lecture.wav';
        store.file(view.c.id, file).writeAsBytesSync([...wavHeader(320000), ...Uint8List(320000)]);
        final k = m.Clip(file, 'Biology, lecture 6', 1934000, DateTime.now().millisecondsSinceEpoch, lines: const [
          Line(412000, 'So the plant takes in light through the leaves.'),
          Line(418000, 'The green colour comes from chlorophyll, inside the chloroplast.'),
          Line(427000, 'Water comes up from the roots.'),
          Line(431000, 'Carbon dioxide comes in from the air.'),
          Line(437000, 'What comes out is sugar, and the oxygen we breathe.'),
          Line(446000, 'This part will be in the exam.'),
        ]);
        view.c.edit(view.c.doc.copy(clips: [k]));
        view.player
          ..clip = k
          ..length = k.ms
          ..at = 428000
          ..playing = true;
        view.player.notifyListeners();
      });
      await settle();
      await shot('player');
      await t.tap(find.byTooltip('Transcript'));
      await settle();
      await shot('transcript');
      await t.pumpWidget(const SizedBox());

      await show(EditorScreen(ids['Map']!));
      await settle(14);
      view = t.state<NoteViewState>(find.byType(NoteView));
      await shot('map');
      await show(EditorScreen(ids['Planner']!));
      await settle(25);
      await shot('planner');
      view = t.state<NoteViewState>(find.byType(NoteView));
      view.goTo(view.c.doc.pages[1].id);
      view.c.tool = Tool.pen;
      await settle();
      await shot('month');
      await t.pumpWidget(const SizedBox());
      await settle(2);
      debugDisableShadows = true;
      dir.deleteSync(recursive: true);
    });
  }
}
