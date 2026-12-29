import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/native.dart';
import 'core/prefs.dart';
import 'core/services.dart';
import 'core/store.dart';
import 'core/theme.dart';
import 'home/create.dart';
import 'home/library.dart';
import 'home/templates.dart';
import 'settings/settings.dart';
import 'study/study.dart';
import 'study/timer.dart';

final _nav = GlobalKey<NavigatorState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(['Fonts'], await rootBundle.loadString('assets/fonts/LICENSES.txt'));
  });
  await boot();
  runApp(const PennoraApp());
}

/// Opens the notes on this device.
Future<void> boot() async {
  await pdfrxFlutterInitialize();
  prefs = Prefs(await SharedPreferences.getInstance());
  store = Store(Directory('${(await getApplicationSupportDirectory()).path}/pennora'));
  await store.load();
  Native.listen();
  unawaited(cleanTemp());
}

class PennoraApp extends StatelessWidget {
  const PennoraApp({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: prefs,
    builder: (context, child) => MaterialApp(
      title: 'Pennora',
      debugShowCheckedModeBanner: false,
      navigatorKey: _nav,
      theme: appTheme(Brightness.light),
      darkTheme: appTheme(Brightness.dark),
      themeMode: prefs.theme,
      builder: (context, child) => _Gate(child: child!),
      home: child,
    ),
    child: const Shell(),
  );
}

/// Covers everything while the app lock is on and nobody has unlocked yet.
class _Gate extends StatefulWidget {
  const _Gate({required this.child});
  final Widget child;
  @override
  State<_Gate> createState() => _GateState();
}

class _GateState extends State<_Gate> with WidgetsBindingObserver {
  bool locked = prefs.flag('lock'), hidden = false, asking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (locked) WidgetsBinding.instance.addPostFrameCallback((_) => _ask());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _ask() async {
    if (asking) return;
    asking = true;
    final ok = await unlock();
    asking = false;
    if (ok && mounted) setState(() => locked = false);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) timer.check();
    if (!prefs.flag('lock') || asking) return;
    switch (state) {
      case AppLifecycleState.inactive:
        // Hides the notes in the app switcher.
        setState(() => hidden = true);
      case AppLifecycleState.paused || AppLifecycleState.hidden:
        setState(() => locked = hidden = true);
      case AppLifecycleState.resumed:
        setState(() => hidden = false);
        if (locked) _ask();
      case AppLifecycleState.detached:
    }
  }

  @override
  Widget build(BuildContext context) {
    final cover = locked || hidden, cs = Theme.of(context).colorScheme;
    return Stack(children: [
      // Kept alive below, so a running recording goes on.
      ExcludeSemantics(excluding: cover, child: ExcludeFocus(excluding: cover, child: widget.child)),
      if (cover)
        Positioned.fill(
          child: Material(
            color: cs.surfaceContainerLowest,
            child: Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.lock_rounded, size: 56, color: cs.primary),
                const SizedBox(height: 16),
                const Text('Your notes are locked', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                const SizedBox(height: 20),
                if (locked) FilledButton(onPressed: _ask, child: const Text('Unlock')),
              ]),
            ),
          ),
        ),
    ]);
  }
}

class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int tab = 0;

  static const _items = [
    ('Notes', Icons.auto_stories_outlined, Icons.auto_stories_rounded),
    ('Study', Icons.style_outlined, Icons.style_rounded),
    ('Templates', Icons.grid_view_outlined, Icons.grid_view_rounded),
    ('Settings', Icons.settings_outlined, Icons.settings_rounded),
  ];

  @override
  void initState() {
    super.initState();
    openFromReminder = (id) {
      if (store[id]?.deleted == 0) openNote(_nav.currentContext!, id);
    };
    Native.onOpened = _opened;
    timer.addListener(_ended);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _opened();
      startReminders();
    });
  }

  Future<void> _opened() async {
    final l = await Native.takeOpened();
    if (l.isNotEmpty && _nav.currentContext != null) await openFiles(_nav.currentContext!, l);
  }

  void _ended() {
    final t = timer.ended;
    if (t == null || !mounted) return;
    timer.ended = null;
    toast(context, t);
  }

  @override
  void dispose() {
    timer.removeListener(_ended);
    super.dispose();
  }

  void _go(int i) => setState(() => tab = i);

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 720, cs = Theme.of(context).colorScheme;
    final pages = IndexedStack(index: tab, children: const [LibraryPage(), StudyPage(), TemplatesPage(), SettingsPage()]);
    return Scaffold(
      body: !wide
          ? pages
          : Row(children: [
              SafeArea(
                right: false,
                child: NavigationRail(
                  backgroundColor: cs.surfaceContainerLowest,
                  selectedIndex: tab,
                  onDestinationSelected: _go,
                  labelType: NavigationRailLabelType.all,
                  indicatorColor: cs.primaryContainer,
                  destinations: [for (final (n, i, s) in _items) NavigationRailDestination(icon: Icon(i), selectedIcon: Icon(s), label: Text(n))],
                ),
              ),
              Expanded(child: pages),
            ]),
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              backgroundColor: cs.surface,
              indicatorColor: cs.primaryContainer,
              selectedIndex: tab,
              onDestinationSelected: _go,
              destinations: [for (final (n, i, s) in _items) NavigationDestination(icon: Icon(i), selectedIcon: Icon(s), label: n)],
            ),
    );
  }
}
