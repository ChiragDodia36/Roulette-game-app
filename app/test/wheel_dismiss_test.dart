import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roulette_app/net/account_store.dart';
import 'package:roulette_app/net/api_client.dart';
import 'package:roulette_app/state/game_controller.dart';
import 'package:roulette_app/theme/app_theme.dart';
import 'package:roulette_app/wheel/wheel_sheet.dart';
import 'package:roulette_engine/roulette_engine.dart';

import 'server/fake_server.dart';

Future<(FakeServer, ServerGameController)> _open(
  WidgetTester tester, {
  int bets = 1,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final server = FakeServer();
  final store = MemoryAccountStore();
  final a = server.createAccount();
  await store.saveAccount(a.token, a.phrase);
  final c = ServerGameController(
    api: TablesideApi(
      Uri.parse('https://tableside.test'),
      client: server.client,
    ),
    accounts: store,
  );
  addTearDown(c.dispose);
  await tester.runAsync(c.init);
  c.selectChip(100);
  for (var n = 17; n < 17 + bets; n++) {
    c.place(BetSpot.straight(n % 37));
  }
  await tester.runAsync(c.spin);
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
            onPressed: () async {
              await showWheelSheet(context, c);
            },
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  return (server, c);
}

Future<void> _finish(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 1300)),
  );
  await tester.pump(const Duration(milliseconds: 16));
  await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

int _acks(FakeServer s) =>
    s.requests.where((r) => r.path.endsWith('/ack')).length;

void main() {
  testWidgets('dragging down mid-spin does nothing and shows no grabber', (
    tester,
  ) async {
    final (_, c) = await _open(tester);
    expect(find.byKey(const ValueKey('grabber')), findsOneWidget);
    expect(
      tester
          .widget<AnimatedOpacity>(
            find.ancestor(
              of: find.byKey(const ValueKey('grabber')),
              matching: find.byType(AnimatedOpacity),
            ),
          )
          .opacity,
      0,
    );
    await tester.fling(find.text('No more bets'), const Offset(0, 500), 2000);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('No more bets'), findsOneWidget);
    expect(c.state.phase, isNot(Phase.betting));
    await _finish(tester);
  });

  testWidgets('a flick after the result closes it like Next round', (
    tester,
  ) async {
    final (server, c) = await _open(tester);
    await _finish(tester);
    expect(c.state.phase, Phase.settled);
    expect(
      tester
          .widget<AnimatedOpacity>(
            find.ancestor(
              of: find.byKey(const ValueKey('grabber')),
              matching: find.byType(AnimatedOpacity),
            ),
          )
          .opacity,
      1,
    );
    await tester.fling(find.text('Next round'), const Offset(0, 500), 2000);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Next round'), findsNothing);
    expect(c.state.phase, Phase.betting);
    expect(c.state.table.stacks, isEmpty);
    expect(_acks(server), 1);
  });

  testWidgets('a short drag springs back', (tester) async {
    final (_, c) = await _open(tester);
    await _finish(tester);
    final g = await tester.startGesture(
      tester.getCenter(find.text('Next round')),
    );
    await g.moveBy(const Offset(0, 40));
    await tester.pump(const Duration(milliseconds: 50));
    await g.up();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Next round'), findsOneWidget);
    expect(c.state.phase, Phase.settled);
  });

  testWidgets(
    'a pull over the list at the top dismisses; mid-list it scrolls',
    (tester) async {
      final (_, c) = await _open(tester, bets: 25);
      await _finish(tester);
      final list = find.byType(ListView);
      final pos = tester
          .state<ScrollableState>(
            find.descendant(of: list, matching: find.byType(Scrollable)),
          )
          .position;
      expect(pos.maxScrollExtent, greaterThan(200));

      // Scrolled down: the same flick scrolls the list and the sheet stays.
      await tester.drag(list, const Offset(0, -300));
      await tester.pump(const Duration(milliseconds: 400));
      final before = pos.pixels;
      expect(before, greaterThan(100));
      await tester.fling(list, const Offset(0, 100), 1500);
      await tester.pump(const Duration(milliseconds: 600));
      expect(pos.pixels, lessThan(before));
      expect(find.text('Next round'), findsOneWidget);
      expect(c.state.phase, Phase.settled);

      // At the top: a downward fling over the list closes the sheet.
      pos.jumpTo(0);
      await tester.pump();
      await tester.fling(list, const Offset(0, 500), 2000);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('Next round'), findsNothing);
      expect(c.state.phase, Phase.betting);
    },
  );

  testWidgets('tapping the scrim mid-spin does not close the sheet', (
    tester,
  ) async {
    final (_, c) = await _open(tester);
    await tester.tapAt(const Offset(195, 12));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('No more bets'), findsOneWidget);
    expect(c.state.phase, isNot(Phase.betting));
    await _finish(tester);
  });

  testWidgets('Back during the slide-off pops only the sheet', (tester) async {
    final (_, c) = await _open(tester);
    await _finish(tester);
    await tester.fling(find.text('Next round'), const Offset(0, 500), 2000);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Next round'), findsNothing);
    expect(find.text('open'), findsOneWidget); // the page underneath stays
    expect(c.state.phase, Phase.betting);
  });
}
