import 'package:flutter/material.dart';
import 'package:roulette_engine/roulette_engine.dart';

/// Colour tokens for the quiet table palette (ARCHITECTURE.md §11).
///
/// Reach them from the widget tree with `context.tokens`.
final class RouletteTokens extends ThemeExtension<RouletteTokens> {
  /// Creates a token set. Use [RouletteTokens.dark] for the app palette.
  const RouletteTokens({
    required this.bg,
    required this.surface,
    required this.line,
    required this.text,
    required this.text2,
    required this.pocketRed,
    required this.pocketBlack,
    required this.pocketGreen,
    required this.chalk,
    required this.ink,
    required this.chip10,
    required this.chip50,
    required this.chip100,
    required this.chip500,
    required this.chip1k,
    required this.highlight,
  });

  /// The dark slate palette from §11.
  static const RouletteTokens dark = RouletteTokens(
    bg: Color(0xFF0F1626),
    surface: Color(0xFF18233A),
    line: Color(0xFF2A3756),
    text: Color(0xFFEEF2F8),
    text2: Color(0xFF8C9AB5),
    pocketRed: Color(0xFFD94F4F),
    pocketBlack: Color(0xFF232A3A),
    pocketGreen: Color(0xFF2E8B6A),
    chalk: Color(0xFFEEF2F8),
    ink: Color(0xFF0F1626),
    chip10: Color(0xFF5B7DB1),
    chip50: Color(0xFF3A9C8F),
    chip100: Color(0xFFE9E4D8),
    chip500: Color(0xFF8E5BA8),
    chip1k: Color(0xFFD8A24A),
    // Text at 18% alpha (0x2E / 0xFF is about 0.18).
    highlight: Color(0x2EEEF2F8),
  );

  /// Screen background.
  final Color bg;

  /// Strips, sheets and the chip tray.
  final Color surface;

  /// Dividers and decorative grid gaps.
  final Color line;

  /// Primary text.
  final Color text;

  /// Secondary text and captions.
  final Color text2;

  /// Red pockets and red numbers.
  final Color pocketRed;

  /// Black pockets and black numbers.
  final Color pocketBlack;

  /// The green zero.
  final Color pocketGreen;

  /// Spin button fill.
  final Color chalk;

  /// Spin button label and other text on chalk or light chips.
  final Color ink;

  /// Chip face for value 10.
  final Color chip10;

  /// Chip face for value 50.
  final Color chip50;

  /// Chip face for value 100.
  final Color chip100;

  /// Chip face for value 500.
  final Color chip500;

  /// Chip face for value 1000.
  final Color chip1k;

  /// Covered-number preview overlay.
  final Color highlight;

  /// Colour of the pocket for [number] (green for 0, otherwise red or black).
  Color pocketColor(int number) => switch (EuropeanWheel.colorOf(number)) {
    PocketColor.red => pocketRed,
    PocketColor.black => pocketBlack,
    PocketColor.green => pocketGreen,
  };

  /// Chip face colour for a chip [value] of 10, 50, 100, 500 or 1000.
  ///
  /// Throws [ArgumentError] for any other value.
  Color chipColor(int value) => switch (value) {
    10 => chip10,
    50 => chip50,
    100 => chip100,
    500 => chip500,
    1000 => chip1k,
    _ => throw ArgumentError.value(value, 'value', 'not a chip denomination'),
  };

  /// Label colour that reads on the chip face for [value], per §11 contrast.
  ///
  /// Throws [ArgumentError] for any other value.
  Color chipLabelColor(int value) => switch (value) {
    10 => text,
    50 => ink,
    100 => ink,
    500 => text,
    1000 => ink,
    _ => throw ArgumentError.value(value, 'value', 'not a chip denomination'),
  };

  @override
  RouletteTokens copyWith({
    Color? bg,
    Color? surface,
    Color? line,
    Color? text,
    Color? text2,
    Color? pocketRed,
    Color? pocketBlack,
    Color? pocketGreen,
    Color? chalk,
    Color? ink,
    Color? chip10,
    Color? chip50,
    Color? chip100,
    Color? chip500,
    Color? chip1k,
    Color? highlight,
  }) {
    return RouletteTokens(
      bg: bg ?? this.bg,
      surface: surface ?? this.surface,
      line: line ?? this.line,
      text: text ?? this.text,
      text2: text2 ?? this.text2,
      pocketRed: pocketRed ?? this.pocketRed,
      pocketBlack: pocketBlack ?? this.pocketBlack,
      pocketGreen: pocketGreen ?? this.pocketGreen,
      chalk: chalk ?? this.chalk,
      ink: ink ?? this.ink,
      chip10: chip10 ?? this.chip10,
      chip50: chip50 ?? this.chip50,
      chip100: chip100 ?? this.chip100,
      chip500: chip500 ?? this.chip500,
      chip1k: chip1k ?? this.chip1k,
      highlight: highlight ?? this.highlight,
    );
  }

  @override
  RouletteTokens lerp(
    covariant ThemeExtension<RouletteTokens>? other,
    double t,
  ) {
    if (other is! RouletteTokens) return this;
    return RouletteTokens(
      bg: Color.lerp(bg, other.bg, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      line: Color.lerp(line, other.line, t)!,
      text: Color.lerp(text, other.text, t)!,
      text2: Color.lerp(text2, other.text2, t)!,
      pocketRed: Color.lerp(pocketRed, other.pocketRed, t)!,
      pocketBlack: Color.lerp(pocketBlack, other.pocketBlack, t)!,
      pocketGreen: Color.lerp(pocketGreen, other.pocketGreen, t)!,
      chalk: Color.lerp(chalk, other.chalk, t)!,
      ink: Color.lerp(ink, other.ink, t)!,
      chip10: Color.lerp(chip10, other.chip10, t)!,
      chip50: Color.lerp(chip50, other.chip50, t)!,
      chip100: Color.lerp(chip100, other.chip100, t)!,
      chip500: Color.lerp(chip500, other.chip500, t)!,
      chip1k: Color.lerp(chip1k, other.chip1k, t)!,
      highlight: Color.lerp(highlight, other.highlight, t)!,
    );
  }
}

/// Reads the [RouletteTokens] extension from the nearest [Theme].
extension RouletteTokensX on BuildContext {
  /// The colour tokens of the current theme.
  RouletteTokens get tokens => Theme.of(this).extension<RouletteTokens>()!;
}

/// Spacing on a 4 pt grid.
abstract final class Space {
  /// 4 pt.
  static const double xs = 4;

  /// 8 pt.
  static const double s = 8;

  /// 12 pt.
  static const double m = 12;

  /// 16 pt.
  static const double l = 16;

  /// 24 pt.
  static const double xl = 24;

  /// 32 pt.
  static const double xxl = 32;
}

/// Corner radii by hierarchy: cells, buttons, sheets. Chips are round.
abstract final class Radii {
  /// Grid cells, 6 pt.
  static const double cell = 6;

  /// Buttons, 14 pt.
  static const double button = 14;

  /// Sheets, 20 pt.
  static const double sheet = 20;
}

/// Motion timings. Curves are critically damped, so nothing overshoots.
abstract final class Motion {
  /// Standard UI transition, 350 ms.
  static const Duration quick = Duration(milliseconds: 350);

  /// Ease-out curve with no overshoot.
  static const Curve spring = Curves.easeOutCubic;

  /// Net-win count-up, 600 ms.
  static const Duration countUp = Duration(milliseconds: 600);
}

/// Text styles. Colours are applied by the theme or at the call site.
abstract final class TypeScale {
  /// Balance display, 34 pt semibold.
  static const TextStyle balance = TextStyle(
    fontSize: 34,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.4,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  /// Sheet titles, 22 pt semibold.
  static const TextStyle sheetTitle = TextStyle(
    fontSize: 22,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.2,
  );

  /// Grid numbers, 20 pt semibold.
  static const TextStyle gridNumber = TextStyle(
    fontSize: 20,
    fontWeight: FontWeight.w600,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  /// Body copy, 17 pt regular.
  static const TextStyle body = TextStyle(
    fontSize: 17,
    fontWeight: FontWeight.w400,
  );

  /// Buttons, 17 pt semibold.
  static const TextStyle button = TextStyle(
    fontSize: 17,
    fontWeight: FontWeight.w600,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  /// Captions and commitment lines, 13 pt regular.
  static const TextStyle caption = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w400,
    fontFeatures: [FontFeature.tabularFigures()],
  );
}
