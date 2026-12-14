import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:roulette_app/state/game_controller.dart';
import 'package:roulette_app/state/game_store.dart';
import 'package:roulette_engine/roulette_engine.dart';

// Written from docs/ARCHITECTURE.md sections 5, 6 and 10 and DECISIONS D4, D15.

const _saveFailure =
    "Couldn't save this round, so it wasn't spun. Your chips are back.";
const _stale = 'This game changed in another tab. Reload to continue.';

/// Deterministic seeds: every call returns 32 new bytes derived from a counter.
SeedSource _seeds([int start = 0]) {
  var n = start;
  return () {
    n++;
    return List<int>.generate(32, (i) => (n * 31 + i * 7 + 3) & 0xFF);
  };
}

GameController _make(MemoryGameStore store, {int seedStart = 0}) {
  final c = GameController(store, seeds: _seeds(seedStart));
  addTearDown(c.dispose);
  return c;
}

Future<GameController> _open(MemoryBacking backing, {int seedStart = 0}) async {
  final c = _make(MemoryGameStore(backing: backing), seedStart: seedStart);
  await c.init();
  return c;
}

Future<void> _pump() => Future<void>.delayed(Duration.zero);
Future<void> _debounce() =>
    Future<void>.delayed(const Duration(milliseconds: 400));

void main() {
  test(
    'spin() publishes no locked state and returns nothing before the lock is saved',
    () async {
      final store = MemoryGameStore();
      final c = _make(store);
      await c.init();
      c.selectChip(100);
      c.place(BetSpot.straight(17));

      final phases = <Phase>[];
      c.addListener(() => phases.add(c.state.phase));
      final gate = Completer<void>();
      store.beforeSave = () => gate.future;

      var returned = false;
      int? result;
      final f = c.spin().then((v) {
        returned = true;
        result = v;
      });
      await _pump();
      await _pump();

      expect(c.state.phase, Phase.betting);
      expect(phases.where((p) => p != Phase.betting), isEmpty);
      expect(c.busy, isTrue);
      expect(returned, isFalse);

      gate.complete();
      await f;
      expect(result, c.state.committed!.pocket);
      expect(c.state.phase, Phase.spinning);
      expect(c.busy, isFalse);
    },
  );

  test('a second spin() while busy returns null and locks only once', () async {
    final store = MemoryGameStore();
    final c = _make(store);
    await c.init();
    c.place(BetSpot.straight(5));
    await _debounce();

    final gate = Completer<void>();
    store.beforeSave = () => gate.future;
    final first = c.spin();
    await _pump();
    final savesBefore = store.saves;
    final second = await c.spin();
    expect(second, isNull);

    store.beforeSave = null;
    gate.complete();
    final pocket = await first;
    expect(pocket, isNotNull);
    expect(store.saves, savesBefore + 1);
    expect(c.state.committed!.stake, c.selectedChip);
  });

  test(
    'a failed save on lock spins nothing and gives the chips back (R3)',
    () async {
      final store = MemoryGameStore();
      final c = _make(store);
      await c.init();
      c.selectChip(100);
      c.place(BetSpot.straight(17));
      final balance = c.state.balance;
      final stacks = Map.of(c.state.table.stacks);

      store.failNextSave = true;
      final r = await c.spin();

      expect(r, isNull);
      expect(c.state.phase, Phase.betting);
      expect(c.state.balance, balance);
      expect(c.state.table.stacks, stacks);
      expect(c.message, _saveFailure);
      expect(c.busy, isFalse);
    },
  );

  test('finishSpin() settles once and pays once when called twice', () async {
    final store = MemoryGameStore();
    final c = _make(store);
    await c.init();
    c.selectChip(100);
    c.place(BetSpot.straight(17));
    c.place(BetSpot.even(BetKind.red));
    await c.spin();
    final committed = c.state.committed!;
    final expected =
        10000 -
        committed.stake +
        settle(committed.bets, committed.pocket, laPartage: true).totalReturned;

    await c.finishSpin();
    expect(c.state.phase, Phase.settled);
    expect(c.state.balance, expected);
    final saves = store.saves;

    await c.finishSpin();
    expect(c.state.balance, expected);
    expect(c.state.phase, Phase.settled);
    expect(store.saves, saves);
  });

  test(
    'kill and reopen after the lock save settles the stored pocket exactly once',
    () async {
      final backing = MemoryBacking();
      final a = _make(MemoryGameStore(backing: backing));
      await a.init();
      a.selectChip(100);
      a.place(BetSpot.straight(17));
      a.place(BetSpot.dozen(1));
      final pocket = await a.spin();
      final before = a.state.balance + a.state.committed!.stake;
      // A is dropped here without finishSpin.

      final b = await _open(backing, seedStart: 500);
      expect(b.needsResume, isTrue);
      expect(b.state.phase, Phase.locked);
      expect(b.state.committed!.pocket, pocket);
      final c0 = b.state.committed!;
      final expected =
          before -
          c0.stake +
          settle(
            c0.bets,
            c0.pocket,
            laPartage: b.state.laPartage,
          ).totalReturned;

      await b.finishSpin();
      expect(b.state.phase, Phase.settled);
      expect(b.state.balance, expected);

      final c = await _open(backing, seedStart: 900);
      // Already paid: reopening moves on to the next round, never pays again.
      expect(c.state.phase, Phase.betting);
      expect(c.needsResume, isFalse);
      expect(c.state.balance, expected);
      await c.finishSpin();
      expect(c.state.balance, expected);
    },
  );

  test('a second tab on a newer save is refused as stale (R6)', () async {
    final backing = MemoryBacking();
    final a = await _open(backing);
    final b = await _open(backing, seedStart: 100);

    a.selectChip(100);
    a.place(BetSpot.straight(1));
    expect(await a.spin(), isNotNull);

    b.selectChip(100);
    b.place(BetSpot.straight(2));
    final balance = b.state.balance;
    expect(await b.spin(), isNull);
    expect(b.message, _stale);
    expect(b.state.balance, balance);
    expect(b.state.phase, Phase.betting);
  });

  test(
    'corrupt stored data loads as null and init starts a fresh 10,000 game (R4)',
    () async {
      final backing = MemoryBacking()..raw = '{this is not json';
      expect(await MemoryGameStore(backing: backing).load(), isNull);
      final c = await _open(backing);
      expect(c.state.phase, Phase.betting);
      expect(c.state.balance, 10000);
      expect(c.state.table.isEmpty, isTrue);
      expect(c.needsResume, isFalse);

      backing.raw = '{"rev": 3, "state": {"v": 999}}';
      expect(await MemoryGameStore(backing: backing).load(), isNull);
      final d = await _open(backing);
      expect(d.state.balance, 10000);
    },
  );

  test('a slow betting save never lands after the lock save', () async {
    final backing = MemoryBacking();
    final store = MemoryGameStore(backing: backing);
    final c = _make(store);
    await c.init();
    final gate = Completer<void>();
    store.beforeSave = () => gate.future;
    c.place(BetSpot.straight(17));
    await _debounce(); // the betting save has started and is held
    store.beforeSave = null;
    final spin = c.spin();
    gate.complete();
    final pocket = await spin;
    expect(pocket, isNotNull);

    final reopened = await _open(backing, seedStart: 900);
    expect(reopened.state.phase, Phase.locked);
    expect(reopened.state.committed!.pocket, pocket);
  });

  test('the client seed cannot change while the lock is saving', () async {
    final store = MemoryGameStore();
    final c = _make(store);
    await c.init();
    c.place(BetSpot.straight(17));
    final gate = Completer<void>();
    store.beforeSave = () => gate.future;
    final spin = c.spin();
    await _pump();
    expect(c.setClientSeed('late'), isFalse);
    gate.complete();
    await spin;
    expect(c.state.fairness.clientSeed, isNot('late'));
  });

  test('a failed lock still saves the betting table afterwards', () async {
    final backing = MemoryBacking();
    final store = MemoryGameStore(backing: backing);
    final c = _make(store);
    await c.init();
    c.place(BetSpot.straight(17));
    store.failNextSave = true;
    expect(await c.spin(), isNull);
    await _debounce();
    final reopened = await _open(backing, seedStart: 900);
    expect(reopened.state.table, c.state.table);
  });

  test('actions before init() finishes are ignored', () async {
    final c = _make(MemoryGameStore());
    c.place(BetSpot.straight(17));
    expect(await c.spin(), isNull);
    expect(c.ready, isFalse);
    await c.init();
    expect(c.ready, isTrue);
    expect(c.state.table.isEmpty, isTrue);
  });

  test('a game closed on the result screen reopens ready to bet', () async {
    final backing = MemoryBacking();
    final a = await _open(backing);
    a.place(BetSpot.straight(17));
    await a.spin();
    await a.finishSpin();
    final balance = a.state.balance;
    final b = await _open(backing, seedStart: 900);
    expect(b.state.phase, Phase.betting);
    expect(b.state.balance, balance);
    expect(b.state.lastBets, isNotEmpty);
    expect(b.needsResume, isFalse);
  });

  test('unreadable data is set aside under the corrupt slot (R4)', () async {
    final backing = MemoryBacking()..raw = 'not json';
    final c = await _open(backing);
    expect(backing.corrupt, 'not json');
    expect(c.state.balance, GameState.startingBalance);
  });

  test('refusals show the spec message text with grouped digits', () async {
    final c = await _open(MemoryBacking());

    // Fill the balance: ten stacks of 1,000.
    c.selectChip(1000);
    for (var n = 0; n < 10; n++) {
      c.place(BetSpot.straight(n));
    }
    expect(c.state.available, 0);
    c.selectChip(10);
    c.place(BetSpot.straight(20));
    expect(c.message, 'Not enough chips. You have 0 available.');
  });

  test(
    'spot limit message reads Max 5,000 on this bet with the remaining room',
    () async {
      final c = await _open(MemoryBacking());
      c.selectChip(1000);
      for (var i = 0; i < 4; i++) {
        c.place(BetSpot.straight(7));
      }
      c.selectChip(500);
      c.place(BetSpot.straight(7));
      expect(c.state.table.stacks[BetSpot.straight(7)], 4500);

      c.selectChip(1000);
      c.place(BetSpot.straight(7));
      expect(c.message, 'Max 5,000 on this bet. 500 more allowed.');
      expect(c.state.table.stacks[BetSpot.straight(7)], 4500);
    },
  );

  test('a full spot says the limit is reached, not "0 more allowed"', () async {
    final c = await _open(MemoryBacking());
    c.selectChip(1000);
    for (var i = 0; i < 5; i++) {
      c.place(BetSpot.straight(7));
    }
    c.place(BetSpot.straight(7));
    expect(c.message, 'Limit reached on this bet.');
  });

  test(
    'rebet with no previous bets says so and each refusal bumps messageId',
    () async {
      final c = await _open(MemoryBacking());
      c.rebet();
      expect(c.message, 'No previous bets to repeat.');
      final id = c.messageId;
      c.rebet();
      expect(c.message, 'No previous bets to repeat.');
      expect(c.messageId, id + 1);
    },
  );

  test(
    'the betting table is saved debounced and restored without a debit (R2)',
    () async {
      final backing = MemoryBacking();
      final a = await _open(backing);
      a.selectChip(100);
      a.place(BetSpot.straight(17));
      a.place(BetSpot.even(BetKind.red));
      final stacks = Map.of(a.state.table.stacks);
      await _debounce();

      final b = await _open(backing, seedStart: 50);
      expect(b.state.phase, Phase.betting);
      expect(b.state.table.stacks, stacks);
      expect(b.state.balance, 10000);
      expect(b.needsResume, isFalse);
    },
  );

  test('the selected chip drops to the largest affordable chip (R9)', () async {
    final c = await _open(MemoryBacking());
    c.selectChip(1000);
    for (var n = 0; n < 8; n++) {
      c.place(BetSpot.straight(n)); // 8,000 placed, 2,000 left
    }
    c.selectChip(500);
    c.place(BetSpot.straight(8)); // 1,500 left
    expect(c.canAfford(1000), isTrue);
    c.selectChip(1000);
    c.place(BetSpot.straight(9)); // 500 left
    expect(c.state.available, 500);
    expect(c.canAfford(1000), isFalse);
    expect(c.selectedChip, 500);
  });

  test('rebet repeats the last round after a restart (R20)', () async {
    final backing = MemoryBacking();
    final a = await _open(backing);
    a.selectChip(100);
    a.place(BetSpot.straight(17));
    a.place(BetSpot.even(BetKind.red));
    final stacks = Map.of(a.state.table.stacks);
    await a.spin();
    await a.finishSpin();
    a.nextRound();
    await _debounce();

    final b = await _open(backing, seedStart: 70);
    expect(b.state.phase, Phase.betting);
    b.rebet();
    expect(b.state.table.stacks, stacks);
  });

  test('an empty client seed is refused with the length message', () async {
    final c = await _open(MemoryBacking());
    final before = c.state.fairness.clientSeed;
    expect(c.setClientSeed(''), isFalse);
    expect(c.message, 'Use 1 to 64 characters.');
    expect(c.state.fairness.clientSeed, before);
  });

  test('a client seed is trimmed and accepted', () async {
    final c = await _open(MemoryBacking());
    expect(c.setClientSeed('  ok  '), isTrue);
    expect(c.state.fairness.clientSeed, 'ok');
  });

  test('an unaffordable chip is not selected and says why', () async {
    final c = await _open(MemoryBacking());
    c.selectChip(1000);
    for (var n = 0; n < 9; n++) {
      c.place(BetSpot.straight(n));
    }
    c.selectChip(500);
    c.place(BetSpot.straight(20)); // 500 left
    expect(c.selectedChip, 500);
    c.selectChip(1000);
    expect(c.selectedChip, 500);
    expect(c.message, 'Not enough chips. You have 500 available.');
  });
}
