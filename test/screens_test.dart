import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pennora/core/prefs.dart';
import 'package:pennora/core/services.dart';
import 'package:pennora/core/store.dart';
import 'package:pennora/core/theme.dart';
import 'package:pennora/editor/controller.dart';
import 'package:pennora/editor/editor_screen.dart';
import 'package:pennora/editor/note_view.dart';
import 'package:pennora/home/library.dart';
import 'package:pennora/home/templates.dart';
import 'package:pennora/settings/legal.dart';
import 'package:pennora/settings/settings.dart';
import 'package:pennora/study/study.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'demo.dart';

/// Opens every screen on small and large sizes. Pictures land in build/shots.
Future<void> loadFonts() async {
  final spec = File('pubspec.yaml').readAsLinesSync();
  String? family;
  FontLoader? l;
  for (final s in spec) {
    if (RegExp(r'- family: (.+)').firstMatch(s) case final m?) {
      await l?.load();
      family = m[1]!.trim();
      l = FontLoader(family);
    } else if (RegExp(r'- asset: (.+)').firstMatch(s) case final m?) {
      l!.addFont(File(m[1]!.trim()).readAsBytes().then((b) => ByteData.sublistView(b)));
    }
  }
  await l?.load();
  final flutter = Platform.environment['FLUTTER_ROOT'];
  final icons = File('$flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (icons.existsSync()) await (FontLoader('MaterialIcons')..addFont(icons.readAsBytes().then((b) => ByteData.sublistView(b)))).load();
}

void main() {
  late Map<String, String> ids;
  late Directory dir;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    for (final c in ['pennora/native', 'xyz.luan/audioplayers', 'xyz.luan/audioplayers.global', 'plugins.it_nomads.com/flutter_secure_storage']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(c), (call) async {
        // Every player opens an event channel under its own name.
        final id = call.arguments is Map ? (call.arguments as Map)['playerId'] : null;
        if (call.method == 'create' && id is String) {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockStreamHandler(EventChannel('xyz.luan/audioplayers/events/$id'), MockStreamHandler.inline(onListen: (_, _) {}));
        }
        return null;
      });
    }
    for (final c in ['xyz.luan/audioplayers.global/events']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockStreamHandler(EventChannel(c), MockStreamHandler.inline(onListen: (_, _) {}));
    }
    await loadFonts();
  });

  Future<void> shot(WidgetTester t, String name) async {
    debugDisableShadows = false;
    WidgetsBinding.instance.reassembleApplication();
    await t.pump();
    await t.runAsync(() async {
      final b = t.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('shot')));
      final img = await b.toImage(pixelRatio: 1.5);
      final d = await img.toByteData(format: ui.ImageByteFormat.png);
      File('build/shots/$name.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(d!.buffer.asUint8List());
    });
    debugDisableShadows = true;
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 6; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await t.pump(const Duration(milliseconds: 120));
    }
  }

  Future<void> show(WidgetTester t, Widget w, Size size, {bool dark = false}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = size;
    addTearDown(t.view.reset);
    await t.runAsync(() async {
      dir = Directory.systemTemp.createTempSync('pennora');
      SharedPreferences.setMockInitialValues({});
      prefs = Prefs(await SharedPreferences.getInstance());
      store = Store(dir);
      await store.load();
      ids = await fill();
    });
    addTearDown(() => dir.deleteSync(recursive: true));
    await t.pumpWidget(RepaintBoundary(
      key: const ValueKey('shot'),
      child: MaterialApp(debugShowCheckedModeBanner: false, theme: appTheme(dark ? Brightness.dark : Brightness.light), home: w is _Late ? Builder(builder: (_) => w.make(ids)) : w),
    ));
    await settle(t);
  }

  const phone = Size(390, 844), small = Size(320, 568), tablet = Size(1180, 820);

  for (final (name, size, dark) in [('phone', phone, false), ('small', small, true), ('tablet', tablet, false)]) {
    testWidgets('library, study, templates and settings fit a $name', (t) async {
      await show(t, const LibraryPage(), size, dark: dark);
      expect(find.text('Plants and light'), findsWidgets);
      await shot(t, 'library_$name');
      for (final (n, w) in [
        ('study', const StudyPage()), ('templates', const TemplatesPage()), ('settings', const SettingsPage()), //
        ('privacy', const LegalPage('Privacy Policy', privacyPolicy)),
      ]) {
        await t.pumpWidget(RepaintBoundary(
          key: const ValueKey('shot'),
          child: MaterialApp(debugShowCheckedModeBanner: false, theme: appTheme(dark ? Brightness.dark : Brightness.light), home: w),
        ));
        await settle(t);
        await shot(t, '${n}_$name');
      }
      expect(t.takeException(), isNull);
    });

    testWidgets('the editor and its menus fit a $name', (t) async {
      await show(t, _Late((ids) => EditorScreen(ids['Plants']!)), size, dark: dark);
      await shot(t, 'editor_$name');
      final view = t.state<NoteViewState>(find.byType(NoteView));
      for (final (tip, n) in [('Insert', 'insert'), ('More', 'more')]) {
        await t.tap(find.byTooltip(tip).last);
        await settle(t);
        await shot(t, '${n}_$name');
        await t.tapAt(const Offset(10, 10));
        await settle(t);
      }
      for (final tool in [Tool.shape, Tool.text, Tool.tape]) {
        view.c.tool = tool;
        await settle(t);
        await shot(t, '${tool.name}_$name');
      }
      view.c.tool = Tool.lasso;
      final p = view.c.doc.pages.first;
      view.c.select(p.id, {p.els[3].id});
      await settle(t);
      await shot(t, 'selection_$name');
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await settle(t);
    });
  }

  testWidgets('a pen stroke lands on the page, undo takes it back, closing saves it', (t) async {
    await show(t, _Late((ids) => EditorScreen(ids['Calculus']!)), phone);
    final view = t.state<NoteViewState>(find.byType(NoteView));
    final before = view.c.page.els.length;
    await t.dragFrom(const Offset(120, 420), const Offset(160, 60));
    await settle(t);
    expect(view.c.page.els.length, before + 1);
    view.c.undo();
    expect(view.c.page.els.length, before);
    view.c.redo();
    await t.runAsync(view.finish);
    final saved = await t.runAsync(() => store.open(ids['Calculus']!));
    expect(saved!.pages.first.els.length, before + 1);
    await t.pumpWidget(const SizedBox());
    await settle(t);
  });

  testWidgets('a card turns and goes back into the schedule', (t) async {
    await show(t, const StudyPage(), phone);
    await t.tap(find.text('Review 3 cards'));
    await settle(t);
    await t.tap(find.text('Show answer'));
    await settle(t);
    await shot(t, 'review_phone');
    await t.tap(find.text('Good'));
    await settle(t);
    expect(dueIn(store.cards), 2);
  });

  testWidgets('a note in the trash can be brought back from its menu', (t) async {
    await show(t, const TrashPage(), phone);
    final id = store.items.firstWhere((i) => !i.isFolder && i.deleted == 0).id;
    await t.runAsync(() => store.trashItems([id]));
    await settle(t);
    await t.tap(find.byIcon(Icons.more_vert_rounded).first);
    await settle(t);
    expect(find.text('Delete for good'), findsOneWidget);
    await t.tap(find.text('Bring back'));
    await settle(t);
    expect(store[id]!.deleted, 0);
  });
}

class _Late extends StatelessWidget {
  const _Late(this.make);
  final Widget Function(Map<String, String>) make;
  @override
  Widget build(BuildContext context) => const SizedBox();
}
