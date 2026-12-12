import 'package:roulette_engine/src/bet_spot.dart';
import 'package:roulette_engine/src/settlement.dart';
import 'package:test/test.dart';

BetOutcome _one(BetSpot spot, int amount, int pocket, {bool partage = false}) =>
    settle([Bet(spot, amount)], pocket, laPartage: partage).outcomes.single;

void _expectWin(BetSpot spot, int pocket, int ratio) {
  final o = _one(spot, 10, pocket);
  expect(o.won, isTrue);
  expect(o.partage, isFalse);
  expect(o.returned, 10 * (ratio + 1));
  expect(o.net, 10 * ratio);
}

void _expectLoss(BetSpot spot, int pocket) {
  final o = _one(spot, 10, pocket);
  expect(o.won, isFalse);
  expect(o.partage, isFalse);
  expect(o.returned, 0);
  expect(o.net, -10);
}

void main() {
  group('straight', () {
    test('10 on 17 hitting 17 returns 360 (35 to 1 plus stake), net 350', () {
      final o = _one(BetSpot.straight(17), 10, 17);
      expect(o.returned, 360);
      expect(o.net, 350);
      expect(o.won, isTrue);
    });
    test('10 on 17 with pocket 18 returns 0, net -10', () {
      final o = _one(BetSpot.straight(17), 10, 18);
      expect(o.returned, 0);
      expect(o.net, -10);
      expect(o.won, isFalse);
    });
  });

  group(
    'every bet kind pays its ratio on a hit and loses the stake on a miss',
    () {
      final cases = <String, (BetSpot, int, int, int)>{
        // name: (spot, winning pocket, losing pocket, ratio)
        'split 17/20': (BetSpot.split(17, 20), 20, 18, 17),
        'split 0/2': (BetSpot.split(0, 2), 0, 1, 17),
        'street 1-2-3': (BetSpot.street(0), 2, 4, 11),
        'trio 0-2-3': (BetSpot.trio023(), 0, 1, 11),
        'trio 0-1-2': (BetSpot.trio012(), 1, 3, 11),
        'corner 1-2-4-5': (BetSpot.corner(1), 5, 3, 8),
        'first four': (BetSpot.firstFour(), 0, 4, 8),
        'six line 1-6': (BetSpot.sixLine(0), 6, 7, 5),
        'dozen 2': (BetSpot.dozen(2), 13, 12, 2),
        'column 3': (BetSpot.column(3), 36, 35, 2),
        'red': (BetSpot.even(BetKind.red), 1, 2, 1),
        'black': (BetSpot.even(BetKind.black), 2, 1, 1),
        'odd': (BetSpot.even(BetKind.odd), 1, 2, 1),
        'even': (BetSpot.even(BetKind.even), 2, 1, 1),
        'low': (BetSpot.even(BetKind.low), 18, 19, 1),
        'high': (BetSpot.even(BetKind.high), 19, 18, 1),
      };
      for (final e in cases.entries) {
        final (spot, win, lose, ratio) = e.value;
        test('${e.key}: pocket $win wins $ratio to 1', () {
          _expectWin(spot, win, ratio);
        });
        test('${e.key}: pocket $lose loses the stake', () {
          _expectLoss(spot, lose);
        });
      }
    },
  );

  test('split 17/20 hitting 20 returns 18x the stake', () {
    expect(_one(BetSpot.split(17, 20), 10, 20).returned, 180);
  });

  test('zero loses every outside bet when La Partage is off', () {
    final outside = BetSpot.allSpots().where((s) => !s.isInside);
    for (final s in outside) {
      final o = _one(s, 10, 0);
      expect(o.won, isFalse, reason: '$s');
      expect(o.partage, isFalse, reason: '$s');
      expect(o.returned, 0, reason: '$s');
    }
  });

  group('La Partage', () {
    test('even money 15 on zero returns 7 (half, rounded down)', () {
      final o = _one(BetSpot.even(BetKind.red), 15, 0, partage: true);
      expect(o.returned, 7);
      expect(o.partage, isTrue);
      expect(o.won, isFalse);
      expect(o.net, -8);
    });
    test('even money 10 on zero returns 5', () {
      final o = _one(BetSpot.even(BetKind.black), 10, 0, partage: true);
      expect(o.returned, 5);
      expect(o.partage, isTrue);
    });
    test('even money 1 on zero returns 0 (odd stake rounds down)', () {
      expect(_one(BetSpot.even(BetKind.even), 1, 0, partage: true).returned, 0);
    });
    test('every even-money spot is halved on zero', () {
      for (final s in BetSpot.allSpots().where((s) => s.isEvenMoney)) {
        final o = _one(s, 10, 0, partage: true);
        expect(o.returned, 5, reason: '$s');
        expect(o.partage, isTrue, reason: '$s');
        expect(o.won, isFalse, reason: '$s');
      }
    });
    test('off: even money on zero returns 0 and no partage flag', () {
      final o = _one(BetSpot.even(BetKind.red), 10, 0);
      expect(o.returned, 0);
      expect(o.partage, isFalse);
    });
    test('does not affect a straight bet on 0 (still pays 36x)', () {
      final o = _one(BetSpot.straight(0), 10, 0, partage: true);
      expect(o.won, isTrue);
      expect(o.partage, isFalse);
      expect(o.returned, 360);
    });
    test('does not affect dozens: lost fully on zero', () {
      final o = _one(BetSpot.dozen(1), 10, 0, partage: true);
      expect(o.won, isFalse);
      expect(o.partage, isFalse);
      expect(o.returned, 0);
    });
    test('does not affect columns: lost fully on zero', () {
      final o = _one(BetSpot.column(1), 10, 0, partage: true);
      expect(o.won, isFalse);
      expect(o.partage, isFalse);
      expect(o.returned, 0);
    });
    test('does not affect other inside bets on zero', () {
      final o = _one(BetSpot.street(0), 10, 0, partage: true);
      expect(o.returned, 0);
      expect(o.partage, isFalse);
    });
    test('does nothing on non-zero pockets', () {
      for (final p in [1, 2, 18, 19, 36]) {
        for (final s in [
          BetSpot.even(BetKind.red),
          BetSpot.even(BetKind.black),
          BetSpot.even(BetKind.low),
          BetSpot.even(BetKind.high),
        ]) {
          final on = _one(s, 10, p, partage: true);
          final off = _one(s, 10, p);
          expect(on.returned, off.returned, reason: '$s on $p');
          expect(on.won, off.won, reason: '$s on $p');
          expect(on.partage, isFalse, reason: '$s on $p');
        }
      }
    });
  });

  group('settlement totals', () {
    final bets = [
      Bet(BetSpot.straight(17), 10),
      Bet(BetSpot.even(BetKind.red), 20),
      Bet(BetSpot.dozen(3), 5),
      Bet(BetSpot.split(17, 20), 7),
    ];

    test('outcomes are in input order and same length', () {
      final s = settle(bets, 17, laPartage: true);
      expect(s.pocket, 17);
      expect(s.outcomes, hasLength(bets.length));
      for (var i = 0; i < bets.length; i++) {
        expect(s.outcomes[i].bet, bets[i]);
      }
    });

    test('totalStaked, totalReturned and net add up', () {
      // 17 is black: straight wins 360, red loses, dozen 2 loses, split wins 126.
      final s = settle(bets, 17, laPartage: false);
      expect(s.totalStaked, 42);
      expect(s.totalReturned, 360 + 0 + 0 + 126);
      expect(s.net, s.totalReturned - s.totalStaked);
      expect(
        s.totalReturned,
        s.outcomes.fold<int>(0, (a, o) => a + o.returned),
      );
    });

    test('empty bet list settles to zeros', () {
      final s = settle(const [], 5, laPartage: true);
      expect(s.outcomes, isEmpty);
      expect(s.totalStaked, 0);
      expect(s.totalReturned, 0);
      expect(s.net, 0);
    });
  });

  group('exact expected value', () {
    test('every spot, 1 chip, returns exactly 36 over the 37 pockets', () {
      for (final spot in BetSpot.allSpots()) {
        var total = 0;
        for (var p = 0; p <= 36; p++) {
          total += _one(spot, 1, p).returned;
        }
        expect(total, 36, reason: '$spot');
      }
    });

    test('La Partage even money, stake 2, returns exactly 73 of 74 staked', () {
      for (final spot in BetSpot.allSpots().where((s) => s.isEvenMoney)) {
        var total = 0;
        for (var p = 0; p <= 36; p++) {
          total += _one(spot, 2, p, partage: true).returned;
        }
        // 18 wins x 4 + zero returns 1 = 73; edge 1/74 = 1.35%.
        expect(total, 73, reason: '$spot');
      }
    });
  });

  test('pocket -1 throws ArgumentError', () {
    expect(
      () => settle([Bet(BetSpot.straight(1), 1)], -1, laPartage: false),
      throwsArgumentError,
    );
  });

  test('pocket 37 throws ArgumentError', () {
    expect(
      () => settle([Bet(BetSpot.straight(1), 1)], 37, laPartage: false),
      throwsArgumentError,
    );
  });
}
