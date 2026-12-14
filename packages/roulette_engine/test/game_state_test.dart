import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:roulette_engine/src/bet_spot.dart';
import 'package:roulette_engine/src/call_bets.dart';
import 'package:roulette_engine/src/fair_rng.dart';
import 'package:roulette_engine/src/game_state.dart';
import 'package:roulette_engine/src/game_state_json.dart';
import 'package:roulette_engine/src/settlement.dart';
import 'package:roulette_engine/src/table_bets.dart';
import 'package:test/test.dart';

List<int> seedBytes(int k) => List.generate(32, (i) => (k * 7 + i) % 256);

SeedSource counterSeeds([int start = 0]) {
  var k = start;
  return () => seedBytes(k++);
}

List<int> hexDecode(String hex) => [
  for (var i = 0; i < hex.length; i += 2)
    int.parse(hex.substring(i, i + 2), radix: 16),
];

final red = BetSpot.even(BetKind.red);

const _blacks = {
  2, 4, 6, 8, 10, 11, 13, 15, 17, 20, 22, 24, 26, 28, 29, 31, 33, 35, //
};

int pocketOf(GameState s, [String? clientSeed]) => FairRng.pocket(
  serverSeed: s.fairness.serverSeed,
  clientSeed: clientSeed ?? s.fairness.clientSeed,
  nonce: s.fairness.nonce,
);

/// Sets a client seed so the next spin lands on a pocket accepted by [want].
GameState withPocket(GameState s, bool Function(int) want) {
  for (var i = 0; i < 100000; i++) {
    if (want(pocketOf(s, 'z$i'))) return s.setClientSeed('z$i');
  }
  throw StateError('no client seed found');
}

Matcher wrongPhase = throwsA(
  isA<RoundException>().having((e) => e.error, 'error', RoundError.wrongPhase),
);

Matcher roundError(RoundError e) =>
    throwsA(isA<RoundException>().having((x) => x.error, 'error', e));

GameState roundTrip(GameState s) => gameStateFromJson(
  jsonDecode(jsonEncode(gameStateToJson(s))) as Map<String, Object?>,
);

GameState fresh() => GameState.initial(counterSeeds());

GameState betting100() => fresh().place(red, 100);

void main() {
  group('initial state', () {
    final s = fresh();
    test('starts in betting with 10000 chips and La Partage on', () {
      expect(s.phase, Phase.betting);
      expect(s.balance, 10000);
      expect(GameState.startingBalance, 10000);
      expect(s.laPartage, isTrue);
      expect(s.fairness.nonce, 0);
      expect(s.committed, isNull);
      expect(s.lastSettlement, isNull);
    });
    test('client seed is 8 lowercase hex characters', () {
      expect(s.fairness.clientSeed, matches(RegExp(r'^[0-9a-f]{8}$')));
    });
    test('commitment is SHA-256 of the server seed', () {
      expect(s.fairness.serverSeed, hasLength(32));
      expect(s.fairness.commitment, FairRng.commitment(s.fairness.serverSeed));
    });
    test('table, history, rounds and last bets start empty', () {
      expect(s.table.isEmpty, isTrue);
      expect(s.history, isEmpty);
      expect(s.rounds, isEmpty);
      expect(s.lastBets, isEmpty);
    });
    test('available is balance minus chips on the table', () {
      expect(s.available, 10000);
      final p = s.place(red, 150);
      expect(p.available, 10000 - 150);
      expect(p.balance, 10000);
    });
    test('history limit is 20 and table limits are the standard ones', () {
      expect(GameState.historyLimit, 20);
      expect(GameState.limits, TableLimits.standard);
    });
  });

  group('phase guards', () {
    final betting = betting100();
    final locked = betting.lock();
    final spinning = locked.beginSpin();
    final settled = locked.settle(counterSeeds(500));

    final bettingOnly = <String, GameState Function(GameState)>{
      'place': (s) => s.place(red, 10),
      'placeCallBet': (s) => s.placeCallBet(const CallBet.voisins(), 10),
      'undo': (s) => s.undo(),
      'clear': (s) => s.clear(),
      'rebet': (s) => s.rebet(),
      'doubleBets': (s) => s.doubleBets(),
      'setClientSeed': (s) => s.setClientSeed('abc'),
      'setLaPartage': (s) => s.setLaPartage(false),
      'topUp': (s) => s.topUp(),
      'lock': (s) => s.lock(),
    };
    final others = {'locked': locked, 'spinning': spinning, 'settled': settled};
    for (final m in bettingOnly.entries) {
      for (final p in others.entries) {
        test('no ${m.key} after betting closes (${p.key})', () {
          expect(() => m.value(p.value), wrongPhase);
        });
      }
    }

    test('beginSpin only works from locked', () {
      expect(locked.beginSpin().phase, Phase.spinning);
      expect(() => betting.beginSpin(), wrongPhase);
      expect(() => spinning.beginSpin(), wrongPhase);
      expect(() => settled.beginSpin(), wrongPhase);
    });
    test('settle only works from locked or spinning', () {
      expect(locked.settle(counterSeeds(9)).phase, Phase.settled);
      expect(spinning.settle(counterSeeds(9)).phase, Phase.settled);
      expect(() => betting.settle(counterSeeds(9)), wrongPhase);
    });
    test('a settled round can never be paid twice', () {
      expect(() => settled.settle(counterSeeds(9)), wrongPhase);
    });
    test('nextRound only works from settled', () {
      expect(settled.nextRound().phase, Phase.betting);
      expect(() => betting.nextRound(), wrongPhase);
      expect(() => locked.nextRound(), wrongPhase);
      expect(() => spinning.nextRound(), wrongPhase);
    });
  });

  group('lock', () {
    test('refuses to spin an empty table', () {
      expect(() => fresh().lock(), roundError(RoundError.emptyTable));
    });
    test('debits the stake and clears the table', () {
      final l = betting100().lock();
      expect(l.phase, Phase.locked);
      expect(l.balance, 9900);
      expect(l.table.isEmpty, isTrue);
    });
    test('commits the pocket derived from the seeds before locking', () {
      final b = betting100();
      final l = b.lock();
      final c = l.committed!;
      expect(c.pocket, pocketOf(b));
      expect(c.nonce, b.fairness.nonce);
      expect(c.clientSeed, b.fairness.clientSeed);
      expect(c.serverSeed, b.fairness.serverSeed);
      expect(c.commitment, b.fairness.commitment);
      expect(c.stake, 100);
      expect(c.bets, [Bet(red, 100)]);
    });
  });

  group('settle', () {
    test('pays the returns computed by the settlement rules', () {
      final b = betting100();
      final pocket = pocketOf(b);
      final expected = settle([Bet(red, 100)], pocket, laPartage: true);
      final s = b.lock().settle(counterSeeds(77));
      expect(s.balance, 9900 + expected.totalReturned);
      expect(s.lastSettlement, expected);
    });
    test('reveals a server seed that hashes to the old commitment', () {
      final b = betting100();
      final s = b.lock().settle(counterSeeds(77));
      final rec = s.rounds.first;
      expect(
        sha256.convert(hexDecode(rec.serverSeedHex)).toString(),
        b.fairness.commitment,
      );
      expect(rec.commitment, b.fairness.commitment);
      expect(rec.nonce, 0);
      expect(rec.clientSeed, b.fairness.clientSeed);
      expect(rec.staked, 100);
      expect(rec.returned, s.lastSettlement!.totalReturned);
      expect(
        FairRng.verify(
          serverSeedHex: rec.serverSeedHex,
          commitmentHex: rec.commitment,
          clientSeed: rec.clientSeed,
          nonce: rec.nonce,
          claimedPocket: rec.pocket,
        ).ok,
        isTrue,
      );
    });
    test('rotates the server seed and bumps the nonce', () {
      final b = betting100();
      final s = b.lock().settle(counterSeeds(77));
      expect(s.fairness.serverSeed, isNot(b.fairness.serverSeed));
      expect(s.fairness.commitment, isNot(b.fairness.commitment));
      expect(s.fairness.commitment, FairRng.commitment(s.fairness.serverSeed));
      expect(s.fairness.nonce, 1);
      expect(s.fairness.clientSeed, b.fairness.clientSeed);
    });
    test('history and rounds are newest first, capped at 20', () {
      var s = fresh();
      final seeds = counterSeeds(1000);
      final pockets = <int>[];
      for (var i = 0; i < 25; i++) {
        s = s.place(BetSpot.straight(1), 10).lock().settle(seeds);
        pockets.add(s.lastSettlement!.pocket);
        s = s.nextRound();
      }
      expect(s.history, pockets.reversed.take(20).toList());
      expect(s.rounds, hasLength(20));
      expect(s.rounds.map((r) => r.pocket), pockets.reversed.take(20));
      expect(s.rounds.first.nonce, 24);
      expect(s.fairness.nonce, 25);
    });
  });

  group('La Partage', () {
    test(
      'on by default: 15 on red with zero returns 7 (half, rounded down)',
      () {
        final b = withPocket(fresh(), (p) => p == 0).place(red, 15);
        final l = b.lock();
        expect(l.balance, 9985);
        expect(l.committed!.pocket, 0);
        expect(l.settle(counterSeeds(5)).balance, 9985 + 7);
      },
    );
    test('off: 15 on red with zero returns nothing', () {
      final b = withPocket(
        fresh(),
        (p) => p == 0,
      ).setLaPartage(false).place(red, 15);
      expect(b.laPartage, isFalse);
      expect(b.lock().settle(counterSeeds(5)).balance, 9985);
    });
    test('inside bets are unaffected on zero', () {
      final b = withPocket(
        fresh(),
        (p) => p == 0,
      ).place(BetSpot.straight(0), 10);
      expect(b.lock().settle(counterSeeds(5)).balance, 9990 + 360);
    });
  });

  group('nextRound, rebet and double', () {
    test('nextRound keeps the bets for Rebet and empties the table', () {
      final settled = betting100().lock().settle(counterSeeds(3));
      final n = settled.nextRound();
      expect(n.phase, Phase.betting);
      expect(n.committed, isNull);
      expect(n.table.isEmpty, isTrue);
      expect(n.lastBets, settled.committed!.bets);
      expect(n.balance, settled.balance);
    });
    test('rebet places the previous bets again', () {
      final n = betting100().lock().settle(counterSeeds(3)).nextRound();
      final r = n.rebet();
      expect(r.table.bets, n.lastBets);
      expect(r.table.total, 100);
    });
    test('rebet with nothing to repeat is refused', () {
      expect(() => fresh().rebet(), roundError(RoundError.nothingToRebet));
    });
    test('rebet refused when the balance cannot cover it, state unchanged', () {
      final b = withPocket(
        fresh(),
        _blacks.contains,
      ).place(red, 9990).lock().settle(counterSeeds(3)).nextRound();
      expect(b.balance, 10);
      final before = jsonEncode(gameStateToJson(b));
      expect(() => b.rebet(), roundError(RoundError.insufficientBalance));
      expect(jsonEncode(gameStateToJson(b)), before);
    });
    test('double refused when it cannot be covered, state unchanged', () {
      final b = fresh().place(red, 6000);
      final before = jsonEncode(gameStateToJson(b));
      expect(() => b.doubleBets(), roundError(RoundError.insufficientBalance));
      expect(jsonEncode(gameStateToJson(b)), before);
    });
    test('double on an empty table is refused', () {
      expect(() => fresh().doubleBets(), roundError(RoundError.emptyTable));
    });
    test('Undo after Double removes the whole doubling step', () {
      final b = fresh().place(red, 100).place(BetSpot.straight(5), 50);
      final d = b.doubleBets();
      expect(d.table.total, 300);
      final u = d.undo();
      expect(u.table.stacks, b.table.stacks);
      expect(u.table.total, 150);
    });
    test('clear empties the table', () {
      expect(betting100().clear().table.isEmpty, isTrue);
    });
  });

  group('call bets', () {
    test('Voisins at unit 10 puts 90 on the table', () {
      final s = fresh().placeCallBet(const CallBet.voisins(), 10);
      expect(s.table.total, 90);
      expect(s.available, 9910);
    });
  });

  group('client seed', () {
    test('is trimmed', () {
      expect(fresh().setClientSeed('  abc  ').fairness.clientSeed, 'abc');
    });
    for (final bad in ['', '   ', 'a' * 65, 'a\nb']) {
      test('rejects ${jsonEncode(bad)}', () {
        expect(() => fresh().setClientSeed(bad), throwsArgumentError);
      });
    }
    test('accepts an emoji and a 64 character seed', () {
      expect(fresh().setClientSeed('🎲').fairness.clientSeed, '🎲');
      expect(fresh().setClientSeed('a' * 64).fairness.clientSeed, 'a' * 64);
    });
    test('is only changeable while betting', () {
      expect(() => betting100().lock().setClientSeed('x'), wrongPhase);
    });
    test('changes the committed pocket accordingly', () {
      final b = fresh().place(red, 10).setClientSeed('hello');
      expect(b.lock().committed!.pocket, pocketOf(b, 'hello'));
    });
  });

  group('free top-up', () {
    GameState broke(int bet) => withPocket(
      fresh(),
      _blacks.contains,
    ).place(red, bet).lock().settle(counterSeeds(3)).nextRound();

    test('refused while the balance is at least the minimum chip', () {
      expect(fresh().canTopUp, isFalse);
      expect(() => fresh().topUp(), roundError(RoundError.topUpNotNeeded));
      final ten = broke(9990);
      expect(ten.balance, 10);
      expect(ten.canTopUp, isFalse);
      expect(() => ten.topUp(), roundError(RoundError.topUpNotNeeded));
    });
    test('refills to 10000 when the balance is under 10', () {
      final five = broke(9995);
      expect(five.balance, 5);
      expect(five.canTopUp, isTrue);
      expect(five.topUp().balance, 10000);
      final zero = broke(10000);
      expect(zero.balance, 0);
      expect(zero.topUp().balance, 10000);
      expect(zero.topUp().canTopUp, isFalse);
    });
  });

  group('JSON', () {
    final betting = fresh().place(red, 100).place(BetSpot.straight(7), 20);
    final bettingWithLast = betting100()
        .lock()
        .settle(counterSeeds(3))
        .nextRound()
        .rebet()
        .place(BetSpot.straight(7), 20);
    final locked = betting100().lock();
    final settled = locked.settle(counterSeeds(3));

    test('declares schema version 1', () {
      expect(schemaVersion, 1);
      expect(gameStateToJson(betting)['version'], 1);
    });
    test('betting state round trips with chips on the table', () {
      expect(roundTrip(betting), betting);
      expect(roundTrip(betting).table.stacks, betting.table.stacks);
    });
    test('betting state with last bets round trips', () {
      final r = roundTrip(bettingWithLast);
      expect(r, bettingWithLast);
      expect(r.lastBets, bettingWithLast.lastBets);
      expect(r.table.stacks, bettingWithLast.table.stacks);
    });
    test('locked state round trips', () {
      expect(roundTrip(locked), locked);
    });
    test('spinning is saved as locked and otherwise equal', () {
      final r = roundTrip(locked.beginSpin());
      expect(r.phase, Phase.locked);
      expect(r, locked);
    });
    test('settled state round trips', () {
      expect(roundTrip(settled), settled);
      expect(roundTrip(settled.nextRound()), settled.nextRound());
    });
    test('survives jsonEncode and jsonDecode', () {
      final s = jsonEncode(gameStateToJson(settled));
      expect(gameStateFromJson(jsonDecode(s) as Map<String, Object?>), settled);
    });
    test('an unknown version is a FormatException', () {
      final j = gameStateToJson(betting);
      expect(
        () => gameStateFromJson({...j, 'version': 2}),
        throwsFormatException,
      );
      expect(
        () => gameStateFromJson({...j, 'version': 0}),
        throwsFormatException,
      );
    });
    test('missing fields are a FormatException', () {
      expect(() => gameStateFromJson({'version': 1}), throwsFormatException);
      expect(() => gameStateFromJson({}), throwsFormatException);
    });
    test('every required scalar or map field is validated', () {
      final j = gameStateToJson(settled);
      for (final k in j.keys) {
        if (k == 'version' || j[k] == null || j[k] is List) continue;
        if (k == 'committed' || k == 'lastSettlement') continue;
        final removed = {...j}..remove(k);
        // rulesetId is optional: absent means eu-std-1.
        if (k != 'rulesetId') {
          expect(
            () => gameStateFromJson(removed),
            throwsFormatException,
            reason: 'missing $k',
          );
        }
        expect(
          () => gameStateFromJson({...j, k: 'bogus'}),
          throwsFormatException,
          reason: 'bogus $k',
        );
      }
    });
    test('an unknown bet spot id is a FormatException', () {
      final text = jsonEncode(gameStateToJson(betting));
      expect(text, contains(red.id));
      final bad = text.replaceFirst(red.id, 'nope:1');
      expect(
        () => gameStateFromJson(jsonDecode(bad) as Map<String, Object?>),
        throwsFormatException,
      );
    });
  });
}
