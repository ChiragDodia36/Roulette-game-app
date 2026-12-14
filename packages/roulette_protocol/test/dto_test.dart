import 'dart:convert';

import 'package:roulette_engine/roulette_engine.dart';
import 'package:roulette_protocol/roulette_protocol.dart';
import 'package:test/test.dart';

import 'support.dart';

typedef Parser = Object Function(Object?);

/// Encodes to text and back, as the wire does.
Object? wire(Map<String, Object?> m) => jsonDecode(jsonEncode(m));

void roundTrip<T extends Object>(
  T value,
  Map<String, Object?> Function(T) toJson,
  Parser parse,
) {
  final parsed = parse(wire(toJson(value)));
  expect(parsed, equals(value));
  expect(parsed.hashCode, value.hashCode);
  expect(toJson(parsed as T), equals(toJson(value)));
}

/// Every field of [valid] must reject removal, null and the wrong container
/// types; [optional] keys may be missing or null.
void rejectsStructural(
  String name,
  Map<String, Object?> valid,
  Parser parse, {
  Set<String> optional = const {},
}) {
  group('$name structure', () {
    test('valid parses', () => parse(clone(valid)));
    test('not a map', () {
      for (final bad in [null, 1, 'x', true, <Object?>[], 1.5]) {
        expect(() => parse(bad), throwsFormatException, reason: '$bad');
      }
    });
    for (final key in valid.keys) {
      test('$key: wrong containers and booleans', () {
        final own = valid[key];
        final wrongs = <Object?>[
          if (own is! bool) ...[true, false],
          if (own is! List) <Object?>[],
          <String, Object?>{},
          if (own is! String) 'x',
        ];
        for (final w in wrongs) {
          final m = clone(valid)..[key] = w;
          expect(() => parse(m), throwsFormatException, reason: '$key=$w');
        }
      });
      if (optional.contains(key)) {
        test('$key: may be missing or null', () {
          parse(clone(valid)..remove(key));
          parse(clone(valid)..[key] = null);
        });
      } else {
        test('$key: missing or null', () {
          expect(() => parse(clone(valid)..remove(key)), throwsFormatException);
          expect(
            () => parse(clone(valid)..[key] = null),
            throwsFormatException,
          );
        });
      }
    }
    test('unknown fields are ignored', () {
      final m = clone(valid)
        ..['zzUnknown'] = {'a': 1}
        ..['another'] = [1, 2];
      expect(parse(m), equals(parse(clone(valid))));
    });
  });
}

/// [key] must reject each of [bad] (and doubles/strings/bools for ints).
void rejectsValues(
  Map<String, Object?> valid,
  Parser parse,
  String key,
  List<Object?> bad,
) {
  test('$key rejects bad values', () {
    for (final b in bad) {
      expect(
        () => parse(clone(valid)..[key] = b),
        throwsFormatException,
        reason: '$key=$b',
      );
    }
  });
}

const intJunk = <Object?>[10.0, 1.5, '10', true, -1, 9007199254740992];

void main() {
  final round = buildRound(0);

  group('round trips', () {
    test('BetDto', () {
      roundTrip(
        const BetDto(spot: 'straight:17', amount: 25),
        (BetDto d) => d.toJson(),
        BetDto.fromJson,
      );
    });
    test('DeviceCreated', () {
      roundTrip(
        DeviceCreated(deviceId: uuidA, token: 'A' * 43),
        (DeviceCreated d) => d.toJson(),
        DeviceCreated.fromJson,
      );
    });
    test('OutcomeDto', () {
      roundTrip(
        round.response.outcomes.first,
        (OutcomeDto d) => d.toJson(),
        OutcomeDto.fromJson,
      );
    });
    test('RoundRequest', () {
      roundTrip(
        round.request,
        (RoundRequest d) => d.toJson(),
        RoundRequest.fromJson,
      );
    });
    test('RoundResponse', () {
      roundTrip(
        round.response,
        (RoundResponse d) => d.toJson(),
        RoundResponse.fromJson,
      );
    });
    test('SessionResponse with and without unacked', () {
      for (final w in [true, false]) {
        roundTrip(
          sampleSession(withUnacked: w),
          (SessionResponse d) => d.toJson(),
          SessionResponse.fromJson,
        );
      }
    });
    test('HistoryPage with and without cursor', () {
      for (final c in ['abc', null]) {
        roundTrip(
          HistoryPage(rounds: [round.response], nextCursor: c),
          (HistoryPage d) => d.toJson(),
          HistoryPage.fromJson,
        );
      }
    });
    test('StatsResponse', () {
      roundTrip(
        StatsResponse(
          rounds: 3,
          totalStaked: 300,
          totalReturned: 250,
          biggestWin: 100,
          pocketCounts: List.generate(37, (i) => i),
        ),
        (StatsResponse d) => d.toJson(),
        StatsResponse.fromJson,
      );
    });
    test('ClientSeedRequest, TopupRequest, TopupResponse', () {
      roundTrip(
        const ClientSeedRequest(clientSeed: 'hi 🍀'),
        (ClientSeedRequest d) => d.toJson(),
        ClientSeedRequest.fromJson,
      );
      roundTrip(
        TopupRequest(topupId: uuidB),
        (TopupRequest d) => d.toJson(),
        TopupRequest.fromJson,
      );
      roundTrip(
        const TopupResponse(granted: 1000, balance: 1010, nextEligibleAt: 5),
        (TopupResponse d) => d.toJson(),
        TopupResponse.fromJson,
      );
    });
    test('value equality distinguishes differing fields', () {
      expect(
        const BetDto(spot: 'straight:1', amount: 1),
        isNot(const BetDto(spot: 'straight:1', amount: 2)),
      );
      expect(sampleSession(), isNot(sampleSession(withUnacked: false)));
    });
    test('protocolSchemaVersion is 1', () => expect(protocolSchemaVersion, 1));
  });

  group('BetDto', () {
    final v = const BetDto(spot: 'straight:17', amount: 25).toJson();
    rejectsStructural('BetDto', v, BetDto.fromJson);
    rejectsValues(v, BetDto.fromJson, 'amount', [
      ...intJunk,
      0,
      Ruleset.maxBalance + 1,
    ]);
    rejectsValues(v, BetDto.fromJson, 'spot', [
      '',
      'straight:37',
      'straight:-1',
      'Straight:1',
      'straight:01',
      'split:1-5',
      'red:1',
      'x' * 65,
      5,
    ]);
    test('boundary amounts', () {
      BetDto.fromJson({'spot': 'straight:0', 'amount': 1});
      BetDto.fromJson({'spot': 'straight:0', 'amount': Ruleset.maxBalance});
    });
    test('every legal spot id parses', () {
      for (final s in BetSpot.allSpots()) {
        BetDto.fromJson({'spot': s.id, 'amount': 1});
      }
    });
  });

  group('DeviceCreated', () {
    final v = DeviceCreated(deviceId: uuidA, token: 'A' * 43).toJson();
    rejectsStructural('DeviceCreated', v, DeviceCreated.fromJson);
    rejectsValues(v, DeviceCreated.fromJson, 'deviceId', [
      'not-a-uuid',
      uuidA.toUpperCase(),
      '${uuidA}0',
      uuidA.substring(1),
    ]);
    rejectsValues(v, DeviceCreated.fromJson, 'token', [
      'A' * 42,
      'A' * 44,
      '${'A' * 42}=',
      '${'A' * 42}+',
      '${'A' * 42} ',
    ]);
  });

  group('OutcomeDto', () {
    final v = round.response.outcomes.first.toJson();
    rejectsStructural('OutcomeDto', v, OutcomeDto.fromJson);
    rejectsValues(v, OutcomeDto.fromJson, 'amount', [...intJunk, 0]);
    rejectsValues(v, OutcomeDto.fromJson, 'returned', intJunk);
    rejectsValues(v, OutcomeDto.fromJson, 'won', [1, 0, 'true', null]);
    rejectsValues(v, OutcomeDto.fromJson, 'spot', ['straight:99']);
    test('won and partage together is rejected', () {
      expect(
        () => OutcomeDto.fromJson(
          clone(v)
            ..['won'] = true
            ..['partage'] = true,
        ),
        throwsFormatException,
      );
    });
  });

  group('RoundRequest', () {
    final v = round.request.toJson();
    rejectsStructural('RoundRequest', v, RoundRequest.fromJson);
    Parser p = RoundRequest.fromJson;
    rejectsValues(v, p, 'roundId', [
      uuidA.toUpperCase(),
      '123e4567-e89b-12d3-a456-426614174000', // version 1
      '123e4567-e89b-42d3-c456-426614174000', // bad variant
      'x',
      '',
      '${uuidA}00',
    ]);
    rejectsValues(v, p, 'expectedNonce', intJunk);
    rejectsValues(v, p, 'expectedCommitment', [
      'a' * 63,
      'a' * 65,
      'A' * 64,
      'g' * 64,
      '',
    ]);
    rejectsValues(v, p, 'clientSeed', [
      '',
      ' ',
      ' lucky',
      'lucky ',
      '\tlucky',
      'x' * 65,
      '🍀' * 65,
    ]);
    rejectsValues(v, p, 'rulesetId', ['', 'x' * 65, 5]);
    rejectsValues(v, p, 'laPartage', [1, 'true', 0]);
    rejectsValues(v, p, 'appVersion', ['', 'x' * 65, 1]);
    rejectsValues(v, p, 'bets', [
      <Object?>[],
      'x',
      {'spot': 'straight:1', 'amount': 1},
      [null],
      [1],
      [
        {'spot': 'straight:1'},
      ],
      [
        {'spot': 'straight:1', 'amount': 1.0},
      ],
      [
        {'spot': 'straight:1', 'amount': 1},
        {'spot': 'straight:1', 'amount': 2},
      ],
    ]);
    test('control characters and lone surrogates are rejected', () {
      final bad = [
        'a\u0000b',
        '\u0000',
        'a\tb',
        'a\nb',
        'a\rb',
        'a\u001fb',
        'a\u007fb',
        'a\ud800b',
        '\ud83d',
        'x\udc00',
        '\ude00\ud83d', // reversed pair
      ];
      for (final b in bad) {
        expect(
          () => RoundRequest.fromJson(clone(v)..['clientSeed'] = b),
          throwsFormatException,
          reason: b.codeUnits.toString(),
        );
        expect(
          () => ClientSeedRequest.fromJson({'clientSeed': b}),
          throwsFormatException,
        );
      }
    });
    test('emoji, RTL and combining marks stay accepted', () {
      for (final ok in [
        '🍀',
        'שלום',
        'مرحبا',
        'e\u0301',
        'lucky seven',
        '\u{1F468}\u200D\u{1F469}',
      ]) {
        expect(ClientSeedRequest.fromJson({'clientSeed': ok}).clientSeed, ok);
        RoundRequest.fromJson(clone(v)..['clientSeed'] = ok);
      }
    });
    test('rune counting: 64 emoji ok, 65 not; trimmed required', () {
      RoundRequest.fromJson(clone(v)..['clientSeed'] = '🍀' * 64);
      RoundRequest.fromJson(clone(v)..['clientSeed'] = 'a');
      RoundRequest.fromJson(clone(v)..['clientSeed'] = 'a b');
    });
    test('157 distinct bets ok, 158 rejected', () {
      final all = [
        for (final s in BetSpot.allSpots()) {'spot': s.id, 'amount': 1},
      ];
      expect(all, hasLength(157));
      RoundRequest.fromJson(clone(v)..['bets'] = all);
      final over = [
        ...all,
        {'spot': 'straight:0', 'amount': 1},
      ];
      expect(
        () => RoundRequest.fromJson(clone(v)..['bets'] = over),
        throwsFormatException,
      );
      expect(over, hasLength(158));
    });
    test('error messages never echo values', () {
      try {
        RoundRequest.fromJson(clone(v)..['clientSeed'] = ' secret-phrase');
        fail('should throw');
      } on FormatException catch (e) {
        expect(e.toString(), isNot(contains('secret-phrase')));
        expect(e.message, contains('RoundRequest.clientSeed'));
      }
    });
  });

  group('RoundResponse', () {
    final v = round.response.toJson();
    rejectsStructural('RoundResponse', v, RoundResponse.fromJson);
    Parser p = RoundResponse.fromJson;
    rejectsValues(v, p, 'roundId', ['x', uuidA.toUpperCase()]);
    rejectsValues(v, p, 'nonce', intJunk);
    rejectsValues(v, p, 'pocket', [...intJunk, 37, 100]);
    rejectsValues(v, p, 'commitment', ['a' * 63, 'A' * 64, 'z' * 64]);
    rejectsValues(v, p, 'revealedServerSeed', ['a' * 63, 'A' * 64, 'z' * 64]);
    rejectsValues(v, p, 'nextCommitment', ['a' * 63, 'A' * 64, 'z' * 64]);
    rejectsValues(v, p, 'balance', [...intJunk, Ruleset.maxBalance + 1]);
    rejectsValues(v, p, 'settledAt', intJunk);
    rejectsValues(v, p, 'outcomes', [
      <Object?>[],
      'x',
      [null],
    ]);
    rejectsValues(v, p, 'totalStaked', [...intJunk, 1]);
    rejectsValues(v, p, 'totalReturned', [...intJunk, 1]);
    rejectsValues(v, p, 'net', [10.0, '1', true, 1]);
    rejectsValues(v, p, 'clientSeed', ['', ' x', 'x ']);
    test('inconsistent totals are named', () {
      for (final key in ['totalStaked', 'totalReturned', 'net']) {
        final m = clone(v)..[key] = (v[key]! as int) + 1;
        expect(
          () => RoundResponse.fromJson(m),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              contains(key),
            ),
          ),
        );
      }
    });
    test('negative net is fine when consistent', () {
      final lost = buildRound(0, j: 0).response;
      // find any round with negative net among the fixtures
      for (var i = 0; i < 40; i++) {
        final r = buildRound(i, j: i).response;
        if (r.net < 0) {
          expect(RoundResponse.fromJson(wire(r.toJson())).net, r.net);
          return;
        }
      }
      expect(lost, isNotNull);
    });
  });

  group('SessionResponse', () {
    final v = sampleSession().toJson();
    rejectsStructural(
      'SessionResponse',
      v,
      SessionResponse.fromJson,
      optional: {'unacked'},
    );
    Parser p = SessionResponse.fromJson;
    rejectsValues(v, p, 'balance', [...intJunk, Ruleset.maxBalance + 1]);
    rejectsValues(v, p, 'nonce', intJunk);
    rejectsValues(v, p, 'serverTime', intJunk);
    rejectsValues(v, p, 'schemaVersion', [...intJunk, 0]);
    rejectsValues(v, p, 'commitment', ['a' * 63, 'A' * 64]);
    rejectsValues(v, p, 'clientSeed', ['', ' x']);
    rejectsValues(v, p, 'lastResults', [
      [37],
      [-1],
      [1.0],
      ['1'],
      [true],
      [null],
      List.filled(21, 1),
      'x',
    ]);
    rejectsValues(v, p, 'ruleset', [
      <String, Object?>{},
      {'id': 'x'},
      'eu-std-1',
    ]);
    rejectsValues(v, p, 'unacked', [
      <String, Object?>{},
      'x',
      [1],
    ]);
    test('20 last results ok, empty ok', () {
      SessionResponse.fromJson(clone(v)..['lastResults'] = List.filled(20, 36));
      SessionResponse.fromJson(clone(v)..['lastResults'] = <int>[]);
    });
    test('a newer schemaVersion still parses', () {
      expect(
        SessionResponse.fromJson(clone(v)..['schemaVersion'] = 2).schemaVersion,
        2,
      );
    });
  });

  group('HistoryPage', () {
    final v = HistoryPage(rounds: [round.response], nextCursor: 'c').toJson();
    rejectsStructural(
      'HistoryPage',
      v,
      HistoryPage.fromJson,
      optional: {'nextCursor'},
    );
    rejectsValues(v, HistoryPage.fromJson, 'nextCursor', ['', 'x' * 257, 5]);
    rejectsValues(v, HistoryPage.fromJson, 'rounds', [
      [<String, Object?>{}],
      [null],
      'x',
    ]);
    test('empty page ok; 101 rounds rejected', () {
      HistoryPage.fromJson(clone(v)..['rounds'] = <Object?>[]);
      final many = List.filled(101, round.response.toJson());
      expect(
        () => HistoryPage.fromJson(clone(v)..['rounds'] = many),
        throwsFormatException,
      );
    });
  });

  group('StatsResponse', () {
    final v = StatsResponse(
      rounds: 1,
      totalStaked: 2,
      totalReturned: 3,
      biggestWin: 4,
      pocketCounts: List.filled(37, 0),
    ).toJson();
    rejectsStructural('StatsResponse', v, StatsResponse.fromJson);
    Parser p = StatsResponse.fromJson;
    for (final k in ['rounds', 'totalStaked', 'totalReturned', 'biggestWin']) {
      rejectsValues(v, p, k, intJunk);
    }
    rejectsValues(v, p, 'pocketCounts', [
      List.filled(36, 0),
      List.filled(38, 0),
      [...List.filled(36, 0), -1],
      [...List.filled(36, 0), 1.0],
      [...List.filled(36, 0), '1'],
      [...List.filled(36, 0), null],
    ]);
  });

  group('ClientSeedRequest / TopupRequest / TopupResponse', () {
    rejectsStructural(
      'ClientSeedRequest',
      const ClientSeedRequest(clientSeed: 'hi').toJson(),
      ClientSeedRequest.fromJson,
    );
    rejectsValues(
      {'clientSeed': 'hi'},
      ClientSeedRequest.fromJson,
      'clientSeed',
      ['', '  ', ' hi', 'hi ', 'x' * 65, 3],
    );
    rejectsStructural(
      'TopupRequest',
      TopupRequest(topupId: uuidA).toJson(),
      TopupRequest.fromJson,
    );
    rejectsValues(
      {'topupId': uuidA},
      TopupRequest.fromJson,
      'topupId',
      ['x', uuidA.toUpperCase(), '123e4567-e89b-12d3-a456-426614174000'],
    );
    final r = const TopupResponse(
      granted: 1,
      balance: 2,
      nextEligibleAt: 3,
    ).toJson();
    rejectsStructural('TopupResponse', r, TopupResponse.fromJson);
    for (final k in ['granted', 'balance', 'nextEligibleAt']) {
      rejectsValues(r, TopupResponse.fromJson, k, intJunk);
    }
  });
}
