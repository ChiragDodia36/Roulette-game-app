import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roulette_app/app.dart';
import 'package:roulette_app/layout/pane_scope.dart';
import 'package:roulette_app/layout/reserved_regions.dart';
import 'package:roulette_app/settings/settings_store.dart';
import 'package:roulette_app/state/game_controller.dart';
import 'package:roulette_app/state/game_store.dart';
import 'package:roulette_app/table/result_strip.dart';
import 'package:roulette_app/table/table_fx.dart';
import 'package:roulette_app/table/table_screen.dart';
import 'package:roulette_app/theme/app_theme.dart';
import 'package:roulette_app/wheel/spin_plan.dart';
import 'package:roulette_app/wheel/wheel_sheet.dart';
import 'package:roulette_engine/roulette_engine.dart';

SeedSource _seeds() {
  var n = 0;
  return () {
    n++;
    return List<int>.generate(32, (i) => (n * 31 + i * 7 + 3) & 0xFF);
  };
}

Duration Function() _clockOf(WidgetTester tester) {
  final origin = tester.binding.clock.now();
  return () => tester.binding.clock.now().difference(origin);
}

/// The app with Reduce Motion off or on.
Widget _app(Widget home, {bool reduced = false}) => MaterialApp(
  theme: appTheme(),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
    child: child!,
  ),
  home: home,
);

Future<GameController> _controller(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final c = GameController(MemoryGameStore(), seeds: _seeds());
  addTearDown(c.dispose);
  await c.init();
  return c;
}

/// Disposes the screen and lets the debounced save fire, so nothing is left
/// pending (the test binding fails on a live timer).
Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
}

final _toss = find.byKey(const ValueKey('toss-ghost'));
final _win = find.byKey(const ValueKey('payout-ghost'));
final _sink = find.byKey(const ValueKey('sink-ghost'));

String _grouped(int v) =>
    v.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

void main() {
  group('chip toss', () {
    testWidgets('a ghost flies, then goes; the stack never waits for it', (
      tester,
    ) async {
      final c = await _controller(tester);
      await tester.pumpWidget(_app(TableScreen(controller: c)));

      await tester.tap(find.byKey(const Key('cell-17')));
      await tester.pump();
      // The state and the screen are up to date before the ghost lands.
      expect(c.state.table.stacks, {BetSpot.straight(17): 10});
      expect(find.textContaining('10 on the table'), findsOneWidget);
      expect(_toss, findsOneWidget);

      await tester.pump(const Duration(milliseconds: 140));
      expect(_toss, findsOneWidget);
      await tester.pump(const Duration(milliseconds: 200));
      expect(_toss, findsNothing);
      await _unmount(tester);
    });

    testWidgets('no ghost under Reduce Motion', (tester) async {
      final c = await _controller(tester);
      await tester.pumpWidget(_app(TableScreen(controller: c), reduced: true));
      await tester.tap(find.byKey(const Key('cell-17')));
      await tester.pump();
      expect(_toss, findsNothing);
      expect(c.state.table.total, 10);
      await _unmount(tester);
    });

    testWidgets('at most four ghosts fly at once; more taps skip it', (
      tester,
    ) async {
      final c = await _controller(tester);
      await tester.pumpWidget(_app(TableScreen(controller: c)));
      for (final n in [1, 2, 3, 4, 5, 6]) {
        await tester.tap(find.byKey(Key('cell-$n')));
      }
      await tester.pump();
      expect(c.state.table.stacks.length, 6);
      expect(_toss, findsNWidgets(4));
      await tester.pump(const Duration(milliseconds: 400));
      expect(_toss, findsNothing);
      await _unmount(tester);
    });

    testWidgets('in the two-pane layout the ghost crosses the fold', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(951, 669);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final c = GameController(MemoryGameStore(), seeds: _seeds());
      addTearDown(c.dispose);
      await tester.pumpWidget(
        RouletteApp(
          controller: c,
          settings: MemorySettingsStore(),
          readSeen: () async => true,
          writeSeen: () async {},
          regions: ReservedRegions(
            enabled: true,
            initial: [
              ReservedRegion(
                RegionKind.division,
                const Rect.fromLTRB(464, 0, 488, 669),
              ),
            ],
          ),
          home: TableScreen(
            controller: c,
            readCoachSeen: () async => true,
            writeCoachSeen: () async {},
            installHintEligible: () => false,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        PaneScope.of(tester.element(find.byType(TableScreen))).isSplit,
        isTrue,
      );
      await tester.tap(find.byKey(const Key('cell-17')));
      await tester.pump();
      expect(_toss, findsOneWidget);
      final mid = tester.getCenter(_toss).dx;
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.getCenter(_toss).dx, isNot(closeTo(mid, 0.5)));
      await tester.pump(const Duration(milliseconds: 400));
      expect(_toss, findsNothing);
      await _unmount(tester);
    });

    testWidgets('a stack stays hidden until its latest pending landing', (
      tester,
    ) async {
      final c = await _controller(tester);
      await tester.pumpWidget(_app(TableScreen(controller: c)));
      final stack = find.descendant(
        of: find.byKey(ValueKey(BetSpot.straight(17).id)),
        matching: find.byType(Opacity),
      );
      await tester.tap(find.byKey(const Key('cell-17')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.byKey(const Key('cell-17')));
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 184)); // t = 300 ms
      expect(c.state.table.stacks[BetSpot.straight(17)], 20);
      expect(stack, findsOneWidget); // still hidden: second ghost in flight
      await tester.pump(const Duration(milliseconds: 150)); // t = 450 ms
      expect(stack, findsNothing);
      await tester.pump(const Duration(milliseconds: 400));

      // A second tap whose ghost is skipped (cap) keeps the first wait.
      await tester.tap(find.byKey(const Key('cell-5')));
      for (final n in [1, 2, 3]) {
        await tester.tap(find.byKey(Key('cell-$n')));
      }
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.byKey(const Key('cell-5'))); // 5th: no ghost
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 34));
      expect(
        find.descendant(
          of: find.byKey(ValueKey(BetSpot.straight(5).id)),
          matching: find.byType(Opacity),
        ),
        findsOneWidget,
      );
      await tester.pump(const Duration(milliseconds: 500));
      await _unmount(tester);
    });

    testWidgets('one chip per spot, however the bets are listed', (
      tester,
    ) async {
      final c = await _controller(tester);
      c.place(BetSpot.straight(17));
      c.place(BetSpot.straight(17));
      final spots = c.state.table.bets.map((b) => b.spot).toList();
      expect(spots.toSet().length, spots.length);
      await tester.pumpWidget(_app(TableScreen(controller: c), reduced: true));
      expect(find.byKey(ValueKey(BetSpot.straight(17).id)), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('leaving mid-toss leaves nothing running', (tester) async {
      final c = await _controller(tester);
      await tester.pumpWidget(_app(TableScreen(controller: c)));
      await tester.tap(find.byKey(const Key('cell-17')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(_toss, findsOneWidget);
      await _unmount(tester);
      expect(tester.takeException(), isNull);
    });
  });

  group('payout flow', () {
    /// Covers the whole table, so one stack wins and 36 lose.
    Future<void> playAll(WidgetTester tester, GameController c) async {
      for (var n = 0; n <= 36; n++) {
        c.place(BetSpot.straight(n));
      }
      await tester.runAsync(() => c.spin());
      await tester.runAsync(() => c.finishSpin());
    }

    testWidgets('chips glide and sink; the balance is the controller\'s', (
      tester,
    ) async {
      final c = await _controller(tester);
      await tester.pumpWidget(_app(TableScreen(controller: c)));
      await playAll(tester, c);
      await tester.pump();
      expect(_win, findsNothing);

      c.nextRound();
      await tester.pump();
      expect(_win, findsOneWidget);
      expect(_sink, findsNWidgets(TableFx.maxPayout));
      final label = 'Balance ${_grouped(c.state.balance)}';
      expect(find.bySemanticsLabel(label), findsOneWidget);

      // Mid-glide and after: the ghosts never touch the balance.
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.bySemanticsLabel(label), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 600));
      expect(_win, findsNothing);
      expect(_sink, findsNothing);
      expect(find.bySemanticsLabel(label), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('a tap during the payout still bets', (tester) async {
      final c = await _controller(tester);
      await tester.pumpWidget(_app(TableScreen(controller: c)));
      await playAll(tester, c);
      c.nextRound();
      await tester.pump(const Duration(milliseconds: 100));
      expect(_win, findsOneWidget);
      await tester.tap(find.byKey(const Key('cell-5')));
      await tester.pump();
      expect(c.state.table.stacks, {BetSpot.straight(5): 10});
      await tester.pump(const Duration(seconds: 1));
      expect(_win, findsNothing);
      await _unmount(tester);
    });

    testWidgets('no ghosts under Reduce Motion', (tester) async {
      final c = await _controller(tester);
      await tester.pumpWidget(_app(TableScreen(controller: c), reduced: true));
      await playAll(tester, c);
      c.nextRound();
      await tester.pump();
      expect(_win, findsNothing);
      expect(_sink, findsNothing);
      await _unmount(tester);
    });

    testWidgets('leaving mid-payout leaves nothing running', (tester) async {
      final c = await _controller(tester);
      await tester.pumpWidget(_app(TableScreen(controller: c)));
      await playAll(tester, c);
      c.nextRound();
      await tester.pump(const Duration(milliseconds: 250));
      await _unmount(tester);
      expect(tester.takeException(), isNull);
    });
  });

  group('countdown capsule', () {
    Widget capsule(int secs) => RoundCapsule(
      mode: CapsuleMode.countdown,
      lastResult: 17,
      secondsLeft: secs,
      progress: secs / 20,
      net: 0,
      onTap: null,
    );

    double opacity(WidgetTester tester) => tester
        .widget<FadeTransition>(find.byKey(const ValueKey('capsule-pulse')))
        .opacity
        .value;

    testWidgets('pulses in the last three seconds only', (tester) async {
      await tester.pumpWidget(_app(Scaffold(body: capsule(10))));
      await tester.pump(const Duration(milliseconds: 300));
      expect(opacity(tester), 1);

      await tester.pumpWidget(_app(Scaffold(body: capsule(3))));
      await tester.pump(); // starts the cycle
      await tester.pump(const Duration(milliseconds: 300)); // its low point
      expect(opacity(tester), closeTo(0.7, 0.02));
      await tester.pump(const Duration(milliseconds: 300));
      expect(opacity(tester), closeTo(1, 0.02));

      await tester.pumpWidget(_app(Scaffold(body: capsule(10))));
      await tester.pump(const Duration(milliseconds: 300));
      expect(opacity(tester), 1);
      await _unmount(tester);
    });

    testWidgets('never pulses under Reduce Motion', (tester) async {
      await tester.pumpWidget(_app(Scaffold(body: capsule(2)), reduced: true));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 150));
        expect(opacity(tester), 1);
      }
      await _unmount(tester);
    });

    testWidgets('the ring follows the clock every frame, or per second', (
      tester,
    ) async {
      double ring(WidgetTester t) =>
          t.widget<RoundCapsule>(find.byType(RoundCapsule)).liveProgress!.value;

      for (final reduced in [false, true]) {
        final c = await _controller(tester);
        await tester.pumpWidget(
          _app(
            TableScreen(controller: c, clock: _clockOf(tester)),
            reduced: reduced,
          ),
        );
        await tester.tap(find.byKey(const Key('cell-17')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 100));
        // 0.2 s into 20 s: a smooth ring has moved, a per-second one hasn't.
        if (reduced) {
          expect(ring(tester), 1);
        } else {
          expect(ring(tester), lessThan(1));
          expect(ring(tester), greaterThan(0.98));
        }
        await tester.pump(const Duration(milliseconds: 1800));
        expect(ring(tester), reduced ? closeTo(0.95, 1e-9) : lessThan(0.96));
        await _unmount(tester);
      }
    });
  });

  testWidgets('the ring keeps its value while the old capsule fades out', (
    tester,
  ) async {
    final c = await _controller(tester);
    await tester.pumpWidget(
      _app(TableScreen(controller: c, clock: _clockOf(tester))),
    );
    await tester.tap(find.byKey(const Key('cell-17')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    double ring() => tester
        .widget<RoundCapsule>(find.byType(RoundCapsule))
        .liveProgress!
        .value;
    final before = ring();
    expect(before, lessThan(0.95));
    c.clear(); // the countdown ends; its body fades out
    await tester.pump();
    expect(ring(), lessThan(0.95));
    await tester.pump(const Duration(milliseconds: 400));
    await _unmount(tester);
  });

  group('result reveal', () {
    Future<(GameController, int)> open(
      WidgetTester tester, {
      required bool reduced,
    }) async {
      final c = await _controller(tester);
      c.selectChip(100);
      c.place(BetSpot.straight(17));
      final pocket = (await tester.runAsync(() => c.spin()))!;
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => showWheelSheet(context, c, resume: true),
                child: const Text('open'),
              ),
            ),
          ),
          reduced: reduced,
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      // The short landing runs on the wall clock.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1700)),
      );
      await tester.pump(const Duration(milliseconds: 16));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 1));
      return (c, pocket);
    }

    testWidgets('flips through wheel neighbours and lands on the winner', (
      tester,
    ) async {
      final (c, pocket) = await open(tester, reduced: false);
      final at = EuropeanWheel.indexOf(pocket);
      final first = EuropeanWheel.order[(at - 3) % EuropeanWheel.pocketCount];

      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('$first'), findsOneWidget);
      expect(find.text('$pocket'), findsNothing);
      // Rows wait for the number; the first is still invisible.
      final row = find
          .ancestor(
            of: find.textContaining('Straight 17'),
            matching: find.byType(Opacity),
          )
          .first;
      expect(tester.widget<Opacity>(row).opacity, 0);

      await tester.pump(const Duration(milliseconds: 1500));
      expect(find.text('$pocket'), findsOneWidget);
      expect(find.text('$first'), findsNothing);
      expect(tester.widget<Opacity>(row).opacity, 1);
      expect(c.state.phase, Phase.settled);
      await tester.tap(find.text('Next round'));
      await _unmount(tester);
    });

    testWidgets('OS Reduce Motion keeps the 150 ms fade at 150 ms', (
      tester,
    ) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await open(tester, reduced: true);
      await tester.pump(const Duration(milliseconds: 16)); // first tick
      await tester.pump(const Duration(milliseconds: 75));
      final row = find
          .ancestor(
            of: find.textContaining('Straight 17'),
            matching: find.byType(Opacity),
          )
          .first;
      expect(tester.widget<Opacity>(row).opacity, closeTo(0.5, 0.15));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Next round'));
      await _unmount(tester);
    });

    testWidgets('Reduce Motion shows the winner at once', (tester) async {
      final (_, pocket) = await open(tester, reduced: true);
      await tester.pump();
      expect(find.text('$pocket'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('$pocket'), findsOneWidget);
      await tester.tap(find.text('Next round'));
      await _unmount(tester);
    });
  });

  group('wheel settle', () {
    final full = SpinPlan.forPocket(17, rotorStart: 1, ballStart: 2);
    // 0.8 is the capture time; the plan runs 6 s.
    double at(int ms) => 0.8 + ms / 6000;

    test('the ball wobbles for 350 ms after capture, within 6 degrees', () {
      expect(full.ballWobble(0.5), 0);
      expect(full.ballWobble(at(0)), 0);
      var peak = 0.0;
      var crossings = 0;
      var last = 0.0;
      for (var ms = 1; ms < 350; ms++) {
        final w = full.ballWobble(at(ms));
        peak = peak < w.abs() ? w.abs() : peak;
        if (last != 0 && w != 0 && last.sign != w.sign) crossings++;
        last = w;
      }
      expect(peak, greaterThan(0.03));
      expect(peak, lessThanOrEqualTo(SpinPlan.wobbleAmplitude));
      expect(SpinPlan.wobbleAmplitude, closeTo(6 * 3.14159265 / 180, 1e-3));
      expect(crossings, greaterThanOrEqualTo(2));
      expect(full.ballWobble(at(350)), 0);
      expect(full.ballWobble(1), 0);
    });

    test('the winning number pops 1 to 1.15 and back in 200 ms', () {
      expect(full.numberPop(0.5), 1);
      expect(full.numberPop(at(0)), 1);
      expect(full.numberPop(at(100)), closeTo(1.15, 1e-6));
      expect(full.numberPop(at(50)), inExclusiveRange(1, 1.15));
      expect(full.numberPop(at(200)), closeTo(1, 1e-9));
      expect(full.numberPop(1), 1);
    });

    test('the landing is untouched: the ball still ends in its pocket', () {
      expect(
        full.ballAngle(1) - full.rotorAngle(1),
        closeTo(SpinPlan.pocketAngle(17), 1e-9),
      );
      expect(full.pocketUnderBall(1), 17);
    });

    test('Reduce Motion plan has neither', () {
      final reduced = SpinPlan.reducedMotion(17);
      for (var t = 0.0; t <= 1; t += 0.01) {
        expect(reduced.ballWobble(t), 0);
        expect(reduced.numberPop(t), 1);
      }
    });
  });
}
