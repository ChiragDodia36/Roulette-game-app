import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roulette_app/app.dart';
import 'package:roulette_app/board/recent_spins_board.dart';
import 'package:roulette_app/info/intro_screen.dart';
import 'package:roulette_app/layout/pane_scope.dart';
import 'package:roulette_app/layout/reserved_regions.dart';
import 'package:roulette_app/net/account_store.dart';
import 'package:roulette_app/net/api_client.dart';
import 'package:roulette_app/settings/settings_store.dart';
import 'package:roulette_app/state/game_controller.dart';
import 'package:roulette_app/state/game_store.dart';
import 'package:roulette_app/theme/app_theme.dart';
import 'package:roulette_app/table/chip_selector.dart';
import 'package:roulette_app/table/table_screen.dart';
import 'package:roulette_engine/roulette_engine.dart';

import '../server/fake_server.dart';

void _size(WidgetTester tester, double w, double h) {
  tester.view.physicalSize = Size(w, h);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

final _fold = ReservedRegion(
  RegionKind.division,
  const Rect.fromLTRB(464, 0, 488, 669),
);

Widget _app(GameController c, {List<ReservedRegion>? regions}) => RouletteApp(
  controller: c,
  settings: MemorySettingsStore(),
  readSeen: () async => true,
  writeSeen: () async {},
  regions: ReservedRegions(enabled: true, initial: regions ?? [_fold]),
  home: TableScreen(
    controller: c,
    readCoachSeen: () async => true,
    writeCoachSeen: () async {},
    installHintEligible: () => false,
  ),
);

Future<(FakeServer, ServerGameController)> _server(
  WidgetTester tester, {
  List<int>? counts,
}) async {
  final server = FakeServer();
  final store = MemoryAccountStore();
  final a = server.createAccount();
  await store.saveAccount(a.token, a.phrase);
  if (counts != null) {
    for (var i = 0; i < 37; i++) {
      a.pocketCounts[i] = counts[i];
    }
    a.results.addAll([17, 4, 0, 36, 5]);
  }
  final c = ServerGameController(
    api: TablesideApi(
      Uri.parse('https://tableside.test'),
      client: server.client,
    ),
    accounts: store,
  );
  addTearDown(c.dispose);
  return (server, c);
}

void main() {
  test('counts are refreshed after a settled round', () async {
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
      sleep: (_) async {},
    );
    addTearDown(c.dispose);
    await c.init();
    expect(c.pocketCounts, isNull);
    c.selectChip(100);
    c.place(BetSpot.straight(17));
    final pocket = await c.spin();
    await c.finishSpin();
    for (var i = 0; i < 100 && c.pocketCounts == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(c.pocketCounts, isNotNull);
    expect(c.pocketCounts![pocket!], 1);
    expect(c.pocketCounts!.fold<int>(0, (x, y) => x + y), 1);
  });

  testWidgets('the board sits between the header and the chips', (
    tester,
  ) async {
    for (final h in [669.0, 520.0]) {
      _size(tester, 951, h);
      final c = GameController(MemoryGameStore());
      addTearDown(c.dispose);
      await tester.pumpWidget(
        _app(
          c,
          regions: [
            ReservedRegion(RegionKind.division, Rect.fromLTRB(464, 0, 488, h)),
          ],
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      final title = tester.getRect(find.text('Recent spins'));
      final chips = tester.getRect(find.byType(ChipSelector));
      final balance = tester.getRect(find.text('Balance'));
      debugPrint(
        'BOARD $h ${tester.getRect(find.byType(RecentSpinsBoard))} title $title chips $chips',
      );
      expect(title.top, greaterThan(balance.bottom));
      expect(title.bottom, lessThan(chips.top));
      expect(find.textContaining('Every spin is independent'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a short pane drops the lower parts without overflowing', (
    tester,
  ) async {
    _size(tester, 951, 400);
    final c = GameController(MemoryGameStore());
    addTearDown(c.dispose);
    await tester.pumpWidget(
      _app(
        c,
        regions: [
          ReservedRegion(RegionKind.division, Rect.fromLTRB(464, 0, 488, 400)),
        ],
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    // Too short for the title and a whole row: the board hides entirely.
    expect(tester.takeException(), isNull);
    expect(find.text('Recent spins'), findsNothing);
  });

  testWidgets('under 10 spins the hot and cold line is a placeholder', (
    tester,
  ) async {
    _size(tester, 951, 669);
    final c = GameController(MemoryGameStore());
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      find.text('Hot and cold numbers show after 10 spins'),
      findsOneWidget,
    );
    expect(find.byType(RecentSpinsBoard), findsOneWidget);
  });

  testWidgets('a phone shows no board', (tester) async {
    _size(tester, 390, 844);
    final c = GameController(MemoryGameStore());
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(RecentSpinsBoard), findsNothing);
  });

  testWidgets('server counts load after connect; hot and cold appear', (
    tester,
  ) async {
    _size(tester, 951, 669);
    final counts = List.filled(37, 1)
      ..[17] = 5
      ..[4] = 3;
    final (server, c) = await _server(tester, counts: counts);
    await tester.runAsync(c.init);
    await tester.pumpWidget(_app(c));
    await tester.pump(const Duration(milliseconds: 400));
    for (var i = 0; i < 100 && c.pocketCounts == null; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      server.requests.where((r) => r.method == 'GET' && r.path == '/v1/stats'),
      hasLength(1),
    );
    expect(c.pocketCounts, isNotNull);
    expect(find.text('Hot'), findsOneWidget);
    expect(find.text('Cold'), findsOneWidget);
    expect(find.text('×5'), findsOneWidget);
  });

  testWidgets('a failing stats call keeps the last counts', (tester) async {
    _size(tester, 951, 669);
    final (server, c) = await _server(tester, counts: List.filled(37, 1));
    await tester.runAsync(c.init);
    await tester.runAsync(c.refreshStats);
    final first = c.pocketCounts;
    expect(first, isNotNull);
    server.injectNetworkErrors(1, when: (r) => r.path == '/v1/stats');
    await tester.runAsync(c.refreshStats);
    expect(c.pocketCounts, same(first));
  });

  testWidgets('the intro stays inside the control pane at an active fold', (
    tester,
  ) async {
    _size(tester, 951, 669);
    final c = GameController(MemoryGameStore());
    addTearDown(c.dispose);
    await tester.pumpWidget(
      RouletteApp(
        controller: c,
        settings: MemorySettingsStore(),
        readSeen: () async => false,
        writeSeen: () async {},
        regions: ReservedRegions(enabled: true, initial: [_fold]),
        home: const SizedBox(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    final r = tester.getRect(find.byType(IntroScreen));
    expect(r.left, greaterThanOrEqualTo(488));
  });

  testWidgets('a top/bottom fold puts sheets in the bottom pane', (
    tester,
  ) async {
    _size(tester, 704, 1001);
    final c = GameController(MemoryGameStore());
    addTearDown(c.dispose);
    await tester.pumpWidget(
      _app(
        c,
        regions: [
          ReservedRegion(
            RegionKind.division,
            const Rect.fromLTRB(0, 488, 704, 512),
          ),
        ],
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byTooltip('Fairness'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    final sheet = tester.getRect(
      find
          .descendant(
            of: find.byType(InControlPane),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(sheet.top, greaterThanOrEqualTo(512));
    expect(sheet.bottom, lessThanOrEqualTo(1001));
    expect(sheet.height, lessThanOrEqualTo(0.9 * (1001 - 512) + 1));
  });

  for (final h in [669.0, 520.0]) {
    testWidgets('bars are filled in proportion and the footnote stays at $h', (
      tester,
    ) async {
      _size(tester, 951, h);
      final counts = List.filled(37, 0)
        ..[1] =
            6 // red, odd
        ..[2] = 2; // black, even
      final (_, c) = await _server(tester, counts: counts);
      await tester.runAsync(c.init);
      await tester.pumpWidget(
        _app(
          c,
          regions: [
            ReservedRegion(RegionKind.division, Rect.fromLTRB(464, 0, 488, h)),
          ],
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
      expect(find.textContaining('Every spin is independent'), findsOneWidget);
      expect(find.textContaining('Hot and cold'), findsOneWidget);
      // At 520 the bars give way to the footnote and hot/cold.
      if (h < 600) return;
      // History is [17, 4, 0, 36, 5]: black 17 and 4, green 0, red 36 and 5.
      final red = tester.getSize(find.byKey(const ValueKey('seg-Red')));
      final black = tester.getSize(find.byKey(const ValueKey('seg-Black')));
      expect(red.height, 6);
      expect(red.width, closeTo(black.width, 1));
      expect(
        tester.getSize(find.byKey(const ValueKey('seg-Zero'))).width,
        closeTo(black.width / 2, 1),
      );
      if (h == 669) {
        expect(find.byKey(const ValueKey('seg-1st 12')), findsOneWidget);
      }
    });
  }

  test('fake stats report real totals from settled rounds', () async {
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
      sleep: (_) async {},
    );
    addTearDown(c.dispose);
    await c.init();
    c.selectChip(100);
    c.place(BetSpot.straight(17));
    await c.spin();
    await c.finishSpin();
    final api = TablesideApi(
      Uri.parse('https://tableside.test'),
      client: server.client,
    )..token = a.token;
    final s = await api.stats();
    expect(s.rounds, 1);
    expect(s.totalStaked, 100);
    expect(s.totalReturned, a.totalReturned);
    expect(s.biggestWin, a.biggestWin);
  });

  testWidgets('bars fill against all spins: [0, 1] gives Odd half a track', (
    tester,
  ) async {
    _size(tester, 800, 900);
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(),
        home: const Scaffold(
          body: Padding(
            padding: EdgeInsets.all(16),
            child: RecentSpinsBoard(history: [0, 1], pocketCounts: null),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    final odd = tester.getSize(find.byKey(const ValueKey('seg-Odd'))).width;
    // The Odd/Even bar is the second one; its remainder is the first 'rest'.
    final rest = tester
        .getSize(find.byKey(const ValueKey('seg-rest')).first)
        .width;
    expect(odd, closeTo(rest, 1));
    expect(find.byKey(const ValueKey('seg-Even')), findsNothing);
  });

  test('a slower, older stats answer never overwrites newer counts', () async {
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
      sleep: (_) async {},
    );
    addTearDown(c.dispose);
    await c.init();
    final gate = Completer<void>();
    var calls = 0;
    server.onRequest = (r) async {
      if (r.path == '/v1/stats' && ++calls == 1) await gate.future;
    };
    a.pocketCounts[1] = 1;
    final first = c.refreshStats();
    await Future<void>.delayed(Duration.zero);
    a.pocketCounts[1] = 7;
    await c.refreshStats();
    expect(c.pocketCounts![1], 7);
    a.pocketCounts[1] = 1; // what the stale answer will carry
    gate.complete();
    await first;
    expect(c.pocketCounts![1], 7);
  });

  test('deleting the data clears the counts', () async {
    final server = FakeServer();
    final store = MemoryAccountStore();
    final a = server.createAccount();
    await store.saveAccount(a.token, a.phrase);
    a.pocketCounts[3] = 2;
    final c = ServerGameController(
      api: TablesideApi(
        Uri.parse('https://tableside.test'),
        client: server.client,
      ),
      accounts: store,
      sleep: (_) async {},
    );
    addTearDown(c.dispose);
    await c.init();
    await c.refreshStats();
    expect(c.pocketCounts, isNotNull);
    expect(await c.deleteData(), isTrue);
    expect(c.pocketCounts, isNull);
  });
}
