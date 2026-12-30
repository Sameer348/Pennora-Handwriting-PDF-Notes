import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/ai.dart';
import '../core/model.dart';
import '../core/services.dart';
import '../core/store.dart';
import '../core/theme.dart';
import '../editor/sheets.dart';

typedef Picture = ({String type, String data});

enum Share { page, note, none }

/// What the chat may read, and where answers can go.
class ChatSource {
  const ChatSource({required this.name, required this.read, this.insert, this.noteId = ''});
  final String name, noteId;
  final Future<({List<Picture> images, String text})> Function(Share) read;
  final void Function(String text)? insert;
}

/// Explains where questions go and takes the person's key. Needed once before the first question.
class AiSetup extends StatefulWidget {
  const AiSetup({super.key, required this.onReady});
  final VoidCallback onReady;
  @override
  State<AiSetup> createState() => _AiSetupState();
}

class _AiSetupState extends State<AiSetup> {
  final _key = TextEditingController();
  bool agree = false;
  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    await ai.setKey(_key.text.trim());
    prefs.setFlag('aiAgreed', true);
    widget.onReady();
  }

  @override
  Widget build(BuildContext context) => ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(24, 0, 24, 24), children: [
    Text('Ask about your notes', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
    const SizedBox(height: 10),
    const Text(
        'The helper is Claude, made by Anthropic. It works with your own API key, and Anthropic bills you for what you use.\n\n'
        'When you ask something, your question and the pages you choose to share go from this device straight to Anthropic. '
        'Nothing is sent before that, and we never see it. Do not share pages with secrets or other people\'s private details.'),
    const SizedBox(height: 16),
    TextField(
      controller: _key,
      obscureText: true,
      autocorrect: false,
      enableSuggestions: false,
      onChanged: (_) => setState(() {}),
      decoration: const InputDecoration(labelText: 'Claude API key', helperText: 'Kept in this device\'s secure storage'),
    ),
    Align(
      alignment: AlignmentDirectional.centerStart,
      child: TextButton(
          onPressed: () => openLink(context, 'https://platform.claude.com/settings/keys'), child: const Text('Where do I get a key?')),
    ),
    CheckboxListTile(
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      value: agree,
      onChanged: (v) => setState(() => agree = v!),
      title: const Text('I agree that my questions and the pages I share are sent to Anthropic.'),
    ),
    const SizedBox(height: 8),
    FilledButton(onPressed: agree && _key.text.trim().length > 10 ? _save : null, child: const Text('Start')),
  ]);
}

class AiChat extends StatefulWidget {
  const AiChat(this.source, {super.key, this.ask});
  final ChatSource source;

  /// A question to put in the box right away, with extra text for the helper.
  final (String question, String context)? ask;
  @override
  State<AiChat> createState() => _AiChatState();
}

class _AiChatState extends State<AiChat> {
  static final _kept = <String, List<Turn>>{};
  late final List<Turn> turns = _kept[widget.source.noteId] ??= [];
  final _text = TextEditingController(), _scroll = ScrollController();
  StreamSubscription<String>? _run;

  /// The answer that is coming in right now.
  Turn? _answer;
  bool? ready;
  bool busy = false;
  String? error;
  Share what = Share.page;
  String _extra = '';

  @override
  void initState() {
    super.initState();
    if (widget.ask case (final q, final extra)?) {
      _text.text = q;
      _extra = extra;
      if (extra.isNotEmpty) what = Share.none;
    }
    _check();
  }

  Future<void> _check() async {
    final k = await ai.key();
    if (mounted) setState(() => ready = (k ?? '').isNotEmpty && prefs.flag('aiAgreed'));
  }

  @override
  void dispose() {
    _run?.cancel();
    // A half answer is of no use as history.
    if (_answer != null) turns.removeRange(turns.length - 2, turns.length);
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  String get model {
    final m = prefs.text('model');
    return aiModels.containsKey(m) ? m : aiModels.keys.first;
  }

  Future<void> _send(String q) async {
    if (q.trim().isEmpty || busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    final ({List<Picture> images, String text}) got;
    try {
      got = await widget.source.read(what);
    } on Object {
      if (mounted) {
        setState(() {
          busy = false;
          error = 'The page could not be read. Try again.';
        });
      }
      return;
    }
    if (!mounted) return;
    final extra = [if (_extra.isNotEmpty) _extra, if (got.text.isNotEmpty) got.text].join('\n\n');
    _text.clear();
    final mine = Turn(true, q.trim(), images: got.images, context: extra), answer = Turn(false, '');
    _answer = answer;
    setState(() => turns.addAll([mine, answer]));
    _down();
    _run = ai.ask(turns.sublist(0, turns.length - 1), model: model).listen(
      (t) {
        setState(() => answer.text += t);
        _down();
      },
      onError: (Object e) {
        setState(() {
          _answer = null;
          busy = false;
          error = e is AiError ? e.message : 'Something went wrong. Try again.';
          turns.removeRange(turns.length - 2, turns.length);
          _text.text = q;
        });
      },
      onDone: () => setState(() {
        _answer = null;
        busy = false;
        _extra = '';
        // Later questions build on this one, the pages need not be sent twice.
        what = Share.none;
        if (answer.text.isEmpty) {
          turns.removeRange(turns.length - 2, turns.length);
          error = 'No answer came back. Try again.';
        }
      }),
      cancelOnError: true,
    );
  }

  void _stop() {
    _run?.cancel();
    setState(() {
      _answer = null;
      busy = false;
      if (turns.last.text.isEmpty) turns.removeRange(turns.length - 2, turns.length);
    });
  }

  void _down() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
  });

  Future<void> _cards() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final got = await widget.source.read(what == Share.none ? Share.page : what);
      final l = await ai.flashcards(
          Turn(true, 'Make up to 20 flashcards that help me remember what matters here. Short questions, short answers.',
              images: got.images, context: [_extra, got.text].where((s) => s.isNotEmpty).join('\n\n')),
          model);
      await store.putCards([for (final (f, b) in l) Flashcard(newId(), widget.source.name, f, b, note: widget.source.noteId)]);
      if (mounted) toast(context, l.isEmpty ? 'Nothing here to make cards from' : '${l.length} cards added to "${widget.source.name}"');
    } on AiError catch (e) {
      if (mounted) setState(() => error = e.message);
    } on Object {
      if (mounted) setState(() => error = 'The page could not be read. Try again.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  static const _quick = {
    'Summarise': 'Summarise this in a few short points.',
    'Explain': 'Explain this so that I understand it from the ground up.',
    'Solve': 'Solve this step by step and show why each step works.',
    'Check grammar': 'Correct the grammar and spelling, then list what you changed.',
    'Quiz me': 'Ask me five questions about this, one at a time. Wait for my answer before the next.',
    'Translate': 'Translate this into ',
  };

  @override
  Widget build(BuildContext context) {
    if (ready == null) return const Center(child: CircularProgressIndicator());
    if (ready == false) return AiSetup(onReady: _check);
    final cs = Theme.of(context).colorScheme;
    return Column(children: [
      Expanded(
        child: turns.isEmpty
            ? Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: [
                    for (final q in _quick.entries)
                      ActionChip(
                          label: Text(q.key),
                          onPressed: busy
                              ? null
                              : () => q.value.endsWith(' ') ? _text.text = q.value : _send(q.value)),
                    ActionChip(
                        avatar: const Icon(Icons.style_rounded, size: 18), label: const Text('Make flashcards'), onPressed: busy ? null : _cards),
                  ]),
                ),
              )
            : ListView.builder(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                itemCount: turns.length,
                itemBuilder: (context, i) {
                  final t = turns[i];
                  if (t.mine) {
                    return Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: Container(
                        margin: const EdgeInsets.fromLTRB(40, 8, 0, 8),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        decoration: BoxDecoration(color: cs.primaryContainer, borderRadius: BorderRadius.circular(16)),
                        child: Text(t.images.isEmpty ? t.text : '${t.text}\n${t.images.length} page${t.images.length == 1 ? '' : 's'} shared',
                            style: TextStyle(color: cs.onPrimaryContainer)),
                      ),
                    );
                  }
                  if (t.text.isEmpty) {
                    return const Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Padding(padding: EdgeInsets.all(12), child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.5))));
                  }
                  return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    SelectableText(t.text, style: const TextStyle(fontSize: 15.5, height: 1.45)),
                    if (!busy || i != turns.length - 1)
                      Row(children: [
                        IconButton(
                            tooltip: 'Copy',
                            icon: const Icon(Icons.copy_rounded, size: 19),
                            onPressed: () {
                              Clipboard.setData(ClipboardData(text: t.text));
                              toast(context, 'Copied');
                            }),
                        if (widget.source.insert != null)
                          TextButton.icon(
                              onPressed: () => widget.source.insert!(t.text),
                              icon: const Icon(Icons.post_add_rounded, size: 19),
                              label: const Text('Put on page')),
                        IconButton(
                            tooltip: 'Report this answer',
                            icon: const Icon(Icons.flag_outlined, size: 19),
                            onPressed: () => report(context, t.text)),
                      ]),
                  ]);
                },
              ),
      ),
      if (error != null)
        Container(
          width: double.infinity,
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: cs.errorContainer, borderRadius: BorderRadius.circular(12)),
          child: Text(error!, style: TextStyle(color: cs.onErrorContainer)),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: Column(children: [
          SizedBox(
            height: 44,
            child: ListView(scrollDirection: Axis.horizontal, children: [
              for (final (s, l) in const [(Share.page, 'This page'), (Share.note, 'Whole note'), (Share.none, 'Only my words')])
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(label: Text(l), selected: what == s, onSelected: (_) => setState(() => what = s)),
                ),
              if (turns.isNotEmpty) ...[
                ActionChip(label: const Text('Make flashcards'), onPressed: busy ? null : _cards),
                const SizedBox(width: 8),
                ActionChip(label: const Text('New chat'), onPressed: busy ? null : () => setState(turns.clear)),
              ],
            ]),
          ),
          if (_extra.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text('With your text: ${_extra.replaceAll('\n', ' ')}', maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          Row(children: [
            Expanded(
              child: TextField(
                controller: _text,
                minLines: 1,
                maxLines: 5,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(hintText: 'Ask about your notes'),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              tooltip: busy ? 'Stop' : 'Send',
              onPressed: busy ? (turns.isNotEmpty && !turns.last.mine ? _stop : null) : () => _send(_text.text),
              icon: Icon(busy ? Icons.stop_rounded : Icons.arrow_upward_rounded),
            ),
          ]),
        ]),
      ),
    ]);
  }
}

/// Hands over an answer that should not have been given, ready to mail to us.
Future<void> report(BuildContext context, String answer) async {
  if (!await confirm(context, 'Report this answer?',
      'Choose your mail app next and send the text to the support address on our store page. You can change it before sending.', 'Continue')) {
    return;
  }
  if (context.mounted) await share(context, const [], text: 'Pennora, report of an AI answer:\n\n$answer');
}

/// The chat in a tall sheet, for phones.
Future<void> openChat(BuildContext context, ChatSource s, {(String, String)? ask}) => sheet<void>(
  context,
  SizedBox(
    height: MediaQuery.sizeOf(context).height * .8,
    child: Column(children: [const SheetTitle('Ask AI'), Expanded(child: AiChat(s, ask: ask))]),
  ),
);
