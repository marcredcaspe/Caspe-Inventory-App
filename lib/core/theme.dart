import 'package:flutter/material.dart';

/// Colour tokens from the UI/UX brief. All shades share one burgundy hue.
class C {
  static const wine900 = Color(0xFF4B0F1E);
  static const wine800 = Color(0xFF6D1D32);
  static const wine700 = Color(0xFF8E2B44);
  static const rose600 = Color(0xFFB23C59);
  static const rose500 = Color(0xFFCC5671); // chart bars only
  static const rose400 = Color(0xFFE07A94); // logo mark only
  static const blush = Color(0xFFF7D6DC);
  static const ink = Color(0xFF26161B);
  static const text2 = Color(0xFF6B5A60);
  static const text3 = Color(0xFF7A6A70);
  static const canvas = Color(0xFFFAF6F7);
  static const surface = Color(0xFFFFFFFF);
  static const borderInput = Color(0xFF8C7B81);
  static const borderSubtle = Color(0xFFEADDE0);
  static const ok = Color(0xFF1E6B55);
  static const okBg = Color(0xFFE2F2EC);
  static const warn = Color(0xFF8A4B00);
  static const warnBg = Color(0xFFFFF0D4);
  static const bad = Color(0xFF9E2A0B);
  static const badBg = Color(0xFFFCE9E2);
  static const info = Color(0xFF2F5D8A);
  static const infoBg = Color(0xFFE6EEF7);
  static const shadow = Color(0x1F4B0F1E); // wine-tinted shadow
}

/// Monospaced figures with a slashed zero, used for every price and number.
const TextStyle mono = TextStyle(
  fontFamily: 'PlexMono',
  fontFeatures: [FontFeature('zero')],
);

TextStyle monoStyle({double size = 15, FontWeight weight = FontWeight.w500, Color color = C.ink}) =>
    mono.copyWith(fontSize: size, fontWeight: weight, color: color);

const TextStyle labelStyle = TextStyle(
  fontSize: 14,
  height: 20 / 14,
  fontWeight: FontWeight.w500,
  color: C.text2,
);

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: C.wine900).copyWith(
    primary: C.wine900,
    onPrimary: Colors.white,
    secondary: C.rose600,
    onSecondary: Colors.white,
    surface: C.surface,
    onSurface: C.ink,
    error: C.bad,
    onError: Colors.white,
    outline: C.borderInput,
    outlineVariant: C.borderSubtle,
    primaryContainer: C.blush,
    onPrimaryContainer: C.wine900,
  );
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(8));
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: C.canvas,
    fontFamily: 'PlexSans',
    iconTheme: const IconThemeData(color: Colors.black87, applyTextScaling: true), // icons grow with the words
    visualDensity: VisualDensity.standard,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 48),
        shape: shape,
        textStyle: const TextStyle(fontFamily: 'PlexSans', fontSize: 15, fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
        shape: shape,
        foregroundColor: C.ink,
        side: const BorderSide(color: C.borderInput),
        textStyle: const TextStyle(fontFamily: 'PlexSans', fontSize: 15, fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        foregroundColor: C.wine700,
        textStyle: const TextStyle(fontFamily: 'PlexSans', fontSize: 15, fontWeight: FontWeight.w600),
      ),
    ),
    dividerColor: C.borderSubtle,
  );
}

/// Standard text field decoration: outlined, 8 px corners, wine focus ring.
InputDecoration deco(String label, {String? hint, String? helper, String? error, Widget? prefix, Widget? suffix}) {
  OutlineInputBorder b(Color c, double w) =>
      OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: c, width: w));
  return InputDecoration(
    labelText: label,
    hintText: hint,
    helperText: helper,
    errorText: error,
    prefixIcon: prefix,
    suffixIcon: suffix,
    filled: true,
    fillColor: C.surface,
    isDense: false,
    border: b(C.borderInput, 1),
    enabledBorder: b(C.borderInput, 1),
    focusedBorder: b(C.wine700, 2),
    errorBorder: b(C.bad, 1.5),
    focusedErrorBorder: b(C.bad, 2),
    helperMaxLines: 3,
    errorMaxLines: 3,
  );
}
