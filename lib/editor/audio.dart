import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../core/ai.dart';
import '../core/export.dart';
import '../core/model.dart';
import '../core/services.dart';
import '../core/theme.dart';
import 'controller.dart';
import 'sheets.dart';

/// Plays a note's recordings and fades ink that was written later.
class NotePlayer extends ChangeNotifier {
  NotePlayer(this.c) {
    _subs = [
      _p.onPositionChanged.listen((d) {
        at = d.inMilliseconds;
        _head();
      }),
      _p.onPlayerStateChanged.listen((s) {
        playing = s == PlayerState.playing;
        notifyListeners();
      }),
      _p.onPlayerComplete.listen((_) {
        at = 0;
        c.playhead = null;
        c.touch();
        notifyListeners();
      }),
    ];
  }
  final NoteController c;
  final _p = AudioPlayer();
  late final List<StreamSubscription<Object?>> _subs;
  Clip? clip;
  int at = 0, length = 1;
  double rate = 1;
  bool playing = false;

  void _head() {
    final k = clip;
    if (k == null) return;
    c.playhead = k.created + at;
    c.touch();
    notifyListeners();
  }

  Future<void> open(Clip k, {int from = 0, bool play = true}) async {
    if (clip?.file != k.file) {
      final f = store.file(c.id, k.file);
      if (!f.existsSync()) return;
      length = math.max(1, lengthOf(k, f));
      await _p.setSource(DeviceFileSource(f.path));
    }
    clip = k;
    await seek(from);
    if (play) {
      await _p.resume();
      await _p.setPlaybackRate(rate);
    }
    notifyListeners();
  }

  Future<void> toggle() async {
    if (playing) return _p.pause();
    final k = clip;
    if (k == null) return;
    // After the end the player has let go of the file.
    if (_p.state == PlayerState.completed) await _p.setSource(DeviceFileSource(store.file(c.id, k.file).path));
    await _p.resume();
    await _p.setPlaybackRate(rate);
  }

  Future<void> seek(int ms) async {
    at = ms.clamp(0, length);
    await _p.seek(Duration(milliseconds: at));
    _head();
  }

  Future<void> faster() async {
    const steps = [1.0, 1.25, 1.5, 2.0, .75];
    rate = steps[(steps.indexOf(rate) + 1) % steps.length];
    if (playing) await _p.setPlaybackRate(rate);
    notifyListeners();
  }

  Future<void> close() async {
    clip = null;
    c.playhead = null;
    await _p.stop();
    c.touch();
    notifyListeners();
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _p.dispose();
    super.dispose();
  }
}

/// A recording that was cut off by a crash has no length yet; the file knows it.
int lengthOf(Clip k, File f) => k.ms > 0 ? k.ms : math.max(0, f.lengthSync() - 44) * 1000 ~/ 32000;

class _Bar extends StatelessWidget {
  const _Bar({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surface,
    elevation: 2,
    shadowColor: Colors.black38,
    borderRadius: BorderRadius.circular(18),
    child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4), child: child),
  );
}

class PlayerBar extends StatelessWidget {
  const PlayerBar(this.p, {super.key, required this.onText});
  final NotePlayer p;
  final VoidCallback onText;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: p,
    builder: (context, _) => p.clip == null
        ? const SizedBox.shrink()
        : _Bar(
            child: Row(children: [
              IconButton.filled(
                  tooltip: p.playing ? 'Pause' : 'Play',
                  onPressed: p.toggle,
                  icon: Icon(p.playing ? Icons.pause_rounded : Icons.play_arrow_rounded)),
              Expanded(
                child: Slider(
                    value: p.at.clamp(0, p.length).toDouble(),
                    max: p.length.toDouble(),
                    semanticFormatterCallback: (v) => clock(v.round()),
                    onChanged: (v) => p.seek(v.round())),
              ),
              Text(clock(p.at), style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
              TextButton(onPressed: p.faster, child: Text('${p.rate == p.rate.roundToDouble() ? p.rate.round() : p.rate}×')),
              IconButton(tooltip: 'Transcript', onPressed: onText, icon: const Icon(Icons.subject_rounded)),
              IconButton(tooltip: 'Close player', onPressed: p.close, icon: const Icon(Icons.close_rounded)),
            ]),
          ),
  );
}

class RecordBar extends StatelessWidget {
  const RecordBar({super.key, required this.onStop, required this.onLanguage});
  final VoidCallback onStop, onLanguage;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: recorder,
    builder: (context, _) {
      final cs = Theme.of(context).colorScheme;
      final said = [if (recorder.lines.isNotEmpty) recorder.lines.last.text, recorder.partial].join(' ').trim();
      return _Bar(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            const SizedBox(width: 8),
            Icon(Icons.circle, size: 12, color: recorder.paused ? cs.outline : cs.error),
            const SizedBox(width: 8),
            Text(clock(recorder.ms),
                style: const TextStyle(fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()])),
            const SizedBox(width: 10),
            Expanded(
              child: SizedBox(
                height: 28,
                child: Draw((c, s) {
                  final n = (s.width / 5).floor(), l = recorder.levels;
                  final paint = Paint()
                    ..color = cs.primary
                    ..strokeWidth = 3
                    ..strokeCap = StrokeCap.round;
                  for (var i = 0; i < n; i++) {
                    final k = l.length - n + i, v = k < 0 ? .04 : math.max(.04, l[k]);
                    final x = i * 5.0 + 2;
                    c.drawLine(Offset(x, s.height * (.5 - v / 2)), Offset(x, s.height * (.5 + v / 2)), paint);
                  }
                }),
              ),
            ),
            IconButton(tooltip: 'Spoken language', onPressed: onLanguage, icon: const Icon(Icons.translate_rounded)),
            IconButton(
                tooltip: recorder.paused ? 'Go on recording' : 'Pause recording',
                onPressed: recorder.pause,
                icon: Icon(recorder.paused ? Icons.mic_rounded : Icons.pause_rounded)),
            IconButton.filled(
                tooltip: 'Stop recording',
                style: IconButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError),
                onPressed: onStop,
                icon: const Icon(Icons.stop_rounded)),
          ]),
          if (said.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
              child: SizedBox(
                height: 40,
                width: double.infinity,
                child: SingleChildScrollView(reverse: true, child: Text(said)),
              ),
            ),
        ]),
      );
    },
  );
}

/// Recordings of a note with their text.
class ClipsSheet extends StatefulWidget {
  const ClipsSheet(this.p, {super.key, required this.onInsert, this.onAsk});
  final NotePlayer p;

  /// Puts text on the page.
  final ValueChanged<String> onInsert;
  final ValueChanged<String>? onAsk;
  @override
  State<ClipsSheet> createState() => _ClipsSheetState();
}

class _ClipsSheetState extends State<ClipsSheet> {
  NoteController get c => widget.p.c;
  late String? open = widget.p.clip?.file ?? c.doc.clips.lastOrNull?.file;

  void _put(Clip k) => c.setClips([for (final x in c.doc.clips) x.file == k.file ? k : x]);

  Future<void> _more(String v, Clip k) async {
    final text = [for (final l in k.lines) l.text].join('\n');
    switch (v) {
      case 'name':
        final n = await askText(context, 'Recording name', initial: k.name);
        if (n != null && n.isNotEmpty) _put(k.copy(name: n));
      case 'text' || 'sound':
        final File f;
        if (v == 'sound') {
          f = await tempFile(await getTemporaryDirectory(), '${fileName(k.name)}.wav');
          await store.file(c.id, k.file).copy(f.path);
        } else {
          f = await tempFile(await getTemporaryDirectory(), '${fileName(k.name)}.txt');
          await f.writeAsString([for (final l in k.lines) '[${clock(l.at)}] ${l.text}'].join('\n'));
        }
        if (mounted) await share(context, [f]);
      case 'points':
        Navigator.pop(context);
        widget.onInsert(keyPoints(text).map((s) => '• $s').join('\n'));
      case 'ask':
        Navigator.pop(context);
        widget.onAsk?.call(text);
      case 'delete':
        if (!await confirm(context, 'Delete this recording?', 'The sound and its text are removed from the note.', 'Delete')) return;
        if (widget.p.clip?.file == k.file) await widget.p.close();
        c.setClips([for (final x in c.doc.clips) if (x.file != k.file) x]);
        await c.save();
        final f = store.file(c.id, k.file);
        if (await f.exists()) await f.delete();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([c, widget.p]),
    builder: (context, _) {
      final clips = [for (final k in c.doc.clips) if (!(recorder.active && k.file == recorder.file)) k];
      final cs = Theme.of(context).colorScheme;
      return Column(mainAxisSize: MainAxisSize.min, children: [
        const SheetTitle('Recordings'),
        if (clips.isEmpty)
          const Padding(
              padding: EdgeInsets.fromLTRB(24, 8, 24, 40),
              child: Text('Tap the microphone to record. What you write meanwhile stays tied to the sound.')),
        Flexible(
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.only(bottom: 24), children: [
            for (final k in clips) ...[
              ListTile(
                selected: k.file == open,
                leading: IconButton.filledTonal(
                    tooltip: 'Play ${k.name}',
                    onPressed: () => widget.p.clip?.file == k.file ? widget.p.toggle() : widget.p.open(k),
                    icon: Icon(widget.p.clip?.file == k.file && widget.p.playing ? Icons.pause_rounded : Icons.play_arrow_rounded)),
                title: Text(k.name),
                subtitle: Text('${ago(k.created)}, ${clock(k.ms)}'),
                onTap: () => setState(() => open = open == k.file ? null : k.file),
                trailing: PopupMenuButton<String>(
                  onSelected: (v) => _more(v, k),
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'name', child: Text('Rename')),
                    const PopupMenuItem(value: 'sound', child: Text('Share the sound')),
                    if (k.lines.isNotEmpty) ...[
                      const PopupMenuItem(value: 'text', child: Text('Share the text')),
                      const PopupMenuItem(value: 'points', child: Text('Put key points on the page')),
                      if (widget.onAsk != null) const PopupMenuItem(value: 'ask', child: Text('Ask AI about it')),
                    ],
                    const PopupMenuItem(value: 'delete', child: Text('Delete')),
                  ],
                ),
              ),
              if (k.file == open)
                if (k.lines.isEmpty)
                  const Padding(
                      padding: EdgeInsets.fromLTRB(72, 0, 24, 12),
                      child: Text('No text for this one. Live text needs Android 13 or iOS 16 and a language your phone can hear.'))
                else
                  for (final (i, l) in k.lines.indexed)
                    ListTile(
                      dense: true,
                      contentPadding: const EdgeInsets.only(left: 24, right: 12),
                      leading: Text(clock(l.at), style: TextStyle(color: cs.primary, fontWeight: FontWeight.w700)),
                      title: Text(l.text,
                          style: TextStyle(
                              fontSize: 15,
                              fontWeight: widget.p.clip?.file == k.file &&
                                      widget.p.at >= l.at &&
                                      (i + 1 == k.lines.length || widget.p.at < k.lines[i + 1].at)
                                  ? FontWeight.w700
                                  : FontWeight.w400)),
                      onTap: () => widget.p.open(k, from: l.at),
                      trailing: IconButton(
                          tooltip: 'Correct this line',
                          icon: const Icon(Icons.edit_rounded, size: 18),
                          onPressed: () async {
                            final t = await askText(context, 'Correct the text', initial: l.text, lines: 3);
                            if (t == null) return;
                            _put(k.copy(lines: [
                              for (final (n, x) in k.lines.indexed) if (n != i) x else if (t.isNotEmpty) Line(x.at, t),
                            ]));
                          }),
                    ),
            ],
          ]),
        ),
      ]);
    },
  );
}
