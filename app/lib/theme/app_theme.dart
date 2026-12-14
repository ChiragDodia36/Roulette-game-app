import 'package:flutter/material.dart';

import 'tokens.dart';

/// The app's dark Material 3 theme, built from [RouletteTokens.dark].
ThemeData appTheme() {
  final t = RouletteTokens.dark;
  return ThemeData(
    useMaterial3: true,
    fontFamily: 'Roboto', // bundled in assets/fonts, so it works offline
    brightness: Brightness.dark,
    colorScheme: ColorScheme.dark(
      surface: t.surface,
      primary: t.chalk,
      onPrimary: t.ink,
      onSurface: t.text,
      error: t.pocketRed,
    ),
    scaffoldBackgroundColor: t.bg,
    extensions: const [RouletteTokens.dark],
    // Feedback comes from each control's own pressed state, not a splash.
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    textTheme: TextTheme(
      displaySmall: TypeScale.balance.copyWith(color: t.text),
      headlineSmall: TypeScale.sheetTitle.copyWith(color: t.text),
      bodyLarge: TypeScale.body.copyWith(color: t.text),
      bodyMedium: TypeScale.body.copyWith(color: t.text),
      labelLarge: TypeScale.button.copyWith(color: t.text),
      bodySmall: TypeScale.caption.copyWith(color: t.text2),
      labelSmall: TypeScale.caption.copyWith(color: t.text2),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: t.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.sheet)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: t.surface,
      contentTextStyle: TypeScale.body.copyWith(color: t.text),
    ),
  );
}
