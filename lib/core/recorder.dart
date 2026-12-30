import 'dart:async';
import 'dart:io';
import 'dart:math' as math;


import 'package:flutter/foundation.dart';
import 'package:record/record.dart';

import 'model.dart';
import 'native.dart';

/// Records speech and shows it as text while it is spoken.
/// Sound is kept as 16 kHz WAV because the same samples go to speech recognition.
/// shortcut: WAV needs about 115 MB an hour, move to AAC when that becomes a complaint.
class Recorder extends ChangeNotifier {
  static const _rate = 32000; // bytes per second

  AudioRecorder? _mic;
  RandomAccessFile? _out;
  StreamSubscription<Uint8List>? _sound;
  StreamSubscription<(String, bool)>? _words;
  int _bytes = 0, _marked = 0, _lineAt = -1;
  String file = '';
  int created = 0;
  bool paused = false, transcribing = false;
  bool get active => _mic != null;
  int get ms => _bytes * 1000 ~/ _rate;

  /// Loudness of the last moments, 0 to 1.
  final levels = <double>[];
  List<Line> lines = [];
  String partial = '';

  /// False when the microphone was not allowed.
  Future<bool> start(File target, {required String lang, required bool transcript}) async {
    if (active) return false;
    final mic = AudioRecorder();
    if (!await mic.hasPermission()) {
      await mic.dispose();
      return false;
    }
    _mic = mic;
    file = target.uri.pathSegments.last;
    created = DateTime.now().millisecondsSinceEpoch;
    _bytes = _marked = 0;
    _lineAt = -1;
    lines = [];
    partial = '';
    paused = false;
    levels.clear();
    try {
      _out = await target.open(mode: FileMode.write);
      _out!.writeFromSync(wavHeader(0));
      final s = await mic.startStream(const RecordConfig(
          encoder: AudioEncoder.pcm16bits, sampleRate: 16000, numChannels: 1, autoGain: true, noiseSuppress: true));
      _sound = s.listen(_take);
    } on Object {
      await _close();
      rethrow;
    }
    await Native.keepAwake(true);
    await Native.recording(true);
    if (transcript) {
      _words = Native.speech().listen(_hear, onError: (_) {});
      transcribing = await Native.startSpeech(lang);
    }
    notifyListeners();
    return true;
  }

  void _take(Uint8List b) {
    if (paused || _out == null) return;
    _out!.writeFromSync(b);
    _bytes += b.length;
    // Keep the length in the file right, so a crash loses seconds and not the lecture.
    if (_bytes - _marked > _rate * 5) _mark();
    if (transcribing) Native.feedSpeech(b);
    var peak = 0;
    final d = ByteData.sublistView(b);
    for (var i = 0; i + 1 < b.length; i += 16) {
      peak = math.max(peak, d.getInt16(i, Endian.little).abs());
    }
    levels.add(math.sqrt(peak / 32768));
    if (levels.length > 60) levels.removeAt(0);
    notifyListeners();
  }

  void _mark() {
    _marked = _bytes;
    _out!
      ..setPositionSync(0)
      ..writeFromSync(wavHeader(_bytes))
      ..setPositionSync(44 + _bytes);
  }

  void _hear((String, bool) e) {
    final (text, done) = e;
    if (_lineAt < 0) _lineAt = math.max(0, ms - 1200);
    if (done) {
      lines = [...lines, Line(_lineAt, text)];
      partial = '';
      _lineAt = -1;
    } else {
      partial = text;
    }
    notifyListeners();
  }

  /// Goes on listening in another language.
  Future<void> changeLanguage(String lang) async {
    if (partial.isNotEmpty) _hear((partial, true));
    _words ??= Native.speech().listen(_hear, onError: (_) {});
    transcribing = await Native.startSpeech(lang);
    notifyListeners();
  }

  Future<void> pause() async {
    paused = !paused;
    paused ? await _mic?.pause() : await _mic?.resume();
    notifyListeners();
  }

  Future<Clip> stop(String name) async {
    if (partial.isNotEmpty) lines = [...lines, Line(math.max(_lineAt, 0), partial)];
    final clip = Clip(file, name, ms, created, lines: lines);
    await _close();
    notifyListeners();
    return clip;
  }

  Future<void> _close() async {
    final mic = _mic;
    _mic = null;
    await _sound?.cancel();
    await _words?.cancel();
    _sound = null;
    _words = null;
    if (transcribing) await Native.stopSpeech();
    transcribing = false;
    partial = '';
    try {
      await mic?.stop();
      await mic?.dispose();
    } finally {
      if (_out != null) {
        _mark();
        await _out!.close();
        _out = null;
      }
      await Native.recording(false);
      await Native.keepAwake(false);
    }
  }
}

Uint8List wavHeader(int bytes) {
  final d = ByteData(44);
  void tag(int at, String s) {
    for (var i = 0; i < 4; i++) {
      d.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  d.setUint32(4, 36 + bytes, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  d
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, 16000, Endian.little)
    ..setUint32(28, 32000, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little);
  tag(36, 'data');
  d.setUint32(40, bytes, Endian.little);
  return d.buffer.asUint8List();
}
