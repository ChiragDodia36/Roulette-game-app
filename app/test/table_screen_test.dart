import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roulette_app/state/game_controller.dart';
import 'package:roulette_app/state/game_store.dart';
import 'package:roulette_app/table/chip_selector.dart';
import 'package:roulette_app/table/result_strip.dart';
import 'package:roulette_app/table/table_layout.dart';
import 'package:roulette_app/table/table_screen.dart';
import 'package:roulette_app/theme/app_theme.dart';
import 'package:roulette_engine/roulette_engine.dart';

SeedSource _seeds() {
  var n = 0;
  return () {
    n++;
    return List<int>.generate(32, (i) => (n * 31 + i * 7 + 3) & 0xFF);
  };
}

/// Test-clock time source for the countdown (Stopwatch ignores fake time).
Duration Function() _clockOf(WidgetTester tester) {
  final origin = tester.binding.clock.now();
  return () => tester.binding.clock.now().difference(origin);
}

Widget _app(GameController c, [Duration Function()? clock]) => MaterialApp(
  theme: appTheme(),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: true),
    child: child!,
  ),
  home: TableScreen(controller: c, clock: clock),
);

void _size(WidgetTester tester, double w, double h) {
  tester.view.physicalSize = Size(w, h);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Lets the 1.2 s reduced-motion plan run on the wall clock.
Future<void> _finishSpin(WidgetTester tester, [int ms = 1300]) async {
  await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
  await tester.pump(const Duration(milliseconds: 16));
  await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  testWidgets('bet then spin, settle once, history shows the pocket', (
    tester,
  ) async {
    _size(tester, 390, 844);
    final c = GameController(MemoryGameStore(), seeds: _seeds());
    addTearDown(c.dispose);
    await c.init();
    await tester.pumpWidget(_app(c));

    expect(find.bySemanticsLabel('Balance 10,000'), findsOneWidget);
    for (final v in ['10', '50', '100', '500', '1K']) {
      expect(find.text(v), findsWidgets);
    }
    expect(find.textContaining('on the table'), findsNothing);

    await tester.tap(find.byKey(const Key('cell-17')));
    await tester.pump();
    expect(find.textContaining('on the table'), findsOneWidget);

    await tester.tap(find.textContaining('Spin ·'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Spinning…'), findsWidgets);

    await _finishSpin(tester);
    expect(find.text('Next round'), findsOneWidget);
    await tester.tap(find.text('Next round'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(c.state.history, hasLength(1));
    await tester.tap(find.byType(RoundCapsule));
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      tester.widget<ResultStrip>(find.byType(ResultStrip)).history,
      c.state.history,
    );
    expect(find.text('Next round'), findsNothing);
  });

  testWidgets('no overflow at 375x667 with 1.3x text', (tester) async {
    _size(tester, 375, 667);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final c = GameController(MemoryGameStore(), seeds: _seeds());
    addTearDown(c.dispose);
    await c.init();
    await tester.pumpWidget(_app(c));
    await tester.tap(find.byKey(const Key('cell-17')));
    await tester.pump(const Duration(milliseconds: 400)); // betting save
    expect(tester.takeException(), isNull);
  });

  testWidgets('a locked game resumes into the wheel sheet and settles once', (
    tester,
  ) async {
    _size(tester, 390, 844);
    final backing = MemoryBacking();
    final first = GameController(
      MemoryGameStore(backing: backing),
      seeds: _seeds(),
    );
    await first.init();
    first.place(BetSpot.straight(17));
    await tester.runAsync(first.spin);
    first.dispose();

    final c = GameController(
      MemoryGameStore(backing: backing),
      seeds: _seeds(),
    );
    addTearDown(c.dispose);
    await c.init();
    expect(c.needsResume, isTrue);
    await tester.pumpWidget(_app(c));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Spinning…'), findsWidgets);

    var settles = 0;
    c.addListener(() {
      if (c.state.phase == Phase.settled) settles++;
    });
    await _finishSpin(tester, 1700); // the resume landing runs 1.5 s
    expect(find.text('Next round'), findsOneWidget);
    expect(c.state.history, hasLength(1));
    expect(settles, lessThanOrEqualTo(1));
  });

  testWidgets('3x text on 375x667 does not overflow', (tester) async {
    _size(tester, 375, 667);
    final c = GameController(MemoryGameStore(), seeds: _seeds());
    addTearDown(c.dispose);
    await c.init();
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(3)),
          child: child!,
        ),
        home: TableScreen(controller: c),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 400));
  });

  testWidgets('countdown starts on the first chip and auto-spins at zero', (
    tester,
  ) async {
    _size(tester, 390, 844);
    final c = GameController(MemoryGameStore(), seeds: _seeds());
    addTearDown(c.dispose);
    await c.init();
    await tester.pumpWidget(_app(c, _clockOf(tester)));
    expect(find.text('Place a bet to spin'), findsOneWidget);

    await tester.tap(find.byKey(const Key('cell-17')));
    await tester.pump();
    expect(find.text('Spin · 20s'), findsOneWidget);
    await tester.tap(find.byKey(const Key('cell-18')));
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('Spin · 15s'), findsOneWidget); // no reset on more chips
    expect(c.state.phase, Phase.betting);

    await tester.pump(const Duration(seconds: 15));
    await tester.pump();
    expect(c.state.phase, isNot(Phase.betting));

    await _finishSpin(tester);
    expect(find.text('Next round'), findsOneWidget);
    await tester.tap(find.text('Next round'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Place a bet to spin'), findsOneWidget); // idle again
  });

  testWidgets('clearing the table cancels the countdown', (tester) async {
    _size(tester, 390, 844);
    final c = GameController(MemoryGameStore(), seeds: _seeds());
    addTearDown(c.dispose);
    await c.init();
    await tester.pumpWidget(_app(c, _clockOf(tester)));
    await tester.tap(find.byKey(const Key('cell-17')));
    await tester.pump(const Duration(seconds: 3));
    c.clear();
    await tester.pump();
    expect(find.text('Place a bet to spin'), findsOneWidget);
    await tester.pump(const Duration(seconds: 20));
    expect(c.state.phase, Phase.betting);
  });

  testWidgets('refusal toast never blocks the Spin button', (tester) async {
    _size(tester, 390, 844);
    final c = GameController(MemoryGameStore(), seeds: _seeds());
    addTearDown(c.dispose);
    await c.init();
    await tester.pumpWidget(_app(c));
    await tester.tap(find.byKey(const Key('cell-17')));
    await tester.pump();
    c.selectChip(GameController.chipValues.last);
    for (var i = 0; i < 12 && c.message == null; i++) {
      c.place(BetSpot.straight(17));
    }
    await tester.pump();
    expect(c.message, isNotNull);
    expect(find.text(c.message!), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    await tester.pump(const Duration(seconds: 3));
    await tester.tap(find.textContaining('Spin ·'));
    await tester.pump();
    expect(c.busy || c.state.phase != Phase.betting, isTrue);
    await _finishSpin(tester);
  });

  testWidgets('every chip value renders on the table, reduced motion', (
    tester,
  ) async {
    _size(tester, 390, 844);
    final c = GameController(MemoryGameStore(), seeds: _seeds());
    addTearDown(c.dispose);
    await c.init();
    await tester.pumpWidget(_app(c));
    var n = 1;
    for (final v in GameController.chipValues) {
      c.selectChip(v);
      c.place(BetSpot.straight(n));
      c.place(BetSpot.straight(n++)); // second chip draws the stacked disc
    }
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
    expect(find.textContaining('on the table'), findsOneWidget);
  });

  testWidgets('chip drop and spin shimmer run with animations on', (
    tester,
  ) async {
    _size(tester, 390, 844);
    final c = GameController(MemoryGameStore(), seeds: _seeds());
    addTearDown(c.dispose);
    await c.init();
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(),
        home: TableScreen(controller: c),
      ),
    );
    await tester.tap(find.byKey(const Key('cell-17')));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 3));
    expect(tester.takeException(), isNull);
    c.clear();
    await tester.pump(const Duration(milliseconds: 400));
  });

  testWidgets('balance rolls mid-animation without exceptions', (tester) async {
    _size(tester, 390, 844);
    final c = GameController(MemoryGameStore(), seeds: _seeds());
    addTearDown(c.dispose);
    await c.init();
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(),
        home: TableScreen(controller: c),
      ),
    );
    c.place(BetSpot.straight(17));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.runAsync(c.spin); // debits the stake, so the balance rolls
    await tester.pump(const Duration(milliseconds: 90));
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
  });

  testWidgets('countdown holds while a finger is on the table', (tester) async {
    _size(tester, 390, 844);
    final c = GameController(MemoryGameStore(), seeds: _seeds());
    addTearDown(c.dispose);
    await c.init();
    await tester.pumpWidget(_app(c, _clockOf(tester)));
    await tester.tap(find.byKey(const Key('cell-17')));
    await tester.pump();
    final g = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('cell-5'))),
    );
    await tester.pump(const Duration(seconds: 6));
    expect(find.text('Spin · 20s'), findsOneWidget);
    await g.up();
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('Spin · 15s'), findsOneWidget);
    c.clear();
    await tester.pump(const Duration(milliseconds: 400));
  });

  testWidgets('chip labels round: 6,170 reads 6.2K', (tester) async {
    _size(tester, 390, 844);
    final c = GameController(MemoryGameStore(), seeds: _seeds());
    addTearDown(c.dispose);
    await c.init();
    await tester.pumpWidget(_app(c));
    final red = BetSpot.even(BetKind.red);
    c.selectChip(1000);
    for (var i = 0; i < 6; i++) {
      c.place(red);
    }
    c.selectChip(100);
    c.place(red);
    c.selectChip(10);
    for (var i = 0; i < 7; i++) {
      c.place(red);
    }
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('6.2K'), findsOneWidget);
    c.clear();
    await tester.pump(const Duration(milliseconds: 400));
  });

  testWidgets('bet tips show once, dismiss with Got it and are remembered', (
    tester,
  ) async {
    _size(tester, 390, 844);
    final c = GameController(MemoryGameStore(), seeds: _seeds());
    addTearDown(c.dispose);
    await c.init();
    var written = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: TableScreen(
          controller: c,
          readCoachSeen: () async => false,
          writeCoachSeen: () async => written++,
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Pick a chip: tap the 100 chip.'), findsOneWidget);
    await tester.tap(find.text('Got it'));
    await tester.pump();
    expect(find.text('Got it'), findsNothing);
    expect(written, 1);
  });

  testWidgets('placing a chip keeps the tip and does not move the grid', (
    tester,
  ) async {
    _size(tester, 375, 667);
    final c = GameController(MemoryGameStore(), seeds: _seeds());
    addTearDown(c.dispose);
    await c.init();
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(),
        home: TableScreen(controller: c, readCoachSeen: () async => false),
      ),
    );
    await tester.pump();
    final before = tester.getRect(find.text('17'));
    c.place(BetSpot.straight(17));
    await tester.pump();
    expect(find.text('Got it'), findsOneWidget);
    expect(tester.getRect(find.text('17')), before);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('the bet tip sits clear of a table that keeps its size', (
    tester,
  ) async {
    Future<Rect> gridRect(Size size, {required bool tip}) async {
      _size(tester, size.width, size.height);
      final c = GameController(MemoryGameStore(), seeds: _seeds());
      addTearDown(c.dispose);
      await c.init();
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: TableScreen(controller: c, readCoachSeen: () async => !tip),
        ),
      );
      await tester.pump();
      // The painted grid: scaled when it is squeezed, so measure corners.
      final l = find
          .descendant(
            of: find.byType(TableLayout),
            matching: find.byType(Listener),
          )
          .first;
      final grid =
          tester.getTopLeft(l) &
          Size(
            tester.getBottomRight(l).dx - tester.getTopLeft(l).dx,
            tester.getBottomRight(l).dy - tester.getTopLeft(l).dy,
          );
      if (tip) {
        // The scaled table sits centred in the screen's content column.
        final area = tester.getRect(find.byType(TableLayout));
        expect(grid.center.dx, closeTo(area.center.dx, 1), reason: '$size');
        final tipRect = tester.getRect(find.textContaining('Pick a chip'));
        // A scrolling table is clipped to its viewport.
        final view = find.byType(SingleChildScrollView);
        final seen = view.evaluate().isEmpty
            ? grid
            : grid.intersect(tester.getRect(view.first));
        expect(tipRect.overlaps(seen), isFalse, reason: '$size');
        final chips = tester.getRect(find.byType(ChipSelector));
        expect(tipRect.bottom, lessThanOrEqualTo(chips.top), reason: '$size');
      }
      // Number rows are never under 28 pt; a short area scrolls instead.
      expect(grid.height / 14, greaterThanOrEqualTo(27.99), reason: '$size');
      final scrolls = find.byType(SingleChildScrollView).evaluate().isNotEmpty;
      // The guide's lines are one line tall, so a tall screen no longer
      // scrolls just because the card is up.
      expect(scrolls, size.height <= 667, reason: '$size tip=$tip');
      return grid;
    }

    for (final size in [
      const Size(375, 550),
      const Size(375, 600),
      const Size(375, 667),
      const Size(390, 844),
    ]) {
      for (final tip in [false, true]) {
        await gridRect(size, tip: tip);
        await tester.pumpWidget(const SizedBox());
      }
    }
  });

  testWidgets('the results panel overlays the table instead of moving it', (
    tester,
  ) async {
    _size(tester, 390, 844);
    final c = GameController(MemoryGameStore(), seeds: _seeds());
    addTearDown(c.dispose);
    await c.init();
    c.place(BetSpot.straight(17));
    await tester.runAsync(c.spin);
    await tester.runAsync(c.finishSpin);
    c.nextRound();
    await tester.pumpWidget(_app(c));
    await tester.pump(const Duration(milliseconds: 400));
    final before = tester.getTopLeft(find.byType(TableLayout));
    await tester.tap(find.byType(RoundCapsule));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(ResultStrip), findsOneWidget);
    expect(tester.getTopLeft(find.byType(TableLayout)), before);
    await tester.tapAt(const Offset(200, 760));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(ResultStrip), findsNothing);
  });

  testWidgets('bet tips stay hidden for a player with history', (tester) async {
    _size(tester, 390, 844);
    final c = GameController(MemoryGameStore(), seeds: _seeds());
    addTearDown(c.dispose);
    await c.init();
    c.place(BetSpot.straight(17));
    await tester.runAsync(c.spin);
    await tester.runAsync(c.finishSpin);
    c.nextRound();
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(),
        home: TableScreen(controller: c, readCoachSeen: () async => false),
      ),
    );
    await tester.pump();
    expect(find.text('Got it'), findsNothing);
    await tester.pump(const Duration(milliseconds: 400));
  });
}
