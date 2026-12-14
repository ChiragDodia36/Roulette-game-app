import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:roulette_app/net/api_client.dart';
import 'package:roulette_engine/roulette_engine.dart';
import 'package:roulette_protocol/roulette_protocol.dart';

import 'fake_server.dart';

// Checks TablesideApi against the server's HTTP contract.

final _base = Uri.parse('https://tableside.test');

TablesideApi _api(http.Client client, {Duration? timeout}) => timeout == null
    ? TablesideApi(_base, client: client)
    : TablesideApi(_base, client: client, timeout: timeout);

http.Response _err(
  int status,
  ApiErrorCode code, {
  Map<String, Object?>? details,
  Map<String, String> headers = const {},
}) => http.Response(
  jsonEncode(ApiError(code: code, message: 'm', details: details).toJson()),
  status,
  headers: {'content-type': 'application/json; charset=utf-8', ...headers},
);

Future<Object> _thrown(Future<Object?> Function() f) async {
  try {
    await f();
  } on Object catch (e) {
    return e;
  }
  fail('expected an exception');
}

void main() {
  group('auth header', () {
    test('Bearer token is sent when set and absent when not', () async {
      final server = FakeServer();
      final api = _api(server.client);
      final created = await api.createDevice();
      expect(server.requests.single.auth, isNull);

      api.token = created.device.token;
      await api.session();
      expect(server.requests.last.auth, 'Bearer ${created.device.token}');

      api.token = null;
      await _thrown(api.session);
      expect(server.requests.last.auth, isNull);
    });
  });

  group('endpoints', () {
    late FakeServer server;
    late TablesideApi api;
    late FakeAccount acct;

    setUp(() {
      server = FakeServer();
      acct = server.createAccount();
      api = _api(server.client)..token = acct.token;
    });

    test(
      'createDevice is POST /v1/devices and returns device and phrase',
      () async {
        final r = await api.createDevice();
        final rec = server.requests.single;
        expect([rec.method, rec.path], ['POST', '/v1/devices']);
        expect(r.phrase.split(' '), hasLength(12));
        expect(r.device.token, hasLength(43));
      },
    );

    test('recover is POST /v1/devices/recover with {phrase}', () async {
      final r = await api.recover(acct.phrase);
      final rec = server.requests.single;
      expect([rec.method, rec.path], ['POST', '/v1/devices/recover']);
      expect(rec.json, {'phrase': acct.phrase});
      expect(r.deviceId, acct.deviceId);
      expect(r.token, isNot(acct.token));
    });

    test('session is GET /v1/session and parses the session', () async {
      final s = await api.session();
      final rec = server.requests.single;
      expect([rec.method, rec.path], ['GET', '/v1/session']);
      expect(s.balance, 10000);
      expect(s.commitment, acct.commitment);
      expect(s.nonce, 0);
      expect(s.unacked, isNull);
    });

    test(
      'spin is POST /v1/rounds with the request JSON and parses the response',
      () async {
        final req = server.requestFor(acct, [Bet(BetSpot.straight(17), 100)]);
        final res = await api.spin(req);
        final rec = server.requests.single;
        expect([rec.method, rec.path], ['POST', '/v1/rounds']);
        expect(rec.json, req.toJson());
        expect(rec.headers['content-type'], startsWith('application/json'));
        expect(res.roundId, req.roundId);
        expect(verifyRound(req, res).ok, isTrue);
      },
    );

    test('ack is POST /v1/rounds/<id>/ack and returns on 204', () async {
      await api.ack('11111111-2222-4333-8444-555555555555');
      final rec = server.requests.single;
      expect(
        [rec.method, rec.path],
        ['POST', '/v1/rounds/11111111-2222-4333-8444-555555555555/ack'],
      );
    });

    test('topup is POST /v1/topup with {topupId}', () async {
      acct.balance = 0;
      final r = await api.topup('11111111-2222-4333-8444-555555555555');
      final rec = server.requests.single;
      expect([rec.method, rec.path], ['POST', '/v1/topup']);
      expect(rec.json, {'topupId': '11111111-2222-4333-8444-555555555555'});
      expect(r.balance, 10000);
    });

    test('setClientSeed is PUT /v1/client-seed with {clientSeed}', () async {
      await api.setClientSeed('my lucky seed');
      final rec = server.requests.single;
      expect([rec.method, rec.path], ['PUT', '/v1/client-seed']);
      expect(rec.json, {'clientSeed': 'my lucky seed'});
      expect(acct.clientSeed, 'my lucky seed');
    });

    test('deleteMe is DELETE /v1/me', () async {
      await api.deleteMe();
      final rec = server.requests.single;
      expect([rec.method, rec.path], ['DELETE', '/v1/me']);
    });

    test('session carries an unacked round when one exists', () async {
      final res = server.settleDirect(acct, [Bet(BetSpot.straight(5), 10)]);
      final s = await api.session();
      expect(s.unacked, res);
      expect(s.lastResults, [res.pocket]);
    });
  });

  group('ApiError parsing', () {
    test(
      'a flat {code, message, details} body becomes an ApiException',
      () async {
        final api = _api(
          MockClient(
            (_) async => _err(
              422,
              ApiErrorCode.insufficientBalance,
              details: {'available': 1500},
            ),
          ),
        );
        final e = await _thrown(api.session) as ApiException;
        expect(e.status, 422);
        expect(e.error.code, ApiErrorCode.insufficientBalance);
        expect(e.error.message, 'm');
        expect(e.error.details, {'available': 1500});
        expect(e.retryAfter, isNull);
        expect(e.transient, isFalse);
      },
    );

    test(
      'every method surfaces HTTP errors as ApiException (401 on session)',
      () async {
        final server = FakeServer();
        final api = _api(server.client)..token = 'x' * 43;
        final e = await _thrown(api.session) as ApiException;
        expect(e.status, 401);
        expect(e.error.code, ApiErrorCode.unauthenticated);
        expect(e.transient, isFalse);
      },
    );

    test('an error code from a newer server decodes to unknown', () async {
      final api = _api(
        MockClient(
          (_) async => http.Response(
            jsonEncode({'code': 'brand_new', 'message': 'x'}),
            409,
            headers: {'content-type': 'application/json'},
          ),
        ),
      );
      final e = await _thrown(api.session) as ApiException;
      expect(e.error.code, ApiErrorCode.unknown);
    });

    test(
      'Retry-After seconds on a 503 become retryAfter and the error is transient',
      () async {
        final api = _api(
          MockClient(
            (_) async => _err(
              503,
              ApiErrorCode.unavailable,
              headers: {'retry-after': '7'},
            ),
          ),
        );
        final e = await _thrown(api.session) as ApiException;
        expect(e.status, 503);
        expect(e.retryAfter, const Duration(seconds: 7));
        expect(e.transient, isTrue);
      },
    );

    test('Retry-After on a 429 rate_limited is parsed and transient', () async {
      final api = _api(
        MockClient(
          (_) async => _err(
            429,
            ApiErrorCode.rateLimited,
            headers: {'retry-after': '3'},
          ),
        ),
      );
      final e = await _thrown(api.session) as ApiException;
      expect(e.retryAfter, const Duration(seconds: 3));
      expect(e.transient, isTrue);
    });

    test('a 429 without Retry-After has a null retryAfter', () async {
      final api = _api(
        MockClient((_) async => _err(429, ApiErrorCode.rateLimited)),
      );
      final e = await _thrown(api.session) as ApiException;
      expect(e.retryAfter, isNull);
    });
  });

  group('ApiException.transient', () {
    bool t(int status, ApiErrorCode code) => ApiException(
      ApiError(code: code, message: 'm'),
      status: status,
    ).transient;

    test('5xx, unavailable and rate_limited are transient', () {
      expect(t(500, ApiErrorCode.unknown), isTrue);
      expect(t(502, ApiErrorCode.unknown), isTrue);
      expect(t(503, ApiErrorCode.unavailable), isTrue);
      expect(t(429, ApiErrorCode.rateLimited), isTrue);
      expect(t(400, ApiErrorCode.unavailable), isTrue);
    });

    test('client refusals are not transient', () {
      expect(t(401, ApiErrorCode.unauthenticated), isFalse);
      expect(t(409, ApiErrorCode.staleCommitment), isFalse);
      expect(t(409, ApiErrorCode.rulesetChanged), isFalse);
      expect(t(409, ApiErrorCode.roundInProgress), isFalse);
      expect(t(422, ApiErrorCode.insufficientBalance), isFalse);
      expect(t(422, ApiErrorCode.spotLimit), isFalse);
      expect(t(422, ApiErrorCode.tableLimit), isFalse);
      expect(t(400, ApiErrorCode.invalidBet), isFalse);
      expect(t(422, ApiErrorCode.topupNotEligible), isFalse);
      expect(t(426, ApiErrorCode.upgradeRequired), isFalse);
    });
  });

  group('NetworkException', () {
    test(
      'a socket error becomes NetworkException carrying the cause',
      () async {
        final api = _api(
          MockClient((_) async => throw const SocketException('down')),
        );
        final e = await _thrown(api.session) as NetworkException;
        expect(e.cause, isA<SocketException>());
      },
    );

    test('an http ClientException becomes NetworkException', () async {
      final api = _api(
        MockClient((_) async => throw http.ClientException('reset')),
      );
      expect(await _thrown(() => api.ack('x')), isA<NetworkException>());
    });

    test('NetworkException applies to every method, e.g. spin', () async {
      final server = FakeServer();
      final acct = server.createAccount();
      server.networkDown = true;
      final api = _api(server.client)..token = acct.token;
      final req = server.requestFor(acct, [Bet(BetSpot.straight(1), 10)]);
      expect(await _thrown(() => api.spin(req)), isA<NetworkException>());
    });

    test(
      'a request that never answers times out as NetworkException',
      () async {
        final api = _api(
          MockClient((_) => Completer<http.Response>().future),
          timeout: const Duration(milliseconds: 50),
        );
        expect(await _thrown(api.session), isA<NetworkException>());
      },
    );

    test(
      'a non-JSON error body (HTML 502) is a NetworkException, not an ApiException',
      () async {
        final api = _api(
          MockClient(
            (_) async => http.Response('<html>Bad Gateway</html>', 502),
          ),
        );
        expect(await _thrown(api.session), isA<NetworkException>());
      },
    );

    test('an empty error body is a NetworkException', () async {
      final api = _api(MockClient((_) async => http.Response('', 503)));
      expect(await _thrown(api.session), isA<NetworkException>());
    });
  });
}
