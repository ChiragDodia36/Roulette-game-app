import 'dart:convert';
import 'dart:io';

import 'package:roulette_engine/roulette_engine.dart';
import 'package:test/test.dart';

import '../tool/gen_golden.dart';

List<int> _unhex(String h) => [
  for (var i = 0; i < h.length; i += 2)
    int.parse(h.substring(i, i + 2), radix: 16),
];

({String raw, List<dynamic> vectors}) _load(String name) {
  final raw = File('test/golden/$name').readAsStringSync();
  final json = jsonDecode(raw) as Map<String, dynamic>;
  expect(json['version'], 1);
  final vectors = json['vectors'] as List<dynamic>;
  expect(json['count'], vectors.length);
  return (raw: raw, vectors: vectors);
}

void _checkFair(List<dynamic> vectors, String label) {
  for (var i = 0; i < vectors.length; i++) {
    final v = vectors[i] as Map<String, dynamic>;
    final why = '$label vector #$i (${jsonEncode(v)})';
    final seed = _unhex(v['serverSeedHex'] as String);
    expect(
      FairRng.commitment(seed),
      v['commitment'],
      reason: 'commitment $why',
    );
    expect(
      FairRng.pocket(
        serverSeed: seed,
        clientSeed: v['clientSeed'] as String,
        nonce: v['nonce'] as int,
      ),
      v['pocket'],
      reason: 'pocket $why',
    );
    final r = FairRng.verify(
      serverSeedHex: v['serverSeedHex'] as String,
      commitmentHex: v['commitment'] as String,
      clientSeed: v['clientSeed'] as String,
      nonce: v['nonce'] as int,
      claimedPocket: v['pocket'] as int,
    );
    expect(r.ok, isTrue, reason: 'verify $why');
  }
}

void main() {
  test(
    'fair_rng_vectors.json: every commitment, pocket and verify reproduces',
    () {
      final f = _load('fair_rng_vectors.json');
      expect(f.vectors.length, 10000);
      _checkFair(f.vectors, 'fair_rng');
    },
  );

  test(
    'independent_vectors.json: Python reference matches the Dart engine',
    () {
      final raw = File(
        'test/golden/independent_vectors.json',
      ).readAsStringSync();
      final vectors =
          (jsonDecode(raw) as Map<String, dynamic>)['vectors'] as List;
      expect(vectors.length, 20);
      _checkFair(vectors, 'INDEPENDENT');
    },
  );

  test(
    'settlement_vectors.json: settle reproduces every outcome and total',
    () {
      final f = _load('settlement_vectors.json');
      expect(f.vectors.length, 2000);
      for (var i = 0; i < f.vectors.length; i++) {
        final v = f.vectors[i] as Map<String, dynamic>;
        final why = 'settlement vector #$i';
        final bets = [
          for (final b in v['bets'] as List)
            Bet(BetSpot.fromId(b['spot'] as String), b['amount'] as int),
        ];
        final s = settle(
          bets,
          v['pocket'] as int,
          laPartage: v['laPartage'] as bool,
        );
        final outcomes = v['outcomes'] as List;
        expect(s.outcomes.length, outcomes.length, reason: why);
        for (var k = 0; k < outcomes.length; k++) {
          final e = outcomes[k] as Map<String, dynamic>;
          final o = s.outcomes[k];
          final r = '$why outcome $k';
          expect(o.bet.spot.id, e['spot'], reason: r);
          expect(o.bet.amount, e['amount'], reason: r);
          expect(o.won, e['won'], reason: r);
          expect(o.partage, e['partage'], reason: r);
          expect(o.returned, e['returned'], reason: r);
        }
        expect(s.totalStaked, v['totalStaked'], reason: why);
        expect(s.totalReturned, v['totalReturned'], reason: why);
        expect(s.net, v['net'], reason: why);
      }
    },
  );

  test('settlement vectors cover every bet kind and every pocket', () {
    final f = _load('settlement_vectors.json');
    final kinds = <String>{};
    final pockets = <int>{};
    for (final v in f.vectors) {
      pockets.add(v['pocket'] as int);
      for (final b in v['bets'] as List) {
        kinds.add((b['spot'] as String).split(':').first);
      }
    }
    expect(kinds, BetKind.values.map((k) => k.name).toSet());
    expect(pockets.length, 37);
  });

  test('fixtures are byte-identical to the generator output', () {
    expect(
      File('test/golden/fair_rng_vectors.json').readAsStringSync(),
      fairRngJson(),
    );
    expect(
      File('test/golden/settlement_vectors.json').readAsStringSync(),
      settlementJson(),
    );
  });

  test('each fixture loads and parses in under 2 s', () {
    for (final n in [
      'fair_rng_vectors.json',
      'settlement_vectors.json',
      'independent_vectors.json',
    ]) {
      final sw = Stopwatch()..start();
      jsonDecode(File('test/golden/$n').readAsStringSync());
      expect(sw.elapsedMilliseconds, lessThan(2000), reason: n);
    }
  });

  test(
    'rejection sampling: an all-rejected digest yields -1 (retry trigger)',
    () {
      expect(FairRng.pocketFromDigest(List.filled(32, 222)), -1);
      expect(FairRng.pocketFromDigest(List.filled(32, 255)), -1);
      expect(FairRng.pocketFromDigest([255, 221, 0]), 221 % 37);
    },
  );
}
