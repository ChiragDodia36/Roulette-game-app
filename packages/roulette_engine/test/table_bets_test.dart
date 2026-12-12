import 'package:roulette_engine/src/bet_spot.dart';
import 'package:roulette_engine/src/table_bets.dart';
import 'package:test/test.dart';

const _rich = 1000000;

Bet _straight(int n, int amount) => Bet(BetSpot.straight(n), amount);
Bet _red(int amount) => Bet(BetSpot.even(BetKind.red), amount);

Matcher _refused(RoundError error, {int? limit, int? remaining}) => throwsA(
  isA<RoundException>()
      .having((e) => e.error, 'error', error)
      .having((e) => e.limit, 'limit', limit)
      .having((e) => e.remaining, 'remaining', remaining),
);

TableBets _place(TableBets t, Bet b, {int available = _rich}) =>
    t.place(b, available: available);

void main() {
  group('Stacks on one spot merge into one bet', () {
    test('10 then 50 on straight 17 is one stack of 60', () {
      var t = _place(TableBets.empty, _straight(17, 10));
      t = _place(t, _straight(17, 50));
      expect(t.stacks, {BetSpot.straight(17): 60});
      expect(t.bets, hasLength(1));
      expect(t.bets.single, _straight(17, 60));
      expect(t.total, 60);
    });

    test('bets keep the order of first placement', () {
      var t = _place(TableBets.empty, _straight(5, 10));
      t = _place(t, _red(20));
      t = _place(t, _straight(5, 10));
      t = _place(t, _straight(9, 10));
      expect(t.bets, [_straight(5, 20), _red(20), _straight(9, 10)]);
      expect(t.total, 50);
    });
  });

  group('Empty table and state accessors', () {
    test('empty table has no chips, total 0 and nothing to undo', () {
      expect(TableBets.empty.isEmpty, isTrue);
      expect(TableBets.empty.total, 0);
      expect(TableBets.empty.canUndo, isFalse);
      expect(TableBets.empty.bets, isEmpty);
      expect(TableBets.empty.stacks, isEmpty);
    });

    test('a placed bet makes the table non-empty and undoable', () {
      final t = _place(TableBets.empty, _straight(1, 10));
      expect(t.isEmpty, isFalse);
      expect(t.canUndo, isTrue);
      expect(t.total, 10);
    });
  });

  group('Minimum chip', () {
    test('a bet of 5 is below the 10 minimum', () {
      expect(
        () => _place(TableBets.empty, _straight(17, 5)),
        _refused(RoundError.belowMinimum, limit: 10),
      );
    });

    test('a bet of exactly 10 is accepted', () {
      expect(_place(TableBets.empty, _straight(17, 10)).total, 10);
    });

    test('below minimum is checked before insufficient balance', () {
      expect(
        () => TableBets.empty.place(_straight(17, 5), available: 0),
        _refused(RoundError.belowMinimum, limit: 10),
      );
    });
  });

  group('Balance check', () {
    test('a bet above the available chips is refused', () {
      expect(
        () => TableBets.empty.place(_straight(17, 100), available: 90),
        _refused(RoundError.insufficientBalance, limit: 90, remaining: 90),
      );
    });

    test('a bet equal to the available chips is accepted', () {
      final t = TableBets.empty.place(_straight(17, 90), available: 90);
      expect(t.total, 90);
    });

    test('available means chips not yet on the table', () {
      final t = TableBets.empty.place(_straight(1, 50), available: 100);
      // 50 left after the first step, so 60 more cannot be covered.
      expect(
        () => t.place(_straight(2, 60), available: 50),
        _refused(RoundError.insufficientBalance, limit: 50, remaining: 50),
      );
    });

    test('a refused bet leaves the table unchanged', () {
      final t = TableBets.empty.place(_straight(1, 50), available: 100);
      expect(
        () => t.place(_straight(1, 500), available: 50),
        throwsA(isA<RoundException>()),
      );
      expect(t.stacks, {BetSpot.straight(1): 50});
      expect(t.total, 50);
    });
  });

  group('Per-spot limits', () {
    test('4,990 on straight 17 then 20 more: limit 5,000, 10 remaining', () {
      final t = _place(TableBets.empty, _straight(17, 4990));
      expect(
        () => _place(t, _straight(17, 20)),
        _refused(RoundError.spotLimit, limit: 5000, remaining: 10),
      );
    });

    test('exactly 5,000 on an inside spot is allowed', () {
      expect(_place(TableBets.empty, _straight(17, 5000)).total, 5000);
    });

    test('a single inside bet of 5,010 is refused with 5,000 remaining', () {
      expect(
        () => _place(TableBets.empty, _straight(17, 5010)),
        _refused(RoundError.spotLimit, limit: 5000, remaining: 5000),
      );
    });

    test('inside limit applies to splits, corners and streets too', () {
      for (final spot in [
        BetSpot.split(1, 2),
        BetSpot.street(1),
        BetSpot.corner(1),
        BetSpot.sixLine(1),
      ]) {
        expect(
          () => _place(TableBets.empty, Bet(spot, 5010)),
          _refused(RoundError.spotLimit, limit: 5000, remaining: 5000),
          reason: '$spot',
        );
      }
    });

    test('an outside spot allows up to 10,000', () {
      expect(_place(TableBets.empty, _red(10000)).total, 10000);
    });

    test('an outside spot refuses 10,010 and names the 10,000 limit', () {
      expect(
        () => _place(TableBets.empty, _red(10010)),
        _refused(RoundError.spotLimit, limit: 10000, remaining: 10000),
      );
    });

    test('dozens and columns use the outside limit', () {
      for (final spot in [BetSpot.dozen(1), BetSpot.column(1)]) {
        expect(_place(TableBets.empty, Bet(spot, 10000)).total, 10000);
        expect(
          () => _place(TableBets.empty, Bet(spot, 10010)),
          _refused(RoundError.spotLimit, limit: 10000, remaining: 10000),
          reason: '$spot',
        );
      }
    });

    test('outside remaining is limit minus the existing stack', () {
      final t = _place(TableBets.empty, _red(9000));
      expect(
        () => _place(t, _red(2000)),
        _refused(RoundError.spotLimit, limit: 10000, remaining: 1000),
      );
    });

    test('spot limit is checked before the balance check', () {
      expect(
        () => TableBets.empty.place(_straight(17, 5010), available: 5010),
        _refused(RoundError.spotLimit, limit: 5000, remaining: 5000),
      );
    });

    test('maxFor gives inside 5,000 and outside 10,000', () {
      expect(TableLimits.standard.maxFor(BetSpot.straight(3)), 5000);
      expect(TableLimits.standard.maxFor(BetSpot.even(BetKind.odd)), 10000);
      expect(TableLimits.standard.maxFor(BetSpot.dozen(2)), 10000);
    });
  });

  group('Table limit of 50,000', () {
    TableBets tenFullStraights() {
      var t = TableBets.empty;
      for (var n = 1; n <= 10; n++) {
        t = _place(t, _straight(n, 5000));
      }
      return t;
    }

    test('ten full inside spots reach exactly 50,000', () {
      expect(tenFullStraights().total, 50000);
    });

    test('one more chip batch past 50,000 is refused with 0 remaining', () {
      expect(
        () => _place(tenFullStraights(), _straight(11, 10)),
        _refused(RoundError.tableLimit, limit: 50000, remaining: 0),
      );
    });

    test('remaining is 50,000 minus the table before the step', () {
      var t = TableBets.empty;
      for (var n = 1; n <= 9; n++) {
        t = _place(t, _straight(n, 5000));
      }
      t = _place(t, _red(4990));
      expect(t.total, 49990);
      expect(
        () => _place(t, _straight(20, 20)),
        _refused(RoundError.tableLimit, limit: 50000, remaining: 10),
      );
    });

    test('table limit is checked after the spot limit', () {
      final t = tenFullStraights();
      expect(
        () => _place(t, _straight(1, 10)),
        _refused(RoundError.spotLimit, limit: 5000, remaining: 0),
      );
    });
  });

  group('placeAll is one atomic undo step', () {
    test('placing several bets is undone together', () {
      final base = _place(TableBets.empty, _straight(1, 10));
      final t = base.placeAll([
        _straight(2, 10),
        _red(50),
        _straight(1, 10),
      ], available: _rich);
      expect(t.total, 80);
      expect(t.stacks[BetSpot.straight(1)], 20);
      expect(t.undo().stacks, base.stacks);
      expect(t.undo().total, 10);
    });

    test('a failing bet in the list leaves the table untouched', () {
      final base = _place(TableBets.empty, _straight(1, 10));
      expect(
        () => base.placeAll([
          _straight(2, 10),
          _straight(3, 4),
        ], available: _rich),
        _refused(RoundError.belowMinimum, limit: 10),
      );
      expect(base.stacks, {BetSpot.straight(1): 10});
    });

    test('the whole list is refused when the combined total is too big', () {
      expect(
        () => TableBets.empty.placeAll([
          _straight(1, 50),
          _straight(2, 50),
        ], available: 90),
        _refused(RoundError.insufficientBalance, limit: 90, remaining: 90),
      );
    });

    test(
      'merged amounts inside one list count against the spot limit (remaining measured before the step)',
      () {
        expect(
          () => TableBets.empty.placeAll([
            _straight(1, 3000),
            _straight(1, 3000),
          ], available: _rich),
          _refused(RoundError.spotLimit, limit: 5000, remaining: 5000),
        );
      },
    );

    test('an empty list returns the table unchanged', () {
      final base = _place(TableBets.empty, _straight(1, 10));
      final t = base.placeAll(const [], available: _rich);
      expect(t.stacks, base.stacks);
      expect(t.canUndo, base.canUndo);
      expect(t.undo().isEmpty, isTrue);
    });
  });

  group('Double', () {
    TableBets sample() {
      var t = _place(TableBets.empty, _straight(17, 100));
      t = _place(t, _red(50));
      return _place(t, _straight(17, 50));
    }

    test('doubles every stack', () {
      final t = sample().doubled(available: _rich);
      expect(t.stacks, {
        BetSpot.straight(17): 300,
        BetSpot.even(BetKind.red): 100,
      });
      expect(t.total, 400);
    });

    test('Undo after Double removes the whole doubling step', () {
      final before = sample();
      final after = before.doubled(available: _rich).undo();
      expect(after.stacks, before.stacks);
      expect(after.total, before.total);
      expect(after.bets, before.bets);
      expect(after.canUndo, isTrue);
    });

    test('a second undo removes the step before the double', () {
      final t = sample().doubled(available: _rich).undo().undo();
      expect(t.total, 150);
      expect(t.stacks, {
        BetSpot.straight(17): 100,
        BetSpot.even(BetKind.red): 50,
      });
    });

    test('refused when the extra chips cannot be covered', () {
      final before = sample();
      expect(
        () => before.doubled(available: before.total - 1),
        throwsA(
          isA<RoundException>().having(
            (e) => e.error,
            'error',
            RoundError.insufficientBalance,
          ),
        ),
      );
      expect(before.total, 200);
    });

    test('accepted when the available chips equal the total exactly', () {
      final before = sample();
      expect(before.doubled(available: before.total).total, 400);
    });

    test('insufficient balance reports the available chips', () {
      final before = sample();
      expect(
        () => before.doubled(available: 120),
        _refused(RoundError.insufficientBalance, limit: 120, remaining: 120),
      );
    });

    test('refused when a stack would pass its spot limit', () {
      final t = _place(TableBets.empty, _straight(17, 3000));
      expect(
        () => t.doubled(available: _rich),
        _refused(RoundError.spotLimit, limit: 5000, remaining: 2000),
      );
      expect(t.total, 3000);
    });

    test('refused when the table would pass 50,000', () {
      var t = TableBets.empty;
      for (var n = 1; n <= 12; n++) {
        t = _place(t, _straight(n, 2500));
      }
      expect(t.total, 30000);
      expect(
        () => t.doubled(available: _rich),
        _refused(RoundError.tableLimit, limit: 50000, remaining: 20000),
      );
      expect(t.total, 30000);
    });

    test('doubling an empty table is refused as emptyTable', () {
      expect(
        () => TableBets.empty.doubled(available: _rich),
        _refused(RoundError.emptyTable),
      );
    });

    test('doubling is a single undo step even with many stacks', () {
      final t = sample().doubled(available: _rich);
      expect(t.undo().stacks.length, 2);
      expect(t.undo().total, 200);
    });
  });

  group('Undo and clear', () {
    test('undo removes the whole last place step', () {
      var t = _place(TableBets.empty, _straight(1, 10));
      t = _place(t, _straight(1, 40));
      final u = t.undo();
      expect(u.stacks, {BetSpot.straight(1): 10});
    });

    test('undo back to the first step leaves an empty table', () {
      final t = _place(TableBets.empty, _straight(1, 10)).undo();
      expect(t.isEmpty, isTrue);
      expect(t.total, 0);
      expect(t.canUndo, isFalse);
    });

    test('undo on empty history is a no-op', () {
      final t = TableBets.empty.undo();
      expect(t.isEmpty, isTrue);
      expect(t.canUndo, isFalse);
      expect(t.undo().isEmpty, isTrue);
    });

    test('clear empties the table and the undo history', () {
      var t = _place(TableBets.empty, _straight(1, 10));
      t = _place(t, _red(20));
      final c = t.clear();
      expect(c.isEmpty, isTrue);
      expect(c.total, 0);
      expect(c.canUndo, isFalse);
      expect(c.undo().isEmpty, isTrue);
    });

    test('after clear a new bet can be placed and undone', () {
      final t = _place(
        _place(TableBets.empty, _straight(1, 10)).clear(),
        _straight(2, 20),
      );
      expect(t.stacks, {BetSpot.straight(2): 20});
      expect(t.undo().isEmpty, isTrue);
    });
  });

  group('Immutability', () {
    test('place does not change the instance it was called on', () {
      final a = _place(TableBets.empty, _straight(1, 10));
      final b = _place(a, _straight(1, 10));
      expect(a.total, 10);
      expect(b.total, 20);
      expect(TableBets.empty.isEmpty, isTrue);
    });

    test('doubled, undo, clear and placeAll leave the original alone', () {
      final a = _place(TableBets.empty, _straight(1, 10));
      a.doubled(available: _rich);
      a.undo();
      a.clear();
      a.placeAll([_red(20)], available: _rich);
      expect(a.stacks, {BetSpot.straight(1): 10});
      expect(a.canUndo, isTrue);
    });

    test('the stacks map and bets list cannot be used to mutate the table', () {
      final t = _place(TableBets.empty, _straight(1, 10));
      try {
        t.stacks[BetSpot.straight(2)] = 99;
      } on UnsupportedError {
        // Unmodifiable is fine.
      }
      try {
        t.bets.add(_straight(3, 10));
      } on UnsupportedError {
        // Unmodifiable is fine.
      }
      expect(t.stacks, {BetSpot.straight(1): 10});
      expect(t.bets, [_straight(1, 10)]);
      expect(t.total, 10);
    });
  });

  group('TableLimits.standard', () {
    test('matches D11 economy numbers', () {
      const l = TableLimits.standard;
      expect(l.minChip, 10);
      expect(l.maxInsideSpot, 5000);
      expect(l.maxOutsideSpot, 10000);
      expect(l.maxTable, 50000);
    });
  });
}
