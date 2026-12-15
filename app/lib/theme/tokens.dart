import 'package:flutter/material.dart';
import 'package:roulette_engine/roulette_engine.dart';

/// Colour tokens for the "Soft night" palette (DECISIONS D21).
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
    required this.bgGlow,
    required this.felt,
    required this.feltDeep,
    required this.gold,
    required this.goldDeep,
    required this.win,
  });

  /// Midnight indigo, emerald felt, ruby and gold.
  static const RouletteTokens dark = RouletteTokens(
    bg: Color(0xFF000000),
    surface: Color(0xFF161618),
    line: Color(0xFF2A2A2D),
    text: Color(0xFFFFFFFF),
    text2: Color(0xFF8A8A8E),
    pocketRed: Color(0xFFE5484D),
    pocketBlack: Color(0xFF2A2A2D),
    pocketGreen: Color(0xFF3E9B6B),
    chalk: Color(0xFFC9C2FF),
    ink: Color(0xFF000000),
    chip10: Color(0xFFA8D8FF),
    chip50: Color(0xFFB9F0C9),
    chip100: Color(0xFFFFFFFF),
    chip500: Color(0xFFD4C4FF),
    chip1k: Color(0xFFFFD99A),
    // White at 18% alpha.
    highlight: Color(0x2EFFFFFF),
    bgGlow: Color(0xFF000000),
    felt: Color(0xFF161618),
    feltDeep: Color(0xFF232326),
    gold: Color(0xFFC9C2FF),
    goldDeep: Color(0xFFBDF0DA),
    win: Color(0xFF7BD8A6),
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

  /// Centre colour of the screen background glow.
  final Color bgGlow;

  /// Table felt, centre of its gradient.
  final Color felt;

  /// Table felt, edge of its gradient.
  final Color feltDeep;

  /// Gold accent: Spin button, selected chip ring, rails.
  final Color gold;

  /// Darker end of the gold gradient.
  final Color goldDeep;

  /// Positive amounts and wins.
  final Color win;

  /// Start of the pastel accent gradient (lavender), alias of [gold].
  Color get accent => gold;

  /// End of the pastel accent gradient (mint), alias of [goldDeep].
  Color get accentEnd => goldDeep;

  /// Inset card behind the table and grouped lists (alias of [felt]).
  Color get card => felt;

  /// Raised fill inside a card: outside bets, rows (alias of [feltDeep]).
  Color get cardRaised => feltDeep;

  /// The same palette for Increase Contrast: secondary text as bright as
  /// primary text and brighter hairlines.
  RouletteTokens get highContrast =>
      copyWith(text2: text, line: const Color(0xFFBDBDC2));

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
    10 || 50 || 100 || 500 || 1000 => ink,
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
    Color? bgGlow,
    Color? felt,
    Color? feltDeep,
    Color? gold,
    Color? goldDeep,
    Color? win,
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
      bgGlow: bgGlow ?? this.bgGlow,
      felt: felt ?? this.felt,
      feltDeep: feltDeep ?? this.feltDeep,
      gold: gold ?? this.gold,
      goldDeep: goldDeep ?? this.goldDeep,
      win: win ?? this.win,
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
      bgGlow: Color.lerp(bgGlow, other.bgGlow, t)!,
      felt: Color.lerp(felt, other.felt, t)!,
      feltDeep: Color.lerp(feltDeep, other.feltDeep, t)!,
      gold: Color.lerp(gold, other.gold, t)!,
      goldDeep: Color.lerp(goldDeep, other.goldDeep, t)!,
      win: Color.lerp(win, other.win, t)!,
    );
  }
}

/// Reads the [RouletteTokens] extension from the nearest [Theme].
extension RouletteTokensX on BuildContext {
  /// The colour tokens of the current theme.
  RouletteTokens get tokens {
    final t = Theme.of(this).extension<RouletteTokens>()!;
    // Increase Contrast: brighter secondary text and hairlines.
    return MediaQuery.maybeHighContrastOf(this) == true ? t.highContrast : t;
  }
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
