import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../core/ai.dart';
import '../core/export.dart';
import '../core/native.dart';
import '../core/services.dart';
import '../core/theme.dart';
import '../editor/sheets.dart';
import '../editor/toolbar.dart';
import '../home/library.dart';
import '../study/chat.dart';
import 'legal.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool hasKey = false;

  @override
  void initState() {
    super.initState();
    _key();
  }

  Future<void> _key() async {
    final k = await ai.key();
    if (mounted) setState(() => hasKey = (k ?? '').isNotEmpty);
  }

  Future<void> _backup() async {
    final n = DateTime.now(), name = 'Pennora backup ${n.year}-${'${n.month}'.padLeft(2, '0')}-${'${n.day}'.padLeft(2, '0')}.pennora';
    final f = await busy(context, 'Packing your notes', () async {
      final f = await tempFile(await getTemporaryDirectory(), name);
      await store.backup(f);
      return f;
    });
    if (!mounted) return;
    if (f == null) return toast(context, 'The backup did not work. Free some space and try again.');
    // The share sheet reaches Files, Drive, iCloud Drive and other devices without loading the whole file into memory.
    if (await share(context, [f])) prefs.setNumber('backupAt', n.millisecondsSinceEpoch);
  }

  Future<void> _restore() async {
    final f = await FilePicker.pickFile();
    if (f?.path == null || !mounted) return;
    var bad = '';
    final n = await busy(context, 'Adding your notes', () async {
      try {
        return await store.import(File(f!.path!));
      } on FormatException catch (e) {
        bad = e.message;
        return -1;
      }
    });
    if (!mounted) return;
    toast(
        context,
        switch (n) {
          null => 'This did not work. Free some space and try again.',
          -1 => bad,
          0 => 'Everything in this backup is already here.',
          1 => 'One item added',
          _ => '$n items added',
        });
  }

  Future<void> _lock(bool on) async {
    if (on && !await canLock()) {
      if (mounted) toast(context, 'Set a screen lock on your device first.');
      return;
    }
    // Asked both ways, so nobody else can turn it off.
    if (await unlock()) prefs.setFlag('lock', on);
  }

  void _go(Widget page) => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: prefs,
    builder: (context, _) {
      final cs = Theme.of(context).colorScheme;
      Widget group(String title, List<Widget> l) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.fromLTRB(24, 20, 24, 8), child: Text(title, style: const TextStyle(fontWeight: FontWeight.w700))),
        Material(
          color: cs.surface,
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: Column(children: l),
        ),
      ]);
      Widget flag(String key, String title, String sub, {bool or = false}) => SwitchListTile(
          title: Text(title), subtitle: sub.isEmpty ? null : Text(sub), value: prefs.flag(key, or), onChanged: (v) => prefs.setFlag(key, v));
      final backed = prefs.number('backupAt');
      return Scaffold(
        body: CustomScrollView(slivers: [
          SliverAppBar.medium(title: const Text('Settings'), backgroundColor: cs.surfaceContainerLowest),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 40),
            sliver: SliverList.list(children: [
              group('Look', [
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: SegmentedButton<int>(
                    showSelectedIcon: false,
                    segments: const [ButtonSegment(value: 0, label: Text('Like phone')), ButtonSegment(value: 1, label: Text('Light')), ButtonSegment(value: 2, label: Text('Dark'))],
                    selected: {prefs.theme.index},
                    onSelectionChanged: (s) => prefs.setNumber('theme', s.first),
                  ),
                ),
              ]),
              group('Writing', [
                flag('stylusOnly', 'Write with the pen only', 'Fingers then scroll and zoom. Turns on by itself with the first pen touch.'),
                flag('holdShapes', 'Hold to straighten', 'Keep still at the end of a line to get a neat shape', or: true),
                flag('straightMarker', 'Straight highlighter', ''),
                ListTile(title: const Text('Your tools'), subtitle: const Text('Order and choice in the tool tray'), trailing: const Icon(Icons.chevron_right_rounded), onTap: () => sheet<void>(context, const TraySheet())),
              ]),
              group('Reading and listening', [
                ListTile(
                  title: const Text('Handwriting language'),
                  subtitle: Text('${languages[readLanguage]}${inkReady() ? '' : ', not downloaded yet'}'),
                  onTap: () async {
                    final l = await pickLanguage(context, 'Handwriting language', readLanguage);
                    if (l == null || !context.mounted) return;
                    prefs.setText('lang', l);
                    await readyInk(context);
                  },
                ),
                flag('autoRead', 'Read notes for search', 'Finds words in handwriting, pictures and PDFs, on this device', or: true),
                ListTile(
                  title: const Text('Spoken language'),
                  subtitle: Text(languages[prefs.text('speech', readLanguage)] ?? 'English'),
                  onTap: () async {
                    final l = await pickLanguage(context, 'Spoken language', prefs.text('speech', readLanguage));
                    if (l != null) prefs.setText('speech', l);
                  },
                ),
                flag('autoTranscript', 'Live text while recording', 'Uses the speech recognition of your phone', or: true),
              ]),
              group('Ask AI', [
                ListTile(
                  title: Text(hasKey ? 'Claude key is set' : 'Add your Claude key'),
                  subtitle: Text(hasKey ? 'Tap to remove it from this device' : 'Questions about your notes, summaries, flashcards'),
                  onTap: () async {
                    if (hasKey) {
                      if (await confirm(context, 'Remove the key?', 'Ask AI stops working until you add one again.', 'Remove')) {
                        await ai.setKey('');
                        prefs.setFlag('aiAgreed', false);
                      }
                    } else {
                      await sheet<void>(context, AiSetup(onReady: () => Navigator.pop(context)));
                    }
                    await _key();
                  },
                ),
                if (hasKey)
                  RadioGroup<String>(
                    groupValue: aiModels.containsKey(prefs.text('model')) ? prefs.text('model') : aiModels.keys.first,
                    onChanged: (v) => prefs.setText('model', v!),
                    child: Column(children: [for (final m in aiModels.entries) RadioListTile(value: m.key, title: Text(m.value), subtitle: Text(m.key))]),
                  ),
              ]),
              group('Safety', [
                SwitchListTile(title: const Text('App lock'), subtitle: const Text('Asks for your fingerprint, face or passcode'), value: prefs.flag('lock'), onChanged: _lock),
                ListTile(
                    title: const Text('Back up everything'),
                    subtitle: Text(backed == 0 ? 'One file for Drive, iCloud, Files or another device' : 'Last time: ${ago(backed)}'),
                    trailing: const Icon(Icons.ios_share_rounded),
                    onTap: _backup),
                ListTile(title: const Text('Bring back a backup'), subtitle: const Text('Adds notes, never overwrites newer ones'), onTap: _restore),
                ListTile(title: const Text('Trash'), trailing: const Icon(Icons.chevron_right_rounded), onTap: () => _go(const TrashPage())),
              ]),
              group('About', [
                ListTile(title: const Text('Privacy Policy'), trailing: const Icon(Icons.chevron_right_rounded), onTap: () => _go(const LegalPage('Privacy Policy', privacyPolicy))),
                ListTile(title: const Text('Terms of Use'), trailing: const Icon(Icons.chevron_right_rounded), onTap: () => _go(const LegalPage('Terms of Use', terms))),
                ListTile(
                    title: const Text('Open source licences'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => showLicensePage(context: context, applicationName: 'Pennora', applicationVersion: '1.0.0')),
              ]),
            ]),
          ),
        ]),
      );
    },
  );
}
