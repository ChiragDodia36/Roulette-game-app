import 'package:roulette_engine/src/wheel.dart';
import 'package:test/test.dart';

// Typed literally from docs/SPEC.md "The wheel" and "Colours".
const _specOrder = <int>[
  0, 32, 15, 19, 4, 21, 2, 25, 17, 34, 6, 27, 13, 36, 11, 30, 8, 23, 10, //
  5, 24, 16, 33, 1, 20, 14, 31, 9, 22, 18, 29, 7, 28, 12, 35, 3, 26,
];
const _specRed = <int>{
  1, 3, 5, 7, 9, 12, 14, 16, 18, 19, 21, 23, 25, 27, 30, 32, 34, 36, //
};

void main() {
  group('European wheel order (SPEC: The wheel)', () {
    test('order equals the SPEC clockwise sequence from zero', () {
      expect(EuropeanWheel.order, _specOrder);
    });

    test('order is a permutation of 0..36 with 37 pockets', () {
      expect(EuropeanWheel.pocketCount, 37);
      expect(EuropeanWheel.order.length, 37);
      expect(EuropeanWheel.order.toSet(), {for (var i = 0; i <= 36; i++) i});
    });

    test('indexOf(order[i]) == i for every position', () {
      for (var i = 0; i < 37; i++) {
        expect(EuropeanWheel.indexOf(EuropeanWheel.order[i]), i);
      }
    });
  });

  group('Colours (SPEC: Colours)', () {
    test('zero is green; exactly 18 red, 18 black, 1 green', () {
      expect(EuropeanWheel.colorOf(0), PocketColor.green);
      final colours = [for (var n = 0; n <= 36; n++) EuropeanWheel.colorOf(n)];
      expect(colours.where((c) => c == PocketColor.red).length, 18);
      expect(colours.where((c) => c == PocketColor.black).length, 18);
      expect(colours.where((c) => c == PocketColor.green).length, 1);
    });

    test('red numbers are exactly the SPEC red list', () {
      final red = {
        for (var n = 1; n <= 36; n++)
          if (EuropeanWheel.colorOf(n) == PocketColor.red) n,
      };
      expect(red, _specRed);
    });

    test(
      'check rule: odd is red in 1-10 and 19-28, black in 11-18 and 29-36',
      () {
        for (var n = 1; n <= 36; n++) {
          final oddRedZone = (n <= 10) || (n >= 19 && n <= 28);
          final expected = (n.isOdd == oddRedZone)
              ? PocketColor.red
              : PocketColor.black;
          expect(EuropeanWheel.colorOf(n), expected, reason: 'number $n');
        }
      },
    );

    test('red and black alternate all the way round the wheel', () {
      final nonZero = EuropeanWheel.order.where((n) => n != 0).toList();
      for (var i = 0; i < nonZero.length - 1; i++) {
        expect(
          EuropeanWheel.colorOf(nonZero[i]),
          isNot(EuropeanWheel.colorOf(nonZero[i + 1])),
          reason: '${nonZero[i]} next to ${nonZero[i + 1]}',
        );
      }
      // Across the wrap past zero: 26 and 32 flank the zero.
      expect(EuropeanWheel.colorOf(26), isNot(EuropeanWheel.colorOf(32)));
    });
  });

  group('Neighbours (centred, wraps)', () {
    test('17 with 2 neighbours is 2, 25, 17, 34, 6', () {
      expect(EuropeanWheel.neighbours(17, 2), [2, 25, 17, 34, 6]);
    });

    test('0 with 2 neighbours wraps: 3, 26, 0, 32, 15', () {
      expect(EuropeanWheel.neighbours(0, 2), [3, 26, 0, 32, 15]);
    });

    test('zero neighbours returns just the number', () {
      for (var n = 0; n <= 36; n++) {
        expect(EuropeanWheel.neighbours(n, 0), [n]);
      }
    });

    test('neighbours(n, k) has 2k+1 pockets in wheel order, centred on n', () {
      for (final n in [0, 17, 26, 5]) {
        final r = EuropeanWheel.neighbours(n, 3);
        expect(r.length, 7);
        expect(r[3], n);
        final start = EuropeanWheel.indexOf(r.first);
        for (var i = 0; i < r.length; i++) {
          expect(r[i], EuropeanWheel.order[(start + i) % 37]);
        }
      }
    });

    test('neighbours count outside 0..18 throws ArgumentError', () {
      expect(() => EuropeanWheel.neighbours(17, -1), throwsArgumentError);
      expect(() => EuropeanWheel.neighbours(17, 19), throwsArgumentError);
    });
  });

  group('Table classification', () {
    test('zero has no dozen, no column, is not even, not low', () {
      expect(EuropeanWheel.dozenOf(0), isNull);
      expect(EuropeanWheel.columnOf(0), isNull);
      expect(EuropeanWheel.isEven(0), isFalse);
      expect(EuropeanWheel.isLow(0), isFalse);
    });

    test('dozens: 1-12, 13-24, 25-36', () {
      expect(EuropeanWheel.dozenOf(1), 1);
      expect(EuropeanWheel.dozenOf(12), 1);
      expect(EuropeanWheel.dozenOf(13), 2);
      expect(EuropeanWheel.dozenOf(24), 2);
      expect(EuropeanWheel.dozenOf(25), 3);
      expect(EuropeanWheel.dozenOf(36), 3);
    });

    test('columns: col1 = 1,4,..34; col2 = 2,5,..35; col3 = 3,6,..36', () {
      expect(EuropeanWheel.columnOf(1), 1);
      expect(EuropeanWheel.columnOf(34), 1);
      expect(EuropeanWheel.columnOf(35), 2);
      expect(EuropeanWheel.columnOf(36), 3);
      for (var n = 1; n <= 36; n++) {
        expect(EuropeanWheel.columnOf(n), ((n - 1) % 3) + 1);
      }
    });

    test('low is 1-18, high is 19-36', () {
      expect(EuropeanWheel.isLow(1), isTrue);
      expect(EuropeanWheel.isLow(18), isTrue);
      expect(EuropeanWheel.isLow(19), isFalse);
      expect(EuropeanWheel.isLow(36), isFalse);
    });

    test('isEven matches parity for 1..36', () {
      for (var n = 1; n <= 36; n++) {
        expect(EuropeanWheel.isEven(n), n.isEven);
      }
    });
  });

  group('Out-of-range numbers throw ArgumentError', () {
    for (final bad in [-1, 37]) {
      test('$bad rejected by every method', () {
        expect(() => EuropeanWheel.colorOf(bad), throwsArgumentError);
        expect(() => EuropeanWheel.indexOf(bad), throwsArgumentError);
        expect(() => EuropeanWheel.neighbours(bad, 2), throwsArgumentError);
        expect(() => EuropeanWheel.dozenOf(bad), throwsArgumentError);
        expect(() => EuropeanWheel.columnOf(bad), throwsArgumentError);
        expect(() => EuropeanWheel.isEven(bad), throwsArgumentError);
        expect(() => EuropeanWheel.isLow(bad), throwsArgumentError);
      });
    }
  });
}
