import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:roulette_engine/roulette_engine.dart';

import '../theme/tokens.dart';
import 'spin_plan.dart';

const double _tau = 2 * math.pi;
const double _tilt = -0.96;
const double _perspective = 0.0011;

/// Paints the 2.5D wheel (ARCHITECTURE.md section 9): a bowl, a rotor with
/// 37 pockets, a cone and the ball, all under one perspective camera.
///
/// Angles follow [SpinPlan]: clockwise, 0 at the top of the wheel plane.
/// Pocket `i` of [EuropeanWheel.order] sits at `rotorAngle + i * 2π / 37`.
/// Lighting is fixed while the rotor turns.
class WheelPainter extends CustomPainter {
  /// Creates a painter for [plan] at normalised time [t] (0..1).
  const WheelPainter({
    required this.plan,
    required this.t,
    required this.tokens,
  });

  /// The spin being drawn.
  final SpinPlan plan;

  /// Normalised time, 0..1.
  final double t;

  /// Colours for the wheel.
  final RouletteTokens tokens;

  // Rotor picture cache: rebuilt only when the size or palette changes.
  static ui.Picture? _rotor;
  static double _rotorRadius = 0;
  static RouletteTokens? _rotorTokens;

  @override
  void paint(Canvas canvas, Size size) {
    // Fit the projected bowl into [size]: the near edge grows by 1 / w.
    final half = size.width / 2;
    final sinTilt = math.sin(-_tilt);
    final byWidth = half / (1 + _perspective * sinTilt * half);
    final byHeight = (size.height / 2) / (1.04 * math.cos(_tilt).abs());
    final r = math.min(byWidth, byHeight) * 0.97;
    if (r <= 4) return;
    final u = r * 0.92; // radius of the ball track
    final centre = size.center(Offset.zero);

    final cam = Matrix4.identity()
      ..setEntry(3, 2, _perspective)
      ..rotateX(_tilt);
    final full = Matrix4.translationValues(centre.dx, centre.dy, 0)
      ..multiply(cam);

    _paintBowl(canvas, full, r, u);
    _paintRotor(canvas, full, r, u);
    _paintLight(canvas, full, r, u);
    _paintCone(canvas, full, u);
    _paintBall(canvas, cam, centre, u);
  }

  void _paintBowl(Canvas canvas, Matrix4 full, double r, double u) {
    // A darker lip under the bowl gives it thickness.
    canvas.save();
    canvas.translate(0, r * 0.05);
    canvas.transform(full.storage);
    canvas.drawCircle(
      Offset.zero,
      r,
      Paint()..color = Color.lerp(tokens.bg, const Color(0xFF000000), 0.35)!,
    );
    canvas.restore();

    canvas.save();
    canvas.transform(full.storage);
    final rim = Rect.fromCircle(center: Offset.zero, radius: r);
    canvas.drawCircle(
      Offset.zero,
      r,
      Paint()
        ..shader = ui.Gradient.radial(
          Offset.zero,
          r,
          [tokens.line, Color.lerp(tokens.line, tokens.bg, 0.6)!],
          const [0.8, 1],
        ),
    );
    // Ball track: a shallow slope from the rim down to the rotor.
    canvas.drawCircle(
      Offset.zero,
      u * 1.08,
      Paint()
        ..shader = ui.Gradient.radial(
          Offset.zero,
          u * 1.08,
          [
            Color.lerp(tokens.surface, tokens.bg, 0.55)!,
            tokens.surface,
            Color.lerp(tokens.surface, tokens.line, 0.5)!,
          ],
          const [0.6, 0.85, 1],
        ),
    );
    // Eight deflector diamonds on the track.
    final diamond = Paint()..color = tokens.chip100.withValues(alpha: 0.85);
    for (var i = 0; i < 8; i++) {
      canvas.save();
      canvas.rotate(i * _tau / 8 + _tau / 16);
      canvas.translate(0, -u * 1.0);
      final s = r * 0.03;
      canvas.drawPath(
        Path()
          ..moveTo(0, -s * 1.5)
          ..lineTo(s, 0)
          ..lineTo(0, s * 1.5)
          ..lineTo(-s, 0)
          ..close(),
        diamond,
      );
      canvas.restore();
    }
    canvas.restore();

    // Fixed soft specular arc on the upper-left rim (screen space lighting).
    canvas.save();
    canvas.transform(full.storage);
    canvas.drawArc(
      rim.deflate(r * 0.03),
      math.pi * 1.1,
      math.pi * 0.55,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.03
        ..strokeCap = StrokeCap.round
        ..color = tokens.text.withValues(alpha: 0.22)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.02),
    );
    canvas.restore();
  }

  void _paintRotor(Canvas canvas, Matrix4 full, double r, double u) {
    final cached = _rotor;
    if (cached == null || _rotorRadius != r || _rotorTokens != tokens) {
      _rotor = _buildRotor(u);
      _rotorRadius = r;
      _rotorTokens = tokens;
    }
    canvas.save();
    canvas.transform(full.storage);
    canvas.rotate(plan.rotorAngle(t));
    canvas.drawPicture(_rotor!);
    canvas.restore();
  }

  ui.Picture _buildRotor(double u) {
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    const step = _tau / EuropeanWheel.pocketCount;
    final inner = u * 0.55;
    final outer = u * 0.88;
    final innerRect = Rect.fromCircle(center: Offset.zero, radius: inner);
    final outerRect = Rect.fromCircle(center: Offset.zero, radius: outer);

    // Outer ring and inner floor.
    c.drawCircle(
      Offset.zero,
      u * 0.92,
      Paint()..color = Color.lerp(tokens.line, tokens.text2, 0.35)!,
    );
    c.drawCircle(
      Offset.zero,
      inner,
      Paint()..color = Color.lerp(tokens.surface, tokens.bg, 0.4)!,
    );

    final sep = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.8, u * 0.008)
      ..color = tokens.line;
    final order = EuropeanWheel.order;
    for (var i = 0; i < order.length; i++) {
      final a0 = i * step - step / 2 - _tau / 4;
      final p = Path()
        ..arcTo(outerRect, a0, step, true)
        ..arcTo(innerRect, a0 + step, -step, false)
        ..close();
      c.drawPath(p, Paint()..color = tokens.pocketColor(order[i]));
      c.drawPath(p, sep);
    }

    // Four spokes make the rotation readable.
    final spoke = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = u * 0.03
      ..color = tokens.text2.withValues(alpha: 0.5);
    for (var i = 0; i < 4; i++) {
      final a = i * _tau / 4;
      c.drawLine(
        Offset(math.sin(a), -math.cos(a)) * (u * 0.2),
        Offset(math.sin(a), -math.cos(a)) * (inner - u * 0.02),
        spoke,
      );
    }

    // Numbers, with their tops toward the centre so the near side reads.
    final style = TextStyle(
      color: tokens.text,
      fontSize: u * 0.085,
      fontWeight: FontWeight.w600,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    for (var i = 0; i < order.length; i++) {
      final tp = TextPainter(
        text: TextSpan(text: '${order[i]}', style: style),
        textDirection: TextDirection.ltr,
      )..layout();
      c.save();
      c.rotate(i * step);
      c.translate(0, -u * 0.83);
      c.rotate(math.pi);
      tp.paint(c, Offset(-tp.width / 2, -tp.height / 2));
      c.restore();
    }
    return rec.endRecording();
  }

  /// A static light over the rotor: bright upper-left, dark lower-right.
  void _paintLight(Canvas canvas, Matrix4 full, double r, double u) {
    canvas.save();
    canvas.transform(full.storage);
    final rect = Rect.fromCircle(center: Offset.zero, radius: u * 0.92);
    canvas.drawCircle(
      Offset.zero,
      u * 0.92,
      Paint()
        ..shader = ui.Gradient.linear(
          rect.topLeft,
          rect.bottomRight,
          [
            tokens.text.withValues(alpha: 0.14),
            const Color(0x00000000),
            const Color(0xFF000000).withValues(alpha: 0.22),
          ],
          const [0, 0.5, 1],
        ),
    );
    canvas.restore();
  }

  void _paintCone(Canvas canvas, Matrix4 full, double u) {
    canvas.save();
    canvas.transform(full.storage);
    final cr = u * 0.30;
    canvas.drawCircle(
      Offset.zero,
      cr,
      Paint()
        ..shader = ui.Gradient.radial(
          Offset(-cr * 0.3, -cr * 0.35),
          cr * 1.2,
          [
            Color.lerp(tokens.text2, tokens.text, 0.5)!,
            tokens.text2,
            Color.lerp(tokens.line, tokens.bg, 0.5)!,
          ],
          const [0, 0.45, 1],
        ),
    );
    canvas.drawCircle(
      Offset(-cr * 0.28, -cr * 0.3),
      cr * 0.16,
      Paint()
        ..color = tokens.text.withValues(alpha: 0.55)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, cr * 0.1),
    );
    canvas.restore();
  }

  void _paintBall(Canvas canvas, Matrix4 cam, Offset centre, double u) {
    final a = plan.ballAngle(t);
    final rho = plan.ballRadius(t) * u;
    final x = rho * math.sin(a);
    final y = -rho * math.cos(a);
    final s = cam.storage;
    final w = s[3] * x + s[7] * y + s[15];
    final p = MatrixUtils.transformPoint(cam, Offset(x, y)) + centre;
    final br = u * 0.05 / w;

    // Contact shadow on the surface, squashed by the tilt.
    canvas.save();
    canvas.translate(p.dx, p.dy);
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(br * 0.15, br * 0.2),
        width: br * 2.1,
        height: br * 1.0,
      ),
      Paint()
        ..color = const Color(0xFF000000).withValues(alpha: 0.4)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, br * 0.35),
    );
    canvas.restore();

    // The sphere stays an unprojected circle, lifted by its own radius.
    final c = p.translate(0, -br * 0.8);
    canvas.drawCircle(
      c,
      br,
      Paint()
        ..shader = ui.Gradient.radial(
          c.translate(-br * 0.35, -br * 0.4),
          br * 1.5,
          [
            const Color(0xFFFFFFFF),
            const Color(0xFFE6E3DA),
            const Color(0xFF9C9A93),
          ],
          const [0, 0.5, 1],
        ),
    );
  }

  @override
  bool shouldRepaint(WheelPainter old) =>
      old.t != t || old.plan != plan || old.tokens != tokens;
}
