import 'dart:io';

import 'package:flutter/material.dart';

import 'words.dart';

/// The soft colors of the app, with deeper versions for the dark theme.
class Soft {
  final Color mint, lavender, butter, sky, pink;

  /// Text and pictures on the other colors.
  final Color ink;
  final Color star;

  const Soft._(this.mint, this.lavender, this.butter, this.sky, this.pink, this.ink, this.star);

  static const _light = Soft._(
    Color(0xFFC9F0DF),
    Color(0xFFE2DAFA),
    Color(0xFFFFE9B8),
    Color(0xFFCFE8FB),
    Color(0xFFFFD9E2),
    Color(0xFF24383A),
    Color(0xFFB87700),
  );
  static const _dark = Soft._(
    Color(0xFF24463D),
    Color(0xFF3A3554),
    Color(0xFF54432A),
    Color(0xFF2A4356),
    Color(0xFF523642),
    Color(0xFFE9F1ED),
    Color(0xFFFFCF6B),
  );

  static Soft of(BuildContext context) => Theme.of(context).brightness == Brightness.dark ? _dark : _light;

  List<Color> get all => [sky, lavender, mint, pink, butter];
}

ThemeData look(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final page = dark ? const Color(0xFF171F21) : const Color(0xFFF7FBF8);
  final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF17785A), brightness: brightness).copyWith(
    primary: dark ? const Color(0xFF8FE0C2) : const Color(0xFF17785A),
    onPrimary: dark ? const Color(0xFF0B3327) : Colors.white,
    surface: page,
    surfaceContainerLow: dark ? const Color(0xFF1F2A2C) : Colors.white,
    surfaceContainer: dark ? const Color(0xFF1F2A2C) : const Color(0xFFEFF6F2),
    surfaceContainerHigh: dark ? const Color(0xFF263335) : Colors.white,
    outlineVariant: dark ? const Color(0xFF34444A) : const Color(0xFFDDE8E2),
  );
  final field = OutlineInputBorder(
    borderRadius: BorderRadius.circular(18),
    borderSide: BorderSide(color: scheme.outlineVariant),
  );
  const pill = StadiumBorder();
  const press = EdgeInsets.symmetric(horizontal: 22, vertical: 14);
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: page,
    visualDensity: VisualDensity.standard,
    focusColor: scheme.primary.withValues(alpha: .24),
    fontFamily: Platform.isWindows ? 'Segoe UI' : null,
    // Urdu in a face with open, well separated letters.
    fontFamilyFallback: Platform.isWindows ? ['Segoe UI', 'Tahoma', ..._eastern()] : null,
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerLow,
      border: field,
      enabledBorder: field,
      focusedBorder: field.copyWith(borderSide: BorderSide(color: scheme.primary, width: 2)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(shape: pill, padding: press),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(shape: pill, padding: press),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: page,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1),
  );
}

/// A soft colored area that can be pressed.
class SoftCard extends StatefulWidget {
  final Color color;
  final VoidCallback? onTap;
  final EdgeInsets padding;
  final double radius;
  final Widget child;

  const SoftCard({
    super.key,
    required this.color,
    this.onTap,
    this.padding = const EdgeInsets.all(18),
    this.radius = 24,
    required this.child,
  });

  @override
  State<SoftCard> createState() => _SoftCardState();
}

class _SoftCardState extends State<SoftCard> {
  /// Whoever moves with the keyboard sees a ring around the card.
  bool _ring = false;

  @override
  Widget build(BuildContext context) => Semantics(
    button: widget.onTap != null,
    child: Material(
      color: widget.color,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(widget.radius),
        side: _ring ? BorderSide(color: Soft.of(context).ink, width: 3) : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onTap,
        onFocusChange: (on) =>
            setState(() => _ring = on && FocusManager.instance.highlightMode == FocusHighlightMode.traditional),
        child: IconTheme.merge(
          data: IconThemeData(color: Soft.of(context).ink),
          child: DefaultTextStyle.merge(
            style: TextStyle(color: Soft.of(context).ink),
            child: Padding(padding: widget.padding, child: widget.child),
          ),
        ),
      ),
    ),
  );
}

class Heading extends StatelessWidget {
  final String text;
  final Widget? trailing;

  const Heading(this.text, {super.key, this.trailing});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 26, bottom: 10),
    child: Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(text, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          ),
        ),
        ?trailing,
      ],
    ),
  );
}

/// The same sign is drawn differently in China and Japan, so the font of the chosen language comes first.
List<String> _eastern() {
  const chinese = 'Microsoft YaHei UI', japanese = 'Yu Gothic UI', korean = 'Malgun Gothic';
  final first = switch (currentLang) {
    Lang.japanese => japanese,
    Lang.korean => korean,
    _ => chinese,
  };
  return {first, chinese, japanese, korean, 'Nirmala UI'}.toList();
}
