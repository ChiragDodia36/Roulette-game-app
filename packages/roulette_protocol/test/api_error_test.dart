import 'dart:convert';

import 'package:roulette_protocol/roulette_protocol.dart';
import 'package:test/test.dart';

void main() {
  test('wire strings are exact', () {
    expect(
      {for (final c in ApiErrorCode.values) c.name: c.wire},
      {
        'unauthenticated': 'unauthenticated',
        'staleCommitment': 'stale_commitment',
        'rulesetChanged': 'ruleset_changed',
        'invalidBet': 'invalid_bet',
        'spotLimit': 'spot_limit',
        'tableLimit': 'table_limit',
        'insufficientBalance': 'insufficient_balance',
        'roundInProgress': 'round_in_progress',
        'topupNotEligible': 'topup_not_eligible',
        'rateLimited': 'rate_limited',
        'upgradeRequired': 'upgrade_required',
        'unavailable': 'unavailable',
        'unknown': 'unknown',
      },
    );
  });

  test('every code round trips through fromWire', () {
    for (final c in ApiErrorCode.values) {
      expect(ApiErrorCode.fromWire(c.wire), c);
    }
  });

  test('unrecognised strings map to unknown, never throw', () {
    for (final s in ['', 'nope', 'STALE_COMMITMENT', 'stale-commitment']) {
      expect(ApiErrorCode.fromWire(s), ApiErrorCode.unknown);
    }
  });

  test('round trip with and without details', () {
    for (final d in <Map<String, Object?>?>[
      null,
      {'limit': 5000, 'spot': 'straight:1'},
    ]) {
      final e = ApiError(
        code: ApiErrorCode.spotLimit,
        message: 'Too much',
        details: d,
      );
      final back = ApiError.fromJson(jsonDecode(jsonEncode(e.toJson())));
      expect(back, e);
      expect(back.hashCode, e.hashCode);
    }
  });

  test('unknown code and unknown fields are tolerated', () {
    final e = ApiError.fromJson({
      'code': 'brand_new',
      'message': 'm',
      'extra': 1,
    });
    expect(e.code, ApiErrorCode.unknown);
    expect(e.message, 'm');
  });

  test('rejections', () {
    final bad = <Object?>[
      null,
      'x',
      <String, Object?>{},
      {'message': 'm'},
      {'code': 'unavailable'},
      {'code': 5, 'message': 'm'},
      {'code': 'unavailable', 'message': 5},
      {'code': 'unavailable', 'message': 'm', 'details': 'x'},
      {
        'code': 'unavailable',
        'message': 'm',
        'details': [1],
      },
      {'code': 'x' * 65, 'message': 'm'},
      {'code': '', 'message': 'm'},
    ];
    for (final b in bad) {
      expect(() => ApiError.fromJson(b), throwsFormatException, reason: '$b');
    }
  });

  test('empty message is allowed, details null is allowed', () {
    final e = ApiError.fromJson({
      'code': 'unavailable',
      'message': '',
      'details': null,
    });
    expect(e.details, isNull);
  });
  test('details equality is deep and type preserving', () {
    ApiError e(Map<String, Object?> d) =>
        ApiError(code: ApiErrorCode.invalidBet, message: 'm', details: d);
    expect(e({'a': 1}), e({'a': 1}));
    expect(e({'a': 1}), isNot(e({'a': '1'})));
    expect(e({'a': 1}), isNot(e({'a': true})));
    expect(e({'a': null}), isNot(e({})));
    expect(
      e({
        'a': {
          'b': [
            1,
            2,
            {'c': 3},
          ],
        },
      }),
      e({
        'a': {
          'b': [
            1,
            2,
            {'c': 3},
          ],
        },
      }),
    );
    expect(
      e({
        'a': {
          'b': [1, 2],
        },
      }),
      isNot(
        e({
          'a': {
            'b': [1, '2'],
          },
        }),
      ),
    );
    expect(
      e({
        'a': [1],
      }),
      isNot(
        e({
          'a': [1, 1],
        }),
      ),
    );
    expect(
      e({
        'a': [1],
      }),
      isNot(
        e({
          'a': {'0': 1},
        }),
      ),
    );
    expect(ApiError(code: ApiErrorCode.invalidBet, message: 'm'), isNot(e({})));
  });
}
