import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roulette_app/board/recent_spins_board.dart';
import 'package:roulette_app/net/account_store.dart';
import 'package:roulette_app/net/api_client.dart';
import 'package:roulette_app/state/game_controller.dart';
import 'package:roulette_app/state/game_store.dart';
import 'package:roulette_app/stats/play_stats.dart';
import 'package:roulette_app/stats/stats_sheet.dart';
import 'package:roulette_app/table/table_screen.dart';
import 'package:roulette_app/theme/app_theme.dart';
import 'package:roulette_engine/roulette_engine.dart';
import 'package:roulette_protocol/roulette_protocol.dart';

import '../server/fake_server.dart';

// P4-C: the "Your stats" sheet.

SeedSource _seeds() {
  var n = 0;
  return () {
    n++;
    return List<int>.generate(32, (i) => (n * 31 + i * 7 + 3) & 0xFF);
  };
}

String _g(int v) =>
    v.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

/// One 10-chip round on 17, settled, back at the betting table.
Future<void> _play(GameController c) async {
  c.selectChip(10);
  c.place(BetSpot.straight(17));
  await c.spin();
  await c.finishSpin();
  c.nextRound();
}

Widget _app(Widget home, {bool reduced = true, double? scale}) => MaterialApp(
  theme: appTheme(),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(
      disableAnimations: reduced,
      textScaler: scale == null ? null : TextScaler.linear(scale),
    ),
    child: child!,
  ),
  home: home,
);

/// A page with one button that opens the sheet.
Widget _opener(GameController c, {bool reduced = true, double? scale}) => _app(
  Builder(
    builder: (context) => Scaffold(
      body: Center(
        child: TextButton(
          onPressed: () => showStatsSheet(context, c),
          child: const Text('open'),
        ),
      ),
    ),
  ),
  reduced: reduced,
  scale: scale,
);

void _size(WidgetTester tester) {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _open(WidgetTester tester) async {
  await tester.tap(find.text('open'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

Future<GameController> _local(WidgetTester tester, int rounds) async {
  final c = GameController(MemoryGameStore(), seeds: _seeds());
  addTearDown(c.dispose);
  await c.init();
  for (var i = 0; i < rounds; i++) {
    await _play(c);
  }
  return c;
}

/// Lets the debounced save fire so no timer is left pending.
Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  group('PlayStats', () {
    test(
      'local numbers and the balance trail come from the saved rounds',
      () async {
        final c = GameController(MemoryGameStore(), seeds: _seeds());
        addTearDown(c.dispose);
        await c.init();
        for (var i = 0; i < 5; i++) {
          await _play(c);
        }
        final s = PlayStats.of(c.state);
        final recent = c.state.rounds;
        expect(s.allTime, isFalse);
        expect(s.rounds, 5);
        expect(s.staked, 50);
        expect(s.returned, recent.fold<int>(0, (a, r) => a + r.returned));
        expect(s.hitRounds, recent.where((r) => r.returned > 0).length);
        expect(s.sample, 5);
        expect(s.balances, hasLength(6));
        expect(s.balances.last, c.state.balance);
        expect(s.balances.first, GameState.startingBalance);
        // Oldest first: each step is that round's net.
        final oldestFirst = recent.reversed.toList();
        for (var i = 0; i < 5; i++) {
          expect(
            s.balances[i + 1] - s.balances[i],
            oldestFirst[i].returned - oldestFirst[i].staked,
          );
        }
        expect(s.hasChart, isTrue);
      },
    );

    test(
      'server totals replace the saved ones; hit rate stays local',
      () async {
        final c = GameController(MemoryGameStore(), seeds: _seeds());
        addTearDown(c.dispose);
        await c.init();
        await _play(c);
        final s = PlayStats.of(
          c.state,
          server: StatsResponseForTest.make(
            rounds: 42,
            staked: 900,
            returned: 1000,
            biggest: 350,
          ),
        );
        expect(s.allTime, isTrue);
        expect(
          [s.rounds, s.staked, s.returned, s.biggestWin],
          [42, 900, 1000, 350],
        );
        expect(s.sample, 1);
      },
    );

    test('nothing played: no chart, no hit rate', () async {
      final c = GameController(MemoryGameStore(), seeds: _seeds());
      addTearDown(c.dispose);
      await c.init();
      final s = PlayStats.of(c.state);
      expect(s.hasChart, isFalse);
      expect(s.hitPercent, isNull);
      expect(s.balances, [GameState.startingBalance]);
    });
  });

  testWidgets('hot and cold say "last 20 spins" on device', (tester) async {
    _size(tester);
    final c = await _local(tester, 10);
    await tester.pumpWidget(_opener(c));
    await _open(tester);
    expect(find.text('Hot and cold numbers, last 20 spins'), findsOneWidget);
    expect(find.textContaining('all time'), findsNothing);
    await _unmount(tester);
  });

  test('a trail that cannot be right is not drawn', () async {
    final c = GameController(MemoryGameStore(), seeds: _seeds());
    addTearDown(c.dispose);
    await c.init();
    for (var i = 0; i < 4; i++) {
      await _play(c);
    }
    final good = PlayStats.of(c.state);
    expect(good.hasChart, isTrue);
    // Same rounds, but a balance too small for the wins on record.
    final s = c.state;
    final broken = GameState(
      phase: s.phase,
      balance: 0,
      table: s.table,
      lastBets: s.lastBets,
      laPartage: s.laPartage,
      fairness: s.fairness,
      committed: null,
      lastSettlement: null,
      history: s.history,
      rounds: [
        RoundRecord(
          nonce: 9,
          clientSeed: 'x',
          serverSeedHex: 'ab',
          commitment: 'cd',
          pocket: 1,
          staked: 10,
          returned: 5000,
        ),
        ...s.rounds.skip(1),
      ],
    );
    expect(PlayStats.of(broken).hasChart, isFalse);
  });

  testWidgets('the hit-rate note is shown and spoken; other rows have none', (
    tester,
  ) async {
    _size(tester);
    final c = await _local(tester, 4);
    await tester.pumpWidget(_opener(c));
    await _open(tester);
    expect(find.text('Rounds that returned chips, last 4'), findsOneWidget);
    expect(
      find.bySemanticsLabel(
        RegExp(r'^Hit rate, .*\. Rounds that returned chips, last 4$'),
      ),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Rounds played, 4'), findsOneWidget);
    await _unmount(tester);
  });

  testWidgets('Reduce Motion turned on mid-draw finishes the sparkline', (
    tester,
  ) async {
    _size(tester);
    Widget app(bool reduced) => _app(
      Scaffold(
        body: Sparkline(values: const [1, 3, 2, 5], summary: 's'),
      ),
      reduced: reduced,
    );
    await tester.pumpWidget(app(false));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pumpWidget(app(true));
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('one round reads "1 round"', (tester) async {
    _size(tester);
    final c = await _local(tester, 1);
    await tester.pumpWidget(_opener(c));
    await _open(tester);
    expect(find.text('Based on your last 1 round.'), findsOneWidget);
    await _unmount(tester);
  });

  testWidgets(
    'after a relaunch the server totals stand alone: no dash, no stale chart',
    (tester) async {
      _size(tester);
      final server = FakeServer();
      final a = server.createAccount();
      final accounts = MemoryAccountStore();
      await accounts.saveAccount(a.token, a.phrase);
      ServerGameController open() {
        final c = ServerGameController(
          api: TablesideApi(
            Uri.parse('https://tableside.test'),
            client: server.client,
          ),
          accounts: accounts,
          sleep: (_) => Future<void>.delayed(Duration.zero),
        );
        addTearDown(c.dispose);
        return c;
      }

      await tester.runAsync(() async {
        final first = open();
        await first.init();
        for (var i = 0; i < 10; i++) {
          await _play(first);
        }
      });
      final c = open();
      await tester.runAsync(() async {
        await c.init();
        await c.refreshStats();
      });
      expect(c.state.rounds, isEmpty, reason: 'a relaunch keeps results only');
      expect(c.state.history, hasLength(10));

      await tester.pumpWidget(_opener(c));
      await _open(tester);
      expect(find.bySemanticsLabel('Rounds played, 10'), findsOneWidget);
      expect(find.textContaining('Hit rate'), findsNothing);
      expect(find.text('\u2013'), findsNothing);
      expect(
        find.text('Play a few rounds this session to see your chart'),
        findsOneWidget,
      );
      expect(find.text('Balance, this session'), findsOneWidget);
      await _unmount(tester);
    },
  );

  testWidgets('this session: the hit rate shows from three rounds on', (
    tester,
  ) async {
    _size(tester);
    final server = FakeServer();
    final a = server.createAccount();
    final accounts = MemoryAccountStore();
    await accounts.saveAccount(a.token, a.phrase);
    final c = ServerGameController(
      api: TablesideApi(
        Uri.parse('https://tableside.test'),
        client: server.client,
      ),
      accounts: accounts,
      sleep: (_) => Future<void>.delayed(Duration.zero),
    );
    addTearDown(c.dispose);
    await tester.runAsync(() async {
      await c.init();
      for (var i = 0; i < 3; i++) {
        await _play(c);
      }
      await c.refreshStats();
    });
    await tester.pumpWidget(_opener(c));
    await _open(tester);
    expect(
      find.text('Rounds that returned chips, this session'),
      findsOneWidget,
    );
    await _unmount(tester);
  });

  testWidgets(
    'the close button keeps clear of side insets; a pull down closes',
    (tester) async {
      tester.view.physicalSize = const Size(390, 520);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final c = await _local(tester, 6);
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              disableAnimations: true,
              padding: const EdgeInsets.only(left: 30, right: 60),
            ),
            child: child!,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showStatsSheet(context, c),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await _open(tester);
      // The sheet itself keeps to the insets, not just its header.
      final sheet = tester.getRect(find.byType(Scaffold).last);
      expect(sheet.left, 30);
      expect(sheet.right, 390 - 60);
      expect(
        tester.getRect(find.byTooltip('Close')).right,
        lessThanOrEqualTo(390 - 60),
      );
      expect(find.text('Your stats'), findsOneWidget);
      // The list is taller than the sheet: pull it down from the top.
      await tester.drag(find.text('Rounds played'), const Offset(0, 300));
      await tester.pumpAndSettle();
      expect(find.text('Rounds played'), findsNothing);
      await _unmount(tester);
    },
  );

  testWidgets('empty state: asks for a few rounds, never a prediction', (
    tester,
  ) async {
    _size(tester);
    final c = await _local(tester, 0);
    await tester.pumpWidget(_opener(c));
    await _open(tester);
    expect(find.text('Your stats'), findsOneWidget);
    expect(find.text('Play a few rounds to see your chart'), findsOneWidget);
    expect(find.byType(Sparkline), findsNothing);
    expect(find.text('Past spins don\'t change the next one.'), findsOneWidget);
    expect(find.text('Rounds played'), findsOneWidget);
    await _unmount(tester);
  });

  testWidgets('local: values and the sparkline summary label', (tester) async {
    _size(tester);
    final c = await _local(tester, 6);
    final s = PlayStats.of(c.state);
    await tester.pumpWidget(_opener(c));
    await _open(tester);
    expect(find.text('Based on your last 6 rounds.'), findsOneWidget);
    expect(find.bySemanticsLabel('Rounds played, 6'), findsOneWidget);
    expect(find.bySemanticsLabel('Total staked, 60'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Total returned, ${_g(s.returned)}'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(
        'Balance went from ${_g(s.balances.first)} to '
        '${_g(s.balances.last)} over 6 rounds',
      ),
      findsOneWidget,
    );
    expect(find.text('Play a few rounds to see your chart'), findsNothing);
    await _unmount(tester);
  });

  testWidgets('server: totals come from the stats response', (tester) async {
    _size(tester);
    final server = FakeServer();
    final a = server.createAccount();
    final accounts = MemoryAccountStore();
    await accounts.saveAccount(a.token, a.phrase);
    final c = ServerGameController(
      api: TablesideApi(
        Uri.parse('https://tableside.test'),
        client: server.client,
      ),
      accounts: accounts,
      sleep: (_) => Future<void>.delayed(Duration.zero),
    );
    addTearDown(c.dispose);
    await tester.runAsync(() async {
      await c.init();
      // More rounds than the 20 the app keeps, so the totals must be the
      // server's, not a sum of the saved records.
      for (var i = 0; i < 23; i++) {
        await _play(c);
      }
      await c.refreshStats();
    });
    expect(c.state.rounds, hasLength(20));
    await tester.pumpWidget(_opener(c));
    await _open(tester);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();

    expect(find.bySemanticsLabel('Rounds played, 23'), findsOneWidget);
    expect(find.bySemanticsLabel('Total staked, 230'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Total returned, ${_g(a.totalReturned)}'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('Biggest win, ${_g(a.biggestWin)}'),
      findsOneWidget,
    );
    expect(find.textContaining('Based on your last'), findsNothing);
    // The chart covers the 20 saved rounds.
    final first =
        c.state.balance -
        c.state.rounds.fold<int>(0, (x, r) => x + r.returned - r.staked);
    expect(
      find.bySemanticsLabel(
        'Balance went from ${_g(first)} to ${_g(c.state.balance)} over 20 rounds',
      ),
      findsOneWidget,
    );
    // All 23 spins are in the counts, so hot and cold show.
    expect(find.text('Hot and cold numbers, all time'), findsOneWidget);
    expect(find.text('Hot'), findsOneWidget);
    expect(find.text('Cold'), findsOneWidget);
    await _unmount(tester);
  });

  testWidgets(
    'the sparkline draws in over 400 ms, or at once with Reduce Motion',
    (tester) async {
      _size(tester);
      final c = await _local(tester, 4);
      Future<bool> animating(bool reduced) async {
        await tester.pumpWidget(_opener(c, reduced: reduced));
        await _open(tester);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(_opener(c, reduced: reduced));
        await tester.tap(find.text('open'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 360)); // sheet is up
        final running = tester.hasRunningAnimations;
        await tester.pump(const Duration(seconds: 1));
        expect(tester.hasRunningAnimations, isFalse, reason: 'no loops');
        return running;
      }

      expect(await animating(false), isTrue);
      expect(await animating(true), isFalse);
      await _unmount(tester);
    },
  );

  testWidgets('opens from Settings and has no overflow at 200% text', (
    tester,
  ) async {
    _size(tester);
    final c = await _local(tester, 6);
    await tester.pumpWidget(
      _app(
        TableScreen(
          controller: c,
          readCoachSeen: () async => true,
          writeCoachSeen: () async {},
        ),
        scale: 2,
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byTooltip('Settings'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Your stats'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Rounds played'), findsOneWidget);
    expect(tester.takeException(), isNull);
    for (final f in [find.text('Rounds played'), find.text('Biggest win')]) {
      expect(tester.getRect(f).width, greaterThan(0));
    }
    await _unmount(tester);
  });

  testWidgets('the Recent spins title opens the stats and is 44 pt tall', (
    tester,
  ) async {
    var opened = 0;
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: SizedBox(
            width: 320,
            height: 600,
            child: RecentSpinsBoard(
              history: const [1, 2, 3],
              pocketCounts: null,
              onStats: () => opened++,
            ),
          ),
        ),
      ),
    );
    final title = find.bySemanticsLabel('Recent spins, opens your stats');
    expect(title, findsOneWidget);
    expect(tester.getSize(title).height, greaterThanOrEqualTo(44));
    await tester.tap(find.text('Your stats'));
    expect(opened, 1);
  });
}

/// Builds a stats response without going over the wire.
abstract final class StatsResponseForTest {
  static StatsResponse make({
    required int rounds,
    required int staked,
    required int returned,
    required int biggest,
  }) => StatsResponse(
    rounds: rounds,
    totalStaked: staked,
    totalReturned: returned,
    biggestWin: biggest,
    pocketCounts: List.filled(37, 0),
  );
}
