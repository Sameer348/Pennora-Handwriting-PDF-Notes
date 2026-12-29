import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';

import '../core/native.dart';
import '../core/recorder.dart';
import '../core/services.dart';
import '../core/theme.dart';

/// Loops that are computed, not recorded.
const sounds = {'none': 'Silence', 'rain': 'Rain', 'waves': 'Waves', 'brown': 'Deep hum', 'wind': 'Wind'};

/// Sixteen seconds of soft noise as a WAV file that loops without a click.
Uint8List noise(String kind) {
  const rate = 16000, n = rate * 16, fade = rate;
  final rng = math.Random(7), raw = Float64List(n + fade);
  var brown = 0.0, low = 0.0, low2 = 0.0;
  for (var i = 0; i < raw.length; i++) {
    final w = rng.nextDouble() * 2 - 1, t = i / rate;
    brown = (brown + .02 * w) / 1.02;
    low += .12 * (w - low);
    low2 += .03 * (w - low2);
    raw[i] = switch (kind) {
      'rain' => low * .55 + (rng.nextInt(700) == 0 ? w * .5 : 0),
      'waves' => (low * .5 + brown * 1.6) * (.35 + .65 * math.pow(math.sin(math.pi * t / 8), 2)),
      'wind' => low2 * 2.2 * (.5 + .5 * math.pow(math.sin(math.pi * t / 16 + .6), 2)),
      _ => brown * 3,
    };
  }
  final out = ByteData(n * 2);
  for (var i = 0; i < n; i++) {
    // The end runs into the start, so the loop has no seam.
    final k = i < fade ? i / fade : 1.0;
    final v = i < fade ? raw[i] * k + raw[n + i] * (1 - k) : raw[i];
    out.setInt16(i * 2, (v.clamp(-1, 1) * 24000).round(), Endian.little);
  }
  return Uint8List.fromList([...wavHeader(n * 2), ...out.buffer.asUint8List()]);
}

/// One countdown for the whole app: study rounds with breaks, or an exam.
class StudyTimer extends ChangeNotifier {
  StudyTimer([this._now = DateTime.now]);
  final DateTime Function() _now;

  Timer? _tick;
  AudioPlayer? _player;
  DateTime? _ends;
  int _left = 0, total = 0, round = 0, rounds = 0;
  bool onBreak = false, exam = false;
  String sound = 'none';

  bool get active => total > 0;
  bool get running => _ends != null;
  int get left => running ? math.max(0, _ends!.difference(_now()).inSeconds) : _left;

  void start({required int minutes, int rounds = 1, bool exam = false, String sound = 'none'}) {
    this.rounds = rounds;
    this.exam = exam;
    this.sound = sound;
    round = 1;
    onBreak = false;
    _begin(minutes);
    _play();
  }

  void _begin(int minutes) {
    total = minutes * 60;
    _ends = _now().add(Duration(seconds: total));
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => check());
    Native.keepAwake(true);
    notifyListeners();
  }

  /// Moves on when the time is up. Called every second, and once more when the app comes back.
  void check() {
    if (!running) return;
    if (left > 0) return notifyListeners();
    _count();
    if (exam || !onBreak && round >= rounds) {
      ended = exam ? 'Time is up' : 'Well done, session finished';
      stop();
    } else if (onBreak) {
      onBreak = false;
      round++;
      _begin(prefs.number('focusMin', 25));
    } else {
      onBreak = true;
      _begin(prefs.number('breakMin', 5));
    }
    _bell();
  }

  /// Set once when a session ends, for a message on screen.
  String? ended;

  void _count() {
    if (exam || onBreak) return;
    final t = _now(), day = '${t.year}-${t.month}-${t.day}';
    if (prefs.text('focusDay') != day) {
      prefs.setText('focusDay', day);
      prefs.setNumber('focusToday', 0);
    }
    prefs.setNumber('focusToday', prefs.number('focusToday') + total ~/ 60);
    prefs.setNumber('focusAll', prefs.number('focusAll') + total ~/ 60);
  }

  void toggle() {
    if (running) {
      _left = left;
      _ends = null;
      _player?.pause();
    } else {
      _ends = _now().add(Duration(seconds: _left));
      _player?.resume();
    }
    notifyListeners();
  }

  void stop() {
    _tick?.cancel();
    _ends = null;
    total = _left = 0;
    _player?.dispose();
    _player = null;
    if (!recorder.active) Native.keepAwake(false);
    notifyListeners();
  }

  Future<void> setSound(String s) async {
    sound = s;
    notifyListeners();
    await _play();
  }

  Future<void> _play() async {
    await _player?.dispose();
    _player = null;
    if (sound == 'none' || !active) return;
    final p = _player = AudioPlayer();
    await p.setReleaseMode(ReleaseMode.loop);
    await p.play(BytesSource(noise(sound), mimeType: 'audio/wav'), volume: .6);
  }

  Future<void> _bell() async {
    const rate = 16000, n = rate * 2;
    final d = ByteData(n * 2);
    for (var i = 0; i < n; i++) {
      final t = i / rate;
      final v = (math.sin(2 * math.pi * 660 * t) + .5 * math.sin(2 * math.pi * 1320 * t)) * math.exp(-2.6 * t);
      d.setInt16(i * 2, (v * 11000).round(), Endian.little);
    }
    final p = AudioPlayer();
    await p.play(BytesSource(Uint8List.fromList([...wavHeader(n * 2), ...d.buffer.asUint8List()]), mimeType: 'audio/wav'));
    await Future<void>.delayed(const Duration(seconds: 3));
    await p.dispose();
  }
}

final timer = StudyTimer();

/// Small countdown that floats over the page.
class TimerPill extends StatelessWidget {
  const TimerPill({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: timer,
    builder: (context, _) {
      if (!timer.active) return const SizedBox.shrink();
      final cs = Theme.of(context).colorScheme, late = timer.exam && timer.left < 300;
      final fg = late ? cs.onError : cs.onSecondaryContainer;
      return Material(
        color: late ? cs.error : cs.secondaryContainer,
        borderRadius: BorderRadius.circular(16),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(width: 12),
          Icon(timer.exam ? Icons.assignment_rounded : timer.onBreak ? Icons.coffee_rounded : Icons.timer_rounded, size: 18, color: fg),
          const SizedBox(width: 6),
          Text(clock(timer.left * 1000),
              style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontFeatures: const [FontFeature.tabularFigures()])),
          IconButton(
              tooltip: timer.running ? 'Pause timer' : 'Go on',
              color: fg,
              onPressed: timer.toggle,
              icon: Icon(timer.running ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 20)),
          IconButton(tooltip: 'End timer', color: fg, onPressed: timer.stop, icon: const Icon(Icons.close_rounded, size: 20)),
        ]),
      );
    },
  );
}
