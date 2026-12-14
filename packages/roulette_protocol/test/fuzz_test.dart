import 'dart:convert';
import 'dart:math';

import 'package:roulette_protocol/roulette_protocol.dart';
import 'package:test/test.dart';

import 'support.dart';

typedef Parser = Object Function(Object?);

final Map<String, Parser> parsers = {
  'BetDto': BetDto.fromJson,
  'DeviceCreated': DeviceCreated.fromJson,
  'OutcomeDto': OutcomeDto.fromJson,
  'RoundRequest': RoundRequest.fromJson,
  'RoundResponse': RoundResponse.fromJson,
  'SessionResponse': SessionResponse.fromJson,
  'HistoryPage': HistoryPage.fromJson,
  'StatsResponse': StatsResponse.fromJson,
  'ClientSeedRequest': ClientSeedRequest.fromJson,
  'TopupRequest': TopupRequest.fromJson,
  'TopupResponse': TopupResponse.fromJson,
  'ApiError': ApiError.fromJson,
};

Object? randomValue(Random rng) {
  switch (rng.nextInt(15)) {
    case 14:
      const evil = ['\u0000', '\t', '\n', '\ud800', '\udc00', '\u007f'];
      return 'a${evil[rng.nextInt(evil.length)]}b';
    case 0:
      return null;
    case 1:
      return rng.nextBool();
    case 2:
      return rng.nextInt(100) - 10;
    case 3:
      return rng.nextInt(1 << 30).toDouble();
    case 4:
      return rng.nextDouble() * 100;
    case 5:
      return 9007199254740991 + rng.nextInt(3);
    case 6:
      return -9007199254740991 - rng.nextInt(3);
    case 7:
      return '';
    case 8:
      return 'x' * rng.nextInt(80);
    case 9:
      return ' ${'ab' * rng.nextInt(40)} ';
    case 10:
      return <Object?>[];
    case 11:
      return [rng.nextInt(50), null, 'x', 1.5];
    case 12:
      return <String, Object?>{'a': rng.nextInt(5)};
    default:
      return 'ab' * rng.nextInt(40);
  }
}

/// Mutates one random node of [root] in place (or returns a new root).
Object? mutate(Object? root, Random rng) {
  final holders = <(Object, Object)>[]; // (container, key/index)
  void walk(Object? node) {
    if (node is Map) {
      for (final k in node.keys) {
        holders.add((node, k as Object));
        walk(node[k]);
      }
    } else if (node is List) {
      for (var i = 0; i < node.length; i++) {
        holders.add((node, i));
        walk(node[i]);
      }
    }
  }

  walk(root);
  if (holders.isEmpty || rng.nextInt(40) == 0) return randomValue(rng);
  final (container, key) = holders[rng.nextInt(holders.length)];
  final op = rng.nextInt(4);
  if (container is Map) {
    switch (op) {
      case 0:
        container.remove(key);
      case 1:
        container['${key}Extra'] = randomValue(rng);
      default:
        container[key] = randomValue(rng);
    }
  } else if (container is List) {
    final i = key as int;
    switch (op) {
      case 0:
        container.removeAt(i);
      case 1:
        container.add(container[i]);
      default:
        container[i] = randomValue(rng);
    }
  }
  return root;
}

void main() {
  final valid = <String, Map<String, Object?>>{
    'BetDto': const BetDto(spot: 'straight:17', amount: 25).toJson(),
    'DeviceCreated': DeviceCreated(deviceId: uuidA, token: 'A' * 43).toJson(),
    'OutcomeDto': buildRound(0).response.outcomes.first.toJson(),
    'RoundRequest': buildRound(1).request.toJson(),
    'RoundResponse': buildRound(1).response.toJson(),
    'SessionResponse': sampleSession().toJson(),
    'HistoryPage': HistoryPage(
      rounds: [buildRound(2).response],
      nextCursor: 'c',
    ).toJson(),
    'StatsResponse': StatsResponse(
      rounds: 1,
      totalStaked: 2,
      totalReturned: 3,
      biggestWin: 4,
      pocketCounts: List.filled(37, 1),
    ).toJson(),
    'ClientSeedRequest': const ClientSeedRequest(clientSeed: 'hi').toJson(),
    'TopupRequest': TopupRequest(topupId: uuidA).toJson(),
    'TopupResponse': const TopupResponse(
      granted: 1,
      balance: 2,
      nextEligibleAt: 3,
    ).toJson(),
    'ApiError': const ApiError(
      code: ApiErrorCode.spotLimit,
      message: 'm',
      details: {'a': 1},
    ).toJson(),
  };

  test('2000 seeded mutations parse or throw FormatException only', () {
    final rng = Random(20261213);
    final names = valid.keys.toList();
    var accepted = 0;
    var rejected = 0;
    for (var n = 0; n < 2000; n++) {
      final name = names[n % names.length];
      // A fresh copy, then 1..3 stacked mutations.
      Object? doc = jsonDecode(jsonEncode(valid[name]));
      for (var k = 1 + rng.nextInt(3); k > 0; k--) {
        doc = mutate(doc, rng);
      }
      try {
        final parsed = parsers[name]!(doc);
        accepted++;
        // An accepted payload must be stable: encode, decode, parse equal.
        final dynamic d = parsed;
        final again = parsers[name]!(jsonDecode(jsonEncode(d.toJson())));
        expect(again, equals(parsed), reason: '$name #$n');
      } on FormatException {
        rejected++;
      }
    }
    expect(accepted + rejected, 2000);
    expect(rejected, greaterThan(500));
  });

  test('raw non-object roots are rejected with FormatException', () {
    final rng = Random(7);
    for (final p in parsers.values) {
      for (var i = 0; i < 50; i++) {
        final v = randomValue(rng);
        if (v is Map) continue;
        expect(() => p(v), throwsFormatException);
      }
    }
  });
  test('seed fields reject injected control and surrogate characters', () {
    final rng = Random(99);
    const evil = ['\u0000', '\t', '\n', '\ud800', '\udc00', '\u001f'];
    for (var i = 0; i < 300; i++) {
      final seed =
          'ab${evil[rng.nextInt(evil.length)]}${'z' * rng.nextInt(10)}';
      expect(
        () => ClientSeedRequest.fromJson({'clientSeed': seed}),
        throwsFormatException,
      );
      expect(
        () => RoundRequest.fromJson(
          (jsonDecode(jsonEncode(valid['RoundRequest']))
                as Map<String, Object?>)
            ..['clientSeed'] = seed,
        ),
        throwsFormatException,
      );
    }
  });
}
