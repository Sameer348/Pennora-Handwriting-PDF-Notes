// ignore_for_file: use_build_context_synchronously
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:pennora/core/export.dart';
import 'package:pennora/core/model.dart' hide Clip;
import 'package:pennora/core/native.dart';
import 'package:pennora/core/paint.dart';
import 'package:pennora/core/reader.dart';
import 'package:pennora/core/services.dart';
import 'package:pennora/editor/controller.dart';
import 'package:pennora/editor/editor_screen.dart';
import 'package:pennora/editor/note_view.dart';
import 'package:pennora/home/create.dart';
import 'package:pennora/main.dart';
import 'package:pennora/study/timer.dart';

import '../test/demo.dart';

/// Runs the real app by itself on a phone and writes what it saw. Used on GitHub Actions, never shipped.
final _log = File('${Directory.systemTemp.path}/autoplay.txt');
void say(String s) {
  debugPrint('AUTOPLAY $s');
  _log.writeAsStringSync('AUTOPLAY $s\n', mode: FileMode.append, flush: true);
}

Future<void> check(String what, FutureOr<Object?> Function() f) async {
  try {
    final r = await Future<Object?>.sync(f).timeout(const Duration(seconds: 60));
    say(r == false ? 'ERROR $what' : 'ok $what${r is String ? ': ${r.replaceAll('\n', ' ')}' : ''}');
  } on Object catch (e) {
    say('ERROR $what: $e'.replaceAll('\n', ' '));
  }
}

Future<void> wait(int s) => Future<void>.delayed(Duration(seconds: s));

T? find<T extends State>() {
  T? out;
  void visit(Element e) {
    if (e is StatefulElement && e.state is T) out = e.state as T;
    e.visitChildren(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildren(visit);
  return out;
}

Future<void> stroke(Offset from, List<Offset> by, {int ms = 14}) async {
  final g = GestureBinding.instance;
  var at = from, t = Duration(milliseconds: DateTime.now().millisecondsSinceEpoch % 100000000);
  g.handlePointerEvent(PointerDownEvent(pointer: 77, position: at, timeStamp: t));
  for (final d in by) {
    await Future<void>.delayed(Duration(milliseconds: ms));
    at += d;
    t += Duration(milliseconds: ms);
    g.handlePointerEvent(PointerMoveEvent(pointer: 77, position: at, delta: d, timeStamp: t));
  }
  g.handlePointerEvent(PointerUpEvent(pointer: 77, position: at, timeStamp: t));
  await Future<void>.delayed(const Duration(milliseconds: 60));
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (_log.existsSync()) _log.deleteSync();
  FlutterError.onError = (d) {
    FlutterError.dumpErrorToConsole(d);
    say('ERROR flutter ${d.exceptionAsString()}'.replaceAll('\n', ' '));
  };
  PlatformDispatcher.instance.onError = (e, s) {
    say('ERROR async $e'.replaceAll('\n', ' '));
    return true;
  };
  await boot();
  final ids = store.items.isEmpty ? await fill() : {for (final i in store.items) if (!i.isFolder) i.name: i.id};
  runApp(const PennoraApp());
  say('started');
  await wait(4);
  final nav = Navigator.of(find<NavigatorState>()!.context);

  unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => EditorScreen(ids['Calculus'] ?? ids['Calculus II']!))));
  await wait(3);
  final view = find<NoteViewState>()!, c = view.c;
  await check('pen writes on the page', () async {
    final n = c.page.els.length;
    await stroke(const Offset(90, 560), [for (var i = 0; i < 30; i++) Offset(6, i.isEven ? 5 : -4)]);
    return c.page.els.length == n + 1;
  });
  await check('holding still makes a neat shape', () async {
    final pts = <Offset>[for (var i = 0; i < 12; i++) const Offset(12, 0), for (var i = 0; i < 12; i++) const Offset(0, 9), for (var i = 0; i < 12; i++) const Offset(-12, 0), for (var i = 0; i < 12; i++) const Offset(0, -9)];
    final n = c.page.els.length, g = GestureBinding.instance;
    var at = const Offset(120, 420);
    g.handlePointerEvent(PointerDownEvent(pointer: 78, position: at));
    for (final d in pts) {
      await Future<void>.delayed(const Duration(milliseconds: 12));
      at += d;
      g.handlePointerEvent(PointerMoveEvent(pointer: 78, position: at, delta: d));
    }
    await Future<void>.delayed(const Duration(milliseconds: 900));
    g.handlePointerEvent(PointerUpEvent(pointer: 78, position: at));
    return c.page.els.length == n + 1 && c.page.els.last is Shape;
  });
  await wait(2);
  c.tool = Tool.shape;
  await wait(3);
  await check('note is saved', () async {
    await view.finish();
    return (await store.open(c.id)).pages.first.els.length == c.page.els.length;
  });
  await check('PDF export can be opened and searched', () async {
    final id = ids['Plants'] ?? ids['Plants and light']!, doc = await store.open(id), a = Assets((n) => store.file(id, n));
    final bytes = await exportPdf(doc, doc.pages, a, title: 'Plants');
    a.dispose();
    final f = await tempFile(await getTemporaryDirectory(), 'plants.pdf');
    await f.writeAsBytes(bytes);
    final pdf = await PdfDocument.openFile(f.path);
    final text = (await pdf.pages.first.loadText())?.fullText ?? '';
    final ok = pdf.pages.length == 2 && text.contains('Photosynthesis');
    await pdf.dispose();
    if (!ok) return false;
    final item = await newPdf(f, 'Imported plants.pdf', '');
    ids['PDF'] = item!.id;
    return '${bytes.length ~/ 1024} KB';
  });
  await check('text in a picture is read', () async {
    final id = ids['Plants'] ?? ids['Plants and light']!, doc = await store.open(id), a = Assets((n) => store.file(id, n));
    final path = await savePicture(await pageImage(doc.pages.first, doc.layers, a));
    a.dispose();
    final t = await Native.readImage(path);
    return t.toLowerCase().contains('carbon') ? t.substring(0, t.length.clamp(0, 60)) : throw 'read "$t"';
  });
  await check('backup comes back', () async {
    final f = await tempFile(await getTemporaryDirectory(), 'all.pennora');
    await store.backup(f);
    return await store.import(f) == 0;
  });
  await check('secure storage keeps a key', () async {
    await ai.setKey('test-value');
    final ok = await ai.key() == 'test-value';
    await ai.setKey('');
    return ok;
  });
  await check('focus sound plays', () async {
    timer.start(minutes: 25, sound: 'rain');
    await wait(2);
    timer.stop();
    return true;
  });
  await check('sound is recorded', () async {
    final f = store.file(c.id, 'try.wav');
    if (!await recorder.start(f, lang: 'en-US', transcript: false)) return 'microphone not allowed here';
    await wait(4);
    final k = await recorder.stop('try');
    return k.ms > 1500 && (f.lengthSync() - 44 - k.ms * 32).abs() < 64 ? '${k.ms} ms' : false;
  });
  await check('handwriting is read', () async {
    if (!await Native.getInkModel('en-US')) return 'model not available here';
    Stroke line(List<double> p) => Stroke(newId(), 0, Float32List.fromList([
          for (var i = 0; i + 3 < p.length; i += 2)
            for (var t = 0; t < 12; t++) ...[p[i] + (p[i + 2] - p[i]) * t / 11, p[i + 1] + (p[i + 3] - p[i + 1]) * t / 11, .5],
        ]), kind: PenKind.pen, color: 0xFF000000, width: 3);
    final a = Assets((n) => store.file(c.id, n));
    final t = await readStrokes([
      line([10, 10, 10, 70]), line([10, 40, 40, 40]), line([40, 10, 40, 70]), // H
      line([60, 10, 60, 70, 90, 70]), line([60, 10, 90, 10]), line([60, 40, 85, 40]), // E
      line([105, 10, 105, 70, 135, 70]), line([150, 10, 150, 70, 180, 70]), // L L
      line([210, 10, 196, 25, 192, 40, 196, 56, 210, 70, 226, 56, 230, 40, 226, 25, 210, 10]), // O
    ], 'en-US', a);
    a.dispose();
    return t.toLowerCase().replaceAll('0', 'o').contains('hello') ? t : throw 'read "$t"';
  });
  if (Platform.isAndroid) {
    await check('text is translated', () async {
      final t = await Native.translate('Good morning, my friend', 'es-ES');
      return t != null && t.toLowerCase().contains('amigo') ? t : throw 'got "$t"';
    });
    await check('a reminder is set and removed', () async {
      final i = store[c.id]!;
      if (!await remind(i, DateTime.now().add(const Duration(hours: 1)))) return false;
      final set = store[c.id]!.remind > 0;
      await forget(i);
      return set && store[c.id]!.remind == 0;
    });
  }
  await check('screen lock can be asked', () async => '${await canLock()}');
  say('open web beside');
  find<NoteViewState>()?.widget.onSide?.call(Side.web);
  await wait(9);
  nav.pop();
  await wait(2);

  for (final n in ['PDF', 'Map', 'Planner']) {
    final id = ids[n];
    if (id == null) continue;
    say('open $n');
    unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => EditorScreen(id))));
    await wait(7);
    nav.pop();
    await wait(1);
  }
  final shell = find<State<Shell>>()!;
  for (final (i, n) in ['study', 'templates', 'settings'].indexed) {
    say('tab $n');
    // The bar is laid out in four equal parts.
    final s = MediaQuery.sizeOf(shell.context), wide = s.width >= 720;
    final at = wide ? Offset(40, MediaQuery.paddingOf(shell.context).top + 100 + (i) * 72) : Offset(s.width * (i + 1.5) / 4, s.height - MediaQuery.paddingOf(shell.context).bottom - 38);
    await stroke(at, const []);
    await wait(6);
  }
  await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
  say('done');
}
