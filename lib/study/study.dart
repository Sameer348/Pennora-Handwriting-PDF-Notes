import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/ai.dart';
import '../core/model.dart';
import '../core/services.dart';
import '../core/store.dart';
import '../core/theme.dart';
import '../editor/note_sheets.dart';
import '../editor/sheets.dart';
import '../home/create.dart';
import '../home/library.dart';
import 'timer.dart';

Map<String, List<Flashcard>> decks() {
  final out = <String, List<Flashcard>>{};
  for (final c in store.cards) {
    (out[c.deck] ??= []).add(c);
  }
  return out;
}

int dueIn(Iterable<Flashcard> l) => l.where((c) => c.due <= now()).length;

class StudyPage extends StatelessWidget {
  const StudyPage({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([store, prefs, thumbs]),
    builder: (context, _) {
      final cs = Theme.of(context).colorScheme, all = decks(), names = all.keys.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      final due = dueIn(store.cards), n = DateTime.now();
      final today = prefs.text('focusDay') == '${n.year}-${n.month}-${n.day}' ? prefs.number('focusToday') : 0;
      final exams = [for (final i in store.items) if (i.deleted == 0 && i.tags.contains('exam')) i]..sort((a, b) => b.modified.compareTo(a.modified));
      return Scaffold(
        body: CustomScrollView(slivers: [
          SliverAppBar.medium(title: const Text('Study'), backgroundColor: cs.surfaceContainerLowest),
          SliverList.list(children: [
            _Focus(today: today),
            _Head('Flashcards', 'New card', () => cardSheet(context)),
            if (all.isEmpty)
              const _Hint('Cover answers with study tape in a note and make cards from it in one tap, or write a card here.')
            else ...[
              if (due > 0)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                  child: FilledButton(
                      onPressed: () => _review(context, [for (final c in store.cards) if (c.due <= now()) c]),
                      child: Text(due == 1 ? 'Review 1 card' : 'Review $due cards')),
                ),
              for (final d in names)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                  leading: _Stack(covers[d.hashCode.abs() % 8]),
                  title: Text(d.isEmpty ? 'Cards' : d, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text('${all[d]!.length} card${all[d]!.length == 1 ? '' : 's'}'),
                  trailing: dueIn(all[d]!) == 0 ? const Icon(Icons.check_rounded) : Badge(label: Text('${dueIn(all[d]!)}'), backgroundColor: cs.primary, textColor: cs.onPrimary),
                  onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => DeckPage(d))),
                ),
            ],
            _Head('Exam practice', 'Add paper', () => importFiles(context, tags: const ['exam'], pdfOnly: true)),
            if (exams.isEmpty)
              const _Hint('Add a past paper as PDF, set the time, and write your answers on it. Any note with the tag "exam" shows up here.'),
            for (final i in exams)
              ItemRow(i,
                  onTap: () => openNote(context, i.id),
                  sub: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton.icon(
                      style: TextButton.styleFrom(padding: EdgeInsets.zero),
                      onPressed: () async {
                        await sheet<void>(context, const TimerSheet(exam: true));
                        if (timer.active && timer.exam && context.mounted) await openNote(context, i.id);
                      },
                      icon: const Icon(Icons.timer_rounded, size: 18),
                      label: const Text('Start with timer'),
                    ),
                  )),
            const SizedBox(height: 40),
          ]),
        ]),
      );
    },
  );
}

void _review(BuildContext context, List<Flashcard> l) =>
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => ReviewPage(l..shuffle()), fullscreenDialog: true));

class _Head extends StatelessWidget {
  const _Head(this.title, this.action, this.onTap);
  final String title, action;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 22, 12, 6),
    child: Row(children: [
      Expanded(child: Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
      TextButton(onPressed: onTap, child: Text(action)),
    ]),
  );
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
    child: Text(text, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
  );
}

class _Stack extends StatelessWidget {
  const _Stack(this.color);
  final Color color;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: 44,
    height: 44,
    child: Draw((c, s) {
      final r = RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: 34, height: 25), const Radius.circular(5));
      c.translate(22, 22);
      for (final (a, k) in [(-.28, .45), (-.1, .7), (.06, 1.0)]) {
        c.save();
        c.rotate(a);
        c.drawRRect(r, Paint()..color = Color.lerp(Colors.white, color, k)!);
        c.restore();
      }
    }, id: color),
  );
}

class _Focus extends StatelessWidget {
  const _Focus({required this.today});
  final int today;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: timer,
    builder: (context, _) {
      final cs = Theme.of(context).colorScheme, on = timer.active;
      const fg = Colors.white;
      return Container(
        margin: const EdgeInsets.fromLTRB(16, 4, 16, 0),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(color: cs.brightness == Brightness.dark ? const Color(0xFF14403E) : ink, borderRadius: BorderRadius.circular(24)),
        child: Row(children: [
          SizedBox.square(
            dimension: 104,
            child: Stack(fit: StackFit.expand, children: [
              CircularProgressIndicator(
                  value: on ? timer.left / timer.total : 1, strokeWidth: 9, strokeCap: StrokeCap.round, color: on ? glow : fg.withValues(alpha: .22), backgroundColor: fg.withValues(alpha: .18)),
              Center(
                child: Text(on ? clock(timer.left * 1000) : '${prefs.number('focusMin', 25)} min',
                    style: const TextStyle(color: fg, fontSize: 19, fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()])),
              ),
            ]),
          ),
          const SizedBox(width: 20),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(!on ? 'Focus' : timer.exam ? 'Exam running' : timer.onBreak ? 'Take a break' : 'Round ${timer.round} of ${timer.rounds}',
                  style: const TextStyle(color: fg, fontSize: 19, fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text('$today min today, ${prefs.number('focusAll')} in all', style: TextStyle(color: fg.withValues(alpha: .85))),
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 8, children: [
                FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: glow, foregroundColor: Colors.black87, minimumSize: const Size(64, 44)),
                    onPressed: on ? timer.toggle : () => sheet<void>(context, const TimerSheet()),
                    child: Text(!on ? 'Start' : timer.running ? 'Pause' : 'Go on')),
                if (on) ...[
                  TextButton(style: TextButton.styleFrom(foregroundColor: fg), onPressed: timer.stop, child: const Text('End')),
                  if (!timer.exam)
                    PopupMenuButton<String>(
                      tooltip: 'Background sound',
                      icon: const Icon(Icons.graphic_eq_rounded, color: fg),
                      onSelected: timer.setSound,
                      itemBuilder: (_) => [for (final s in sounds.entries) CheckedPopupMenuItem(value: s.key, checked: timer.sound == s.key, child: Text(s.value))],
                    ),
                ],
              ]),
            ]),
          ),
        ]),
      );
    },
  );
}

/// Writes or corrects a card. Picture cards only change their deck and words.
Future<void> cardSheet(BuildContext context, {String deck = '', Flashcard? card}) async {
  final d = TextEditingController(text: card?.deck ?? deck), f = TextEditingController(text: card?.front), b = TextEditingController(text: card?.back);
  final many = await sheet<bool>(
    context,
    StatefulBuilder(builder: (context, set) {
      final picture = card != null && card.image.isNotEmpty, ok = picture || f.text.trim().isNotEmpty && b.text.trim().isNotEmpty;
      return ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), children: [
        Text(card == null ? 'New card' : 'Edit card', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
        const SizedBox(height: 12),
        TextField(controller: d, decoration: const InputDecoration(labelText: 'Deck')),
        const SizedBox(height: 10),
        TextField(controller: f, minLines: 2, maxLines: 5, onChanged: (_) => set(() {}), decoration: const InputDecoration(labelText: 'Question')),
        const SizedBox(height: 10),
        TextField(controller: b, minLines: 2, maxLines: 5, onChanged: (_) => set(() {}), decoration: const InputDecoration(labelText: 'Answer')),
        const SizedBox(height: 14),
        FilledButton(onPressed: ok ? () => Navigator.pop(context, false) : null, child: const Text('Save')),
        if (card == null) TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Make many from a list')),
      ]);
    }),
  );
  if (many == null || !context.mounted) return;
  final name = d.text.trim();
  if (!many) {
    return store.putCards([
      card == null ? Flashcard(newId(), name, f.text.trim(), b.text.trim()) : card.edit(name, f.text.trim(), b.text.trim()),
    ]);
  }
  final t = await askText(context, 'One card on each line', lines: 7, ok: 'Make cards', hint: 'Osmosis: water moving through a membrane\nCapital of Peru? Lima');
  if (t == null || !context.mounted) return;
  final l = cardsFromText(t);
  if (l.isEmpty) return toast(context, 'Write each line as "question: answer".');
  await store.putCards([for (final (q, a) in l) Flashcard(newId(), name, q, a)]);
  if (context.mounted) toast(context, '${l.length} cards made');
}

class DeckPage extends StatefulWidget {
  const DeckPage(this.deck, {super.key});
  final String deck;
  @override
  State<DeckPage> createState() => _DeckPageState();
}

class _DeckPageState extends State<DeckPage> {
  late String deck = widget.deck;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      final l = [for (final c in store.cards) if (c.deck == deck) c]..sort((a, b) => a.due.compareTo(b.due));
      final due = [for (final c in l) if (c.due <= now()) c];
      return Scaffold(
        appBar: AppBar(title: Text(deck.isEmpty ? 'Cards' : deck), actions: [
          PopupMenuButton<String>(
            onSelected: (v) async {
              if (v == 'name') {
                final n = await askText(context, 'Deck name', initial: deck);
                if (n == null || n.isEmpty) return;
                await store.putCards([for (final c in l) c.edit(n, c.front, c.back)]);
                if (mounted) setState(() => deck = n);
              } else if (await confirm(context, 'Delete this deck?', 'All ${l.length} cards are removed. Your notes stay.', 'Delete')) {
                await store.removeCards([for (final c in l) c.id]);
                if (context.mounted) Navigator.pop(context);
              }
            },
            itemBuilder: (_) => const [PopupMenuItem(value: 'name', child: Text('Rename')), PopupMenuItem(value: 'delete', child: Text('Delete deck'))],
          ),
        ]),
        floatingActionButton: FloatingActionButton(
            tooltip: 'New card', backgroundColor: glow, foregroundColor: Colors.black87, onPressed: () => cardSheet(context, deck: deck), child: const Icon(Icons.add_rounded)),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 100), children: [
          if (l.isNotEmpty)
            FilledButton(
                onPressed: () => _review(context, due.isEmpty ? [...l] : due),
                child: Text(due.isEmpty ? 'Practise all ${l.length}' : 'Review ${due.length} due')),
          const SizedBox(height: 8),
          for (final c in l)
            Dismissible(
              key: ValueKey(c.id),
              direction: DismissDirection.endToStart,
              background: Container(alignment: Alignment.centerRight, padding: const EdgeInsets.only(right: 20), child: const Icon(Icons.delete_outline_rounded)),
              onDismissed: (_) {
                store.removeCards([c.id]);
                toast(context, 'Card deleted', action: 'Undo', onAction: () => store.putCards([c]));
              },
              child: ListTile(
                leading: c.image.isEmpty ? null : SizedBox(width: 60, height: 44, child: _CardPicture(c, false)),
                title: Text(c.front.isEmpty ? 'Picture card' : c.front, maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text(c.back.isEmpty ? (c.due <= now() ? 'Due now' : 'Due ${ago(c.due)}') : c.back, maxLines: 1, overflow: TextOverflow.ellipsis),
                onTap: () => cardSheet(context, card: c),
              ),
            ),
        ]),
      );
    },
  );
}

class _CardPicture extends StatelessWidget {
  const _CardPicture(this.c, this.back);
  final Flashcard c;
  final bool back;
  @override
  Widget build(BuildContext context) {
    final name = back && c.imageBack.isNotEmpty ? c.imageBack : c.image;
    if (name.isEmpty || c.note.isEmpty) return const SizedBox();
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Image.file(store.file(c.note, name), fit: BoxFit.contain, gaplessPlayback: true, errorBuilder: (_, _, _) => const Icon(Icons.broken_image_rounded)),
    );
  }
}

/// Goes through the cards until each was known once.
class ReviewPage extends StatefulWidget {
  const ReviewPage(this.cards, {super.key});
  final List<Flashcard> cards;
  @override
  State<ReviewPage> createState() => _ReviewPageState();
}

class _ReviewPageState extends State<ReviewPage> with SingleTickerProviderStateMixin {
  late final queue = [...widget.cards];
  late final total = queue.length;
  int done = 0, again = 0;
  late final _flip = AnimationController(vsync: this, duration: const Duration(milliseconds: 320));
  bool get shown => _flip.value > .5 || _flip.isForwardOrCompleted;

  @override
  void dispose() {
    _flip.dispose();
    super.dispose();
  }

  void _turn() {
    if (MediaQuery.disableAnimationsOf(context)) {
      _flip.value = _flip.value > .5 ? 0 : 1;
    } else {
      _flip.isForwardOrCompleted ? _flip.reverse() : _flip.forward();
    }
    setState(() {});
  }

  void _grade(int g) {
    final c = queue.removeAt(0), next = c.review(g, now());
    store.putCards([next]);
    if (g == 0) {
      again++;
      queue.insert(math.min(3, queue.length), next);
    } else {
      done++;
    }
    _flip.value = 0;
    setState(() {});
  }

  static String _in(Flashcard c, int g) {
    final d = c.review(g, 0).days;
    return g == 0 ? '10 min' : d < 30 ? '${d.round()} d' : '${(d / 30).round()} mo';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (queue.isEmpty) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.task_alt_rounded, size: 72, color: cs.primary),
            const SizedBox(height: 14),
            const Text('All done', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text('$done card${done == 1 ? '' : 's'} known${again > 0 ? ', $again repeated' : ''}'),
            const SizedBox(height: 20),
            FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Back')),
          ]),
        ),
      );
    }
    final c = queue.first;
    Widget face(bool back) => Container(
      width: double.infinity,
      height: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(color: cs.surface, borderRadius: BorderRadius.circular(26), border: Border.all(color: back ? cs.primary : cs.outlineVariant, width: back ? 2 : 1)),
      child: Center(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (c.image.isNotEmpty) ConstrainedBox(constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .42), child: _CardPicture(c, back)),
            if ((back ? c.back : c.front).isNotEmpty)
              Padding(
                padding: EdgeInsets.only(top: c.image.isEmpty ? 0 : 14),
                child: Text(back ? c.back : c.front, textAlign: TextAlign.center, style: const TextStyle(fontSize: 22, height: 1.35, fontWeight: FontWeight.w500)),
              ),
          ]),
        ),
      ),
    );
    return Scaffold(
      appBar: AppBar(title: Text('${done + 1 > total ? total : done + 1} of $total'), actions: [
        if (c.note.isNotEmpty && store[c.note]?.deleted == 0) TextButton(onPressed: () => openNote(context, c.note), child: const Text('Open note')),
      ]),
      body: SafeArea(
        child: Column(children: [
          LinearProgressIndicator(value: done / total, minHeight: 5),
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 620),
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Press(
                    onTap: _turn,
                    child: AnimatedBuilder(
                      animation: _flip,
                      builder: (context, _) {
                        final t = Curves.easeInOutCubic.transform(_flip.value), back = t > .5;
                        return Transform(
                          alignment: Alignment.center,
                          transform: Matrix4.identity()
                            ..setEntry(3, 2, .0009)
                            ..rotateY(back ? (t - 1) * math.pi : t * math.pi),
                          child: face(back),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
          SizedBox(
            height: 84,
            child: !shown
                ? Center(child: FilledButton(onPressed: _turn, child: const Text('Show answer')))
                : Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: Row(children: [
                      for (final (g, n) in const [(0, 'Again'), (1, 'Hard'), (2, 'Good'), (3, 'Easy')])
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: FilledButton.tonal(
                              style: FilledButton.styleFrom(
                                  padding: EdgeInsets.zero,
                                  minimumSize: const Size(0, 60),
                                  backgroundColor: g == 2 ? cs.primary : g == 0 ? cs.errorContainer : cs.surfaceContainerHigh,
                                  foregroundColor: g == 2 ? cs.onPrimary : g == 0 ? cs.onErrorContainer : cs.onSurface),
                              onPressed: () => _grade(g),
                              child: Column(mainAxisSize: MainAxisSize.min, children: [Text(n), Text(_in(c, g), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w400))]),
                            ),
                          ),
                        ),
                    ]),
                  ),
          ),
        ]),
      ),
    );
  }
}
