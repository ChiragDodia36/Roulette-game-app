import 'dart:async';
import 'dart:convert';

import 'package:roulette_engine/roulette_engine.dart';
import 'package:roulette_protocol/roulette_protocol.dart';
import 'package:roulette_server/src/db/database.dart';
import 'package:roulette_server/src/game/pg_game_api.dart';
import 'package:test/test.dart';

import '../support/counting_db.dart';
import '../support/http_harness.dart';
import '../support/pg_harness.dart';
import '../support/test_db.dart';

final _red = even(BetKind.red);
final _hex64 = RegExp(r'[0-9a-f]{64}');
const _abandon11About =
    'abandon abandon abandon abandon abandon abandon abandon abandon abandon '
    'abandon abandon about';
const _badChecksum =
    'abandon abandon abandon abandon abandon abandon abandon abandon abandon '
    'abandon abandon abandon';

/// A server with a counting database in front of Postgres.
final class Rig {
  Rig(Database db) : counting = CountingDb(db.url), raw = db {
    api = makeApi(counting);
    http = Http(api, seedKey: testSeedKey);
  }

  final CountingDb counting;
  final Database raw;
  late final PgGameApi api;
  late final Http http;

  Future<void> close() => counting.close();

  /// Creates a device over HTTP.
  Future<({DeviceCreated device, String phrase})> create({
    String ip = '10.0.0.1',
  }) async {
    final r = await http.call('POST', '/v1/devices', ip: ip);
    expect(r.status, 201, reason: r.raw);
    return (
      device: DeviceCreated.fromJson(r.map['device']),
      phrase: r.map['recoveryPhrase']! as String,
    );
  }

  Future<SessionResponse> session(String token) async {
    final r = await http.call('GET', '/v1/session', token: token);
    expect(r.status, 200, reason: r.raw);
    return SessionResponse.fromJson(r.json);
  }

  /// Builds and sends the next correct spin. Returns request and reply.
  Future<(RoundRequest, Reply)> spin(
    String token, {
    List<BetDto>? bets,
    String? id,
  }) async {
    final s = await session(token);
    final req = RoundRequest(
      roundId: id ?? newRoundId(),
      expectedCommitment: s.commitment,
      expectedNonce: s.nonce,
      clientSeed: s.clientSeed,
      rulesetId: Ruleset.standardId,
      laPartage: true,
      bets: bets ?? [bet(_red, 100)],
      appVersion: '1.0.0+1',
    );
    http.advance(const Duration(seconds: 2));
    return (
      req,
      await http.call('POST', '/v1/rounds', token: token, body: req.toJson()),
    );
  }
}

void rigTest(String name, Future<void> Function(Rig rig) body) {
  dbTest(name, (db) async {
    final rig = Rig(db);
    try {
      await body(rig);
    } finally {
      await rig.close();
    }
  });
}

void main() {
  group('full round trip', () {
    rigTest('device, session, spin, replay, ack, history, stats, delete', (
      rig,
    ) async {
      final http = rig.http;
      final made = await rig.create();
      final token = made.device.token;
      expect(made.device.token, hasLength(43));
      expect(made.phrase.split(' '), hasLength(12));

      final s0 = await rig.session(token);
      expect(s0.balance, 10000);
      expect(s0.nonce, 0);
      expect(s0.unacked, isNull);
      expect(s0.lastResults, isEmpty);
      expect(s0.ruleset.id, Ruleset.standardId);
      expect(s0.schemaVersion, protocolSchemaVersion);

      final (req, first) = await rig.spin(token);
      expect(first.status, 200, reason: first.raw);
      final res = RoundResponse.fromJson(first.json);
      expect(verifyRound(req, res).ok, isTrue);
      expect(res.balance, 10000 + res.net);
      expect(res.nonce, 0);
      expect(res.commitment, s0.commitment);
      expect(first.headers['content-type'], contains('application/json'));
      expect(first.headers['cache-control'], 'no-store');

      http.advance(const Duration(seconds: 2));
      final replay = await http.call(
        'POST',
        '/v1/rounds',
        token: token,
        body: req.toJson(),
      );
      expect(replay.status, 200);
      expect(replay.json, first.json, reason: 'replay is the stored response');

      http.advance(const Duration(seconds: 2));
      final changed = RoundRequest(
        roundId: req.roundId,
        expectedCommitment: req.expectedCommitment,
        expectedNonce: req.expectedNonce,
        clientSeed: req.clientSeed,
        rulesetId: req.rulesetId,
        laPartage: req.laPartage,
        bets: [bet(_red, 200)],
        appVersion: req.appVersion,
      );
      final conflict = await http.call(
        'POST',
        '/v1/rounds',
        token: token,
        body: changed.toJson(),
      );
      expect(conflict.status, 409);
      expect(conflict.code, 'stale_commitment');
      expect(conflict.raw, isNot(contains(res.revealedServerSeed)));

      final s1 = await rig.session(token);
      expect(s1.nonce, 1);
      expect(s1.balance, res.balance);
      expect(s1.commitment, res.nextCommitment);
      expect(s1.unacked, res);
      expect(s1.lastResults, [res.pocket]);

      final ack = await http.call(
        'POST',
        '/v1/rounds/${req.roundId}/ack',
        token: token,
      );
      expect(ack.status, 204);
      expect(ack.raw, isEmpty);
      expect((await rig.session(token)).unacked, isNull);
      expect(
        (await http.call(
          'POST',
          '/v1/rounds/${newRoundId()}/ack',
          token: token,
        )).status,
        204,
        reason: 'an unknown round id is a no-op',
      );
      expect(
        (await http.call(
          'POST',
          '/v1/rounds/not-a-uuid/ack',
          token: token,
        )).status,
        204,
      );

      final requests = {req.roundId: req};
      for (var i = 0; i < 4; i++) {
        final (r, reply) = await rig.spin(
          token,
          bets: [bet(BetSpot.straight(i + 1), 10)],
        );
        expect(reply.status, 200, reason: reply.raw);
        requests[r.roundId] = r;
      }

      final seen = <String>[];
      String? cursor;
      final pageSizes = <int>[];
      do {
        final q = cursor == null
            ? '/v1/rounds?limit=2'
            : '/v1/rounds?limit=2&before=$cursor';
        final page = await http.call('GET', q, token: token);
        expect(page.status, 200, reason: page.raw);
        final h = HistoryPage.fromJson(page.json);
        pageSizes.add(h.rounds.length);
        for (final r in h.rounds) {
          expect(verifyRound(requests[r.roundId]!, r).ok, isTrue);
          seen.add(r.roundId);
        }
        cursor = h.nextCursor;
      } while (cursor != null);
      expect(pageSizes, [2, 2, 1]);
      expect(seen.toSet(), hasLength(5), reason: 'no duplicates across pages');
      expect(seen.last, req.roundId, reason: 'newest first, oldest last');
      expect(seen.toSet(), requests.keys.toSet());

      final all = HistoryPage.fromJson(
        (await http.call('GET', '/v1/rounds?limit=100', token: token)).json,
      );
      expect(all.rounds.map((r) => r.nonce), [4, 3, 2, 1, 0]);
      expect(all.nextCursor, isNull);

      final stats = StatsResponse.fromJson(
        (await http.call('GET', '/v1/stats', token: token)).json,
      );
      expect(stats.rounds, 5);
      expect(stats.totalStaked, 100 + 4 * 10);
      expect(
        stats.totalReturned,
        all.rounds.fold<int>(0, (a, r) => a + r.totalReturned),
      );
      expect(stats.pocketCounts.reduce((a, b) => a + b), 5);

      final seed = await http.call(
        'PUT',
        '/v1/client-seed',
        token: token,
        body: {'clientSeed': 'my lucky phrase'},
      );
      expect(seed.status, 204);
      expect((await rig.session(token)).clientSeed, 'my lucky phrase');

      final topup = await http.call(
        'POST',
        '/v1/topup',
        token: token,
        body: {'topupId': newRoundId()},
      );
      expect(topup.status, 422);
      expect(topup.code, 'topup_not_eligible');

      final rules = await http.call(
        'GET',
        '/v1/rulesets/${Ruleset.standardId}',
      );
      expect(rules.status, 200);
      expect(Ruleset.fromJson(rules.json), Ruleset.standard);
      expect((await http.call('GET', '/v1/rulesets/nope')).status, 404);

      final other = await rig.create(ip: '10.0.0.2');
      final del = await http.call('DELETE', '/v1/me', token: token);
      expect(del.status, 204);
      expect((await http.call('GET', '/v1/session', token: token)).status, 401);
      expect(
        (await http.call(
          'POST',
          '/v1/devices/recover',
          body: {'phrase': made.phrase},
        )).status,
        401,
        reason: 'the recovery phrase died with the account',
      );
      final id = made.device.deviceId;
      for (final t in [
        'accounts',
        'seeds',
        'rounds',
        'ledger',
        'audit_events',
      ]) {
        final col = t == 'accounts' ? 'id' : 'account_id';
        expect(
          await scalar(rig.raw, 'SELECT count(*) FROM $t WHERE $col = \$1', [
            id,
          ]),
          0,
          reason: 'no $t rows left after DELETE /v1/me',
        );
      }
      expect(await scalar(rig.raw, r'SELECT count(*) FROM round_bets'), 0);
      expect((await rig.session(other.device.token)).balance, 10000);
    });

    rigTest('request validation answers 4xx and never reaches settlement', (
      rig,
    ) async {
      final http = rig.http;
      final made = await rig.create();
      final token = made.device.token;
      final s = await rig.session(token);
      Map<String, Object?> body({Object? bets}) => {
        'roundId': newRoundId(),
        'expectedCommitment': s.commitment,
        'expectedNonce': 0,
        'clientSeed': s.clientSeed,
        'rulesetId': Ruleset.standardId,
        'laPartage': true,
        'bets': bets ?? [bet(_red, 100).toJson()],
        'appVersion': '1.0.0+1',
      };
      final snap = await snapshot(rig.raw, made.device.deviceId);
      Future<Reply> post(Object? b, {Map<String, String>? headers}) {
        http.advance(const Duration(seconds: 2));
        return http.call(
          'POST',
          '/v1/rounds',
          token: token,
          body: b,
          headers: headers ?? const {},
        );
      }

      final all = BetSpot.allSpots();
      final tooMany = [
        for (final sp in all) bet(sp, 10).toJson(),
        bet(_red, 10).toJson(),
      ];
      expect(tooMany, hasLength(158));
      final cases = <String, Object?>{
        '158 bets': body(bets: tooMany),
        'duplicate spot': body(
          bets: [bet(_red, 10).toJson(), bet(_red, 20).toJson()],
        ),
        'zero amount': body(bets: [bet(_red, 0).toJson()]),
        'negative amount': body(bets: [bet(_red, -10).toJson()]),
        'fractional amount': body(
          bets: [
            {'spot': _red.id, 'amount': 10.5},
          ],
        ),
        'amount as string': body(
          bets: [
            {'spot': _red.id, 'amount': '10'},
          ],
        ),
        'unknown spot': body(
          bets: [
            {'spot': 'straight:37', 'amount': 10},
          ],
        ),
        'garbage spot': body(
          bets: [
            {'spot': 'x' * 70, 'amount': 10},
          ],
        ),
        'no bets': body(bets: <Object?>[]),
        'bets is not a list': body(bets: 'red'),
        'missing roundId': {...body()}..remove('roundId'),
        'roundId not a v4 uuid': {...body(), 'roundId': 'x'},
        'uppercase roundId': {...body(), 'roundId': newRoundId().toUpperCase()},
        'client seed with spaces': {...body(), 'clientSeed': ' lucky '},
        'empty client seed': {...body(), 'clientSeed': ''},
        '65 rune client seed': {...body(), 'clientSeed': 'a' * 65},
        'body is a list': <Object?>[],
        'body is null': null,
      };
      for (final e in cases.entries) {
        final r = await post(e.value);
        expect(r.status, 400, reason: '${e.key}: ${r.raw}');
        expect(r.code, 'invalid_bet', reason: e.key);
        expect(r.status, isNot(500));
      }
      final notJson = await post(null);
      expect(notJson.status, anyOf(400));
      final raw = await http.call(
        'POST',
        '/v1/rounds',
        token: token,
        rawBody: '{nope',
      );
      expect(raw.status, 400);
      final text = await post(body(), headers: {'content-type': 'text/plain'});
      expect(text.status, 415);
      final big = await http.call(
        'POST',
        '/v1/rounds',
        token: token,
        rawBody: jsonEncode({'pad': 'x' * (16 * 1024 + 1)}),
      );
      expect(big.status, 413);

      expect(
        await snapshot(rig.raw, made.device.deviceId),
        snap,
        reason: 'no refused request may change state',
      );
    });

    rigTest('157 spots over HTTP settle and the body stays inside 16 KB', (
      rig,
    ) async {
      final made = await rig.create();
      final (req, r) = await rig.spin(
        made.device.token,
        bets: [for (final sp in BetSpot.allSpots()) bet(sp, 10)],
      );
      expect(jsonEncode(req.toJson()).length, lessThan(16 * 1024));
      expect(r.status, 200, reason: r.raw);
      expect(verifyRound(req, RoundResponse.fromJson(r.json)).ok, isTrue);
    });

    rigTest('history rejects a bad limit or cursor with 400', (rig) async {
      final made = await rig.create();
      final t = made.device.token;
      for (final q in [
        'limit=0',
        'limit=101',
        'limit=-1',
        'limit=abc',
        'before=',
        'before=%%%',
        'before=${'A' * 300}',
        'before=Zm9v',
      ]) {
        final r = await rig.http.call('GET', '/v1/rounds?$q', token: t);
        expect(r.status, 400, reason: q);
      }
      expect(
        (await rig.http.call('GET', '/v1/rounds?limit=100', token: t)).status,
        200,
      );
    });
  });

  group('token auth', () {
    rigTest('missing, malformed, wrong, deleted and rotated tokens are 401', (
      rig,
    ) async {
      final http = rig.http;
      final made = await rig.create();
      final token = made.device.token;

      final routes = <(String, String, Object?)>[
        ('GET', '/v1/session', null),
        ('POST', '/v1/rounds', {'roundId': 'x'}),
        ('POST', '/v1/rounds/${newRoundId()}/ack', null),
        ('GET', '/v1/rounds', null),
        ('GET', '/v1/stats', null),
        ('PUT', '/v1/client-seed', {'clientSeed': 'a'}),
        ('POST', '/v1/topup', {'topupId': newRoundId()}),
        ('DELETE', '/v1/me', null),
      ];
      final bad = <String, Map<String, String>>{
        'no header': const {},
        'basic scheme': {'authorization': 'Basic $token'},
        'no scheme': {'authorization': token},
        'empty bearer': {'authorization': 'Bearer '},
        'short token': {'authorization': 'Bearer ${token.substring(1)}'},
        'long token': {'authorization': 'Bearer ${token}A'},
        'unknown token': {'authorization': 'Bearer ${'Z' * 43}'},
        'flipped token': {
          'authorization':
              'Bearer ${token.startsWith('A') ? 'B' : 'A'}${token.substring(1)}',
        },
        'sql in token': {'authorization': "Bearer ' OR 1=1 --${'x' * 30}"},
        'lowercase scheme': {'authorization': 'bearer $token'},
      };
      for (final (m, p, b) in routes) {
        for (final e in bad.entries) {
          final r = await http.call(m, p, body: b, headers: e.value);
          expect(r.status, 401, reason: '$m $p with ${e.key}');
          expect(r.code, 'unauthenticated');
          expect(r.raw, isNot(contains(token)));
          http.advance(const Duration(minutes: 1));
        }
      }
      expect(
        (await rig.session(token)).balance,
        10000,
        reason: 'none of that touched the account',
      );

      final rotated = await http.call(
        'POST',
        '/v1/devices/recover',
        body: {'phrase': made.phrase},
      );
      expect(rotated.status, 200);
      final fresh = DeviceCreated.fromJson(rotated.json);
      expect(fresh.deviceId, made.device.deviceId);
      expect(fresh.token, isNot(token));
      expect((await http.call('GET', '/v1/session', token: token)).status, 200);
      final (_, oldSpin) = await rig.spin(fresh.token);
      expect(oldSpin.status, 200);
      http.advance(const Duration(seconds: 2));
      expect(
        (await http.call(
          'POST',
          '/v1/rounds',
          token: token,
          body: {'roundId': newRoundId()},
        )).status,
        400,
      );
      expect((await rig.session(fresh.token)).nonce, 1, reason: 'data kept');

      expect(
        (await http.call('DELETE', '/v1/me', token: fresh.token)).status,
        204,
      );
      for (final t in [token, fresh.token]) {
        expect((await http.call('GET', '/v1/session', token: t)).status, 401);
      }
    });

    rigTest('a recovery phrase with a bad checksum is 401 without a database '
        'hit', (rig) async {
      final made = await rig.create();
      final before = rig.counting.queries;
      for (final phrase in [
        _badChecksum,
        'one two three',
        'zzzz ' * 12,
        'abandon ' * 13,
        made.phrase.split(' ').reversed.join(' '),
      ]) {
        final r = await rig.http.call(
          'POST',
          '/v1/devices/recover',
          body: {'phrase': phrase},
        );
        expect(r.status, 401, reason: phrase);
        expect(r.code, 'unauthenticated');
      }
      expect(
        rig.counting.queries,
        before,
        reason: 'a phrase that cannot be valid is refused before Postgres',
      );
      final unknown = await rig.http.call(
        'POST',
        '/v1/devices/recover',
        body: {'phrase': _abandon11About},
      );
      expect(unknown.status, 401);
      expect(
        rig.counting.queries,
        greaterThan(before),
        reason: 'a well-formed unknown phrase does look it up',
      );
      expect((await rig.session(made.device.token)).balance, 10000);
    });
  });

  group('no secrets in responses or logs', () {
    rigTest('tokens, phrases, the seed key and unrevealed seeds never leave '
        'except where promised', (rig) async {
      final http = rig.http;
      final tokens = <String>[];
      final phrases = <String>[];
      final openSeeds = <String>{};

      Future<void> noteOpenSeed(String id) async =>
          openSeeds.add(await openSeedHex(rig.raw, id));

      final a = await rig.create();
      tokens.add(a.device.token);
      phrases.add(a.phrase);
      await noteOpenSeed(a.device.deviceId);
      final revealed = <String>{};
      for (var i = 0; i < 4; i++) {
        final (req, r) = await rig.spin(a.device.token);
        expect(r.status, 200, reason: r.raw);
        revealed.add(RoundResponse.fromJson(r.json).revealedServerSeed);
        await noteOpenSeed(a.device.deviceId);
        expect(req.roundId, isNotEmpty);
      }
      await http.call('GET', '/v1/rounds?limit=100', token: a.device.token);
      await http.call('GET', '/v1/stats', token: a.device.token);
      await http.call(
        'PUT',
        '/v1/client-seed',
        token: a.device.token,
        body: {'clientSeed': 'phrase ${a.device.token}'},
      );

      final b = await rig.create(ip: '10.0.0.2');
      tokens.add(b.device.token);
      phrases.add(b.phrase);
      await noteOpenSeed(b.device.deviceId);

      // Hostile requests that carry secrets in places that must not be logged.
      await http.call(
        'POST',
        '/v1/rounds/${a.device.token}/ack',
        token: a.device.token,
      );
      await http.call('GET', '/v1/${a.phrase.replaceAll(' ', '/')}');
      await http.call(
        'POST',
        '/v1/rounds',
        token: a.device.token,
        rawBody: '{"roundId":"${a.device.token}","seed":"${revealed.first}"',
      );
      await http.call(
        'POST',
        '/v1/devices/recover',
        body: {'phrase': '${a.phrase} extra'},
      );
      await http.call(
        'POST',
        '/v1/devices/recover',
        body: {'phrase': _badChecksum},
      );
      await http.call('GET', '/v1/session', token: 'Q' * 43);
      final rec = await http.call(
        'POST',
        '/v1/devices/recover',
        body: {'phrase': a.phrase},
      );
      expect(rec.status, 200);
      tokens.add(DeviceCreated.fromJson(rec.json).token);
      // The old token stays valid after recovery, so clear the echoed seed.
      await http.call(
        'PUT',
        '/v1/client-seed',
        token: a.device.token,
        body: {'clientSeed': 'lucky'},
      );
      http.advance(const Duration(minutes: 5));
      await http.call('GET', '/v1/session', token: a.device.token);
      await http.call('DELETE', '/v1/me', token: b.device.token);
      await http.call('GET', '/v1/session', token: b.device.token);

      final secrets = <String>{
        ...tokens,
        ...phrases,
        testSeedKey,
        ...openSeeds,
        ...revealed,
        rig.raw.url,
        'tableside-local',
      };
      // The only bodies allowed to carry a token or a phrase.
      final issuing = {'/v1/devices', '/v1/devices/recover'};
      final revealedField = RegExp(r'"revealedServerSeed":"[0-9a-f]{64}"');
      for (final x in http.seen) {
        final carriesCredentials = issuing.contains(x.path) && x.status < 300;
        // A settled round may show its own seed, in this one field only.
        final body = x.body.replaceAll(
          revealedField,
          '"revealedServerSeed":""',
        );
        for (final s in secrets) {
          final isCredential = tokens.contains(s) || phrases.contains(s);
          if (isCredential && carriesCredentials) continue;
          expect(
            body.contains(s),
            isFalse,
            reason: '${x.method} ${x.path} ${x.status} leaked a secret',
          );
        }
        if (x.status >= 400) {
          expect(
            _hex64.hasMatch(x.body),
            isFalse,
            reason: 'error bodies carry no 64-hex value: ${x.body}',
          );
        }
      }
      expect(http.logs, isNotEmpty);
      for (final line in http.logs) {
        for (final s in secrets) {
          expect(line.contains(s), isFalse, reason: 'log line leaked: $line');
        }
        expect(
          _hex64.hasMatch(line),
          isFalse,
          reason: 'logs carry no 64-hex value: $line',
        );
        expect(
          line.contains('authorization') || line.contains('Bearer'),
          isFalse,
          reason: 'logs carry no headers',
        );
        final j = jsonDecode(line) as Map<String, Object?>;
        if (j['msg'] == 'request') {
          expect(
            j['route'],
            anyOf(startsWith('/v1/'), '/healthz', '/readyz', 'unmatched'),
            reason: 'only route templates are logged',
          );
          expect(j['route'], isNot(contains(a.device.token)));
        }
      }
    });
  });

  group('health and CORS', () {
    rigTest('/healthz makes zero database queries, even under load', (
      rig,
    ) async {
      final before = rig.counting.queries;
      final replies = await Future.wait([
        for (var i = 0; i < 400; i++) rig.http.call('GET', '/healthz'),
      ]);
      expect(replies.every((r) => r.status == 200), isTrue);
      expect(replies.first.map, {'ok': true, 'version': '9.9.9'});
      expect(rig.counting.queries, before, reason: '/healthz must not query');
      expect(rig.counting.isOpen, isFalse, reason: '/healthz must not connect');

      expect((await rig.http.call('GET', '/readyz')).status, 200);
      expect(
        rig.counting.queries,
        before + 1,
        reason: 'sanity: /readyz does reach the database',
      );
    });

    rigTest('CORS refuses a foreign origin and allows only the exact one', (
      rig,
    ) async {
      final made = await rig.create();
      final t = made.device.token;
      for (final origin in [
        'https://evil.example',
        'http://tableside.example',
        'https://tableside.example.evil.com',
        'https://sub.tableside.example',
        'https://tableside.example:8443',
        'null',
        '*',
      ]) {
        final get = await rig.http.call(
          'GET',
          '/v1/session',
          token: t,
          headers: {'origin': origin},
        );
        expect(
          get.headers.keys.where((k) => k.startsWith('access-control')),
          isEmpty,
          reason: 'GET from $origin',
        );
        final pre = await rig.http.call(
          'OPTIONS',
          '/v1/rounds',
          headers: {'origin': origin, 'access-control-request-method': 'POST'},
        );
        expect(
          pre.headers['access-control-allow-origin'],
          isNull,
          reason: origin,
        );
        expect(pre.headers['access-control-allow-methods'], isNull);
      }
      final ok = await rig.http.call(
        'GET',
        '/v1/session',
        token: t,
        headers: {'origin': allowedOrigin},
      );
      expect(ok.headers['access-control-allow-origin'], allowedOrigin);
      expect(ok.headers['access-control-allow-origin'], isNot('*'));
      expect(ok.headers['access-control-allow-credentials'], isNull);
      final pre = await rig.http.call(
        'OPTIONS',
        '/v1/rounds',
        headers: {'origin': allowedOrigin},
      );
      expect(pre.status, 204);
      expect(pre.headers['access-control-allow-origin'], allowedOrigin);
    });
  });
}
