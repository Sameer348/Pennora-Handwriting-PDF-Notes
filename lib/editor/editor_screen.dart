import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../core/native.dart';
import '../core/services.dart';
import '../core/theme.dart';
import '../study/chat.dart';
import 'note_sheets.dart';
import 'note_view.dart';

/// Open notes as tabs, with room for something beside them.
class EditorScreen extends StatefulWidget {
  const EditorScreen(this.id, {super.key, this.page, this.record = false});
  final String id;
  final String? page;

  /// Starts recording at once, for voice notes.
  final bool record;
  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen> {
  late final tabs = [widget.id];
  late String now = widget.id;
  // One key for each note and pane, so a new note never lands in the state of the old one.
  final _keys = <String, GlobalKey<NoteViewState>>{};
  GlobalKey<NoteViewState> get _main => _keys['main $now'] ??= GlobalKey();
  GlobalKey<NoteViewState> get _second => _keys['side $sideNote'] ??= GlobalKey();

  Side? side;
  String sideNote = '';
  (String, String)? sideAsk;
  bool floating = false, _leaving = false;
  double share = .5;
  Offset at = const Offset(16, 80);

  /// Shows [id] in the main pane. A note is never open twice, two copies would overwrite each other.
  Future<void> _show(String id) async {
    if (id == now) return;
    if (await _main.currentState?.finish() == false) return;
    if (side == Side.note && sideNote == id) {
      if (await _second.currentState?.finish() == false) return;
      side = null;
    }
    if (!mounted) return;
    setState(() {
      if (!tabs.contains(id)) tabs.add(id);
      now = id;
    });
  }

  Future<void> _closeTab(String id) async {
    if (tabs.length == 1) return _leave();
    if (id == now) {
      final i = tabs.indexOf(id);
      await _show(tabs[i == 0 ? 1 : i - 1]);
    }
    if (mounted) setState(() => tabs.remove(id));
  }

  Future<void> _newTab() async {
    final n = await pickNote(context, 'Open in a new tab', not: {...tabs, if (side == Side.note) sideNote});
    if (n != null) await _show(n.id);
  }

  Future<void> _beside(Side s, {(String, String)? ask}) async {
    if (s == Side.note) {
      final n = await pickNote(context, 'Open beside', not: {now});
      if (n == null || !mounted) return;
      if (side == Side.note && await _second.currentState?.finish() == false) return;
      sideNote = n.id;
      tabs.remove(n.id);
    }
    if (!mounted) return;
    setState(() {
      side = s;
      sideAsk = ask;
      floating = false;
    });
  }

  Future<void> _closeSide() async {
    if (side == Side.note && await _second.currentState?.finish() == false) return;
    if (mounted) setState(() => side = null);
  }

  Future<void> _leave() async {
    if (_leaving) return;
    _leaving = true;
    final ok = await _main.currentState?.finish() != false && await _second.currentState?.finish() != false;
    _leaving = false;
    if (ok && mounted) Navigator.pop(context);
  }

  Future<void> _capture(Uint8List? png) async {
    if (png == null) return toast(context, 'Could not take a picture of this.');
    await _main.currentState?.addPicture(png);
  }

  Widget _side(bool canFloat) {
    void Function()? float = canFloat && (side == Side.web || side == Side.video) ? () => setState(() => floating = !floating) : null;
    return switch (side!) {
      Side.note => NoteView(
        key: _second,
        id: sideNote,
        onOpen: (id) async {
          if (id == now) return;
          if (await _second.currentState?.finish() == false) return;
          if (mounted) {
            setState(() {
              tabs.remove(id);
              sideNote = id;
            });
          }
        },
        onBack: _closeSide,
      ),
      Side.web => _WebPane(key: const ValueKey('web'), onShot: _capture, onClose: _closeSide, onFloat: float),
      Side.video => _VideoPane(key: const ValueKey('video'), onShot: _capture, onClose: _closeSide, onFloat: float),
      Side.ai => Column(children: [
        _PaneBar(title: 'Ask AI', onClose: _closeSide),
        Expanded(child: _main.currentState?.ready ?? false ? AiChat(_main.currentState!.source, key: ValueKey((now, sideAsk)), ask: sideAsk) : const SizedBox()),
      ]),
    };
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (did, _) {
        if (!did) _leave();
      },
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        body: SafeArea(
          child: Column(children: [
            if (tabs.length > 1)
              SizedBox(
                height: 44,
                child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 8), children: [
                  for (final t in tabs)
                    Padding(
                      padding: const EdgeInsets.only(right: 4, top: 4),
                      child: Material(
                        color: t == now ? cs.surface : cs.surfaceContainerHigh,
                        borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
                        child: InkWell(
                          onTap: () => _show(t),
                          child: Row(children: [
                            const SizedBox(width: 14),
                            ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 150),
                                child: Text(store[t]?.name ?? '', overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: t == now ? FontWeight.w700 : FontWeight.w400))),
                            IconButton(tooltip: 'Close tab', onPressed: () => _closeTab(t), icon: const Icon(Icons.close_rounded, size: 17)),
                          ]),
                        ),
                      ),
                    ),
                  IconButton(tooltip: 'New tab', onPressed: _newTab, icon: const Icon(Icons.add_rounded)),
                ]),
              ),
            Expanded(
              child: LayoutBuilder(builder: (context, box) {
                final wide = box.maxWidth > box.maxHeight || box.maxWidth > 900, whole = wide ? box.maxWidth : box.maxHeight;
                final split = side != null && !floating, first = split ? (whole * share - 9).clamp(120.0, whole - 138) : whole;
                final winW = (box.maxWidth * .62).clamp(220.0, 380.0), winH = winW * .56 + 96;
                final spot = Offset(at.dx.clamp(0, box.maxWidth - winW), at.dy.clamp(0, box.maxHeight - winH));
                final sideRect = !split
                    ? spot & Size(winW, winH)
                    : wide
                    ? Rect.fromLTWH(first + 18, 0, whole - first - 18, box.maxHeight)
                    : Rect.fromLTWH(0, first + 18, box.maxWidth, whole - first - 18);
                return Stack(children: [
                  Positioned(
                    left: 0,
                    top: 0,
                    width: wide ? first : box.maxWidth,
                    height: wide ? box.maxHeight : first,
                    child: NoteView(
                      key: _main,
                      id: now,
                      page: now == widget.id ? widget.page : null,
                      record: now == widget.id && widget.record,
                      onOpen: _show,
                      onSide: _beside,
                      onTab: _newTab,
                      onBack: _leave,
                    ),
                  ),
                  if (split)
                    Positioned(
                      left: wide ? first : 0,
                      top: wide ? 0 : first,
                      width: wide ? 18 : box.maxWidth,
                      height: wide ? box.maxHeight : 18,
                      child: Semantics(
                        label: 'Drag to resize',
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onPanUpdate: (d) => setState(() => share = (share + (wide ? d.delta.dx : d.delta.dy) / whole).clamp(.2, .8)),
                          child: ColoredBox(
                            color: cs.surfaceContainerHigh,
                            child: Center(
                              child: Container(
                                  width: wide ? 5 : 44, height: wide ? 44 : 5, decoration: BoxDecoration(color: cs.outline, borderRadius: BorderRadius.circular(3))),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (side != null)
                    Positioned.fromRect(
                      key: const ValueKey('side'),
                      rect: sideRect,
                      child: GestureDetector(
                        onPanUpdate: split ? null : (d) => setState(() => at = spot + d.delta),
                        child: Material(
                          color: cs.surface,
                          elevation: split ? 0 : 10,
                          borderRadius: BorderRadius.circular(split ? 0 : 18),
                          clipBehavior: Clip.antiAlias,
                          child: _side(true),
                        ),
                      ),
                    ),
                ]);
              }),
            ),
          ]),
        ),
      ),
    );
  }
}

class _PaneBar extends StatelessWidget {
  const _PaneBar({this.title, this.child, required this.onClose, this.onShot, this.onFloat});
  final String? title;
  final Widget? child;
  final VoidCallback onClose;
  final VoidCallback? onShot, onFloat;
  @override
  Widget build(BuildContext context) => SizedBox(
    height: 48,
    child: Row(children: [
      const SizedBox(width: 12),
      Expanded(child: child ?? Text(title!, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700))),
      if (onShot != null) IconButton(tooltip: 'Put a picture of this in the note', onPressed: onShot, icon: const Icon(Icons.screenshot_monitor_rounded)),
      if (onFloat != null) IconButton(tooltip: 'Small window or beside', onPressed: onFloat, icon: const Icon(Icons.picture_in_picture_alt_rounded, size: 21)),
      IconButton(tooltip: 'Close', onPressed: onClose, icon: const Icon(Icons.close_rounded)),
    ]),
  );
}

/// A small browser, for lessons and web video.
class _WebPane extends StatefulWidget {
  const _WebPane({super.key, required this.onShot, required this.onClose, this.onFloat});
  final void Function(Uint8List?) onShot;
  final VoidCallback onClose;
  final VoidCallback? onFloat;
  @override
  State<_WebPane> createState() => _WebPaneState();
}

class _WebPaneState extends State<_WebPane> {
  final _address = TextEditingController(text: prefs.text('web', 'https://m.youtube.com')), _view = GlobalKey();
  late final web = WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..setNavigationDelegate(NavigationDelegate(
      onNavigationRequest: (r) =>
          const {'http', 'https', 'about'}.contains(Uri.tryParse(r.url)?.scheme) ? NavigationDecision.navigate : NavigationDecision.prevent,
      onUrlChange: (u) {
        if (mounted && u.url != null) _address.text = u.url!;
      },
    ))
    ..loadRequest(Uri.tryParse(_address.text) ?? Uri.https('m.youtube.com'));

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  void _go(String s) {
    final t = s.trim();
    if (t.isEmpty) return;
    final site = Uri.tryParse(t.contains('://') ? t : 'https://$t');
    final ok = !t.contains(' ') && site != null && const {'http', 'https'}.contains(site.scheme) && site.host.contains('.');
    final to = ok ? site : Uri.https('duckduckgo.com', '/', {'q': t});
    prefs.setText('web', '$to');
    web.loadRequest(to);
  }

  Future<void> _shot() async {
    final b = _view.currentContext!.findRenderObject()! as RenderBox;
    widget.onShot(await Native.snapshot(b.localToGlobal(Offset.zero) & b.size));
  }

  @override
  Widget build(BuildContext context) => Column(children: [
    _PaneBar(
      onClose: widget.onClose,
      onFloat: widget.onFloat,
      onShot: _shot,
      child: Row(children: [
        IconButton(tooltip: 'Back', visualDensity: VisualDensity.compact, onPressed: web.goBack, icon: const Icon(Icons.arrow_back_rounded, size: 20)),
        Expanded(
          child: TextField(
            controller: _address,
            keyboardType: TextInputType.url,
            autocorrect: false,
            textInputAction: TextInputAction.go,
            onSubmitted: _go,
            onTap: () => _address.selection = TextSelection(baseOffset: 0, extentOffset: _address.text.length),
            style: const TextStyle(fontSize: 13.5),
            decoration: const InputDecoration(isDense: true, hintText: 'Address or search', contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 9)),
          ),
        ),
      ]),
    ),
    Expanded(child: KeyedSubtree(key: _view, child: WebViewWidget(controller: web))),
  ]);
}

/// Plays a video file from the device.
class _VideoPane extends StatefulWidget {
  const _VideoPane({super.key, required this.onShot, required this.onClose, this.onFloat});
  final void Function(Uint8List?) onShot;
  final VoidCallback onClose;
  final VoidCallback? onFloat;
  @override
  State<_VideoPane> createState() => _VideoPaneState();
}

class _VideoPaneState extends State<_VideoPane> {
  VideoPlayerController? v;
  String path = '', name = 'Video';

  @override
  void dispose() {
    v?.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final f = await FilePicker.pickFile(type: FileType.video);
    if (f?.path == null || !mounted) return;
    final n = VideoPlayerController.file(File(f!.path!));
    try {
      await n.initialize();
    } on Object {
      await n.dispose();
      if (mounted) toast(context, 'This video cannot be played.');
      return;
    }
    if (!mounted) return n.dispose();
    await v?.dispose();
    path = f.path!;
    name = f.name;
    setState(() => v = n);
    await n.play();
  }

  @override
  Widget build(BuildContext context) {
    final k = v;
    return Column(children: [
      _PaneBar(
        title: name,
        onClose: widget.onClose,
        onFloat: widget.onFloat,
        onShot: k == null ? null : () async => widget.onShot(await Native.videoFrame(path, k.value.position.inMilliseconds)),
      ),
      Expanded(
        child: k == null
            ? Center(child: FilledButton.icon(onPressed: _pick, icon: const Icon(Icons.video_file_rounded), label: const Text('Choose a video')))
            : ColoredBox(color: Colors.black, child: Center(child: AspectRatio(aspectRatio: k.value.aspectRatio, child: VideoPlayer(k)))),
      ),
      if (k != null)
        ValueListenableBuilder(
          valueListenable: k,
          builder: (context, s, _) {
            final len = s.duration.inMilliseconds;
            void jump(int ms) => k.seekTo(Duration(milliseconds: (s.position.inMilliseconds + ms).clamp(0, len)));
            return Row(children: [
              IconButton(tooltip: 'Back 10 seconds', visualDensity: VisualDensity.compact, onPressed: () => jump(-10000), icon: const Icon(Icons.replay_10_rounded)),
              IconButton(
                  tooltip: s.isPlaying ? 'Pause' : 'Play',
                  onPressed: () => s.isPlaying ? k.pause() : k.play(),
                  icon: Icon(s.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded)),
              Expanded(
                child: Slider(
                    value: s.position.inMilliseconds.clamp(0, len).toDouble(),
                    max: len.toDouble().clamp(1, double.infinity),
                    onChanged: (x) => k.seekTo(Duration(milliseconds: x.round()))),
              ),
              TextButton(
                  onPressed: () => k.setPlaybackSpeed(s.playbackSpeed >= 2 ? .75 : s.playbackSpeed + .25), child: Text('${s.playbackSpeed}×')),
            ]);
          },
        ),
    ]);
  }
}
