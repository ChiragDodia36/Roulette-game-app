import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:roulette_protocol/roulette_protocol.dart';

/// The server answered with an error the client understands.
final class ApiException implements Exception {
  /// Creates the exception for a parsed [error] and its HTTP [status].
  ApiException(this.error, {required this.status, this.retryAfter});

  /// The parsed error body.
  final ApiError error;

  /// HTTP status code.
  final int status;

  /// Server-suggested wait before retrying, from `Retry-After`.
  final Duration? retryAfter;

  /// True when sending the same request again later may succeed.
  bool get transient =>
      status >= 500 ||
      error.code == ApiErrorCode.unavailable ||
      error.code == ApiErrorCode.rateLimited;

  @override
  String toString() => 'ApiException($status ${error.code.wire})';
}

/// The request never got a usable answer: no connection, a timeout, or a
/// body that is not the expected JSON. Always safe to retry.
final class NetworkException implements Exception {
  /// Wraps the underlying [cause].
  NetworkException(this.cause);

  /// What went wrong.
  final Object cause;

  @override
  String toString() => 'NetworkException(${cause.runtimeType})';
}

/// [base] plus [path], keeping any path on [base] (`/api` + `/v1/x`).
Uri joinUrl(Uri base, String path) {
  final prefix = base.path.endsWith('/')
      ? base.path.substring(0, base.path.length - 1)
      : base.path;
  return base.replace(path: '$prefix$path');
}

/// Thin JSON client for the Tableside server. Never logs tokens, recovery
/// phrases or seeds.
final class TablesideApi {
  /// Creates a client for the server at [base] (an origin such as
  /// `https://tableside-server.onrender.com`).
  TablesideApi(
    this._base, {
    http.Client? client,
    this.timeout = const Duration(seconds: 20),
  }) : _http = client ?? http.Client();

  final Uri _base;
  final http.Client _http;

  /// Per-request timeout.
  final Duration timeout;

  /// Device token, sent as `Authorization: Bearer` when non-null.
  String? token;

  /// `POST /v1/devices`. The recovery phrase is only ever returned here.
  Future<({DeviceCreated device, String phrase})> createDevice() async =>
      _parse(await _json('POST', '/v1/devices'), (j) {
        final map = j as Map;
        final phrase = map['recoveryPhrase'];
        if (phrase is! String) throw const FormatException('recoveryPhrase');
        return (device: DeviceCreated.fromJson(map['device']), phrase: phrase);
      });

  /// `POST /v1/devices/recover`: a new token for the same account.
  Future<DeviceCreated> recover(String phrase) async => _parse(
    await _json(
      'POST',
      '/v1/devices/recover',
      body: RecoverRequest(phrase: phrase).toJson(),
    ),
    DeviceCreated.fromJson,
  );

  /// `GET /v1/session`.
  Future<SessionResponse> session() async =>
      _parse(await _json('GET', '/v1/session'), SessionResponse.fromJson);

  /// `GET /v1/stats`.
  Future<StatsResponse> stats() async =>
      _parse(await _json('GET', '/v1/stats'), StatsResponse.fromJson);

  /// `POST /v1/rounds`. Idempotent by `roundId`.
  Future<RoundResponse> spin(RoundRequest r) async => _parse(
    await _json('POST', '/v1/rounds', body: r.toJson()),
    RoundResponse.fromJson,
  );

  /// `POST /v1/rounds/<id>/ack`. Idempotent.
  Future<void> ack(String roundId) async {
    await _json('POST', '/v1/rounds/$roundId/ack');
  }

  /// `POST /v1/topup`.
  Future<TopupResponse> topup(String topupId) async => _parse(
    await _json(
      'POST',
      '/v1/topup',
      body: TopupRequest(topupId: topupId).toJson(),
    ),
    TopupResponse.fromJson,
  );

  /// `PUT /v1/client-seed`.
  Future<void> setClientSeed(String seed) async {
    await _json(
      'PUT',
      '/v1/client-seed',
      body: ClientSeedRequest(clientSeed: seed).toJson(),
    );
  }

  /// `DELETE /v1/me`.
  Future<void> deleteMe() async {
    await _json('DELETE', '/v1/me');
  }

  /// A malformed 2xx body is treated like a transport failure.
  T _parse<T>(Object? body, T Function(Object?) from) {
    try {
      return from(body);
    } on FormatException catch (e) {
      throw NetworkException(e);
    } on TypeError catch (e) {
      throw NetworkException(e);
    }
  }

  /// Sends the request and returns the decoded body (null when empty).
  Future<Object?> _json(
    String method,
    String path, {
    Map<String, Object?>? body,
  }) async {
    final req = http.Request(method, joinUrl(_base, path))
      ..headers['accept'] = 'application/json';
    final t = token;
    if (t != null) req.headers['authorization'] = 'Bearer $t';
    if (body != null) {
      req.headers['content-type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    final http.Response res;
    try {
      // One deadline covers sending and reading the body.
      final clock = Stopwatch()..start();
      final streamed = await _http.send(req).timeout(timeout);
      final left = timeout - clock.elapsed;
      res = await http.Response.fromStream(
        streamed,
      ).timeout(left.isNegative ? Duration.zero : left);
    } on Object catch (e) {
      throw NetworkException(e);
    }
    Object? decoded;
    if (res.body.isNotEmpty) {
      try {
        decoded = jsonDecode(res.body);
      } on FormatException catch (e) {
        throw NetworkException(e);
      }
    }
    if (res.statusCode >= 200 && res.statusCode < 300) return decoded;
    final ApiError error;
    try {
      error = ApiError.fromJson(decoded);
    } on FormatException catch (e) {
      throw NetworkException(e);
    }
    final secs = int.tryParse(res.headers['retry-after'] ?? '');
    throw ApiException(
      error,
      status: res.statusCode,
      retryAfter: secs == null || secs < 0 ? null : Duration(seconds: secs),
    );
  }
}
