import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:roulette_engine/roulette_engine.dart';

import '../theme/tokens.dart';
import 'spin_plan.dart';

const double _tau = 2 * math.pi;
const double _step = _tau / EuropeanWheel.pocketCount;

// Band radii, in units of u (the ball track radius).
const double _rim = 1.12;
const double _trackOut = 1.08;
const double _trackIn = 0.94;
const double _numberIn = 0.80;
const double _pocketIn = 0.62;
const double _discOut = 0.42;
const double _spokeOut = 0.36;

/// The constant wheel rotation that puts [plan]'s winning pocket (and the
/// ball riding in it) at 12 o'clock when the spin ends, so a fixed pointer at
/// the top is honest. Pass it as [WheelPainter.restOffset].
double restOffsetFor(SpinPlan plan) =>
    -(plan.rotorAngle(1) + SpinPlan.pocketAngle(plan.pocket));

/// Whether the ball of [plan] has been captured by its pocket at [t]: it is
/// in the pocket ring and now rides the rotor exactly. True for every plan
/// type only after capture (the short plans sit at the pocket radius from the
/// start, so the radius alone is not enough).
bool ballCaptured(SpinPlan plan, double t) =>
    plan.ballRadius(t) <= 0.7201 &&
    (plan.ballAngle(t) - plan.rotorAngle(t) - SpinPlan.pocketAngle(plan.pocket))
            .abs() <
        1e-6;

/// Paints the flat, top-down wheel (ARCHITECTURE.md section 9) as a clean
/// dial: a soft grey rim, a flat ball track, a numbered band, a pocket band
/// and a plain hub.
///
/// Angles follow [SpinPlan]: clockwise, 0 at the top. Pocket `i` of
/// [EuropeanWheel.order] sits at `rotorAngle + i * 2π / 37`. The ball rolls
/// on the track outside the numbers and drops into the pocket band.
class WheelPainter extends CustomPainter {
  /// Creates a painter for [plan] at normalised time [t] (0..1).
  ///
  /// [glow] (0..1) modulates the alpha of the winning pocket's outline once
  /// the ball has been captured.
  const WheelPainter({
    required this.plan,
    required this.t,
    required this.tokens,
    this.glow = 0,
    this.restOffset = 0,
  });

  /// The spin being drawn.
  final SpinPlan plan;

  /// Normalised time, 0..1.
  final double t;

  /// Colours for the wheel.
  final RouletteTokens tokens;

  /// Alpha modulation of the winning pocket's outline, 0..1.
  final double glow;

  /// Rotation of the whole wheel drawing about its centre, see
  /// [restOffsetFor]. The knob highlight stays fixed.
  final double restOffset;

  // Rotor picture cache: rebuilt only when the size or palette changes.
  static ui.Picture? _rotor;
  static double _rotorRadius = 0;
  static RouletteTokens? _rotorTokens;

  @override
  void paint(Canvas canvas, Size size) {
    final r = math.min(size.width, size.height) / 2 * 0.98;
    if (r <= 4) return;
    final u = r / _rim;
    final centre = size.center(Offset.zero);

    canvas.save();
    canvas.translate(centre.dx, centre.dy);

    canvas.save();
    canvas.rotate(restOffset);
    _paintFrame(canvas, u);

    // Rotor: numbers and pockets.
    final cached = _rotor;
    if (cached == null || _rotorRadius != r || _rotorTokens != tokens) {
      _rotor = _buildRotor(u);
      _rotorRadius = r;
      _rotorTokens = tokens;
    }
    canvas.save();
    canvas.rotate(plan.rotorAngle(t));
    canvas.drawPicture(_rotor!);
    if (ballCaptured(plan, t)) {
      final i = EuropeanWheel.indexOf(plan.pocket);
      canvas.rotate(i * _step);
      final seg = _segment(u * _numberIn, u * _trackIn, 0);
      final pop = plan.numberPop(t);
      if (pop != 1) _paintPop(canvas, u, seg, pop);
      canvas.drawPath(
        seg,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeJoin = StrokeJoin.round
          ..color = tokens.text.withValues(
            alpha: 0.6 + 0.4 * glow.clamp(0.0, 1.0),
          ),
      );
    }
    canvas.restore();

    _paintBall(canvas, u);
    canvas.restore();

    _paintKnob(canvas, u);
    canvas.restore();
  }

  /// The winning number drawn [scale] times its size over its own cell, which
  /// is repainted first to hide the number baked into the rotor picture.
  void _paintPop(Canvas canvas, double u, Path cell, double scale) {
    final fill = tokens.pocketColor(plan.pocket);
    canvas.drawPath(cell, Paint()..color = fill);
    canvas.drawPath(
      cell,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(0.8, u * 0.006)
        ..color = tokens.bg,
    );
    final tp = TextPainter(
      text: TextSpan(
        text: '${plan.pocket}',
        style: TextStyle(
          color: tokens.text,
          fontSize: u * 0.1 * scale,
          fontWeight: FontWeight.w500,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    canvas.save();
    canvas.translate(0, -u * (_numberIn + _trackIn) / 2);
    tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
    canvas.restore();
    tp.dispose();
  }

  /// An annular sector between [inner] and [outer], centred on [angle].
  static Path _segment(double inner, double outer, double angle) {
    final a0 = angle - _step / 2 - _tau / 4;
    return Path()
      ..arcTo(
        Rect.fromCircle(center: Offset.zero, radius: outer),
        a0,
        _step,
        true,
      )
      ..arcTo(
        Rect.fromCircle(center: Offset.zero, radius: inner),
        a0 + _step,
        -_step,
        false,
      )
      ..close();
  }

  /// Soft grey rim and the flat ball track.
  void _paintFrame(Canvas canvas, double u) {
    canvas.drawCircle(
      Offset.zero,
      u * _rim,
      Paint()..color = tokens.cardRaised,
    );
    canvas.drawCircle(
      Offset.zero,
      u * _trackOut,
      Paint()..color = tokens.surface,
    );
  }

  ui.Picture _buildRotor(double u) {
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    final gap = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.8, u * 0.006)
      ..color = tokens.bg;
    final order = EuropeanWheel.order;

    // Hub: a raised disc.
    c.drawCircle(
      Offset.zero,
      u * _pocketIn,
      Paint()..color = tokens.cardRaised,
    );

    final style = TextStyle(
      color: tokens.text,
      fontSize: u * 0.1,
      fontWeight: FontWeight.w500,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    for (var i = 0; i < order.length; i++) {
      final fill = tokens.pocketColor(order[i]);
      c.save();
      c.rotate(i * _step);
      final num = _segment(u * _numberIn, u * _trackIn, 0);
      c.drawPath(num, Paint()..color = fill);
      c.drawPath(num, gap);
      final pocket = _segment(u * _pocketIn, u * _numberIn, 0);
      c.drawPath(pocket, Paint()..color = Color.lerp(fill, tokens.bg, 0.7)!);
      c.drawPath(pocket, gap);

      final tp = TextPainter(
        text: TextSpan(text: '${order[i]}', style: style),
        textDirection: TextDirection.ltr,
      )..layout();
      c.translate(0, -u * (_numberIn + _trackIn) / 2);
      tp.paint(c, Offset(-tp.width / 2, -tp.height / 2));
      c.restore();
    }

    // Faint ring around the hub centre, and four thin spokes.
    c.drawCircle(
      Offset.zero,
      u * _discOut,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1, u * 0.008)
        ..color = tokens.text.withValues(alpha: 0.08),
    );
    final spoke = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = u * 0.018
      ..color = tokens.text.withValues(alpha: 0.25);
    for (var i = 0; i < 4; i++) {
      final a = i * _tau / 4;
      final d = Offset(math.sin(a), -math.cos(a));
      c.drawLine(d * (u * 0.09), d * (u * _spokeOut), spoke);
    }
    return rec.endRecording();
  }

  /// The small white knob in the centre.
  void _paintKnob(Canvas canvas, double u) {
    canvas.drawCircle(Offset.zero, u * 0.05, Paint()..color = tokens.text);
  }

  void _paintBall(Canvas canvas, double u) {
    final br = u * 0.05;

    // Motion trail while the ball is fast on the track.
    if (plan.ballRadius(t) > 0.9) {
      for (var k = 1; k <= 3; k++) {
        final tk = t - k * 0.006;
        if (tk < 0) break;
        final a = plan.ballAngle(tk);
        final rho = plan.ballRadius(tk) * u;
        canvas.drawCircle(
          Offset(rho * math.sin(a), -rho * math.cos(a)),
          br * (1 - k * 0.12),
          Paint()
            ..color = tokens.text.withValues(alpha: 0.15 - (k - 1) * 0.055),
        );
      }
    }

    final a = plan.ballAngle(t) + plan.ballWobble(t);
    final rho = plan.ballRadius(t) * u;
    final p = Offset(rho * math.sin(a), -rho * math.cos(a));
    canvas.drawCircle(
      p.translate(br * 0.2, br * 0.3),
      br,
      Paint()
        ..color = const Color(0xFF000000).withValues(alpha: 0.5)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, br * 0.5),
    );
    canvas.drawCircle(p, br, Paint()..color = tokens.text);
  }

  @override
  bool shouldRepaint(WheelPainter old) =>
      old.t != t ||
      old.plan != plan ||
      old.tokens != tokens ||
      old.glow != glow ||
      old.restOffset != restOffset;
}
