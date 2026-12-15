import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/tokens.dart';

/// A tiny wheel outline that turns once every four seconds, for the "Waking
/// the table" line. Under Reduce Motion it stands still. Decorative: the text
/// next to it says the words.
class WakingRotor extends StatefulWidget {
  /// Creates the rotor, [size] points square.
  const WakingRotor({super.key, this.size = 16});

  /// Width and height.
  final double size;

  @override
  State<WakingRotor> createState() => _WakingRotorState();
}

class _WakingRotorState extends State<WakingRotor>
    with SingleTickerProviderStateMixin {
  late final AnimationController _turn = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 4),
    animationBehavior: AnimationBehavior.preserve,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _turn.stop();
    } else if (!_turn.isAnimating) {
      _turn.repeat();
    }
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: RotationTransition(
        turns: _turn,
        child: CustomPaint(
          size: Size.square(widget.size),
          painter: _RotorPainter(context.tokens.text2),
        ),
      ),
    ),
  );
}

class _RotorPainter extends CustomPainter {
  _RotorPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2 - 1;
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(c, r, line);
    canvas.drawCircle(c, r * 0.4, line);
    // Eight spokes between the rings.
    for (var i = 0; i < 8; i++) {
      final a = i * math.pi / 4;
      final d = Offset(math.cos(a), math.sin(a));
      canvas.drawLine(c + d * (r * 0.4), c + d * r, line);
    }
  }

  @override
  bool shouldRepaint(_RotorPainter old) => old.color != color;
}
