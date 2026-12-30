import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:local_auth/local_auth.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:url_launcher/url_launcher.dart';

import 'ai.dart';
import 'model.dart';
import 'native.dart';
import 'paint.dart';
import 'prefs.dart';
import 'reader.dart';
import 'recorder.dart';
import 'store.dart';
import 'theme.dart';

/// The few things every screen needs.
late Store store;
late Prefs prefs;
final recorder = Recorder();
final ai = Ai();

final _notes = FlutterLocalNotificationsPlugin();
bool _notesReady = false;

Future<void> _readyNotes(void Function(String id) open) async {
  if (_notesReady) return;
  tzdata.initializeTimeZones();
  try {
    tz.setLocalLocation(tz.getLocation((await FlutterTimezone.getLocalTimezone()).identifier));
  } on Object {
    // Unknown zone name: times are given as absolute moments, so UTC still rings at the right time.
  }
  await _notes.initialize(
    settings: const InitializationSettings(
      android: AndroidInitializationSettings('ic_note'),
      iOS: DarwinInitializationSettings(
          requestAlertPermission: false, requestBadgePermission: false, requestSoundPermission: false),
    ),
    onDidReceiveNotificationResponse: (r) {
      if (r.payload != null) open(r.payload!);
    },
  );
  _notesReady = true;
}

/// Set in main; opens a note when its reminder is tapped.
void Function(String id) openFromReminder = (_) {};

Future<void> startReminders() async {
  await _readyNotes((id) => openFromReminder(id));
  final l = await _notes.getNotificationAppLaunchDetails();
  final id = l?.notificationResponse?.payload;
  if (l?.didNotificationLaunchApp == true && id != null) openFromReminder(id);
}

int _slot(String id) => id.codeUnits.fold(7, (h, c) => (h * 31 + c) & 0x3FFFFFFF);

/// Android 14 and newer may ring some minutes late unless the person allows exact alarms.
Future<bool> exactReminders() async =>
    Platform.isIOS ||
    (await _notes
            .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
            ?.canScheduleExactNotifications() ??
        false);

/// Returns false when notifications are not allowed.
Future<bool> remind(Item i, DateTime at) async {
  await _readyNotes((id) => openFromReminder(id));
  final ok = Platform.isIOS
      ? await _notes
            .resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()
            ?.requestPermissions(alert: true, sound: true)
      : await _notes
            .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
            ?.requestNotificationsPermission();
  if (ok == false) return false;
  await _notes.zonedSchedule(
    id: _slot(i.id),
    title: i.name,
    body: 'Time to look at this note',
    payload: i.id,
    scheduledDate: tz.TZDateTime.from(at, tz.local),
    notificationDetails: const NotificationDetails(
      android: AndroidNotificationDetails('reminders', 'Note reminders', importance: Importance.high, priority: Priority.high),
      iOS: DarwinNotificationDetails(),
    ),
    androidScheduleMode: await exactReminders() ? AndroidScheduleMode.exactAllowWhileIdle : AndroidScheduleMode.inexactAllowWhileIdle,
  );
  await store.update(store[i.id]!.copy(remind: at.millisecondsSinceEpoch));
  return true;
}

Future<void> forget(Item i) async {
  await _readyNotes((id) => openFromReminder(id));
  await _notes.cancel(id: _slot(i.id));
  await store.update(store[i.id]!.copy(remind: 0));
}

/// True when this device can lock at all.
Future<bool> canLock() async {
  try {
    return await LocalAuthentication().isDeviceSupported();
  } on Object {
    return false;
  }
}

Future<bool> unlock() async {
  try {
    return await LocalAuthentication().authenticate(localizedReason: 'Unlock your notes', persistAcrossBackgrounding: true);
  } on Object {
    return false;
  }
}

String get readLanguage => prefs.text('lang', 'en-US');

/// iOS reads handwriting by itself; Android needs a model for each language first.
bool inkReady([String? lang]) => Platform.isIOS || prefs.flag('ink-${lang ?? readLanguage}');

/// Makes sure handwriting can be read, asking before the download. False when it cannot.
Future<bool> readyInk(BuildContext context, {bool ask = true}) async {
  final lang = readLanguage;
  if (inkReady()) return true;
  if (ask &&
      !await confirm(context, 'Read ${languages[lang]} handwriting?',
          'Pennora needs a reading model of about 20 MB from Google, once. After that your writing is read on this phone.', 'Download')) {
    return false;
  }
  if (!context.mounted) return false;
  final ok = await busy(context, 'Getting the handwriting model', () => Native.getInkModel(lang));
  if (ok == true) {
    prefs.setFlag('ink-$lang', true);
  } else if (context.mounted) {
    toast(context, 'The download did not work. Check the internet and try again.');
  }
  return ok == true;
}

/// Shows that something takes a moment. Null when it failed.
Future<T?> busy<T>(BuildContext context, String what, Future<T> Function() work) async {
  final nav = Navigator.of(context, rootNavigator: true);
  final route = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(children: [
          const SizedBox.square(dimension: 26, child: CircularProgressIndicator(strokeWidth: 3)),
          const SizedBox(width: 18),
          Expanded(child: Text(what)),
        ]),
      ),
    ),
  );
  nav.push(route);
  try {
    return await work();
  } on Object catch (e) {
    debugPrint('$what: $e');
    return null;
  } finally {
    if (route.isActive) nav.removeRoute(route);
  }
}

/// Opens a web or mail address outside the app.
Future<void> openLink(BuildContext context, String to) async {
  final u = Uri.tryParse(to);
  final ok = u != null && const {'http', 'https', 'mailto'}.contains(u.scheme) &&
      await launchUrl(u, mode: LaunchMode.externalApplication).catchError((_) => false);
  if (!ok && context.mounted) toast(context, 'This link cannot be opened.');
}

/// After a note was closed: a new cover picture, and its handwriting read for search.
Future<void> closed(String id) async {
  await makeThumb(id);
  if (prefs.autoRead) await indexNote(store, id, readLanguage, ink: inkReady());
}

/// The picture of the first page that the library shows.
File thumbOf(String id) => store.file(id, 'thumb.png');

/// Counts up when cover pictures change.
final thumbs = ValueNotifier(0);

Future<void> makeThumb(String id) async {
  if (store[id] == null || store[id]!.isFolder) return;
  final assets = Assets((n) => store.file(id, n));
  try {
    final doc = await store.open(id), p = doc.pages.first;
    var r = p.infinite && p.els.isEmpty ? const Rect.fromLTWH(0, 0, 400, 520) : p.content;
    if (p.infinite) {
      // A whole board in the shape of a cover, so nothing is cut off.
      final b = r.inflate(24), w = math.max(b.width, b.height / 1.3);
      r = Rect.fromCenter(center: b.center, width: w, height: w * 1.3);
    }
    final f = thumbOf(id);
    await f.writeAsBytes(await pngOf(await pageImage(p, doc.layers, assets, scale: 420 / r.width, area: r)));
    await FileImage(f).evict();
    thumbs.value++;
  } on Object catch (e) {
    debugPrint('thumb: $e');
  } finally {
    assets.dispose();
  }
}

/// Opens the system share sheet; false when it was closed without sending. On iPad it needs a place to point at.
Future<bool> share(BuildContext context, List<File> files, {String? text}) async {
  final box = context.findRenderObject();
  final at = box is RenderBox && box.hasSize ? box.localToGlobal(Offset.zero) & box.size : null;
  final size = MediaQuery.sizeOf(context);
  final r = await SharePlus.instance.share(ShareParams(
    files: files.isEmpty ? null : [for (final f in files) XFile(f.path)],
    text: text,
    sharePositionOrigin: at != null && at.width > 0 && at.height < size.height * .8
        ? at
        : Rect.fromCenter(center: size.center(Offset.zero), width: 2, height: 2),
  ));
  return r.status != ShareResultStatus.dismissed;
}

/// Clears copies made for sharing and opening that are no longer needed.
Future<void> cleanTemp() async {
  try {
    await for (final f in (await getTemporaryDirectory()).list()) {
      final name = f.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
      if (name.startsWith('share-') || name.startsWith('incoming-') || (f is File && RegExp(r'^[a-z0-9]{12,}\.png$').hasMatch(name))) {
        if (DateTime.now().difference((await f.stat()).modified).inHours > 12) await f.delete(recursive: true);
      }
    }
  } on Object {
    // The system clears this folder by itself too.
  }
}
