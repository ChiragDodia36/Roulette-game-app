import 'package:roulette_engine/src/bet_spot.dart';
import 'package:test/test.dart';

const _reds = [
  1, 3, 5, 7, 9, 12, 14, 16, 18, 19, 21, 23, 25, 27, 30, 32, 34, 36, //
];

const _evenMoney = [
  BetKind.red,
  BetKind.black,
  BetKind.odd,
  BetKind.even,
  BetKind.low,
  BetKind.high,
];

List<int> _range(int from, int to) => [for (var i = from; i <= to; i++) i];

void main() {
  final all = BetSpot.allSpots();
  Iterable<BetSpot> ofKind(BetKind k) => all.where((s) => s.kind == k);

  group('position counts (SPEC: Table layout and every bet)', () {
    final expected = <BetKind, int>{
      BetKind.straight: 37,
      BetKind.split: 60,
      BetKind.street: 12,
      BetKind.trio: 2,
      BetKind.corner: 22,
      BetKind.firstFour: 1,
      BetKind.sixLine: 11,
      BetKind.dozen: 3,
      BetKind.column: 3,
      for (final k in _evenMoney) k: 1,
    };
    expected.forEach((kind, n) {
      test('${kind.name} has $n positions', () {
        expect(ofKind(kind).length, n);
      });
    });
    test('157 spots in total', () => expect(all.length, 157));
    test('spot ids are unique', () {
      expect(all.map((s) => s.id).toSet().length, all.length);
    });
  });

  group('payout ratios', () {
    final ratios = <BetKind, int>{
      BetKind.straight: 35,
      BetKind.split: 17,
      BetKind.street: 11,
      BetKind.trio: 11,
      BetKind.corner: 8,
      BetKind.firstFour: 8,
      BetKind.sixLine: 5,
      BetKind.dozen: 2,
      BetKind.column: 2,
      for (final k in _evenMoney) k: 1,
    };
    ratios.forEach((kind, ratio) {
      test('${kind.name} pays $ratio to 1', () {
        for (final s in ofKind(kind)) {
          expect(s.payoutRatio, ratio, reason: s.id);
        }
      });
    });
  });

  group('house edge is exactly 1/37 for every bet', () {
    test('(payoutRatio+1) * covered pockets == 36 for every spot', () {
      for (final s in all) {
        expect((s.payoutRatio + 1) * s.pockets.length, 36, reason: s.id);
      }
    });

    test('exact EV of a 1-chip stake over 37 pockets is 36/37', () {
      // Sum of returns across all 37 equally likely pockets, as an integer
      // numerator over 37. EV = 36/37 => edge = 1/37 = 2.7027%.
      for (final s in all) {
        var totalReturn = 0;
        for (var p = 0; p <= 36; p++) {
          if (s.pockets.contains(p)) totalReturn += s.payoutRatio + 1;
        }
        expect(totalReturn, 36, reason: s.id);
      }
    });
  });

  group('covered pockets', () {
    test('every spot lists sorted, distinct pockets within 0..36', () {
      for (final s in all) {
        final p = s.pockets;
        expect(p, orderedEquals([...p]..sort()), reason: s.id);
        expect(p.toSet().length, p.length, reason: s.id);
        expect(p.every((n) => n >= 0 && n <= 36), isTrue, reason: s.id);
      }
    });

    test('pockets list is unmodifiable', () {
      final s = BetSpot.straight(5);
      expect(() => s.pockets.add(6), throwsUnsupportedError);
      expect(() => s.pockets[0] = 9, throwsUnsupportedError);
      expect(() => s.pockets.clear(), throwsUnsupportedError);
    });

    test('straight covers one number', () {
      expect(BetSpot.straight(0).pockets, [0]);
      expect(BetSpot.straight(36).pockets, [36]);
    });

    test('street rows cover three consecutive numbers', () {
      expect(BetSpot.street(0).pockets, [1, 2, 3]);
      expect(BetSpot.street(11).pockets, [34, 35, 36]);
    });

    test('corner covers n, n+1, n+3, n+4', () {
      expect(BetSpot.corner(1).pockets, [1, 2, 4, 5]);
      expect(BetSpot.corner(32).pockets, [32, 33, 35, 36]);
    });

    test('six line covers two adjacent streets', () {
      expect(BetSpot.sixLine(0).pockets, _range(1, 6));
      expect(BetSpot.sixLine(10).pockets, _range(31, 36));
    });

    test('trios 0-1-2 and 0-2-3', () {
      expect(BetSpot.trio012().pockets, [0, 1, 2]);
      expect(BetSpot.trio023().pockets, [0, 2, 3]);
    });

    test('first four covers 0,1,2,3', () {
      expect(BetSpot.firstFour().pockets, [0, 1, 2, 3]);
    });

    test('dozens split 1-36 in thirds', () {
      expect(BetSpot.dozen(1).pockets, _range(1, 12));
      expect(BetSpot.dozen(2).pockets, _range(13, 24));
      expect(BetSpot.dozen(3).pockets, _range(25, 36));
    });

    test('columns step by three; column 1 is 1,4..34', () {
      expect(BetSpot.column(1).pockets, [for (var n = 1; n <= 34; n += 3) n]);
      expect(BetSpot.column(2).pockets, [for (var n = 2; n <= 35; n += 3) n]);
      expect(BetSpot.column(3).pockets, [for (var n = 3; n <= 36; n += 3) n]);
    });

    test('red covers the SPEC red list', () {
      expect(BetSpot.even(BetKind.red).pockets, _reds);
    });

    test('black covers the other 18 non-zero numbers', () {
      final black = _range(1, 36).where((n) => !_reds.contains(n)).toList();
      expect(BetSpot.even(BetKind.black).pockets, black);
    });

    test('odd and even exclude zero', () {
      expect(BetSpot.even(BetKind.odd).pockets, [
        for (var n = 1; n <= 35; n += 2) n,
      ]);
      expect(BetSpot.even(BetKind.even).pockets, [
        for (var n = 2; n <= 36; n += 2) n,
      ]);
    });

    test('low is 1-18 and high is 19-36', () {
      expect(BetSpot.even(BetKind.low).pockets, _range(1, 18));
      expect(BetSpot.even(BetKind.high).pockets, _range(19, 36));
    });

    test('no outside bet covers zero', () {
      for (final s in all.where((s) => !s.isInside)) {
        expect(s.pockets, isNot(contains(0)), reason: s.id);
      }
    });
  });

  group('splits', () {
    test('three splits touch zero (0-1, 0-2, 0-3)', () {
      final withZero = ofKind(
        BetKind.split,
      ).where((s) => s.pockets.contains(0));
      expect(withZero.length, 3);
      expect(withZero.map((s) => s.pockets[1]).toList()..sort(), [1, 2, 3]);
    });

    test('argument order does not matter', () {
      expect(BetSpot.split(17, 20), BetSpot.split(20, 17));
      expect(BetSpot.split(17, 20).pockets, [17, 20]);
      expect(BetSpot.split(17, 20).id, 'split:17-20');
    });

    test('horizontal neighbours in the same row are a split', () {
      expect(BetSpot.split(1, 2).pockets, [1, 2]);
      expect(BetSpot.split(35, 36).pockets, [35, 36]);
    });

    test('numbers in different rows that differ by 1 are not a split', () {
      expect(() => BetSpot.split(3, 4), throwsArgumentError);
      expect(() => BetSpot.split(33, 34), throwsArgumentError);
    });

    test('non-adjacent numbers are not a split', () {
      expect(() => BetSpot.split(1, 5), throwsArgumentError);
      expect(() => BetSpot.split(1, 1), throwsArgumentError);
      expect(() => BetSpot.split(0, 4), throwsArgumentError);
      expect(() => BetSpot.split(36, 39), throwsArgumentError);
      expect(() => BetSpot.split(-1, 2), throwsArgumentError);
    });
  });

  group('invalid arguments throw ArgumentError', () {
    final bad = <String, void Function()>{
      'corner(3)': () => BetSpot.corner(3),
      'corner(33)': () => BetSpot.corner(33),
      'corner(0)': () => BetSpot.corner(0),
      'corner(35)': () => BetSpot.corner(35),
      'street(12)': () => BetSpot.street(12),
      'street(-1)': () => BetSpot.street(-1),
      'sixLine(11)': () => BetSpot.sixLine(11),
      'sixLine(-1)': () => BetSpot.sixLine(-1),
      'dozen(0)': () => BetSpot.dozen(0),
      'dozen(4)': () => BetSpot.dozen(4),
      'column(0)': () => BetSpot.column(0),
      'column(4)': () => BetSpot.column(4),
      'straight(37)': () => BetSpot.straight(37),
      'straight(-1)': () => BetSpot.straight(-1),
      'even(straight)': () => BetSpot.even(BetKind.straight),
      'even(dozen)': () => BetSpot.even(BetKind.dozen),
    };
    bad.forEach((name, f) {
      test(name, () => expect(f, throwsArgumentError));
    });
  });

  group('Bet', () {
    final spot = BetSpot.straight(7);
    test('amount must be positive', () {
      expect(() => Bet(spot, 0), throwsArgumentError);
      expect(() => Bet(spot, -5), throwsArgumentError);
      expect(Bet(spot, 1).amount, 1);
    });
    test('has value equality', () {
      expect(Bet(spot, 5), Bet(BetSpot.straight(7), 5));
      expect(Bet(spot, 5).hashCode, Bet(BetSpot.straight(7), 5).hashCode);
      expect(Bet(spot, 5), isNot(Bet(spot, 6)));
      expect(Bet(spot, 5), isNot(Bet(BetSpot.straight(8), 5)));
    });
  });

  group('kind flags', () {
    test('straight..sixLine are inside bets, the rest are outside', () {
      const inside = {
        BetKind.straight,
        BetKind.split,
        BetKind.street,
        BetKind.trio,
        BetKind.corner,
        BetKind.firstFour,
        BetKind.sixLine,
      };
      for (final s in all) {
        expect(s.isInside, inside.contains(s.kind), reason: s.id);
      }
    });
    test('only red/black/odd/even/low/high are even money', () {
      for (final s in all) {
        expect(s.isEvenMoney, _evenMoney.contains(s.kind), reason: s.id);
      }
    });
  });

  group('ids and equality', () {
    test('id format', () {
      expect(BetSpot.straight(0).id, 'straight:0');
      expect(BetSpot.split(20, 17).id, 'split:17-20');
      expect(BetSpot.corner(1).id, 'corner:1-2-4-5');
    });

    test('fromId round-trips every spot', () {
      for (final s in all) {
        expect(BetSpot.fromId(s.id), s, reason: s.id);
      }
    });

    test('fromId rejects malformed or impossible ids with FormatException', () {
      for (final id in [
        'nope',
        'split:3-4',
        'straight:99',
        '',
        'corner:1-2-4',
      ]) {
        expect(() => BetSpot.fromId(id), throwsFormatException, reason: id);
      }
    });

    test('equal spots built separately are equal with the same hashCode', () {
      expect(BetSpot.corner(5), BetSpot.corner(5));
      expect(BetSpot.corner(5).hashCode, BetSpot.corner(5).hashCode);
      expect(BetSpot.even(BetKind.red), BetSpot.even(BetKind.red));
      expect(
        BetSpot.even(BetKind.red).hashCode,
        BetSpot.even(BetKind.red).hashCode,
      );
      expect(BetSpot.corner(5), isNot(BetSpot.corner(7)));
      expect(BetSpot.trio012(), isNot(BetSpot.trio023()));
    });
  });
}
