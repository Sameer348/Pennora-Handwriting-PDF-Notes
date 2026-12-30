# Pennora: Handwriting & PDF Notes

A notebook for Android, iPhone and iPad: handwriting, PDF markup, lecture recording with synced notes, flashcards, planners and an endless whiteboard. Everything stays on the device. No account, no ads, no tracking.

ID on both platforms: `com.pennora.handwritingnotes.pdfeditor`

## Layout

| Folder | What is in it |
| --- | --- |
| `lib/core` | notes format, storage, ink, painting, PDF export, recording, AI client, platform bridge |
| `lib/editor` | canvas, tools, sheets, tabs and split view |
| `lib/home`, `lib/study`, `lib/settings` | library and templates, flashcards and timer, settings and legal texts |
| `tool` | app icon, store pictures, and a build that uses itself for checks (`autoplay.dart`) |
| `store`, `docs` | store texts and pictures, website with privacy policy |

## Run and test

```
flutter run
flutter test
```

`gh workflow run build.yml` builds everything on GitHub Actions and lets the app use itself on an Android emulator, an iPhone and an iPad, with pictures of every step.

After changing `lib/settings/legal.dart`, run `UPDATE=1 flutter test test/legal_test.dart` so the website and the store text stay the same as the app.

## Release

Cloud builds are not signed for the store. The Android bundle is signed on the developer's computer with the upload key, which is never in this repository. The iOS build is archived and signed in Xcode.
