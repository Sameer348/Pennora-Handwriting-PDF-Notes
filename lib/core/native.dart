import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'model.dart';

/// Recognition that the phone itself offers. The matching code is in MainActivity.kt and AppDelegate.swift.
abstract final class Native {
  static const _ch = MethodChannel('pennora/native');
  static const _speech = EventChannel('pennora/speech');

  static Future<T?> _call<T>(String m, [Object? args]) async {
    try {
      return await _ch.invokeMethod<T>(m, args);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Text in a picture, read on the device. Empty when nothing was found.
  static Future<String> readImage(String path) async => await _call<String>('readImage', path) ?? '';

  /// Reads handwriting. Android reads the pen strokes, iOS a picture of them ([picture] makes it when needed).
  static Future<String> readInk(List<Stroke> strokes, String lang, Future<String> Function() picture) async {
    if (strokes.isEmpty) return '';
    if (Platform.isIOS) {
      final path = await picture();
      try {
        return await readImage(path);
      } finally {
        await File(path).delete();
      }
    }
    final text = await _call<String>('readInk', {
      'lang': lang,
      'strokes': [
        for (final s in strokes) [for (var i = 0; i < s.points.length; i++) if (i % 3 != 2) s.points[i].toDouble()],
      ],
    });
    return text ?? '';
  }

  /// Gets the handwriting model for [lang] (Android). True when it is ready.
  static Future<bool> getInkModel(String lang) async =>
      Platform.isIOS || (await _call<bool>('inkModel', lang) ?? false);

  /// Android returns the translation; iOS opens Apple's own translation sheet and returns ''.
  static Future<String?> translate(String text, String to) => _call<String>('translate', {'text': text, 'to': to});

  /// Opens the system dictionary or a word lookup. False when there is none.
  static Future<bool> define(String word) async => await _call<bool>('define', word) ?? false;

  /// A still from a video file, as PNG.
  static Future<Uint8List?> videoFrame(String path, int ms) => _call<Uint8List>('videoFrame', {'path': path, 'ms': ms});

  /// A picture of part of the screen, for web video. [area] is in logical pixels.
  static Future<Uint8List?> snapshot(Rect area) =>
      _call<Uint8List>('snapshot', {'x': area.left, 'y': area.top, 'w': area.width, 'h': area.height});

  static Future<void> keepAwake(bool on) => _call<void>('keepAwake', on);

  /// Lets a recording go on when the app is left (Android; iOS does so by itself).
  static Future<void> recording(bool on) async {
    if (Platform.isAndroid) await _call<void>('recording', on);
  }

  /// Text spoken into 16 kHz mono samples that are passed to [feedSpeech].
  /// Each event is (text, final).
  static Stream<(String, bool)> speech() => _speech.receiveBroadcastStream().map((e) {
    final m = e as Map;
    return (m['text'] as String, m['final'] as bool);
  });
  static Future<bool> startSpeech(String lang) async => await _call<bool>('startSpeech', lang) ?? false;
  static Future<void> feedSpeech(Uint8List pcm) => _call<void>('feedSpeech', pcm);
  static Future<void> stopSpeech() => _call<void>('stopSpeech');

  /// Files that other apps asked us to open, copied to a temporary folder.
  static Future<List<String>> takeOpened() async => [...?(await _call<List<Object?>>('takeOpened'))?.whereType<String>()];

  /// Double tap or squeeze on an Apple Pencil.
  static void Function()? onPencilTap;
  static void Function()? onOpened;

  static void listen() => _ch.setMethodCallHandler((call) async {
    if (call.method == 'pencilTap') onPencilTap?.call();
    if (call.method == 'opened') onOpened?.call();
  });
}

/// Languages for reading handwriting, speech and translation.
const languages = <String, String>{
  'en-US': 'English', 'hi-IN': 'हिन्दी', 'ur-PK': 'اردو', 'es-ES': 'Español', 'fr-FR': 'Français', 'de-DE': 'Deutsch', //
  'it-IT': 'Italiano', 'pt-BR': 'Português', 'nl-NL': 'Nederlands', 'pl-PL': 'Polski', 'tr-TR': 'Türkçe', 'ru-RU': 'Русский',
  'uk-UA': 'Українська', 'ar-SA': 'العربية', 'id-ID': 'Indonesia', 'vi-VN': 'Tiếng Việt', 'th-TH': 'ไทย', 'ja-JP': '日本語',
  'ko-KR': '한국어', 'zh-CN': '中文', 'bn-BD': 'বাংলা', 'sv-SE': 'Svenska',
};
