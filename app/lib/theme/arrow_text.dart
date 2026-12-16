import 'package:flutter/material.dart';

/// "from → to" for stake-to-return amounts.
///
/// The arrow comes from the Material icon font: the bundled Roboto has no
/// U+2192, and the web build loads no fallback fonts, so a plain "→" would
/// show as an empty box there. Screen readers hear "from to to".
class ArrowText extends StatelessWidget {
  /// Shows [from], an arrow, then [to], in [style].
  const ArrowText(this.from, this.to, {super.key, required this.style});

  /// The amount before the arrow.
  final String from;

  /// The amount after the arrow.
  final String to;

  /// Text style for the whole line.
  final TextStyle style;

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      children: [
        TextSpan(text: '$from '),
        TextSpan(
          text: String.fromCharCode(Icons.arrow_forward.codePoint),
          style: TextStyle(
            fontFamily: Icons.arrow_forward.fontFamily,
            package: Icons.arrow_forward.fontPackage,
          ),
        ),
        TextSpan(text: ' $to'),
      ],
    ),
    style: style,
    semanticsLabel: '$from to $to',
  );
}
