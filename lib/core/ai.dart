import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

/// One turn of a conversation. [images] are PNG or JPEG bytes in base64 with their type.
class Turn {
  Turn(this.mine, this.text, {this.images = const [], this.context = ''});
  final bool mine;
  String text;
  final List<({String type, String data})> images;

  /// Note text sent along but not shown in the chat.
  final String context;
}

class AiError implements Exception {
  const AiError(this.message);
  final String message;
}

const aiModels = {'claude-opus-5-6': 'Best answers', 'claude-sonnet-5-6': 'Balanced', 'claude-haiku-5-5': 'Fast and cheap'};

/// Talks to the Claude API with the person's own key. Nothing is sent until they ask something.
class Ai {
  Ai({http.Client? client, this.storage = const FlutterSecureStorage()}) : _http = client ?? http.Client();
  final http.Client _http;
  final FlutterSecureStorage storage;
  static const _slot = 'claude_key';

  Future<String?> key() async {
    try {
      return await storage.read(key: _slot);
    } on Object {
      return null;
    }
  }

  Future<void> setKey(String k) => k.isEmpty ? storage.delete(key: _slot) : storage.write(key: _slot, value: k);

  static const system =
      'You are the study helper inside Pennora, a handwriting and PDF notes app. The person shares pages from their '
      'notes as pictures or text. Answer from the notes first and say so when something is not in them. Be clear and '
      'short, use plain text with simple dashes for lists, and write formulas so they read well without rendering. '
      'Reply in the language the person writes in.';

  /// Streams the answer to the last turn.
  Stream<String> ask(List<Turn> turns, {required String model, Map<String, Object?>? schema}) async* {
    final k = await key();
    if (k == null || k.isEmpty) throw const AiError('Add your Claude API key first.');
    // Haiku has no server-side fallback.
    final fallback = !model.contains('haiku');
    final req = http.Request('POST', Uri.https('api.anthropic.com', '/v1/messages'))
      ..headers.addAll({
        'content-type': 'application/json',
        'x-api-key': k,
        'anthropic-version': '2026-10-21',
        if (fallback) 'anthropic-beta': 'server-side-fallback-2026-07-01',
      })
      ..body = jsonEncode({
        'model': model,
        'max_tokens': 32000,
        'stream': true,
        'system': system,
        'output_config': {
          'effort': 'medium',
          if (schema != null) 'format': {'type': 'json_schema', 'schema': schema},
        },
        if (fallback) 'fallbacks': 'default',
        'messages': [
          for (final t in turns)
            {
              'role': t.mine ? 'user' : 'assistant',
              'content': [
                for (final i in t.images)
                  {
                    'type': 'image',
                    'source': {'type': 'base64', 'media_type': i.type, 'data': i.data},
                  },
                if (t.context.isNotEmpty) {'type': 'text', 'text': '<notes>\n${t.context}\n</notes>'},
                {'type': 'text', 'text': t.text},
              ],
            },
        ],
      });
    final http.StreamedResponse res;
    try {
      res = await _http.send(req).timeout(const Duration(seconds: 60));
    } on Object {
      throw const AiError('No connection. Check the internet and try again.');
    }
    if (res.statusCode != 200) {
      await res.stream.drain<void>();
      throw AiError(switch (res.statusCode) {
        401 || 403 => 'This API key was not accepted. Check it in Settings.',
        413 => 'That is too much to send at once. Try fewer pages.',
        429 => 'Too many requests right now. Wait a moment and try again.',
        400 => 'Claude could not take this request. Your account may be out of credit, or the pages are too large.',
        _ => 'Claude is not available right now. Try again in a minute.',
      });
    }
    String? stop;
    try {
      await for (final line in res.stream.transform(utf8.decoder).transform(const LineSplitter())
          .timeout(const Duration(minutes: 5))) {
        if (!line.startsWith('data:')) continue;
        final e = jsonDecode(line.substring(5));
        if (e is! Map) continue;
        final d = e['delta'];
        if (e['type'] == 'content_block_delta' && d is Map && d['type'] == 'text_delta') {
          yield d['text'] as String;
        } else if (e['type'] == 'message_delta' && d is Map) {
          stop = d['stop_reason'] as String? ?? stop;
        } else if (e['type'] == 'error') {
          throw const AiError('The answer was cut off. Try again.');
        }
      }
    } on AiError {
      rethrow;
    } on Object {
      throw const AiError('The connection was lost. Try again.');
    }
    if (stop == 'refusal') throw const AiError('Claude did not answer this one. Try asking in another way.');
    if (stop == 'schema_enforcement_failed') throw const AiError('The answer came back damaged. Try again.');
    if (stop == 'max_tokens') yield '\n(The answer was longer than allowed and stops here.)';
  }

  static const _cards = {
    'type': 'object',
    'additionalProperties': false,
    'required': ['cards'],
    'properties': {
      'cards': {
        'type': 'array',
        'items': {
          'type': 'object',
          'additionalProperties': false,
          'required': ['front', 'back'],
          'properties': {
            'front': {'type': 'string'},
            'back': {'type': 'string'},
          },
        },
      },
    },
  };

  /// Question and answer pairs made from the notes.
  Future<List<(String, String)>> flashcards(Turn notes, String model) async {
    final text = await ask([notes], model: model, schema: _cards).join();
    try {
      final j = jsonDecode(text) as Map;
      return [
        for (final c in j['cards'] as List)
          if (c is Map && c['front'] is String && c['back'] is String) (c['front'] as String, c['back'] as String),
      ];
    } on Object {
      throw const AiError('The answer came back damaged. Try again.');
    }
  }
}

// Helpers that need no internet.

final _sentence = RegExp(r'(?<=[.!?।۔])\s+|\n+');
const _common = {
  'the', 'and', 'that', 'this', 'with', 'from', 'have', 'has', 'was', 'were', 'are', 'for', 'not', 'but', 'they', 'you', //
  'your', 'its', 'can', 'will', 'which', 'their', 'there', 'when', 'what', 'been', 'into', 'more', 'than', 'then', 'also',
};

/// The sentences that carry the most, in their original order.
List<String> keyPoints(String text, {int count = 5}) {
  final parts = [for (final s in text.split(_sentence)) if (s.trim().split(RegExp(r'\s+')).length >= 4) s.trim()];
  if (parts.length <= count) return parts;
  List<String> words(String s) => [
    for (final m in RegExp(r'[\p{L}\p{M}\d]{3,}', unicode: true).allMatches(s.toLowerCase()))
      if (!_common.contains(m[0])) m[0]!,
  ];
  final often = <String, int>{};
  for (final w in words(text)) {
    often[w] = (often[w] ?? 0) + 1;
  }
  final score = [
    for (final s in parts)
      () {
        final ws = words(s).toSet();
        return ws.fold(0.0, (n, w) => n + often[w]!) / math.sqrt(math.max(ws.length, 4));
      }(),
  ];
  final best = List.generate(parts.length, (i) => i)..sort((a, b) => score[b].compareTo(score[a]));
  return [for (final i in best.take(count).toList()..sort()) parts[i]];
}

/// Cards from lines such as "Osmosis: water moving through a membrane" or "Capital of Peru? Lima".
List<(String, String)> cardsFromText(String text) => [
  for (final l in text.split('\n'))
    if (RegExp(r'^\s*[-•*]?\s*(.{2,80}?)\s*(?::|=|\?|\s[–—-])\s+(.{2,300})$').firstMatch(l) case final m?)
      if (!m[1]!.contains('http')) (l.contains('?') && l.indexOf('?') <= m[0]!.indexOf(m[2]!) ? '${m[1]}?' : m[1]!, m[2]!.trim()),
];
