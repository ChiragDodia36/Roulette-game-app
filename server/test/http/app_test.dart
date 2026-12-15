import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart' show PgException;
import 'package:roulette_protocol/roulette_protocol.dart';
import 'package:roulette_server/src/config.dart';
import 'package:roulette_server/src/game/game_api.dart';
import 'package:roulette_server/src/http/app.dart';
import 'package:roulette_server/src/log.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import '../support/fake_game_api.dart';

const origin = 'https://tableside.example';
const json = {'content-type': 'application/json'};

void main() {
  late FakeGameApi api;
  late List<String> logs;
  late DateTime clock;
  late Handler handler;

  setUp(() {
    api = FakeGameApi();
    logs = [];
    clock = DateTime.utc(2026, 12, 13);
    handler = buildHandler(
      api,
      const Config(
        allowedOrigins: {origin},
        version: '9.9.9',
        clientIpSource: ClientIpSource.xffRight(1),
      ),
      log: Log(sink: logs.add, now: () => clock),
      now: () => clock,
    );
  });

  Future<Response> send(
    String method,
    String path, {
    Object? body,
    String? rawBody,
    Map<String, String> headers = const {},
    String? token,
    String ip = '1.1.1.1',
    bool jsonType = true,
  }) async => handler(
    Request(
      method,
      Uri.parse('http://localhost$path'),
      headers: {
        'x-forwarded-for': ip,
        if (token != null) 'authorization': 'Bearer $token',
        if ((body != null || rawBody != null) && jsonType) ...json,
        ...headers,
      },
      body: rawBody ?? (body == null ? null : jsonEncode(body)),
    ),
  );

  Future<Object?> read(Response r) async => jsonDecode(await r.readAsString());

  Future<Response> authed(String method, String path, {Object? body}) =>
      send(method, path, token: validToken, body: body);

  group('routes', () {
    test('healthz', () async {
      final r = await send('GET', '/healthz');
      expect(r.statusCode, 200);
      expect(await read(r), {'ok': true, 'version': '9.9.9'});
      expect(r.headers['x-request-id'], hasLength(8));
    });

    test('readyz', () async {
      expect((await send('GET', '/readyz')).statusCode, 200);
      api.isReady = false;
      final r = await send('GET', '/readyz');
      expect(r.statusCode, 503);
      expect((await read(r) as Map)['code'], 'unavailable');
    });

    test('create device', () async {
      final r = await send('POST', '/v1/devices');
      expect(r.statusCode, 201);
      final b = await read(r) as Map<String, Object?>;
      expect(DeviceCreated.fromJson(b['device']).token, validToken);
      expect(b['recoveryPhrase'], phrase);
    });

    test('recover', () async {
      final r = await send(
        'POST',
        '/v1/devices/recover',
        body: {'phrase': '  $phrase '},
      );
      expect(r.statusCode, 200);
      expect(DeviceCreated.fromJson(await read(r)).deviceId, accountId);
      expect(api.lastPhrase, phrase);
      for (final bad in [
        <String, Object?>{},
        {'phrase': 5},
        {'phrase': ' '},
      ]) {
        final x = await send('POST', '/v1/devices/recover', body: bad);
        expect(x.statusCode, 400);
      }
    });

    test('session', () async {
      final r = await authed('GET', '/v1/session');
      expect(r.statusCode, 200);
      expect(SessionResponse.fromJson(await read(r)).balance, 9990);
    });

    test('spin', () async {
      final r = await authed(
        'POST',
        '/v1/rounds',
        body: sampleRequest.toJson(),
      );
      expect(r.statusCode, 200);
      expect(RoundResponse.fromJson(await read(r)), sampleRound);
      expect(api.lastRequest, sampleRequest);
    });

    test('spin with a bad body is 400 invalid_bet', () async {
      final r = await authed('POST', '/v1/rounds', body: {'roundId': 'x'});
      expect(r.statusCode, 400);
      expect((await read(r) as Map)['code'], 'invalid_bet');
      expect(api.calls['spin'], isNull);
      final bad = await send(
        'POST',
        '/v1/rounds',
        token: validToken,
        rawBody: '{nope',
      );
      expect(bad.statusCode, 400);
    });

    test('ack', () async {
      final r = await authed('POST', '/v1/rounds/$roundId/ack');
      expect(r.statusCode, 204);
      expect(api.lastAckId, roundId);
      final junk = await authed('POST', '/v1/rounds/not-a-uuid/ack');
      expect(junk.statusCode, 204);
      expect(api.calls['ack'], 1);
    });

    test('history', () async {
      final r = await authed('GET', '/v1/rounds?before=c0&limit=5');
      expect(r.statusCode, 200);
      expect(HistoryPage.fromJson(await read(r)).nextCursor, 'c1');
      expect((api.lastBefore, api.lastLimit), ('c0', 5));
      await authed('GET', '/v1/rounds');
      expect((api.lastBefore, api.lastLimit), (null, 20));
      for (final q in ['limit=0', 'limit=101', 'limit=x', 'before=']) {
        expect((await authed('GET', '/v1/rounds?$q')).statusCode, 400);
      }
    });

    test('stats', () async {
      final r = await authed('GET', '/v1/stats');
      expect(StatsResponse.fromJson(await read(r)).rounds, 1);
    });

    test('client seed', () async {
      final r = await authed(
        'PUT',
        '/v1/client-seed',
        body: {'clientSeed': 'hello'},
      );
      expect(r.statusCode, 204);
      final bad = await authed(
        'PUT',
        '/v1/client-seed',
        body: {'clientSeed': ''},
      );
      expect(bad.statusCode, 400);
    });

    test('topup', () async {
      final r = await authed('POST', '/v1/topup', body: {'topupId': roundId});
      expect(r.statusCode, 200);
      expect(TopupResponse.fromJson(await read(r)).granted, 1000);
      final bad = await send('POST', '/v1/topup', token: validToken);
      expect(bad.statusCode, 400);
    });

    test('delete me', () async {
      expect((await authed('DELETE', '/v1/me')).statusCode, 204);
      expect(api.calls['deleteMe'], 1);
    });

    test('ruleset', () async {
      final r = await send('GET', '/v1/rulesets/eu-std-1');
      expect(r.statusCode, 200);
      expect((await read(r) as Map)['id'], 'eu-std-1');
      final missing = await send('GET', '/v1/rulesets/nope');
      expect(missing.statusCode, 404);
      expect(
        (await read(missing) as Map).keys,
        containsAll(['code', 'message']),
      );
    });

    test('unknown route is a JSON 404', () async {
      final r = await send('GET', '/nope');
      expect(r.statusCode, 404);
      expect((await read(r) as Map)['message'], isNotEmpty);
    });
  });

  group('error mapping', () {
    const expected = {
      ApiErrorCode.unauthenticated: 401,
      ApiErrorCode.rateLimited: 429,
      ApiErrorCode.staleCommitment: 409,
      ApiErrorCode.rulesetChanged: 409,
      ApiErrorCode.roundInProgress: 409,
      ApiErrorCode.insufficientBalance: 422,
      ApiErrorCode.spotLimit: 422,
      ApiErrorCode.tableLimit: 422,
      ApiErrorCode.invalidBet: 422,
      ApiErrorCode.topupNotEligible: 422,
      ApiErrorCode.upgradeRequired: 426,
      ApiErrorCode.unavailable: 503,
      ApiErrorCode.unknown: 418,
    };
    for (final e in expected.entries) {
      test(e.key.wire, () async {
        api.failWith = ApiFailure(
          e.key,
          'msg',
          status: 418,
          details: {'available': 120},
        );
        final r = await authed('GET', '/v1/session');
        expect(r.statusCode, e.value);
        expect(await read(r), {
          'code': e.key.wire,
          'message': 'msg',
          'details': {'available': 120},
        });
        if (e.key == ApiErrorCode.rateLimited) {
          expect(r.headers['retry-after'], '1');
        }
      });
    }
  });

  group('cors', () {
    test('allowed origin gets exact headers, no credentials', () async {
      final r = await send('GET', '/healthz', headers: {'origin': origin});
      expect(r.headers['access-control-allow-origin'], origin);
      expect(r.headers['vary'], 'Origin');
      expect(
        r.headers.containsKey('access-control-allow-credentials'),
        isFalse,
      );
    });

    test('preflight', () async {
      final r = await send(
        'OPTIONS',
        '/v1/rounds',
        headers: {'origin': origin, 'access-control-request-method': 'POST'},
      );
      expect(r.statusCode, 204);
      expect(r.headers['access-control-allow-origin'], origin);
      expect(r.headers['access-control-allow-methods'], contains('PUT'));
      expect(
        r.headers['access-control-allow-headers'],
        'Authorization, Content-Type',
      );
      expect(api.totalCalls, 0);
    });

    test('disallowed origin gets no CORS headers', () async {
      for (final method in ['GET', 'OPTIONS']) {
        final r = await send(
          method,
          '/healthz',
          headers: {'origin': 'https://evil.example'},
        );
        expect(
          r.headers.keys.where((k) => k.startsWith('access-control')),
          isEmpty,
        );
      }
    });

    test('errors carry CORS headers too', () async {
      final r = await send('GET', '/v1/session', headers: {'origin': origin});
      expect(r.statusCode, 401);
      expect(r.headers['access-control-allow-origin'], origin);
    });

    test('wildcard origins are refused by config', () {
      expect(
        () => Config.fromEnv({'ALLOWED_ORIGINS': '*'}),
        throwsFormatException,
      );
      expect(
        Config.fromEnv({
          'ALLOWED_ORIGINS': 'https://a.example, https://b.example',
        }).allowedOrigins,
        {'https://a.example', 'https://b.example'},
      );
    });
  });

  group('body limits', () {
    final big = jsonEncode({'x': 'a' * 17000});

    test('streamed body over 16 KB is 413', () async {
      final r = await send(
        'POST',
        '/v1/topup',
        token: validToken,
        rawBody: big,
      );
      expect(r.statusCode, 413);
      expect(api.calls['topup'], isNull);
    });

    test('declared content-length over 16 KB is 413', () async {
      final r = await handler(
        Request(
          'POST',
          Uri.parse('http://localhost/v1/topup'),
          headers: {
            'authorization': 'Bearer $validToken',
            'content-type': 'application/json',
            'content-length': '17000',
          },
          body: Stream.value(utf8.encode('{}')),
        ),
      );
      expect(r.statusCode, 413);
    });

    test('exactly 16 KB passes the limit', () async {
      final r = await send(
        'POST',
        '/v1/topup',
        token: validToken,
        rawBody: '{"topupId":"${'a' * (16 * 1024 - 15)}"}',
      );
      expect(r.statusCode, 400);
    });

    test('wrong content type is 415', () async {
      final r = await send(
        'POST',
        '/v1/topup',
        token: validToken,
        rawBody: '{}',
        jsonType: false,
        headers: {'content-type': 'text/plain'},
      );
      expect(r.statusCode, 415);
      expect((await read(r) as Map)['code'], 'unknown');
    });
  });

  group('auth', () {
    test('missing, malformed and unknown tokens are 401', () async {
      final cases = <Map<String, String>>[
        {},
        {'authorization': 'Basic abc'},
        {'authorization': 'Bearer short'},
        {'authorization': 'Bearer ${'A' * 44}'},
        {'authorization': 'bearer $validToken'},
        {'authorization': 'Bearer $unknownToken'},
      ];
      for (final h in cases) {
        final r = await send('GET', '/v1/session', headers: h);
        expect(r.statusCode, 401, reason: '$h');
        final text = await r.readAsString();
        expect(jsonDecode(text), containsPair('code', 'unauthenticated'));
        expect(text, isNot(contains(unknownToken)));
      }
      expect(api.calls['session'], isNull);
    });

    test('public routes need no token', () async {
      expect((await send('GET', '/v1/rulesets/eu-std-1')).statusCode, 200);
      expect((await send('POST', '/v1/devices')).statusCode, 201);
    });
  });

  group('rate limits', () {
    test('rounds: burst 3, then 429 with Retry-After, refill 1.5 s', () async {
      Future<Response> spin() =>
          authed('POST', '/v1/rounds', body: sampleRequest.toJson());
      for (var i = 0; i < 3; i++) {
        expect((await spin()).statusCode, 200);
      }
      final r = await spin();
      expect(r.statusCode, 429);
      expect(r.headers['retry-after'], '2');
      expect((await read(r) as Map)['code'], 'rate_limited');
      clock = clock.add(const Duration(milliseconds: 1500));
      expect((await spin()).statusCode, 200);
    });

    test('account: 60 requests, then 429, refills 1 per second', () async {
      for (var i = 0; i < 60; i++) {
        expect((await authed('GET', '/v1/stats')).statusCode, 200);
      }
      expect((await authed('GET', '/v1/stats')).statusCode, 429);
      clock = clock.add(const Duration(seconds: 1));
      expect((await authed('GET', '/v1/stats')).statusCode, 200);
    });

    test('ip: 300 requests, per address; healthz exempt', () async {
      for (var i = 0; i < 300; i++) {
        await send('GET', '/v1/rulesets/eu-std-1');
      }
      final r = await send('GET', '/v1/rulesets/eu-std-1');
      expect(r.statusCode, 429);
      expect(r.headers['retry-after'], '1');
      expect(
        (await send('GET', '/v1/rulesets/eu-std-1', ip: '2.2.2.2')).statusCode,
        200,
      );
      expect((await send('GET', '/healthz')).statusCode, 200);
      clock = clock.add(const Duration(seconds: 1));
      expect((await send('GET', '/v1/rulesets/eu-std-1')).statusCode, 200);
    });

    test('device creation: burst 30, then 1 per 2 minutes per ip', () async {
      for (var i = 0; i < 30; i++) {
        expect((await send('POST', '/v1/devices')).statusCode, 201);
      }
      final r = await send('POST', '/v1/devices');
      expect(r.statusCode, 429);
      expect(int.parse(r.headers['retry-after']!), inInclusiveRange(1, 120));
      expect(
        (await send('POST', '/v1/devices', ip: '3.3.3.3')).statusCode,
        201,
      );
      clock = clock.add(const Duration(minutes: 2));
      expect((await send('POST', '/v1/devices')).statusCode, 201);
    });
  });

  group('health', () {
    test('healthz makes zero GameApi calls, readyz calls ready()', () async {
      for (var i = 0; i < 3; i++) {
        await send('GET', '/healthz');
      }
      expect(api.totalCalls, 0);
      await send('GET', '/readyz');
      expect(api.calls, {'ready': 1});
    });
  });

  group('unavailable (503)', () {
    final errors = <String, Object>{
      'PgException': PgException('Connection closed'),
      'SocketException': const SocketException('refused'),
      'TimeoutException': TimeoutException('slow'),
      'HandshakeException': const HandshakeException('tls'),
    };
    for (final e in errors.entries) {
      test(e.key, () async {
        api.crashWith = e.value;
        final r = await send('POST', '/v1/devices');
        expect(r.statusCode, 503);
        expect(r.headers['retry-after'], '2');
        expect(await read(r), containsPair('code', 'unavailable'));
      });
    }

    test('a genuine bug stays 500', () async {
      api.crashWith = StateError('bug');
      expect((await send('POST', '/v1/devices')).statusCode, 500);
    });
  });

  group('malformed content type', () {
    for (final ct in ['', ';', 'application/json;', 'a/b;c', 'x"']) {
      test('"$ct" with a body is 415', () async {
        final r = await send(
          'POST',
          '/v1/topup',
          token: validToken,
          rawBody: '{}',
          jsonType: false,
          headers: {'content-type': ct},
        );
        expect(r.statusCode, 415);
      });
    }

    test('malformed content type with no body is not a 500', () async {
      final r = await send(
        'POST',
        '/v1/topup',
        token: validToken,
        headers: {'content-type': ';'},
      );
      expect(r.statusCode, 400);
    });
  });

  group('secrets and 500s', () {
    test('uncaught errors are a bare 500', () async {
      api.crashWith = StateError('db exploded at stack frame');
      final r = await send('POST', '/v1/devices');
      expect(r.statusCode, 500);
      expect(await read(r), {
        'code': 'unavailable',
        'message': 'Something went wrong.',
      });
    });

    test('tokens, seeds and phrases never reach logs or bodies', () async {
      final seed = 'f0' * 32;
      final bodies = <String>[];
      Future<void> run(Future<Response> f) async =>
          bodies.add(await (await f).readAsString());

      await run(send('GET', '/v1/session', token: unknownToken));
      await run(
        send('GET', '/v1/session', headers: {'authorization': 'Bearer $seed'}),
      );
      await run(
        send(
          'POST',
          '/v1/devices/recover',
          body: {'phrase': phrase, 'seed': seed},
        ),
      );
      await run(
        send(
          'POST',
          '/v1/rounds',
          token: validToken,
          body: {'seed': seed, 'phrase': phrase, 't': unknownToken},
        ),
      );
      await run(
        send(
          'POST',
          '/v1/topup',
          token: validToken,
          rawBody: '{"x":"$seed $phrase"',
          headers: json,
        ),
      );
      await run(send('GET', '/v1/rulesets/$seed'));
      api.crashWith = StateError('boom $unknownToken $seed $phrase');
      await run(send('POST', '/v1/devices'));

      final everything = [...logs, ...bodies].join('\n');
      expect(everything, isNot(contains(unknownToken)));
      expect(logs.join('\n'), isNot(contains(validToken)));
      expect(everything, isNot(contains(seed)));
      expect(everything, isNot(contains('abandon ability')));
      expect(everything, isNot(contains('/v1/rulesets/$seed')));
      final errorLine = logs
          .map((l) => jsonDecode(l) as Map)
          .firstWhere((m) => m['level'] == 'error');
      expect(errorLine['type'], 'StateError');
      expect(errorLine['detail'], contains('[redacted]'));
      expect(logs, hasLength(greaterThan(6)));
    });

    test('request lines carry method, template, status, ms and id', () async {
      await send('GET', '/v1/rulesets/eu-std-1');
      final line = jsonDecode(logs.single) as Map;
      expect(line, containsPair('route', '/v1/rulesets/{id}'));
      expect(line, containsPair('method', 'GET'));
      expect(line, containsPair('status', 200));
      expect(line['id'], hasLength(8));
      expect(line['ms'], isA<int>());
    });
  });
}
