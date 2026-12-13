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
Future<GameController> _open(WidgetTester tester) async {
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
        data: MediaQuery.of(context).copyWith(disableAnimations: true),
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
    expect(find.text('Spinning…'), findsOneWidget);
    expect(find.textContaining('Committed '), findsOneWidget);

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
    expect(find.textContaining('Seed revealed'), findsOneWidget);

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
    expect(find.text('Spinning…'), findsOneWidget);
    expect(c.state.phase, isNot(Phase.betting));
    // Let the spin finish so the ticker is stopped before teardown.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1300)),
    );
    await tester.pump(const Duration(milliseconds: 16));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 400));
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
    // A tiny size is ignored rather than throwing.
    WheelPainter(
      plan: plan,
      t: 0.5,
      tokens: RouletteTokens.dark,
    ).paint(Canvas(ui.PictureRecorder()), const Size(2, 2));
  });
}
