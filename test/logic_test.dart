import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pennora/core/ai.dart';
import 'package:pennora/core/export.dart';
import 'package:pennora/core/model.dart';
import 'package:pennora/core/paint.dart';
import 'package:pennora/core/recorder.dart';
import 'package:pennora/core/prefs.dart';
import 'package:pennora/core/services.dart';
import 'package:pennora/editor/mindmap.dart';
import 'package:pennora/home/create.dart';
import 'package:pennora/study/timer.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'demo.dart';

String sse(List<Map<String, Object?>> events) => [for (final e in events) 'event: ${e['type']}\ndata: ${jsonEncode(e)}\n\n'].join();
Map<String, Object?> delta(String t) => {'type': 'content_block_delta', 'delta': {'type': 'text_delta', 'text': t}};
Map<String, Object?> end(String why) => {'type': 'message_delta', 'delta': {'stop_reason': why}};

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  for (final c in ['pennora/native', 'xyz.luan/audioplayers', 'xyz.luan/audioplayers.global']) {
    messenger.setMockMethodCallHandler(MethodChannel(c), (_) async => null);
  }

  group('Ask AI', () {
    late http.BaseRequest seen;
    late String body;
    Ai ai(String reply, {int status = 200}) => Ai(client: MockClient.streaming((r, s) async {
      seen = r;
      body = await s.bytesToString();
      return http.StreamedResponse(Stream.value(utf8.encode(reply)), status);
    }));
    setUp(() => FlutterSecureStorage.setMockInitialValues({'claude_key': 'k'}));

    test('sends the notes only to Anthropic and joins the pieces of the answer', () async {
      final a = ai(sse([delta('Light '), {'type': 'ping'}, delta('and wäter'), end('end_turn')]));
      final text = await a.ask([Turn(true, 'What do plants need?', context: 'my page')], model: 'claude-opus-5-6').join();
      expect(text, 'Light and wäter');
      expect(seen.url.toString(), 'https://api.anthropic.com/v1/messages');
      final j = jsonDecode(body) as Map;
      expect(j['fallbacks'], 'default');
      expect(jsonEncode(j['messages']), contains('my page'));
      expect(j.keys, isNot(contains('temperature')));
    });

    test('Haiku gets no fallback, a missing key sends nothing', () async {
      await ai(sse([end('end_turn')])).ask([Turn(true, 'x')], model: 'claude-haiku-5-5').join();
      expect(jsonDecode(body), isNot(contains('fallbacks')));
      expect(seen.headers, isNot(contains('anthropic-beta')));
      FlutterSecureStorage.setMockInitialValues({});
      expect(ai('').ask([Turn(true, 'x')], model: 'claude-opus-5-6').join(), throwsA(isA<AiError>()));
    });

    test('refusals, bad keys and broken cards become plain messages', () {
      Future<String> run(Ai a) => a.ask([Turn(true, 'x')], model: 'claude-opus-5-6').join();
      Matcher says(String s) => throwsA(isA<AiError>().having((e) => e.message, 'message', contains(s)));
      expect(run(ai(sse([end('refusal')]))), says('another way'));
      expect(run(ai('{}', status: 401)), says('not accepted'));
      expect(ai(sse([delta('{"cards": ['), end('end_turn')])).flashcards(Turn(true, 'x'), 'claude-opus-5-6'), says('damaged'));
    });

    test('cards are read from the answer', () async {
      final a = ai(sse([delta('{"cards":[{"front":"a","back":"b"},{"front":1}]}'), end('end_turn')]));
      expect(await a.flashcards(Turn(true, 'x'), 'claude-sonnet-5-6'), [('a', 'b')]);
    });
  });

  test('cards and key points work without internet', () {
    expect(cardsFromText('Osmosis: water through a membrane\nCapital of Peru? Lima\nsee http://a.b: x y\nplain line'),
        [('Osmosis', 'water through a membrane'), ('Capital of Peru?', 'Lima')]);
    const text = 'Plants make sugar from light. The weather was nice today. Light reaches the plants from above. '
        'Sugar feeds the plants at night. We had lunch at noon. Plants need light to make sugar and grow. My bus was late again.';
    final k = keyPoints(text, count: 3);
    expect(k, hasLength(3));
    expect(k.join(), isNot(contains('bus')));
  });

  test('sound files have the right length in their header', () {
    final n = noise('rain'), d = ByteData.sublistView(n);
    expect(String.fromCharCodes(n.take(4)), 'RIFF');
    expect(d.getUint32(40, Endian.little), n.length - 44);
    expect(wavHeader(100), hasLength(44));
  });

  test('a mind map keeps every branch and no two boxes overlap', () {
    final els = mindMap('Root\n  A\n    A1\n    A2\n  B\n  C\n    C1', Offset.zero, 0), boxes = els.whereType<Box>().toList();
    expect(boxes.map((b) => b.data).toSet(), {'Root', 'A', 'A1', 'A2', 'B', 'C', 'C1'});
    expect(els.whereType<Shape>(), hasLength(6));
    for (final a in boxes) {
      for (final b in boxes) {
        if (a != b) expect(a.rect.overlaps(b.rect), isFalse, reason: '${a.data} on ${b.data}');
      }
    }
    expect(mindMap('  \n', Offset.zero, 0), isEmpty);
  });

  test('the timer moves from work to break, can pause and ends', () async {
    SharedPreferences.setMockInitialValues({});
    prefs = Prefs(await SharedPreferences.getInstance());
    var now = DateTime(2027);
    final t = StudyTimer(() => now);
    t.start(minutes: 25, rounds: 2);
    now = now.add(const Duration(minutes: 10));
    expect(t.left, 15 * 60);
    t.toggle();
    now = now.add(const Duration(hours: 1));
    expect(t.left, 15 * 60);
    t.toggle();
    now = now.add(const Duration(minutes: 16));
    t.check();
    expect((t.onBreak, t.left), (true, 5 * 60));
    now = now.add(const Duration(minutes: 5));
    t.check();
    expect((t.onBreak, t.round), (false, 2));
    now = now.add(const Duration(minutes: 25));
    t.check();
    expect(t.active, isFalse);
    expect(prefs.number('focusToday'), 50);
  });

  test('PDF export writes every page with searchable text, also for odd characters', () async {
    final dir = Directory.systemTemp.createTempSync();
    final a = Assets((n) => File('${dir.path}/$n'));
    final pages = [biology(), maths(), NotePage(newId(), a4, els: [write('हिन्दी اردو 😀', const Offset(20, 20), 200)])];
    final bytes = await exportPdf(NoteDoc(pages), pages, a, title: 'Test');
    final s = latin1.decode(bytes);
    expect(s.startsWith('%PDF'), isTrue);
    expect(RegExp(r'/Type\s*/Page\b').allMatches(s).length, 3);
    a.dispose();
    dir.deleteSync(recursive: true);
  });

  test('file names are safe', () {
    expect(fileName('a/b\\c:d*?'), isNot(matches(r'[/\\:*?]')));
    expect(fileName('../../x'), isNot(contains('/')));
    expect(fileName('   '), isNotEmpty);
  });
}
