import 'dart:convert';
import 'dart:io';

import 'package:roulette_engine/roulette_engine.dart';
import 'package:test/test.dart';

// Fixtures were written by the engine before rulesets existed, so they have
// no rulesetId. locked_round.json: a locked round with a 5,000 straight and
// four other bets. betting_table.json: a betting-phase save holding a 5,000
// straight.

Map<String, Object?> fixture(String name) =>
    jsonDecode(File('test/fixtures/$name').readAsStringSync())
        as Map<String, Object?>;

List<int> seedBytes(int k) => List.generate(32, (i) => (k * 7 + i) % 256);

SeedSource counterSeeds(int start) {
  var k = start;
  return () => seedBytes(k++);
}

void main() {
  // A later release: eu-std-2 with tighter limits, next to eu-std-1.
  const std2 = Ruleset(
    id: 'eu-std-2',
    limits: TableLimits(
      minChip: 100,
      maxInsideSpot: 1000,
      maxOutsideSpot: 1000,
      maxTable: 2000,
    ),
    betWindowSeconds: 15,
  );
  Ruleset? both(String id) => switch (id) {
    'eu-std-1' => Ruleset.standard,
    'eu-std-2' => std2,
    _ => null,
  };

  group('locked round fixture', () {
    test('loads and settles once to the recorded balance', () {
      final s = gameStateFromJson(fixture('locked_round.json'));
      expect(s.phase, Phase.locked);
      expect(s.balance, 4810);
      expect(s.committed!.stake, 5190);
      expect(
        s.committed!.bets.any(
          (b) => b.spot == BetSpot.straight(17) && b.amount == 5000,
        ),
        isTrue,
      );
      final done = s.settle(counterSeeds(900));
      expect(done.balance, 5160);
      expect(done.rounds, hasLength(1));
      expect(
        () => done.settle(counterSeeds(900)),
        throwsA(isA<RoundException>()),
      );
    });

    test('an eu-std-1 save validates under eu-std-1 when eu-std-2 exists', () {
      final s = gameStateFromJson(fixture('locked_round.json'), rulesets: both);
      expect(s.rulesetId, 'eu-std-1');
      expect(s.settle(counterSeeds(900)).balance, 5160);
    });

    test(
      'the same bets claiming eu-std-2 break its limits and are rejected',
      () {
        final j = {...fixture('locked_round.json'), 'rulesetId': 'eu-std-2'};
        expect(
          () => gameStateFromJson(j, rulesets: both),
          throwsFormatException,
        );
      },
    );

    test('a stake that is not the sum of its bets is rejected', () {
      final j = fixture('locked_round.json');
      (j['committed']! as Map)['stake'] = 1;
      expect(() => gameStateFromJson(j), throwsFormatException);
    });

    test('an unknown spot id is rejected', () {
      final text = File(
        'test/fixtures/locked_round.json',
      ).readAsStringSync().replaceFirst('straight:17', 'nope:1');
      expect(
        () => gameStateFromJson(jsonDecode(text) as Map<String, Object?>),
        throwsFormatException,
      );
    });
  });

  group('betting table fixture', () {
    test('loads with its table under eu-std-1', () {
      final s = gameStateFromJson(fixture('betting_table.json'));
      expect(s.table.total, 5000);
      expect(s.balance, 10000);
    });

    test('a table over its own ruleset limit is rejected', () {
      final j = fixture('betting_table.json');
      ((j['table']! as List).first as Map)['amount'] = 5001;
      expect(() => gameStateFromJson(j), throwsFormatException);
    });
  });

  group('rulesetId', () {
    test('an old save without it loads as eu-std-1', () {
      final j = fixture('locked_round.json');
      expect(j.containsKey('rulesetId'), isFalse);
      expect(gameStateFromJson(j).rulesetId, 'eu-std-1');
    });

    test('is written, round-trips and survives transitions', () {
      final s = gameStateFromJson(fixture('betting_table.json'));
      final out = gameStateToJson(s);
      expect(out['rulesetId'], 'eu-std-1');
      expect(out['version'], schemaVersion);
      expect(gameStateFromJson(out), s);
      expect(s.place(BetSpot.straight(1), 10).rulesetId, 'eu-std-1');
    });

    test('an unknown ruleset id is rejected', () {
      final j = {...fixture('locked_round.json'), 'rulesetId': 'eu-std-9'};
      expect(() => gameStateFromJson(j), throwsFormatException);
    });

    test('a wrong type is rejected', () {
      for (final bad in <Object?>['', 5, true]) {
        final j = {...fixture('locked_round.json'), 'rulesetId': bad};
        expect(() => gameStateFromJson(j), throwsFormatException);
      }
    });
  });

  group('balance bounds', () {
    test('over maxBalance is rejected, exactly maxBalance is accepted', () {
      final j = fixture('betting_table.json');
      j['balance'] = Ruleset.maxBalance;
      expect(gameStateFromJson(j).balance, Ruleset.maxBalance);
      j['balance'] = Ruleset.maxBalance + 1;
      expect(() => gameStateFromJson(j), throwsFormatException);
    });

    test('negative or non-int balance is rejected', () {
      for (final bad in <Object?>[-1, 1.5, '10', null]) {
        final j = {...fixture('betting_table.json'), 'balance': bad};
        expect(() => gameStateFromJson(j), throwsFormatException);
      }
    });
  });
}
