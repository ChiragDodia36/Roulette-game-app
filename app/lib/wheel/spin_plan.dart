import 'dart:math' as math;

import 'package:roulette_engine/roulette_engine.dart';

const double _tau = 2 * math.pi;

/// A deterministic, pure-Dart description of one wheel spin: where the rotor
/// and ball are at every normalised time `t` in 0..1.
///
/// All angles are radians, clockwise positive. The ball is captured by its
/// pocket at [_capture]; from then on it rides the rotor exactly, so the
/// landing is exact for every pocket and start angle.
final class SpinPlan {
  SpinPlan._(
    this.pocket,
    this.total,
    this._rotorStart,
    this._rotorTurns,
    this._capture,
    this._travel,
    this._onTrack,
    this._settles,
  );

  /// Full spin: the ball runs the track counter-clockwise for at least
  /// [ballRevolutions] turns, hops, and drops into [pocket] at t = 0.8.
  /// [rotorStart] and [ballStart] are the (random) starting angles.
  factory SpinPlan.forPocket(
    int pocket, {
    double rotorStart = 0,
    double ballStart = 0,
    Duration total = const Duration(seconds: 6),
    int ballRevolutions = 5,
  }) {
    assert(ballRevolutions >= 4, 'at least 4 ball revolutions');
    const turns = 1.25;
    final capture = _rotorAt(rotorStart, turns, 0.8) + pocketAngle(pocket);
    // Extra travel in [0, 2π) so the path starts congruent to ballStart.
    final extra = (((ballStart - capture) % _tau) + _tau) % _tau;
    return SpinPlan._(
      pocket,
      total,
      rotorStart,
      turns,
      0.8,
      _tau * ballRevolutions + extra,
      true,
      true,
    );
  }

  /// Short landing used when the app restarts mid-spin: 1.5 s, the ball half
  /// a turn from its pocket, settled by t = 0.6.
  factory SpinPlan.resume(int pocket, {double rotorStart = 0}) => SpinPlan._(
    pocket,
    const Duration(milliseconds: 1500),
    rotorStart,
    0.25,
    0.6,
    math.pi,
    false,
    true,
  );

  /// Reduced-motion landing: 1.2 s, no hops, ball near its pocket, settled
  /// by t = 0.5.
  factory SpinPlan.reducedMotion(int pocket, {double rotorStart = 0}) =>
      SpinPlan._(
        pocket,
        const Duration(milliseconds: 1200),
        rotorStart,
        0.15,
        0.5,
        0.5,
        false,
        false,
      );

  /// The pocket number the ball lands in.
  final int pocket;

  /// Real-time length of the spin.
  final Duration total;

  final double _rotorStart;
  final double _rotorTurns;
  final double _capture; // t at which the ball is captured
  final double _travel; // counter-clockwise ball travel before capture
  final bool _onTrack; // full spin: runs the track and hops
  final bool _settles; // the ball wobbles and the number pops on capture

  /// Angle of [pocket] on the rotor: `indexOf(pocket) * 2π / 37`.
  static double pocketAngle(int pocket) =>
      EuropeanWheel.indexOf(pocket) * _tau / EuropeanWheel.pocketCount;

  static double _rotorAt(double start, double turns, double t) =>
      start + _tau * turns * (1 - math.pow(1 - t, 3));

  static double _clamp(double t) => t < 0 ? 0 : (t > 1 ? 1 : t);

  /// Rotor angle at normalised time [t] (clamped to 0..1); eases out.
  double rotorAngle(double t) => _rotorAt(_rotorStart, _rotorTurns, _clamp(t));

  /// Ball angle at [t], same convention as [rotorAngle]. Counter-clockwise
  /// (decreasing, decelerating) until capture, then locked to the rotor.
  double ballAngle(double t) {
    t = _clamp(t);
    final locked = rotorAngle(t) + pocketAngle(pocket);
    if (t >= _capture) return locked;
    final rotorAtCapture = rotorAngle(_capture) + pocketAngle(pocket);
    final u = t / _capture;
    // Ease-out: velocity decreases to zero at capture.
    return rotorAtCapture + _travel * (1 - u) * (1 - u);
  }

  /// Ball distance from centre at [t]: 1.0 on the track, 0.72 in the pocket
  /// ring, with two small decorative hops between t = 0.65 and capture.
  double ballRadius(double t) {
    t = _clamp(t);
    if (!_onTrack) return 0.72;
    if (t >= _capture) return 0.72;
    const leave = 0.65;
    if (t <= leave) return 1.0;
    final s = (t - leave) / (_capture - leave);
    final base = 1 - 0.28 * s * s * (3 - 2 * s);
    double bump(double a, double b, double h) =>
        s > a && s < b ? h * math.sin(math.pi * (s - a) / (b - a)) : 0;
    return base + bump(0.3, 0.65, 0.04) + bump(0.65, 1.0, 0.02);
  }

  /// How long the ball wobbles in its pocket after capture.
  static const wobbleDuration = Duration(milliseconds: 350);

  /// How long the winning number pops after capture.
  static const popDuration = Duration(milliseconds: 200);

  /// Largest wobble of the ball around its pocket, radians (6 degrees).
  static const wobbleAmplitude = 6 * math.pi / 180;

  double _msSinceCapture(double t) =>
      (_clamp(t) - _capture) * total.inMicroseconds / 1000;

  /// Extra angle of the ball around its pocket at [t], radians, clockwise
  /// positive: two damped swings over [wobbleDuration] after capture, then
  /// exactly 0. Decorative: the pocket never changes. Always 0 for the
  /// reduced-motion plan.
  double ballWobble(double t) {
    if (!_settles) return 0;
    final s = _msSinceCapture(t) / wobbleDuration.inMilliseconds;
    if (s <= 0 || s >= 1) return 0;
    return wobbleAmplitude * math.exp(-3 * s) * math.sin(4 * math.pi * s);
  }

  /// Scale of the winning number at [t]: 1 up to 1.15 and back over
  /// [popDuration] once the ball is captured, else 1. Always 1 for the
  /// reduced-motion plan.
  double numberPop(double t) {
    if (!_settles) return 1;
    final s = _msSinceCapture(t) / popDuration.inMilliseconds;
    if (s <= 0 || s >= 1) return 1;
    return 1 + 0.15 * math.sin(math.pi * s);
  }

  /// The pocket number currently under the ball, relative to the rotor.
  int pocketUnderBall(double t) {
    final rel = (((ballAngle(t) - rotorAngle(t)) % _tau) + _tau) % _tau;
    final i =
        (rel / (_tau / EuropeanWheel.pocketCount)).round() %
        EuropeanWheel.pocketCount;
    return EuropeanWheel.order[i];
  }
}
