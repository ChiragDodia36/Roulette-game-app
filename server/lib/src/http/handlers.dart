import 'dart:convert';

import 'package:roulette_protocol/roulette_protocol.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';

import '../config.dart';
import '../game/game_api.dart';
import 'middleware.dart';
import 'rate_limiter.dart';

final RegExp _bearer = RegExp(r'^Bearer ([A-Za-z0-9_-]{43})$');
final RegExp _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

const _unauthenticated = ApiFailure(
  ApiErrorCode.unauthenticated,
  'Missing or invalid token.',
);

/// One handler per endpoint. Bodies are parsed only with the protocol DTOs.
final class Handlers {
  /// Creates the handlers over [api].
  Handlers(this.api, this.config, this.limits);

  /// The game.
  final GameApi api;

  /// Server settings.
  final Config config;

  /// Rate limits.
  final RateLimits limits;

  /// All routes. `/healthz` never touches [api].
  Router get router {
    final r = Router(
      notFoundHandler: (_) =>
          throw const HttpReject(404, ApiErrorCode.unknown, 'Not found.'),
    );
    r.get(
      '/healthz',
      (Request _) => jsonResponse(200, {'ok': true, 'version': config.version}),
    );
    r.get('/readyz', _readyz);
    r.post('/v1/devices', _createDevice);
    r.post('/v1/devices/recover', _recover);
    r.get(
      '/v1/session',
      (Request q) async =>
          jsonResponse(200, (await api.session(await _auth(q))).toJson()),
    );
    r.post('/v1/rounds', _spin);
    r.post('/v1/rounds/<id>/ack', _ack);
    r.get('/v1/rounds', _history);
    r.get(
      '/v1/stats',
      (Request q) async =>
          jsonResponse(200, (await api.stats(await _auth(q))).toJson()),
    );
    r.put('/v1/client-seed', _clientSeed);
    r.post('/v1/topup', _topup);
    r.delete('/v1/me', (Request q) async {
      await api.deleteMe(await _auth(q));
      return Response(204);
    });
    r.get('/v1/rulesets/<id>', _ruleset);
    return r;
  }

  Future<Caller> _auth(Request request) async {
    final m = _bearer.firstMatch(request.headers['authorization'] ?? '');
    if (m == null) throw _unauthenticated;
    final caller = await api.authenticate(m[1]!);
    if (caller == null) throw _unauthenticated;
    final wait = limits.account.take(caller.accountId);
    if (wait != null) throw rateLimited(wait);
    return caller;
  }

  Future<T> _parse<T>(
    Request request,
    T Function(Object?) fromJson, [
    ApiErrorCode code = ApiErrorCode.unknown,
  ]) async {
    try {
      return fromJson(jsonDecode(await request.readAsString()));
    } on FormatException {
      throw HttpReject(400, code, 'Invalid request.');
    }
  }

  Future<Response> _readyz(Request request) async {
    var ok = false;
    try {
      ok = await api.ready();
    } catch (_) {}
    return ok
        ? jsonResponse(200, {'ok': true})
        : errorResponse(503, ApiErrorCode.unavailable, 'Not ready.');
  }

  Future<Response> _createDevice(Request request) async {
    final wait = limits.deviceCreate.take('${request.context['ip']}');
    if (wait != null) throw rateLimited(wait);
    final created = await api.createDevice();
    return jsonResponse(201, {
      'device': created.device.toJson(),
      'recoveryPhrase': created.recoveryPhrase,
    });
  }

  Future<Response> _recover(Request request) async {
    final phrase = await _parse(request, (j) {
      final p = RecoverRequest.fromJson(j).phrase.trim();
      if (p.isEmpty) throw const FormatException('phrase');
      return p;
    });
    return jsonResponse(200, (await api.recover(phrase)).toJson());
  }

  Future<Response> _spin(Request request) async {
    final caller = await _auth(request);
    final wait = limits.round.take(caller.accountId);
    if (wait != null) throw rateLimited(wait);
    final body = await _parse(
      request,
      RoundRequest.fromJson,
      ApiErrorCode.invalidBet,
    );
    return jsonResponse(200, (await api.spin(caller, body)).toJson());
  }

  Future<Response> _ack(Request request, String id) async {
    final caller = await _auth(request);
    if (_uuid.hasMatch(id)) await api.ack(caller, id);
    return Response(204);
  }

  Future<Response> _history(Request request) async {
    final caller = await _auth(request);
    final q = request.url.queryParameters;
    final limit = q.containsKey('limit') ? int.tryParse(q['limit']!) : 20;
    final before = q['before'];
    if (limit == null ||
        limit < 1 ||
        limit > 100 ||
        (before != null && (before.isEmpty || before.length > 256))) {
      throw const HttpReject(400, ApiErrorCode.unknown, 'Invalid query.');
    }
    return jsonResponse(
      200,
      (await api.history(caller, before: before, limit: limit)).toJson(),
    );
  }

  Future<Response> _clientSeed(Request request) async {
    final caller = await _auth(request);
    await api.setClientSeed(
      caller,
      await _parse(request, ClientSeedRequest.fromJson),
    );
    return Response(204);
  }

  Future<Response> _topup(Request request) async {
    final caller = await _auth(request);
    final body = await _parse(request, TopupRequest.fromJson);
    return jsonResponse(200, (await api.topup(caller, body)).toJson());
  }

  Response _ruleset(Request request, String id) {
    final ruleset = api.ruleset(id);
    if (ruleset == null) {
      throw const HttpReject(404, ApiErrorCode.unknown, 'Unknown ruleset.');
    }
    return jsonResponse(200, ruleset.toJson());
  }
}
