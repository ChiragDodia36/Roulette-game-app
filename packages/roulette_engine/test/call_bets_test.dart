import 'package:roulette_engine/src/bet_spot.dart';
import 'package:roulette_engine/src/call_bets.dart';
import 'package:roulette_engine/src/wheel.dart';
import 'package:test/test.dart';

/// spot id -> chips, so comparison ignores list order and merged duplicates.
Map<String, int> placements(List<Bet> bets) {
  final m = <String, int>{};
  for (final b in bets) {
    m[b.spot.id] = (m[b.spot.id] ?? 0) + b.amount;
  }
  return m;
}

Map<String, int> spec(Map<BetSpot, int> m) => {
  for (final e in m.entries) e.key.id: e.value,
};

/// Total chips returned (stake included) on [pocket] for [bets].
int returnOn(List<Bet> bets, int pocket) => bets
    .where((b) => b.spot.pockets.contains(pocket))
    .fold(0, (s, b) => s + b.amount * (b.spot.payoutRatio + 1));

final _all = <String, CallBet>{
  'voisins': const CallBet.voisins(),
  'tiers': const CallBet.tiers(),
  'orphelins': const CallBet.orphelins(),
  'jeuZero': const CallBet.jeuZero(),
  'neighbours(17,2)': const CallBet.neighbours(17),
  'neighbours(0,1)': const CallBet.neighbours(0, count: 1),
  'neighbours(5,0)': const CallBet.neighbours(5, count: 0),
  'neighbours(36,5)': const CallBet.neighbours(36, count: 5),
};

const _voisinsNums = [
  22, 18, 29, 7, 28, 12, 35, 3, 26, 0, 32, 15, 19, 4, 21, 2, 25, //
];
const _tiersNums = [27, 13, 36, 11, 30, 8, 23, 10, 5, 24, 16, 33];
const _orphNums = [1, 20, 14, 31, 9, 17, 34, 6];
const _jeuNums = [12, 35, 3, 26, 0, 32, 15];

void main() {
  group('call bet placements match the SPEC table chip for chip', () {
    test(
      'Voisins: 2 on trio 0/2/3, 1 each on five splits, 2 on corner 25/26/28/29',
      () {
        expect(
          placements(const CallBet.voisins().expand(1)),
          spec({
            BetSpot.trio023(): 2,
            BetSpot.split(4, 7): 1,
            BetSpot.split(12, 15): 1,
            BetSpot.split(18, 21): 1,
            BetSpot.split(19, 22): 1,
            BetSpot.split(32, 35): 1,
            BetSpot.corner(25): 2,
          }),
        );
      },
    );

    test('Voisins corner is 25/26/28/29, not 2/26/28/29', () {
      final corner = const CallBet.voisins()
          .expand(1)
          .where((b) => b.spot.kind == BetKind.corner)
          .single;
      expect(corner.spot.pockets, [25, 26, 28, 29]);
      expect(corner.amount, 2);
    });

    test(
      'Tiers: 1 chip on each of splits 5/8 10/11 13/16 23/24 27/30 33/36',
      () {
        expect(
          placements(const CallBet.tiers().expand(1)),
          spec({
            BetSpot.split(5, 8): 1,
            BetSpot.split(10, 11): 1,
            BetSpot.split(13, 16): 1,
            BetSpot.split(23, 24): 1,
            BetSpot.split(27, 30): 1,
            BetSpot.split(33, 36): 1,
          }),
        );
      },
    );

    test('Orphelins: straight 1 plus splits 6/9 14/17 17/20 31/34', () {
      expect(
        placements(const CallBet.orphelins().expand(1)),
        spec({
          BetSpot.straight(1): 1,
          BetSpot.split(6, 9): 1,
          BetSpot.split(14, 17): 1,
          BetSpot.split(17, 20): 1,
          BetSpot.split(31, 34): 1,
        }),
      );
    });

    test('Jeu Zero: splits 0/3 12/15 32/35 plus straight 26', () {
      expect(
        placements(const CallBet.jeuZero().expand(1)),
        spec({
          BetSpot.split(0, 3): 1,
          BetSpot.split(12, 15): 1,
          BetSpot.split(32, 35): 1,
          BetSpot.straight(26): 1,
        }),
      );
    });

    test('Neighbours: one straight chip on each of the 2n+1 pockets', () {
      expect(
        placements(const CallBet.neighbours(17).expand(1)),
        spec({
          for (final n in [2, 25, 17, 34, 6]) BetSpot.straight(n): 1,
        }),
      );
    });

    test('expand(unit) scales every placement by the chip value', () {
      final one = placements(const CallBet.voisins().expand(1));
      final ten = placements(const CallBet.voisins().expand(10));
      expect(ten, {for (final e in one.entries) e.key: e.value * 10});
    });
  });

  group('chip counts and cost', () {
    test('chipCount is 9 Voisins, 6 Tiers, 5 Orphelins, 4 Jeu Zero', () {
      expect(const CallBet.voisins().chipCount, 9);
      expect(const CallBet.tiers().chipCount, 6);
      expect(const CallBet.orphelins().chipCount, 5);
      expect(const CallBet.jeuZero().chipCount, 4);
    });

    test('neighbours chipCount is 2n+1 for n = 0..5', () {
      for (var n = 0; n <= 5; n++) {
        expect(CallBet.neighbours(17, count: n).chipCount, 2 * n + 1);
      }
    });

    test('cost is chipCount times unit: Voisins at 10 costs 90', () {
      final total = const CallBet.voisins()
          .expand(10)
          .fold(0, (s, b) => s + b.amount);
      expect(total, 90);
    });

    test(
      'sum of expand(unit) amounts equals chipCount * unit for every call bet',
      () {
        for (final e in _all.entries) {
          for (final unit in [1, 10, 25]) {
            final sum = e.value.expand(unit).fold(0, (s, b) => s + b.amount);
            expect(sum, e.value.chipCount * unit, reason: '${e.key} @ $unit');
          }
        }
      },
    );
  });

  group('covered numbers', () {
    test('Voisins covers the 17 numbers 22..25 round through 0', () {
      expect(const CallBet.voisins().numbers.toSet(), _voisinsNums.toSet());
      expect(const CallBet.voisins().numbers, hasLength(17));
    });

    test('Tiers covers the 12 numbers 27..33', () {
      expect(const CallBet.tiers().numbers.toSet(), _tiersNums.toSet());
      expect(const CallBet.tiers().numbers, hasLength(12));
    });

    test('Orphelins covers 8 numbers, not 13', () {
      expect(const CallBet.orphelins().numbers.toSet(), _orphNums.toSet());
      expect(const CallBet.orphelins().numbers, hasLength(8));
    });

    test('Jeu Zero covers the 7 numbers 12..15 through 0', () {
      expect(const CallBet.jeuZero().numbers.toSet(), _jeuNums.toSet());
      expect(const CallBet.jeuZero().numbers, hasLength(7));
    });

    test('numbers are listed in wheel order', () {
      int idx(int n) => EuropeanWheel.indexOf(n);
      for (final e in _all.entries) {
        final n = e.value.numbers;
        // Wheel order up to one rotation (a slice may wrap past pocket 0).
        var drops = 0;
        for (var i = 1; i < n.length; i++) {
          if (idx(n[i]) < idx(n[i - 1])) drops++;
        }
        expect(drops, lessThanOrEqualTo(1), reason: e.key);
      }
    });

    test('Voisins, Tiers and Orphelins partition 0..36 with no overlap', () {
      final all = [
        ...const CallBet.voisins().numbers,
        ...const CallBet.tiers().numbers,
        ...const CallBet.orphelins().numbers,
      ];
      expect(all, hasLength(37));
      expect(all.toSet(), {for (var i = 0; i <= 36; i++) i});
    });

    test('Jeu Zero sits inside Voisins', () {
      expect(
        const CallBet.voisins().numbers.toSet().containsAll(
          const CallBet.jeuZero().numbers,
        ),
        isTrue,
      );
    });

    test('pockets covered by expand() equal numbers for every call bet', () {
      for (final e in _all.entries) {
        final covered = {for (final b in e.value.expand(1)) ...b.spot.pockets};
        expect(covered, e.value.numbers.toSet(), reason: e.key);
      }
    });
  });

  group('uneven returns are settled per sub-bet', () {
    test(
      'Voisins returns 24 on 0/2/3 (trio x2), 18 on every other covered number',
      () {
        final bets = const CallBet.voisins().expand(1);
        for (final n in [0, 2, 3]) {
          expect(returnOn(bets, n), 24, reason: '$n');
        }
        for (final n in _voisinsNums.where((n) => ![0, 2, 3].contains(n))) {
          expect(returnOn(bets, n), 18, reason: '$n');
        }
        for (final n in _tiersNums + const [1, 17]) {
          expect(returnOn(bets, n), 0, reason: '$n');
        }
      },
    );

    test('Voisins corner numbers 25/26/28/29 return 2 chips x 9 = 18 each', () {
      final bets = const CallBet.voisins().expand(1);
      for (final n in [25, 26, 28, 29]) {
        expect(returnOn(bets, n), 18, reason: '$n');
      }
    });

    test(
      'Orphelins returns 36 on 17 (two splits) and on straight 1, 18 on the rest',
      () {
        final bets = const CallBet.orphelins().expand(1);
        expect(returnOn(bets, 17), 36);
        expect(returnOn(bets, 1), 36);
        for (final n in [6, 9, 14, 20, 31, 34]) {
          expect(returnOn(bets, n), 18, reason: '$n');
        }
      },
    );

    test(
      'Orphelins 17 is the only split-covered number that returns more than a split',
      () {
        final bets = const CallBet.orphelins().expand(1);
        final inTwo = bets.where((b) => b.spot.pockets.contains(17)).length;
        expect(inTwo, 2);
      },
    );

    test('Jeu Zero returns 36 on 26 and 18 on each split number', () {
      final bets = const CallBet.jeuZero().expand(1);
      expect(returnOn(bets, 26), 36);
      for (final n in [0, 3, 12, 15, 32, 35]) {
        expect(returnOn(bets, n), 18, reason: '$n');
      }
    });
  });

  group('house edge: call bets keep 2.70%', () {
    test(
      'total return over all 37 pockets is 36 x chipCount (EV = 36/37 per chip)',
      () {
        for (final e in _all.entries) {
          for (final unit in [1, 10]) {
            final bets = e.value.expand(unit);
            final total = [
              for (var p = 0; p <= 36; p++) returnOn(bets, p),
            ].fold(0, (a, b) => a + b);
            expect(
              total,
              36 * e.value.chipCount * unit,
              reason: '${e.key} @ $unit',
            );
          }
        }
      },
    );
  });

  group('neighbours', () {
    test('17 with 2 neighbours is 2, 25, 17, 34, 6', () {
      expect(const CallBet.neighbours(17, count: 2).numbers, [
        2,
        25,
        17,
        34,
        6,
      ]);
    });

    test('0 with 1 neighbour wraps the wheel: 26, 0, 32', () {
      expect(const CallBet.neighbours(0, count: 1).numbers, [26, 0, 32]);
    });

    test('count 0 is just the centre', () {
      expect(const CallBet.neighbours(5, count: 0).numbers, [5]);
    });

    test('default count is 2', () {
      expect(const CallBet.neighbours(17).count, 2);
      expect(
        const CallBet.neighbours(17),
        const CallBet.neighbours(17, count: 2),
      );
    });

    test('centre 37 is rejected when used', () {
      expect(() => const CallBet.neighbours(37).numbers, throwsArgumentError);
      expect(() => const CallBet.neighbours(37).expand(1), throwsArgumentError);
    });

    test('negative centre is rejected when used', () {
      expect(() => const CallBet.neighbours(-1).expand(1), throwsArgumentError);
    });

    test('count 19 is rejected when used (37 pockets hold at most 2*18+1)', () {
      expect(
        () => const CallBet.neighbours(17, count: 19).numbers,
        throwsArgumentError,
      );
      expect(
        () => const CallBet.neighbours(17, count: 19).expand(1),
        throwsArgumentError,
      );
    });

    test('negative count is rejected when used', () {
      expect(
        () => const CallBet.neighbours(17, count: -1).expand(1),
        throwsArgumentError,
      );
    });
  });

  group('expand argument and equality rules', () {
    test('expand rejects a unit of 0 or less', () {
      for (final c in _all.values) {
        expect(() => c.expand(0), throwsArgumentError);
        expect(() => c.expand(-5), throwsArgumentError);
      }
    });

    test(
      'neighbours(17) equals neighbours(17, count: 2) and hashes the same',
      () {
        expect(
          const CallBet.neighbours(17) ==
              const CallBet.neighbours(17, count: 2),
          isTrue,
        );
        expect(
          const CallBet.neighbours(17).hashCode,
          const CallBet.neighbours(17, count: 2).hashCode,
        );
      },
    );

    test('different kinds, centres or counts are not equal', () {
      expect(const CallBet.voisins() == const CallBet.tiers(), isFalse);
      expect(
        const CallBet.neighbours(17) == const CallBet.neighbours(18),
        isFalse,
      );
      expect(
        const CallBet.neighbours(17) == const CallBet.neighbours(17, count: 3),
        isFalse,
      );
      expect(const CallBet.voisins() == const CallBet.voisins(), isTrue);
    });

    test('kind is reported for each constructor', () {
      expect(const CallBet.voisins().kind, CallBetKind.voisins);
      expect(const CallBet.tiers().kind, CallBetKind.tiers);
      expect(const CallBet.orphelins().kind, CallBetKind.orphelins);
      expect(const CallBet.jeuZero().kind, CallBetKind.jeuZero);
      expect(const CallBet.neighbours(3).kind, CallBetKind.neighbours);
    });
  });
}
