// Smoke test against a running server: one full round, checked with the
// client verifier, then the throwaway account is deleted.
//
//   dart run tool/smoke.dart https://tableside-server.onrender.com
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:roulette_engine/roulette_engine.dart';
import 'package:roulette_protocol/roulette_protocol.dart';

Future<void> main(List<String> args) async {
  final base = Uri.parse(args.isEmpty ? 'http://localhost:8080' : args.first);
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 30);
  String? token;

  Future<(int, Object?)> call(
    String method,
    String path, [
    Object? body,
  ]) async {
    final req = await client.openUrl(method, base.resolve(path));
    if (token != null) req.headers.set('authorization', 'Bearer $token');
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(body));
    }
    // A deadline per request, so a hung server fails the run instead of
    // stalling it (the finally below then still deletes the account).
    const deadline = Duration(seconds: 60);
    final res = await req.close().timeout(deadline);
    final text = await res.transform(utf8.decoder).join().timeout(deadline);
    Object? decoded;
    try {
      decoded = text.isEmpty ? null : jsonDecode(text);
    } on FormatException {
      decoded = text;
    }
    return (res.statusCode, decoded);
  }

  void check(bool ok, String what) {
    stdout.writeln('${ok ? 'ok  ' : 'FAIL'} $what');
    if (!ok) exitCode = 1;
  }

  try {
    final (hs, _) = await call('GET', '/readyz');
    check(hs == 200, 'readyz 200');

    final (cs, created) = await call('POST', '/v1/devices');
    check(cs == 201, 'create device 201');
    token = DeviceCreated.fromJson((created! as Map)['device']).token;

    final (ss, sj) = await call('GET', '/v1/session');
    check(ss == 200, 'session 200');
    final s = SessionResponse.fromJson(sj);

    final req = RoundRequest(
      roundId: _uuid(),
      expectedCommitment: s.commitment,
      expectedNonce: s.nonce,
      clientSeed: s.clientSeed,
      rulesetId: Ruleset.standardId,
      laPartage: true,
      bets: [BetDto(spot: BetSpot.even(BetKind.red).id, amount: 100)],
      appVersion: 'smoke',
    );
    final (rs, rj) = await call('POST', '/v1/rounds', req.toJson());
    check(rs == 200, 'spin 200');
    final res = RoundResponse.fromJson(rj);
    check(verifyRound(req, res).ok, 'round verifies (pocket ${res.pocket})');
    check(res.balance == s.balance + res.net, 'balance settled once');

    final (ps, _) = await call('POST', '/v1/rounds', req.toJson());
    check(ps == 200, 'replay is idempotent');

    final (ks, _) = await call('POST', '/v1/rounds/${req.roundId}/ack');
    check(ks == 200 || ks == 204, 'ack');
  } finally {
    if (token != null) {
      final (ds, _) = await call('DELETE', '/v1/me');
      check(ds == 200 || ds == 204, 'delete account');
    }
    client.close(force: true);
  }
}

String _uuid() {
  final r = Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}
