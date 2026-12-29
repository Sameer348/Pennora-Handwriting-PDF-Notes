import 'package:flutter/material.dart';

const legalDate = '30 December 2026';

/// Kept in step with store/privacy_policy.txt and docs/privacy.html (test/legal_test.dart checks this).
const privacyPolicy = <(String, String)>[
  ('In short', 'Pennora has no account, no ads and no tracking. Your notes stay on your device. We do not run a server and never receive your notes.'),
  ('What is stored on your device',
      'Notes, drawings, imported PDFs and pictures, voice recordings and their text, flashcards, study times and settings are kept in the private storage of the app. They are removed when you delete them and empty the trash, or when you delete the app.'),
  ('Microphone', 'Used only while you record. The recording is saved in your note.'),
  ('Speech to text',
      'If live text is on, the sound goes to the speech recognition of your phone while you record. Depending on your phone and language this works on the device, or the sound is handled by Apple or Google under their own privacy policies. You can turn live text off in Settings and still record.'),
  ('Camera and photos', 'Used only when you add a picture. Only the pictures you choose are copied into the note.'),
  ('Reading handwriting, pictures and PDFs', 'This happens on your device so that you can search your notes and turn writing into text. The results stay with your notes.'),
  ('Google ML Kit (Android)',
      'On Android, Pennora uses Google ML Kit to read handwriting and pictures and to translate. Your content is processed on the device. ML Kit downloads language models from Google, and may send Google technical data such as device model, app version, an installation number and performance figures to keep the service working.'),
  ('Translation (iOS)', 'On iPhone and iPad, translation uses the translation sheet of Apple and is covered by the privacy policy of Apple.'),
  ('Ask AI (optional)',
      'The helper works only after you add your own Claude API key and agree. When you ask something, your question and the pages, pictures or text you choose to share are sent from your device directly to Anthropic, which processes them under its own terms and privacy policy. The key is kept in the secure storage of your device. We do not see your key, your questions or the answers. Remove the key in Settings to turn the helper off.'),
  ('Web pages and links', 'If you open a web page beside a note or tap a link, that website receives your request like in any browser and has its own privacy policy.'),
  ('Sharing and backups', 'Exports and backups go only where you send them. A backup file is not encrypted, so keep it in a safe place.'),
  ('App lock and reminders', 'The app lock uses the screen lock of your device. We never receive your fingerprint, face or passcode. Reminders are scheduled on the device.'),
  ('Children', 'Pennora is a general tool for notes and study. It does not knowingly collect personal data from anyone, including children.'),
  ('Your choices', 'You can take back every permission in the settings of your phone, delete single notes, or delete everything by removing the app.'),
  ('Changes and contact', 'If this policy changes, the new text appears in the app with a new date. For questions write to the developer address shown on the store page of Pennora.'),
];

const terms = <(String, String)>[
  ('Using Pennora', 'You may use Pennora for private, school and work notes. By using it you accept these terms.'),
  ('Your content', 'Everything you write, record or import stays yours. Import and record only what you are allowed to. Ask people before you record them; in many places this is required by law.'),
  ('Backups', 'Your notes exist only on your device unless you make a backup. Please back up regularly. We cannot restore notes that were lost with a device or deleted with the app.'),
  ('Answers and recognition', 'Text read from handwriting or speech, translations, solved sums and AI answers can be wrong. Check them before you rely on them, above all for exams, health, money or legal matters.'),
  ('Ask AI', 'The helper uses your own account with Anthropic. Its terms and prices apply, and you are responsible for the cost and for keeping your key private. You can report a bad answer with the flag below it.'),
  ('Fair use', 'Do not use Pennora to break the law, to cheat in exams, or to violate the rights of others. Do not copy, resell or take apart the app beyond what the law allows.'),
  ('No warranty', 'Pennora is provided as it is. As far as the law allows, we are not liable for lost data or for damage that comes from using the app. Rights that the law gives you as a consumer remain.'),
  ('Open source', 'Pennora includes open source software and fonts. Their licences are listed in Settings.'),
  ('Changes and contact', 'We may update the app and these terms; the date above shows the current version. For questions write to the developer address shown on the store page of Pennora.'),
];

class LegalPage extends StatelessWidget {
  const LegalPage(this.title, this.parts, {super.key});
  final String title;
  final List<(String, String)> parts;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: SelectionArea(
      child: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 40), children: [
        Text('Last updated: $legalDate', style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
        for (final (h, t) in parts) ...[
          const SizedBox(height: 20),
          Text(h, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(t, style: const TextStyle(fontSize: 15, height: 1.5)),
        ],
      ]),
    ),
  );
}
