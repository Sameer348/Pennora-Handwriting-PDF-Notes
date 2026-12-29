import 'package:flutter/material.dart';

/// Bottle-green ink, with highlighter yellow as the one bright note.
const ink = Color(0xFF0B5F5C), glow = Color(0xFFFFCB3D);
const easeOut = Cubic(0.23, 1, 0.32, 1);

ThemeData appTheme(Brightness b) {
  final dark = b == Brightness.dark;
  final cs = ColorScheme.fromSeed(seedColor: ink, brightness: b).copyWith(
    primary: dark ? const Color(0xFF6FD3CB) : ink,
    onPrimary: dark ? const Color(0xFF00302E) : Colors.white,
    primaryContainer: dark ? const Color(0xFF16413F) : const Color(0xFFD5ECE9),
    onPrimaryContainer: dark ? const Color(0xFFCDF2EE) : const Color(0xFF063B39),
    secondaryContainer: dark ? const Color(0xFF4A3D10) : const Color(0xFFFFEDB8),
    onSecondaryContainer: dark ? const Color(0xFFFFE9A8) : const Color(0xFF3D2F00),
    surface: dark ? const Color(0xFF1B2022) : Colors.white,
    surfaceContainerLowest: dark ? const Color(0xFF111516) : const Color(0xFFEDF0F0),
    surfaceContainerLow: dark ? const Color(0xFF1B2022) : Colors.white,
    surfaceContainer: dark ? const Color(0xFF22282A) : const Color(0xFFF5F7F7),
    surfaceContainerHigh: dark ? const Color(0xFF2A3133) : const Color(0xFFEAEEEE),
    onSurface: dark ? const Color(0xFFE8EDED) : const Color(0xFF152021),
    onSurfaceVariant: dark ? const Color(0xFFA9B5B6) : const Color(0xFF51605F),
    outlineVariant: dark ? const Color(0xFF353E40) : const Color(0xFFDCE3E2),
  );
  final base = ThemeData(colorScheme: cs, fontFamily: 'Schibsted', scaffoldBackgroundColor: cs.surfaceContainerLowest);
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(14));
  return base.copyWith(
    splashFactory: InkSparkle.splashFactory,
    appBarTheme: AppBarTheme(
      backgroundColor: cs.surfaceContainerLowest,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(fontFamily: 'Schibsted', fontSize: 20, fontWeight: FontWeight.w700, color: cs.onSurface),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: shape,
        minimumSize: const Size(64, 48),
        textStyle: const TextStyle(fontFamily: 'Schibsted', fontSize: 15, fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(shape: shape, minimumSize: const Size(64, 48), side: BorderSide(color: cs.outlineVariant)),
    ),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(shape: shape, minimumSize: const Size(48, 44))),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: cs.surface,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: cs.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      titleTextStyle: TextStyle(fontFamily: 'Schibsted', fontSize: 19, fontWeight: FontWeight.w700, color: cs.onSurface),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: cs.surfaceContainerHigh,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    ),
    popupMenuTheme: PopupMenuThemeData(color: cs.surface, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 84),
    ),
    dividerTheme: DividerThemeData(color: cs.outlineVariant, space: 1, thickness: 1),
    chipTheme: ChipThemeData(
      shape: const StadiumBorder(),
      side: BorderSide.none,
      showCheckmark: false,
      backgroundColor: cs.surfaceContainerHigh,
      selectedColor: cs.primary,
      labelStyle: TextStyle(fontFamily: 'Schibsted', fontWeight: FontWeight.w500, color: cs.onSurface),
      secondaryLabelStyle: TextStyle(fontFamily: 'Schibsted', fontWeight: FontWeight.w700, color: cs.onPrimary),
    ),
  );
}

/// Folder and cover colours.
const covers = <Color>[
  Color(0xFF0B5F5C), Color(0xFFE4572E), Color(0xFF2F5DA8), Color(0xFFF2B632), Color(0xFF7A4EA3), Color(0xFF3F8F4F), //
  Color(0xFFD6457A), Color(0xFF394150), Color(0xFF17A2B8), Color(0xFF9C5B34), Color(0xFF8A9A5B), Color(0xFFB9C0C6),
];

const folderIcons = <IconData>[
  Icons.folder_rounded, Icons.school_rounded, Icons.work_rounded, Icons.science_rounded, Icons.calculate_rounded, //
  Icons.menu_book_rounded, Icons.language_rounded, Icons.palette_rounded, Icons.music_note_rounded, Icons.favorite_rounded,
  Icons.flight_rounded, Icons.home_rounded, Icons.fitness_center_rounded, Icons.restaurant_rounded, Icons.code_rounded,
  Icons.star_rounded,
];

/// Ink palettes. The first is the one in the pen bar.
const palettes = <String, List<int>>{
  'Everyday': [0xFF1B1F3B, 0xFF1F5FBF, 0xFFD8342B, 0xFF1E8449, 0xFFE67E22, 0xFF7D3C98, 0xFF7F8C8D, 0xFFFFFFFF],
  'Highlighter': [0xFFFFE14D, 0xFF9BE564, 0xFF7FDBFF, 0xFFFF9ECD, 0xFFFFB454, 0xFFC7A6FF],
  'Earth': [0xFF5D4037, 0xFF8D6E63, 0xFFA1785C, 0xFF6B705C, 0xFFA5A58D, 0xFFCB997E],
  'Pastel': [0xFFF4A7B9, 0xFFF9C784, 0xFFFFE8A3, 0xFFB5E2C4, 0xFFA8D5E8, 0xFFC9B6E4],
  'Botanical': [0xFF1B4332, 0xFF2D6A4F, 0xFF52B788, 0xFF95D5B2, 0xFFD4A373, 0xFFBC4749],
  'Ocean': [0xFF03045E, 0xFF0077B6, 0xFF00B4D8, 0xFF48CAE4, 0xFF006D77, 0xFFFFB703],
  'Sunset': [0xFF5F0F40, 0xFF9A031E, 0xFFFB8B24, 0xFFE36414, 0xFFFFBA49, 0xFF0F4C5C],
};

/// Fonts for typed text. The first is the app font, the rest up to Lora look handwritten.
const noteFonts = <String, String>{
  'Schibsted': 'Clean',
  'Caveat': 'Caveat',
  'Kalam': 'Kalam',
  'Patrick Hand': 'Patrick',
  'Shadows Into Light': 'Shadows',
  'Architects Daughter': 'Architect',
  'Gochi Hand': 'Gochi',
  'Homemade Apple': 'Cursive',
  'Permanent Marker': 'Marker',
  'Lora': 'Book',
};

/// A button that shrinks a little under the finger.
class Press extends StatefulWidget {
  const Press({super.key, required this.child, this.onTap, this.onLongPress, this.label, this.selected});
  final Widget child;
  final VoidCallback? onTap, onLongPress;
  final String? label;
  final bool? selected;
  @override
  State<Press> createState() => _PressState();
}

class _PressState extends State<Press> {
  bool _down = false;
  void _set(bool v) => setState(() => _down = v);
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: widget.label,
    selected: widget.selected,
    onTap: widget.onTap,
    excludeSemantics: widget.label != null,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => _set(true),
      onTapUp: (_) => _set(false),
      onTapCancel: () => _set(false),
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: AnimatedScale(
        scale: _down && !MediaQuery.disableAnimationsOf(context) ? 0.97 : 1,
        duration: const Duration(milliseconds: 140),
        curve: easeOut,
        child: widget.child,
      ),
    ),
  );
}

void toast(BuildContext context, String text, {String? action, VoidCallback? onAction}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(text),
      persist: false,
      action: action == null ? null : SnackBarAction(label: action, onPressed: onAction!),
    ));
}

/// Asks for one line of text. Null when cancelled.
Future<String?> askText(BuildContext context, String title,
    {String initial = '', String hint = '', String ok = 'Save', int lines = 1}) {
  final c = TextEditingController(text: initial)..selection = TextSelection(baseOffset: 0, extentOffset: initial.length);
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: c,
        autofocus: true,
        minLines: lines,
        maxLines: lines == 1 ? 1 : lines + 4,
        maxLength: lines == 1 ? 120 : null,
        decoration: InputDecoration(hintText: hint, counterText: ''),
        onSubmitted: lines == 1 ? (v) => Navigator.pop(context, v.trim()) : null,
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, c.text.trim()), child: Text(ok)),
      ],
    ),
  );
}

Future<bool> confirm(BuildContext context, String title, String body, String ok) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(ok)),
        ],
      ),
    ) ??
    false;

/// A bottom sheet that never covers the whole screen and stays narrow on tablets.
Future<T?> sheet<T>(BuildContext context, Widget child) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  constraints: const BoxConstraints(maxWidth: 640),
  builder: (context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.82),
      child: child,
    ),
  ),
);

String ago(int ms) {
  final t = DateTime.fromMillisecondsSinceEpoch(ms), n = DateTime.now();
  final d = DateTime(n.year, n.month, n.day).difference(DateTime(t.year, t.month, t.day)).inDays;
  final hm = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  if (d == 0) return 'Today $hm';
  if (d == 1) return 'Yesterday $hm';
  return '${t.day} ${months[t.month - 1].substring(0, 3)}${t.year == n.year ? '' : ' ${t.year}'}';
}

const months = [
  'January', 'February', 'March', 'April', 'May', 'June', //
  'July', 'August', 'September', 'October', 'November', 'December',
];
const weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

String clock(int ms) {
  final s = ms ~/ 1000, h = s ~/ 3600;
  String two(int v) => v.toString().padLeft(2, '0');
  return '${h > 0 ? '$h:' : ''}${two(s ~/ 60 % 60)}:${two(s % 60)}';
}
