import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/tokens.dart';

/// A soft accent outline for the first-bet guide: it glows three times (600 ms
/// each), then rests as a steady outline. Under Reduce Motion it is only the
/// steady outline. Draws over its parent and never takes a tap.
class GuideGlow extends StatefulWidget {
  /// Creates the outline. [radius] is the corner radius, ignored when
  /// [circle] is true.
  const GuideGlow({super.key, this.radius = 10, this.circle = false});

  /// Corner radius of the outlined shape.
  final double radius;

  /// Whether the outline is a circle.
  final bool circle;

  @override
  State<GuideGlow> createState() => _GuideGlowState();
}

class _GuideGlowState extends State<GuideGlow>
    with SingleTickerProviderStateMixin {
  static const _rest = 0.55;

  late final AnimationController _a = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
    // Reduce Motion is handled below; the length must not be scaled.
    animationBehavior: AnimationBehavior.preserve,
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _a.stop(); // Reduce Motion turned on mid-glow: rest at the outline
      _started = true;
      return;
    }
    if (_started) return;
    _started = true;
    _a.forward();
  }

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = context.tokens.accent;
    return IgnorePointer(
      child: ExcludeSemantics(
        child: AnimatedBuilder(
          animation: _a,
          builder: (_, _) {
            // Three 600 ms swells; the last one lands on the resting level.
            final wave = _a.isAnimating
                ? math.sin(math.pi * ((_a.value * 3) % 1))
                : 0.0;
            final level = _rest + (1 - _rest) * wave;
            return DecoratedBox(
              decoration: BoxDecoration(
                shape: widget.circle ? BoxShape.circle : BoxShape.rectangle,
                borderRadius: widget.circle
                    ? null
                    : BorderRadius.circular(widget.radius),
                border: Border.all(
                  color: color.withValues(alpha: level),
                  width: 2,
                ),
                boxShadow: [
                  BoxShadow(
                    color: color.withValues(alpha: 0.35 * wave),
                    blurRadius: 10,
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
