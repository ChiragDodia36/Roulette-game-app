import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roulette_app/state/game_controller.dart';
import 'package:roulette_app/state/game_store.dart';
import 'package:roulette_app/theme/app_theme.dart';
import 'package:roulette_app/theme/tokens.dart';
import 'package:roulette_app/wheel/spin_plan.dart';
import 'package:roulette_app/wheel/wheel_painter.dart';
import 'package:roulette_app/wheel/wheel_sheet.dart';
import 'package:roulette_engine/roulette_engine.dart';

SeedSource _seeds() {
  var n = 0;
  return () {
    n++;
    return List<int>.generate(32, (i) => (n * 31 + i * 7 + 3) & 0xFF);
  };
}

/// Opens a sheet on a spun round with reduced motion (a 1.2 s plan).
Future<GameController> _open(
  WidgetTester tester, {
  double textScale = 1,
  Size size = const Size(390, 844),
}) async {
  // A phone-sized surface, so the result list has room under the wheel.
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final c = GameController(MemoryGameStore(), seeds: _seeds());
  addTearDown(c.dispose);
  await c.init();
  c.selectChip(100);
  c.place(BetSpot.straight(17));
  await tester.runAsync(() => c.spin());
  await tester.pumpWidget(
    MaterialApp(
      theme: appTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: true,
          textScaler: TextScaler.linear(textScale),
        ),
        child: child!,
      ),
      home: Builder(
        builder: (context) => Center(
          child: ElevatedButton(
            onPressed: () => showWheelSheet(context, c),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  return c;
}

void main() {
  testWidgets('the result never draws under the wheel in a short viewport', (
    tester,
  ) async {
    final c = await _open(tester, size: const Size(375, 560), textScale: 1.6);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1300)),
    );
    await tester.pump(const Duration(milliseconds: 16));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(c.state.phase, Phase.settled);

    final wheel = tester.getRect(find.bySemanticsLabel('Roulette wheel'));
    final list = tester.getRect(find.byType(ListView));
    // The scrolling result starts below the wheel and keeps the button.
    expect(list.top, greaterThanOrEqualTo(wheel.bottom));
    expect(find.text('Next round'), findsOneWidget);
    for (final w in tester.widgetList<Text>(find.byType(Text))) {
      final r = tester.getRect(find.byWidget(w));
      // Only text the player can see: inside the list's viewport or below.
      if (r.bottom <= list.top) continue;
      expect(
        r.overlaps(wheel),
        isFalse,
        reason: w.data ?? w.textSpan?.toPlainText(),
      );
    }
  });

  testWidgets('settles once, shows the result, Next round returns to betting', (
    tester,
  ) async {
    final c = await _open(tester);
    final committed = c.state.committed!;
    final expected =
        c.state.balance +
        settle(
          committed.bets,
          committed.pocket,
          laPartage: c.state.laPartage,
        ).totalReturned;
    expect(find.text('No more bets'), findsOneWidget);
    expect(find.textContaining('on the table'), findsOneWidget);

    var settles = 0;
    c.addListener(() {
      if (c.state.phase == Phase.settled) settles++;
    });

    // The plan runs on the wall clock.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1300)),
    );
    await tester.pump(const Duration(milliseconds: 16));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(c.state.phase, Phase.settled);
    expect(c.state.balance, expected);
    expect(settles, 1);
    expect(find.text('${committed.pocket}'), findsOneWidget);
    expect(find.textContaining('Straight 17'), findsOneWidget);
    expect(find.text('Verify this spin'), findsOneWidget);

    await tester.tap(find.text('Next round'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Next round'), findsNothing);
    expect(c.state.phase, Phase.betting);
  });

  testWidgets('back does not close the sheet while spinning', (tester) async {
    final c = await _open(tester);
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('No more bets'), findsOneWidget);
    expect(c.state.phase, isNot(Phase.betting));
    // Let the spin finish so the ticker is stopped before teardown.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1300)),
    );
    await tester.pump(const Duration(milliseconds: 16));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 400));
  });

  testWidgets('result fits and Next round taps at text scale 3.0', (
    tester,
  ) async {
    final c = await _open(tester, textScale: 3.0);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1300)),
    );
    await tester.pump(const Duration(milliseconds: 16));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(c.state.phase, Phase.settled);
    expect(tester.takeException(), isNull);
    expect(find.text('Next round'), findsOneWidget);
    await tester.tap(find.text('Next round'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(c.state.phase, Phase.betting);
    expect(tester.takeException(), isNull);
  });

  test('the winning pocket is only outlined after capture, in every plan', () {
    final plans = [
      SpinPlan.forPocket(17, rotorStart: 1, ballStart: 2),
      SpinPlan.resume(17, rotorStart: 1),
      SpinPlan.reducedMotion(17, rotorStart: 1),
    ];
    for (final plan in plans) {
      expect(ballCaptured(plan, 0), isFalse);
      expect(ballCaptured(plan, 1), isTrue);
    }
  });

  test('rest offset puts the winning pocket at 12 o\'clock at t = 1', () {
    const tau = 2 * math.pi;
    for (final p in [0, 7, 17, 21, 32, 36]) {
      for (final start in [0.0, 1.3, 4.9, 6.1]) {
        final plan = SpinPlan.forPocket(p, rotorStart: start, ballStart: 2);
        final a =
            plan.rotorAngle(1) + SpinPlan.pocketAngle(p) + restOffsetFor(plan);
        final wrapped = ((a % tau) + tau) % tau;
        expect(math.min(wrapped, tau - wrapped), lessThan(1e-9));
      }
    }
  });

  test('WheelPainter paints at several times without throwing', () {
    final plan = SpinPlan.forPocket(17, rotorStart: 1, ballStart: 2);
    for (final t in [0.0, 0.3, 0.7, 0.79, 0.8, 1.0]) {
      final rec = ui.PictureRecorder();
      WheelPainter(
        plan: plan,
        t: t,
        tokens: RouletteTokens.dark,
      ).paint(Canvas(rec), const Size(390, 340));
      rec.endRecording();
    }
    for (final size in const [Size(300, 300), Size(10, 10), Size(2, 2)]) {
      for (final glow in [0.0, 1.0]) {
        for (final t in [0.0, 0.5, 0.79, 1.0]) {
          final rec = ui.PictureRecorder();
          WheelPainter(
            plan: plan,
            t: t,
            tokens: RouletteTokens.dark,
            glow: glow,
            restOffset: 0.7,
          ).paint(Canvas(rec), size);
          rec.endRecording();
        }
      }
    }
  });
}
