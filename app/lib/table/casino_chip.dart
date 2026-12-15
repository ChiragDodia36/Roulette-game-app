import 'package:flutter/material.dart';

import '../state/game_controller.dart';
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
    this.tick = false,
  });

  /// Chip denomination; picks the face and label colours.
  final int value;

  /// Outer diameter in points.
  final double diameter;

  /// Text on the face, or null for the denomination ("1K" for 1000).
  final String? label;

  /// Multiplier for the shadow blur and offset.
  final double shadowScale;

  /// Whether a changed [label] slides in (a count ticking up) instead of
  /// swapping. Ignored under Reduce Motion.
  final bool tick;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final face = t.chipColor(value);
    final ring = t.ink.withValues(alpha: 0.1);
    final text = label ?? (value == 1000 ? '1K' : '$value');
    final style = TextStyle(
      fontSize: 16,
      fontWeight: FontWeight.w600,
      color: t.chipLabelColor(value),
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final ticking = tick && !MediaQuery.disableAnimationsOf(context);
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
                    child: ticking
                        ? AnimatedSwitcher(
                            duration: const Duration(milliseconds: 160),
                            transitionBuilder: (child, anim) {
                              final incoming = child.key == ValueKey(text);
                              return ClipRect(
                                child: FadeTransition(
                                  opacity: anim,
                                  child: SlideTransition(
                                    position: Tween(
                                      begin: Offset(0, incoming ? 0.6 : -0.6),
                                      end: Offset.zero,
                                    ).animate(anim),
                                    child: child,
                                  ),
                                ),
                              );
                            },
                            child: Text(
                              text,
                              key: ValueKey(text),
                              style: style,
                            ),
                          )
                        : Text(text, style: style),
                  ),
                ),
              ),
      ),
    );
  }
}

/// The chips on one bet spot: a face for the biggest denomination that fits
/// [amount], a second face peeking out behind it when the stack is deeper,
/// and the compact amount as the label.
class ChipStack extends StatelessWidget {
  /// Creates a stack of [amount] chips drawn [diameter] points wide.
  const ChipStack({
    super.key,
    required this.amount,
    required this.diameter,
    this.shadowScale = 1,
    this.tick = false,
  });

  /// Chips on the spot.
  final int amount;

  /// Outer diameter of one face.
  final double diameter;

  /// Multiplier for the shadow blur and offset.
  final double shadowScale;

  /// Whether the label slides when [amount] changes.
  final bool tick;

  /// The denomination whose face a stack of [amount] wears.
  static int faceFor(int amount) => GameController.chipValues.lastWhere(
    (v) => v <= amount,
    orElse: () => GameController.chipValues.first,
  );

  /// "10", "250", "1.2K", "6.2K", "15K": rounded, never truncated.
  static String compact(int n) {
    if (n < 1000) return '$n';
    if (n < 10000) {
      final tenths = (n / 100).round();
      return tenths % 10 == 0 ? '${tenths ~/ 10}K' : '${tenths / 10}K';
    }
    return '${(n / 1000).round()}K';
  }

  @override
  Widget build(BuildContext context) {
    final value = faceFor(amount);
    return SizedBox.square(
      dimension: diameter,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          if (amount > value)
            Positioned(
              top: 2,
              left: 0,
              child: CasinoChip(
                value: value,
                diameter: diameter,
                label: '',
                shadowScale: shadowScale,
              ),
            ),
          CasinoChip(
            value: value,
            diameter: diameter,
            label: compact(amount),
            shadowScale: shadowScale,
            tick: tick,
          ),
        ],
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
