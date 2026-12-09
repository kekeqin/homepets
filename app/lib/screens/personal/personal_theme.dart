import 'package:flutter/material.dart';

abstract final class PersonalPalette {
  static const paper = Color(0xfffaf7ee);
  static const surface = Color(0xfffffcf5);
  static const ink = Color(0xff2c3d35);
  static const muted = Color(0xff506457);
  static const pine = Color(0xff315d4c);
  static const sage = Color(0xffdeebdf);
  static const amber = Color(0xff84540d);
  static const honey = Color(0xfffae8bc);
  static const line = Color(0xffd9ded1);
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
  return base.copyWith(
    colorScheme: colors,
    scaffoldBackgroundColor: PersonalPalette.paper,
    textTheme: base.textTheme.apply(
      bodyColor: PersonalPalette.ink,
      displayColor: PersonalPalette.ink,
    ),
    appBarTheme: base.appBarTheme.copyWith(
      elevation: 0,
      scrolledUnderElevation: 0,
      backgroundColor: PersonalPalette.paper,
      foregroundColor: PersonalPalette.ink,
    ),
    cardTheme: base.cardTheme.copyWith(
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
        (states) => base.textTheme.labelMedium?.copyWith(
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.bold
              : FontWeight.normal,
          color: PersonalPalette.ink,
        ),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    ),
    dividerColor: PersonalPalette.line,
  );
}
