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
  // Decorative rules stay pale. Inputs need a visible edge against the paper.
  static const line = Color(0xffdbe9e5);
  static const fieldOutline = Color(0xff738e86);
  static const energy = Color(0xffffb136);
  static const meadow = Color(0xffa4df90);
  static const sky = Color(0xffade3fa);
  static const blush = Color(0xffffe5df);
}

/// The softer palette is for reading surfaces. Scene and pet painters keep
/// their original colors, including the moonlit backgrounds.
@immutable
class PersonalSurfaces extends ThemeExtension<PersonalSurfaces> {
  const PersonalSurfaces({this.softNight = false});

  static PersonalSurfaces of(BuildContext context) =>
      Theme.of(context).extension<PersonalSurfaces>() ??
      const PersonalSurfaces();

  final bool softNight;

  Color get paper =>
      softNight ? const Color(0xffd5d0ca) : PersonalPalette.paper;
  Color get surface =>
      softNight ? const Color(0xffe5dfd5) : PersonalPalette.surface;
  Color get ink => PersonalPalette.ink;
  Color get muted =>
      softNight ? const Color(0xff374e51) : PersonalPalette.muted;
  Color get pine => softNight ? const Color(0xff0c5846) : PersonalPalette.pine;
  Color get sage => softNight ? const Color(0xffc3d9cc) : PersonalPalette.sage;
  Color get amber =>
      softNight ? const Color(0xff6b3e0d) : PersonalPalette.amber;
  Color get honey =>
      softNight ? const Color(0xffebd9b6) : PersonalPalette.honey;
  Color get line => softNight ? const Color(0xffbfb9ae) : PersonalPalette.line;
  Color get fieldOutline =>
      softNight ? const Color(0xff536b63) : PersonalPalette.fieldOutline;

  @override
  PersonalSurfaces copyWith({bool? softNight}) =>
      PersonalSurfaces(softNight: softNight ?? this.softNight);

  @override
  PersonalSurfaces lerp(PersonalSurfaces? other, double t) =>
      other == null || t < 0.5 ? this : other;
}

InputDecoration personalFieldDecoration(
  BuildContext context, {
  String? labelText,
  String? hintText,
}) {
  final tones = PersonalSurfaces.of(context);
  final border = OutlineInputBorder(
    borderRadius: BorderRadius.circular(14),
    borderSide: BorderSide(color: tones.fieldOutline),
  );
  return InputDecoration(
    labelText: labelText,
    hintText: hintText,
    filled: true,
    fillColor: tones.paper,
    enabledBorder: border,
    focusedBorder: border.copyWith(
      borderSide: BorderSide(color: tones.pine, width: 2),
    ),
    border: border,
  );
}

ThemeData personalTheme(ThemeData base, {bool softNight = false}) {
  final tones = softNight
      ? const PersonalSurfaces(softNight: true)
      : const PersonalSurfaces();
  final p = tones.pine;
  final colors = ColorScheme.fromSeed(seedColor: p).copyWith(
    primary: p,
    onPrimary: Colors.white,
    primaryContainer: tones.sage,
    onPrimaryContainer: tones.ink,
    secondary: tones.amber,
    secondaryContainer: tones.honey,
    onSecondaryContainer: tones.amber,
    surface: tones.surface,
    surfaceContainerLowest: softNight ? tones.paper : null,
    surfaceContainerLow: softNight ? tones.surface : null,
    surfaceContainer: softNight ? tones.surface : null,
    surfaceContainerHigh: softNight ? tones.surface : null,
    surfaceContainerHighest: softNight ? tones.paper : null,
    outline: softNight ? tones.fieldOutline : null,
    onSurface: tones.ink,
    onSurfaceVariant: tones.muted,
    outlineVariant: tones.line,
  );
  // The family game's decorative font is unsuitable for long goal names.
  final material = ThemeData(
    useMaterial3: true,
    platform: base.platform,
    colorScheme: colors,
  );
  return material.copyWith(
    colorScheme: colors,
    extensions: [tones],
    scaffoldBackgroundColor: tones.paper,
    textTheme: material.textTheme.apply(
      bodyColor: tones.ink,
      displayColor: tones.ink,
    ),
    appBarTheme: material.appBarTheme.copyWith(
      elevation: 0,
      scrolledUnderElevation: 0,
      backgroundColor: tones.paper,
      foregroundColor: tones.ink,
    ),
    cardTheme: material.cardTheme.copyWith(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: tones.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: tones.line),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      elevation: 0,
      backgroundColor: tones.surface,
      indicatorColor: tones.sage,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected) ? p : tones.muted,
          size: 23,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => material.textTheme.labelMedium?.copyWith(
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.bold
              : FontWeight.normal,
          color: tones.ink,
        ),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        enableFeedback: false,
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
        enableFeedback: false,
        minimumSize: const Size(48, 48),
        textStyle: material.textTheme.labelLarge?.copyWith(
          fontWeight: FontWeight.w700,
          fontSize: 15,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(enableFeedback: false),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(enableFeedback: false),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: tones.paper,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: PersonalPalette.ink,
      actionTextColor: PersonalPalette.sage,
    ),
    dividerColor: tones.line,
  );
}
