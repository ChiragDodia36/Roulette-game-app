import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roulette_app/state/game_controller.dart';
import 'package:roulette_app/state/game_store.dart';
import 'package:roulette_app/table/result_strip.dart';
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

Widget _app(GameController c) => MaterialApp(
  theme: appTheme(),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: true),
    child: child!,
  ),
  home: TableScreen(controller: c),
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

    expect(find.text('10,000'), findsOneWidget);
    for (final v in ['10', '50', '100', '500', '1K']) {
      expect(find.text(v), findsWidgets);
    }
    expect(find.textContaining('on the table'), findsNothing);

    await tester.tap(find.byKey(const Key('cell-17')));
    await tester.pump();
    expect(find.textContaining('on the table'), findsOneWidget);

    await tester.tap(find.text('Spin'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Spinning…'), findsWidgets);

    await _finishSpin(tester);
    expect(find.text('Next round'), findsOneWidget);
    await tester.tap(find.text('Next round'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(c.state.history, hasLength(1));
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
}
