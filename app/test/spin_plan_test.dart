import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:roulette_app/wheel/spin_plan.dart';

const _tau = 2 * pi;

double _gap(SpinPlan p, int pocket) {
  final d =
      (p.ballAngle(1) - p.rotorAngle(1) - SpinPlan.pocketAngle(pocket)) % _tau;
  return min(d, _tau - d);
}

Map<String, SpinPlan Function(int, Random)> _factories = {
  'forPocket': (p, r) => SpinPlan.forPocket(
    p,
    rotorStart: r.nextDouble() * _tau,
    ballStart: r.nextDouble() * _tau,
  ),
  'resume': (p, r) => SpinPlan.resume(p, rotorStart: r.nextDouble() * _tau),
  'reducedMotion': (p, r) =>
      SpinPlan.reducedMotion(p, rotorStart: r.nextDouble() * _tau),
};

void main() {
  group('landing is exact for every pocket', () {
    _factories.forEach((name, make) {
      test('$name: ball ends on the committed pocket (mod 2pi, 1e-9)', () {
        final rnd = Random(7);
        for (var p = 0; p < 37; p++) {
          for (var i = 0; i < 20; i++) {
            expect(_gap(make(p, rnd), p), lessThan(1e-9), reason: 'pocket $p');
          }
        }
      });

      test('$name: pocketUnderBall(1) is the committed pocket', () {
        final rnd = Random(11);
        for (var p = 0; p < 37; p++) {
          expect(make(p, rnd).pocketUnderBall(1), p);
        }
      });

      test(
        '$name: ball and rotor angles are continuous (no jumps > 0.2 rad)',
        () {
          final rnd = Random(3);
          for (final p in [0, 17, 26, 36]) {
            final plan = make(p, rnd);
            final dt = (1 / 240) / (plan.total.inMicroseconds / 1e6);
            var b = plan.ballAngle(0), r = plan.rotorAngle(0);
            for (var t = dt; t <= 1 + dt; t += dt) {
              final tt = min(t, 1.0);
              expect(
                (plan.ballAngle(tt) - b).abs(),
                lessThanOrEqualTo(0.2),
                reason: 'ball jump at t=$tt',
              );
              expect(
                (plan.rotorAngle(tt) - r).abs(),
                lessThanOrEqualTo(0.2),
                reason: 'rotor jump at t=$tt',
              );
              b = plan.ballAngle(tt);
              r = plan.rotorAngle(tt);
            }
          }
        },
      );
    });
  });

  test('forPocket ball makes at least 4 revolutions opposite the rotor', () {
    final plan = SpinPlan.forPocket(26, rotorStart: 1, ballStart: 2);
    expect(
      (plan.ballAngle(0) - plan.ballAngle(0.8)).abs(),
      greaterThanOrEqualTo(4 * _tau),
    );
    var t = 0.0;
    while (t < 0.8) {
      final n = t + 0.001;
      final db = plan.ballAngle(n) - plan.ballAngle(t);
      final dr = plan.rotorAngle(n) - plan.rotorAngle(t);
      expect(db * dr, lessThanOrEqualTo(0), reason: 'same direction at t=$t');
      t = n;
    }
  });

  test('forPocket radius: 1.0 on the track, 0.72 from capture on', () {
    final plan = SpinPlan.forPocket(5);
    expect(plan.ballRadius(0), closeTo(1.0, 1e-9));
    expect(plan.ballRadius(1), closeTo(0.72, 1e-9));
    for (var t = 0.8; t <= 1.0; t += 0.01) {
      expect(plan.ballRadius(t), closeTo(0.72, 1e-9), reason: 't=$t');
    }
  });

  test('after capture the ball rides the rotor at its pocket angle', () {
    final plan = SpinPlan.forPocket(13, rotorStart: 4, ballStart: 1);
    for (var t = 0.8; t <= 1.0; t += 0.02) {
      final d =
          (plan.ballAngle(t) - plan.rotorAngle(t) - SpinPlan.pocketAngle(13)) %
          _tau;
      expect(min(d, _tau - d), lessThan(1e-9), reason: 't=$t');
    }
  });

  test('spin durations: 6 s default, 1.5 s resume, 1.2 s reduced motion', () {
    expect(SpinPlan.forPocket(1).total, const Duration(seconds: 6));
    expect(SpinPlan.resume(1).total, const Duration(milliseconds: 1500));
    expect(SpinPlan.reducedMotion(1).total, const Duration(milliseconds: 1200));
  });

  test('pocketAngle is wheel index * 2pi/37 (0 at index 0, 26 last)', () {
    expect(SpinPlan.pocketAngle(0), 0);
    expect(SpinPlan.pocketAngle(26), closeTo(36 * _tau / 37, 1e-12));
  });

  test('t outside 0..1 is clamped', () {
    final plan = SpinPlan.forPocket(9, rotorStart: 1, ballStart: 2);
    expect(plan.ballAngle(-0.5), plan.ballAngle(0));
    expect(plan.ballAngle(1.5), plan.ballAngle(1));
  });

  test('SpinPlan is pure Dart: no flutter import', () {
    final src = File('lib/wheel/spin_plan.dart').readAsStringSync();
    expect(src.contains('package:flutter'), isFalse);
  });
}
