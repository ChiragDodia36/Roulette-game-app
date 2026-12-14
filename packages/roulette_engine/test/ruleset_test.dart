import 'dart:convert';

import 'package:roulette_engine/roulette_engine.dart';
import 'package:test/test.dart';

void main() {
  test('standard ruleset values', () {
    expect(Ruleset.standard.id, 'eu-std-1');
    expect(Ruleset.standard.limits, TableLimits.standard);
    expect(Ruleset.standard.betWindowSeconds, 20);
    expect(Ruleset.maxBalance, 1000000000000);
  });

  test('JSON round-trips through encode and decode', () {
    final back = Ruleset.fromJson(
      jsonDecode(jsonEncode(Ruleset.standard.toJson())),
    );
    expect(back, Ruleset.standard);
    expect(back.hashCode, Ruleset.standard.hashCode);
    final lim = TableLimits.fromJson(TableLimits.standard.toJson());
    expect(lim, TableLimits.standard);
  });

  test('fromJson rejects missing, negative, non-int and wrong-type fields', () {
    final good = Ruleset.standard.toJson();
    Map<String, Object?> with_(String k, Object? v) => {...good, k: v};
    final lim = good['limits']! as Map<String, Object?>;
    final bad = <Object?>[
      null,
      'x',
      <int>[],
      {...good}..remove('id'),
      {...good}..remove('limits'),
      {...good}..remove('betWindowSeconds'),
      with_('id', ''),
      with_('id', 5),
      with_('betWindowSeconds', -1),
      with_('betWindowSeconds', 0),
      with_('betWindowSeconds', 20.5),
      with_('betWindowSeconds', '20'),
      with_('limits', 'x'),
      for (final k in lim.keys) ...[
        with_('limits', {...lim}..remove(k)),
        with_('limits', {...lim, k: -1}),
        with_('limits', {...lim, k: 1.5}),
        with_('limits', {...lim, k: '10'}),
      ],
    ];
    for (final j in bad) {
      expect(() => Ruleset.fromJson(j), throwsFormatException, reason: '$j');
    }
  });

  test('equality is by value', () {
    const a = Ruleset(
      id: 'x',
      limits: TableLimits.standard,
      betWindowSeconds: 5,
    );
    const b = Ruleset(
      id: 'x',
      limits: TableLimits.standard,
      betWindowSeconds: 5,
    );
    expect(a, b);
    expect(a == Ruleset.standard, isFalse);
    expect(
      a ==
          const Ruleset(
            id: 'x',
            limits: TableLimits(
              minChip: 1,
              maxInsideSpot: 5000,
              maxOutsideSpot: 10000,
              maxTable: 50000,
            ),
            betWindowSeconds: 5,
          ),
      isFalse,
    );
  });
}
