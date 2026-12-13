import 'dart:convert';
import 'dart:math';

import 'package:roulette_engine/src/bet_spot.dart';
import 'package:roulette_engine/src/fair_rng.dart';
import 'package:roulette_engine/src/game_state.dart';
import 'package:roulette_engine/src/game_state_json.dart';
import 'package:roulette_engine/src/table_bets.dart';
import 'package:test/test.dart';

List<int> seedBytes(int k) => List.generate(32, (i) => (k * 7 + i) % 256);

SeedSource counterSeeds([int start = 0]) {
  var k = start;
  return () => seedBytes(k++);
}

GameState restore(GameState s) => gameStateFromJson(
  jsonDecode(jsonEncode(gameStateToJson(s))) as Map<String, Object?>,
);

final wrongPhase = throwsA(
  isA<RoundException>().having((e) => e.error, 'error', RoundError.wrongPhase),
);

/// Finishes the round the way the app does after a (re)start.
GameState finish(GameState s) {
  final seeds = counterSeeds(900);
  return switch (s.phase) {
    Phase.betting => s.lock().settle(seeds),
    Phase.locked || Phase.spinning => s.settle(seeds),
    Phase.settled => s,
  };
}

GameState severalBets() => GameState.initial(counterSeeds())
    .place(BetSpot.even(BetKind.red), 100)
    .place(BetSpot.straight(17), 20)
    .place(BetSpot.dozen(2), 50)
    .place(BetSpot.split(1, 2), 10)
    .place(BetSpot.column(3), 30);

void main() {
  group('App killed mid-spin settles once, never re-rolled', () {
    final start = severalBets();
    final reference = finish(start);
    final snapshots = <String, GameState>{
      'betting with bets': start,
      'locked': start.lock(),
      'spinning': start.lock().beginSpin(),
      'settled': reference,
    };

    for (final e in snapshots.entries) {
      test('kill at ${e.key}: same balance, pocket and one settlement', () {
        final restored = restore(e.value);
        final done = finish(restored);
        expect(done.balance, reference.balance);
        expect(
          done.lastSettlement?.pocket ?? done.rounds.first.pocket,
          reference.lastSettlement!.pocket,
        );
        expect(done.rounds.length, start.rounds.length + 1);
        expect(done.rounds.first.pocket, reference.rounds.first.pocket);
        expect(done.history, reference.history);
      });
    }

    test('the committed pocket is fixed at lock, not re-rolled on reopen', () {
      final locked = start.lock();
      final restored = restore(locked);
      expect(restored.committed!.pocket, locked.committed!.pocket);
      // A different seed source on settle must not change the result.
      final a = restored.settle(counterSeeds(1));
      final b = restored.settle(counterSeeds(40));
      expect(a.lastSettlement!.pocket, locked.committed!.pocket);
      expect(b.lastSettlement!.pocket, locked.committed!.pocket);
      expect(a.balance, b.balance);
    });

    test('a restored settled state cannot be settled again', () {
      expect(() => restore(reference).settle(counterSeeds(9)), wrongPhase);
    });

    test('a restored locked state cannot take new bets', () {
      expect(
        () => restore(start.lock()).place(BetSpot.straight(1), 10),
        wrongPhase,
      );
    });

    test('kill after nextRound: one settlement, same balance and pocket', () {
      final restored = restore(reference.nextRound());
      expect(restored.phase, Phase.betting);
      expect(restored.balance, reference.balance);
      expect(restored.rounds.length, start.rounds.length + 1);
      expect(restored.history.first, reference.lastSettlement!.pocket);
      expect(restored.rounds.first.pocket, reference.lastSettlement!.pocket);
    });

    test('a restored betting table keeps its chips but no undo history', () {
      final restored = restore(start);
      expect(restored.table, start.table);
      expect(start.table.canUndo, isTrue);
      expect(restored.table.canUndo, isFalse);
      expect(restored.undo().table, start.table);
    });

    test('restored seeds and committed bets cannot be mutated', () {
      final restored = restore(start.lock());
      expect(() => restored.committed!.bets.clear(), throwsUnsupportedError);
      expect(
        () => restored.committed!.serverSeed[0] = 1,
        throwsUnsupportedError,
      );
      expect(() => restored.fairness.serverSeed[0] = 1, throwsUnsupportedError);
    });

    group('a tampered save is rejected', () {
      Map<String, Object?> saved(GameState g) =>
          jsonDecode(jsonEncode(gameStateToJson(g))) as Map<String, Object?>;
      final locked = start.lock();
      final real = locked.committed!.pocket;

      test('a different committed pocket', () {
        for (final bad in [-1, 37, (real + 1) % 37]) {
          final json = saved(locked);
          (json['committed']! as Map)['pocket'] = bad;
          expect(() => gameStateFromJson(json), throwsFormatException);
        }
      });

      test('a commitment that does not match its seed', () {
        final json = saved(locked);
        (json['committed']! as Map)['commitment'] = '00' * 32;
        expect(() => gameStateFromJson(json), throwsFormatException);
        final json2 = saved(start);
        (json2['fairness']! as Map)['commitment'] = '00' * 32;
        expect(() => gameStateFromJson(json2), throwsFormatException);
      });

      test('a stake that does not match the bets', () {
        final json = saved(locked);
        final c = json['committed']! as Map;
        c['stake'] = (c['stake'] as int) - 10;
        expect(() => gameStateFromJson(json), throwsFormatException);
      });

      test('a locked save whose active seeds differ from the round', () {
        final json = saved(locked);
        (json['fairness']! as Map)['nonce'] = 5;
        expect(() => gameStateFromJson(json), throwsFormatException);
      });

      test('a settled save with an edited settlement', () {
        final json = saved(reference);
        final l = json['lastSettlement']! as Map;
        final o = (l['outcomes']! as List).first as Map;
        o['returned'] = (o['returned'] as int) + 1000;
        expect(() => gameStateFromJson(json), throwsFormatException);
      });

      test('committed bets below the minimum chip', () {
        final json = saved(locked);
        final c = json['committed']! as Map;
        final b = (c['bets']! as List).first as Map;
        c['stake'] = (c['stake'] as int) - (b['amount'] as int) + 1;
        b['amount'] = 1;
        expect(() => gameStateFromJson(json), throwsFormatException);
      });

      test('a negative nonce', () {
        final json = saved(start);
        (json['fairness']! as Map)['nonce'] = -1;
        expect(() => gameStateFromJson(json), throwsFormatException);
      });

      test('table chips the balance cannot cover', () {
        final json = saved(start);
        json['balance'] = 50;
        expect(() => gameStateFromJson(json), throwsFormatException);
      });

      test('a round record whose proof does not verify', () {
        final json = saved(reference.nextRound());
        ((json['rounds']! as List).first as Map)['serverSeed'] = '';
        expect(() => gameStateFromJson(json), throwsFormatException);
      });

      test('a negative balance or a short server seed', () {
        final json = saved(reference.nextRound());
        json['balance'] = -1;
        expect(() => gameStateFromJson(json), throwsFormatException);
        final json2 = saved(start);
        (json2['fairness']! as Map)['serverSeed'] = '';
        (json2['fairness']! as Map)['commitment'] = FairRng.commitment([]);
        expect(() => gameStateFromJson(json2), throwsFormatException);
      });

      test('a settled save without its settlement', () {
        final json = saved(reference);
        json['lastSettlement'] = null;
        expect(() => gameStateFromJson(json), throwsFormatException);
      });
    });

    test('after nextRound the restored state rebets identically', () {
      final live = reference.nextRound();
      expect(restore(live), live);
      expect(restore(live).rebet(), live.rebet());
    });
  });

  test('50 rounds with random kill points keep balance exact', () {
    final rng = Random(2024);
    final seeds = counterSeeds(5000);
    var s = GameState.initial(seeds);
    var topUps = 0;
    var staked = 0;
    var returned = 0;

    GameState maybeKill(GameState x) => rng.nextBool() ? restore(x) : x;

    for (var round = 0; round < 50; round++) {
      if (s.canTopUp) {
        topUps += GameState.startingBalance - s.balance;
        s = s.topUp();
      }
      final spots = [
        BetSpot.straight(rng.nextInt(37)),
        BetSpot.even(BetKind.red),
        BetSpot.dozen(1 + rng.nextInt(3)),
        BetSpot.column(1 + rng.nextInt(3)),
        BetSpot.split(1, 2),
      ];
      for (var i = 0; i < 1 + rng.nextInt(3); i++) {
        s = s.place(
          spots[rng.nextInt(spots.length)],
          10 * (1 + rng.nextInt(10)),
        );
      }
      s = maybeKill(s);
      s = maybeKill(s.lock());
      final pocket = s.committed!.pocket;
      if (rng.nextBool()) s = s.beginSpin();
      s = maybeKill(s);
      expect(s.committed!.pocket, pocket, reason: 'round $round re-rolled');
      s = s.settle(seeds);
      s = maybeKill(s);

      expect(s.phase, Phase.settled);
      expect(s.rounds.first.nonce, round);
      expect(s.rounds.first.pocket, pocket);
      expect(s.lastSettlement!.pocket, pocket);
      expect(s.rounds.length, min(round + 1, GameState.historyLimit));
      expect(
        FairRng.verify(
          serverSeedHex: s.rounds.first.serverSeedHex,
          commitmentHex: s.rounds.first.commitment,
          clientSeed: s.rounds.first.clientSeed,
          nonce: s.rounds.first.nonce,
          claimedPocket: s.rounds.first.pocket,
        ).ok,
        isTrue,
      );
      staked += s.rounds.first.staked;
      returned += s.rounds.first.returned;
      expect(
        s.balance,
        GameState.startingBalance + topUps - staked + returned,
        reason: 'balance drifted in round $round',
      );
      s = maybeKill(s.nextRound());
    }
    expect(s.fairness.nonce, 50);
  });
}
