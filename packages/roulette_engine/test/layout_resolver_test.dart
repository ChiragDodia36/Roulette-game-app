import 'package:roulette_engine/src/bet_spot.dart';
import 'package:roulette_engine/src/layout_resolver.dart';
import 'package:test/test.dart';

void main() {
  group('targeted points resolve to the spot under the finger', () {
    final cases = <String, (double, double, BetSpot)>{
      'cell centre is straight 2': (1.5, 0.5, BetSpot.straight(2)),
      'vertical line between 1 and 2 is split 1/2': (
        1.0,
        0.5,
        BetSpot.split(1, 2),
      ),
      'crossing of 1,2,4,5 is a corner': (1.0, 1.0, BetSpot.corner(1)),
      'rail beside row 0 is street 1-3': (-0.2, 0.5, BetSpot.street(0)),
      'rail at y=1 is six line 1-6': (-0.2, 1.0, BetSpot.sixLine(0)),
      'rail at y=0 is first four': (-0.2, 0.0, BetSpot.firstFour()),
      'zero line at x=1 is trio 0/1/2': (1.0, 0.0, BetSpot.trio012()),
      'zero line at x=2 is trio 0/2/3': (2.0, 0.0, BetSpot.trio023()),
      'zero line over column 1 is split 0/1': (0.5, 0.0, BetSpot.split(0, 1)),
      'zero line over column 3 is split 0/3': (2.5, 0.0, BetSpot.split(0, 3)),
      'zero band is straight 0': (1.5, -0.5, BetSpot.straight(0)),
      'bottom right cell is 36': (2.5, 11.5, BetSpot.straight(36)),
      'bottom left cell is 34': (0.5, 11.5, BetSpot.straight(34)),
      'rail beside last row is street 34-36': (-0.2, 11.5, BetSpot.street(11)),
      'rail at y=11 is six line 31-36': (-0.2, 11.0, BetSpot.sixLine(10)),
      'last row vertical line is split 34/35': (
        1.0,
        11.5,
        BetSpot.split(34, 35),
      ),
      'horizontal line y=11 is split 31/34': (0.5, 11.0, BetSpot.split(31, 34)),
      'mid-table crossing is corner 17/18/20/21': (
        2.0,
        6.0,
        BetSpot.corner(17),
      ),
    };
    cases.forEach((name, c) {
      test(name, () => expect(resolveTap(c.$1, c.$2), c.$3));
    });
  });

  group('points off the table resolve to nothing', () {
    const pts = {
      'left of the rail': (-0.5, 5.0),
      'right of the grid': (3.1, 5.0),
      'above the zero band': (1.0, -1.1),
      'below the last row': (1.0, 12.1),
      'rail beside zero band (not first four)': (-0.2, -0.5),
    };
    pts.forEach((name, p) {
      test(name, () => expect(resolveTap(p.$1, p.$2), isNull));
    });
  });

  test(
    'sweeping the plane yields exactly the 37/60/12/2/22/1/11 inside spots',
    () {
      final seen = <BetSpot>{};
      for (var i = -40; i <= 300; i++) {
        for (var j = -100; j <= 1200; j++) {
          final s = resolveTap(i / 100, j / 100);
          if (s != null) seen.add(s);
        }
      }
      int count(BetKind k) => seen.where((s) => s.kind == k).length;
      expect(count(BetKind.straight), 37);
      expect(count(BetKind.split), 60);
      expect(count(BetKind.street), 12);
      expect(count(BetKind.trio), 2);
      expect(count(BetKind.corner), 22);
      expect(count(BetKind.firstFour), 1);
      expect(count(BetKind.sixLine), 11);
      expect(seen.length, 37 + 60 + 12 + 2 + 22 + 1 + 11);
      final inside = BetSpot.allSpots()
          .where((s) => s.kind.index < BetKind.dozen.index)
          .toSet();
      expect(seen, inside);
    },
  );

  group('tolerance', () {
    test('narrower tolX turns a split touch into a straight', () {
      expect(resolveTap(1.1, 0.5), BetSpot.split(1, 2));
      expect(resolveTap(1.1, 0.5, tolX: 0.05), BetSpot.straight(2));
    });
    for (final bad in [0.0, -0.1, 0.5, 0.7]) {
      test('tolX $bad is rejected', () {
        expect(() => resolveTap(1, 1, tolX: bad), throwsArgumentError);
      });
      test('tolY $bad is rejected', () {
        expect(() => resolveTap(1, 1, tolY: bad), throwsArgumentError);
      });
    }
  });
}
