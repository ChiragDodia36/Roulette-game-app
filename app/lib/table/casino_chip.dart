import 'package:flutter/material.dart';

import '../theme/tokens.dart';

/// A clean modern chip: flat pastel face, a faint inner ring, the value
/// label and a soft shadow, drawn with a single [CustomPainter].
class CasinoChip extends StatelessWidget {
  /// Creates a chip of denomination [value] (10, 50, 100, 500 or 1000).
  ///
  /// [label] replaces the default text; an empty label draws a blank chip.
  /// [shadowScale] grows the drop shadow (1 at rest).
  const CasinoChip({
    super.key,
    required this.value,
    required this.diameter,
    this.label,
    this.shadowScale = 1,
  });

  /// Chip denomination; picks the face and label colours.
  final int value;

  /// Outer diameter in points.
  final double diameter;

  /// Text on the face, or null for the denomination ("1K" for 1000).
  final String? label;

  /// Multiplier for the shadow blur and offset.
  final double shadowScale;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final face = t.chipColor(value);
    final ring = t.ink.withValues(alpha: 0.1);
    final text = label ?? (value == 1000 ? '1K' : '$value');
    return SizedBox.square(
      dimension: diameter,
      child: CustomPaint(
        painter: _ChipPainter(face, ring, shadowScale),
        child: text.isEmpty
            ? null
            : Center(
                child: SizedBox(
                  width: diameter * 0.62,
                  height: diameter * 0.46,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      text,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: t.chipLabelColor(value),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}

class _ChipPainter extends CustomPainter {
  _ChipPainter(this.face, this.ring, this.shadowScale);

  final Color face;
  final Color ring;
  final double shadowScale;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2;
    canvas.drawCircle(
      c.translate(0, 1.5 * shadowScale),
      r,
      Paint()
        ..color = const Color(0x4D000000)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 1.5 * shadowScale),
    );
    canvas.drawCircle(c, r, Paint()..color = face);
    canvas.drawCircle(
      c,
      r * 0.78,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = ring,
    );
  }

  @override
  bool shouldRepaint(_ChipPainter old) =>
      old.face != face || old.ring != ring || old.shadowScale != shadowScale;
}
