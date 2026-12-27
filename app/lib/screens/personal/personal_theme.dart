import 'package:flutter/material.dart';

abstract final class PersonalPalette {
  static const paper = Color(0xfff3f9f5);
  static const surface = Color(0xffffffff);
  static const ink = Color(0xff183c48);
  static const muted = Color(0xff496568);
  static const pine = Color(0xff14745b);
  static const sage = Color(0xffd9f3e6);
  static const amber = Color(0xff8b540d);
  static const honey = Color(0xffffeec1);
  static const line = Color(0xffdbe9e5);
  static const energy = Color(0xffffb136);
  static const meadow = Color(0xffa4df90);
  static const sky = Color(0xffade3fa);
  static const blush = Color(0xffffe5df);
}

InputDecoration personalFieldDecoration({String? labelText, String? hintText}) {
  final border = OutlineInputBorder(
    borderRadius: BorderRadius.circular(14),
    borderSide: const BorderSide(color: PersonalPalette.line),
  );
  return InputDecoration(
    labelText: labelText,
    hintText: hintText,
    filled: true,
    fillColor: PersonalPalette.paper,
    enabledBorder: border,
    focusedBorder: border.copyWith(
      borderSide: const BorderSide(color: PersonalPalette.pine, width: 2),
    ),
    border: border,
  );
}

ThemeData personalTheme(ThemeData base) {
  const p = PersonalPalette.pine;
  final colors = ColorScheme.fromSeed(seedColor: p).copyWith(
    primary: p,
    onPrimary: Colors.white,
    primaryContainer: PersonalPalette.sage,
    onPrimaryContainer: PersonalPalette.ink,
    secondary: PersonalPalette.amber,
    secondaryContainer: PersonalPalette.honey,
    onSecondaryContainer: PersonalPalette.amber,
    surface: PersonalPalette.surface,
    onSurface: PersonalPalette.ink,
    onSurfaceVariant: PersonalPalette.muted,
    outlineVariant: PersonalPalette.line,
  );
  // The family game's decorative font is unsuitable for long goal names.
  final material = ThemeData(
    useMaterial3: true,
    platform: base.platform,
    colorScheme: colors,
  );
  return material.copyWith(
    colorScheme: colors,
    scaffoldBackgroundColor: PersonalPalette.paper,
    textTheme: material.textTheme.apply(
      bodyColor: PersonalPalette.ink,
      displayColor: PersonalPalette.ink,
    ),
    appBarTheme: material.appBarTheme.copyWith(
      elevation: 0,
      scrolledUnderElevation: 0,
      backgroundColor: PersonalPalette.paper,
      foregroundColor: PersonalPalette.ink,
    ),
    cardTheme: material.cardTheme.copyWith(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: PersonalPalette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: PersonalPalette.line),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      elevation: 0,
      backgroundColor: PersonalPalette.surface,
      indicatorColor: PersonalPalette.sage,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? p
              : PersonalPalette.muted,
          size: 23,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => material.textTheme.labelMedium?.copyWith(
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.bold
              : FontWeight.normal,
          color: PersonalPalette.ink,
        ),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 52),
        textStyle: material.textTheme.labelLarge?.copyWith(
          fontSize: 16,
          fontWeight: FontWeight.w700,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        textStyle: material.textTheme.labelLarge?.copyWith(
          fontWeight: FontWeight.w700,
          fontSize: 15,
        ),
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: PersonalPalette.paper,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: PersonalPalette.ink,
      actionTextColor: PersonalPalette.sage,
    ),
    dividerColor: PersonalPalette.line,
  );
}
