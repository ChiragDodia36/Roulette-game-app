import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:postgres/postgres.dart' show PgException, ServerException;
import 'package:roulette_protocol/roulette_protocol.dart';
import 'package:shelf/shelf.dart';

import '../config.dart';
import '../game/game_api.dart';
import '../log.dart';
import 'rate_limiter.dart';

/// Largest accepted request body.
const int maxBodyBytes = 16 * 1024;

/// A refusal raised by the HTTP layer itself (bad body, wrong content type,
/// unknown route). Rendered as `{code, message}` with [status].
final class HttpReject implements Exception {
  /// Creates a rejection.
  const HttpReject(this.status, this.code, this.message);

  /// HTTP status.
  final int status;

  /// Wire code. Generic rejections use [ApiErrorCode.unknown].
  final ApiErrorCode code;

  /// Safe message.
  final String message;
}

/// Status for every wire code, the single source of truth. `unknown` falls
/// back to the status carried by the [ApiFailure].
int statusFor(ApiFailure f) => switch (f.code) {
  ApiErrorCode.unauthenticated => 401,
  ApiErrorCode.rateLimited => 429,
  ApiErrorCode.staleCommitment ||
  ApiErrorCode.rulesetChanged ||
  ApiErrorCode.roundInProgress => 409,
  ApiErrorCode.insufficientBalance ||
  ApiErrorCode.spotLimit ||
  ApiErrorCode.tableLimit ||
  ApiErrorCode.invalidBet ||
  ApiErrorCode.topupNotEligible => 422,
  ApiErrorCode.upgradeRequired => 426,
  ApiErrorCode.unavailable => 503,
  ApiErrorCode.unknown => f.status,
};

const _jsonHeaders = {
  'content-type': 'application/json; charset=utf-8',
  'cache-control': 'no-store',
};

/// A JSON response.
Response jsonResponse(
  int status,
  Object? body, {
  Map<String, String>? headers,
}) => Response(
  status,
  body: jsonEncode(body),
  headers: {..._jsonHeaders, ...?headers},
);

/// A `{code, message, details?}` response.
Response errorResponse(
  int status,
  ApiErrorCode code,
  String message, {
  Map<String, Object?>? details,
  Map<String, String>? headers,
}) => jsonResponse(
  status,
  ApiError(code: code, message: message, details: details).toJson(),
  headers: headers,
);

/// The `{code: unavailable}` body used for every 500: no detail, no trace.
Response internalError() =>
    errorResponse(500, ApiErrorCode.unavailable, 'Something went wrong.');

/// The route template for logging, so raw paths (which could carry ids) are
/// never logged.
String routeTemplate(String path) {
  const literal = {
    '/healthz',
    '/readyz',
    '/v1/devices',
    '/v1/devices/recover',
    '/v1/session',
    '/v1/rounds',
    '/v1/stats',
    '/v1/client-seed',
    '/v1/topup',
    '/v1/me',
  };
  if (literal.contains(path)) return path;
  if (RegExp(r'^/v1/rounds/[^/]+/ack$').hasMatch(path)) {
    return '/v1/rounds/{id}/ack';
  }
  if (RegExp(r'^/v1/rulesets/[^/]+$').hasMatch(path)) {
    return '/v1/rulesets/{id}';
  }
  return 'unmatched';
}

/// Constant-time equality over UTF-8 bytes; a length mismatch is false.
bool _secretEquals(String a, String b) {
  final x = utf8.encode(a), y = utf8.encode(b);
  if (x.length != y.length) return false;
  var diff = 0;
  for (var i = 0; i < x.length; i++) {
    diff |= x[i] ^ y[i];
  }
  return diff == 0;
}

/// The caller's IP key. When [originSecret] is set and the request carries
/// the same `x-origin-secret` (the web proxy), the visitor address Vercel
/// forwards wins.
/// Otherwise it is resolved by [source]; falls back to the socket address
/// when the chosen header or chain position is missing.
String clientIp(
  Request request,
  ClientIpSource source, {
  String? originSecret,
}) {
  final sent = request.headers['x-origin-secret'];
  if (originSecret != null &&
      sent != null &&
      _secretEquals(sent, originSecret)) {
    // Vercel sends the visitor in all three; a proxy in front of this
    // server may drop x-real-ip, so try each. Vercel overwrites
    // x-forwarded-for, so its first entry is the visitor.
    for (final h in const [
      'x-real-ip',
      'x-vercel-forwarded-for',
      'x-forwarded-for',
    ]) {
      final first = request.headers[h]?.split(',').first.trim();
      if (first != null &&
          first.length <= 45 &&
          InternetAddress.tryParse(first) != null) {
        return first;
      }
    }
  }
  String? pick;
  final n = source.xffFromRight;
  if (n != null) {
    final parts = (request.headers['x-forwarded-for'] ?? '')
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (parts.length >= n) pick = parts[parts.length - n];
  } else if (source.header != null) {
    final v = request.headers[source.header!]?.trim();
    if (v != null && v.isNotEmpty) pick = v;
  }
  if (pick != null) return pick.length > 64 ? pick.substring(0, 64) : pick;
  final info = request.context['shelf.io.connection_info'];
  return info is HttpConnectionInfo ? info.remoteAddress.address : 'unknown';
}

/// Counts requests being handled so shutdown can wait for them.
final class InFlight {
  int _count = 0;
  Completer<void>? _idle;

  /// Requests currently running.
  int get count => _count;

  /// Marks a request started.
  void enter() => _count++;

  /// Marks a request finished.
  void leave() {
    if (--_count == 0) _idle?.complete();
  }

  /// Completes true once nothing is running, or false after [timeout].
  Future<bool> drain(Duration timeout) {
    if (_count == 0) return Future.value(true);
    return (_idle ??= Completer<void>()).future
        .then((_) => true)
        .timeout(timeout, onTimeout: () => false);
  }
}

/// The process-wide request counter used by [requestLog] and shutdown.
// ponytail: a global because there is one server per process.
final InFlight inFlight = InFlight();

final Random _rng = Random.secure();

String _newRequestId() => List.generate(
  4,
  (_) => _rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
).join();

/// Outermost: assigns the request id, sets `X-Request-Id`, writes the one
/// log line per request.
Middleware requestLog(Log log, {DateTime Function()? now}) {
  final clock = now ?? DateTime.now;
  return (inner) => (request) async {
    final id = _newRequestId();
    final start = clock();
    inFlight.enter();
    final Response response0;
    try {
      response0 = await inner(request.change(context: {'requestId': id}));
    } finally {
      inFlight.leave();
    }
    var response = response0;
    response = response.change(headers: {'x-request-id': id});
    log.request(
      id: id,
      method: request.method,
      route: routeTemplate('/${request.url.path}'),
      status: response.statusCode,
      ms: clock().difference(start).inMilliseconds,
    );
    return response;
  };
}

/// Exact-origin CORS. Allowed origins get the headers; others get none.
/// Answers every `OPTIONS` itself. No credentials, never a wildcard.
Middleware cors(Set<String> allowed) =>
    (inner) => (request) async {
      final origin = request.headers['origin'];
      final ok = origin != null && allowed.contains(origin);
      final base = ok
          ? {
              'access-control-allow-origin': origin,
              'access-control-expose-headers': 'Retry-After, X-Request-Id',
              'vary': 'Origin',
            }
          : <String, String>{};
      if (request.method == 'OPTIONS') {
        return Response(
          204,
          headers: {
            ...base,
            if (ok) ...{
              'access-control-allow-methods': 'GET, POST, PUT, DELETE, OPTIONS',
              'access-control-allow-headers': 'Authorization, Content-Type',
              'access-control-max-age': '600',
            },
          },
        );
      }
      final response = await inner(request);
      return base.isEmpty ? response : response.change(headers: base);
    };

/// Turns every exception into a `{code, message}` response. Anything that is
/// not an [ApiFailure] or [HttpReject] is logged (type and redacted message)
/// and becomes a bare 500.
Middleware errorMapper(Log log) =>
    (inner) => (request) async {
      try {
        return await inner(request);
      } on ApiFailure catch (f) {
        return errorResponse(
          statusFor(f),
          f.code,
          f.message,
          details: f.details,
          headers: f.code == ApiErrorCode.rateLimited
              ? {'retry-after': '${_retryAfter(f)}'}
              : null,
        );
      } on HttpReject catch (r) {
        return errorResponse(r.status, r.code, r.message);
      } catch (e) {
        log.error('${request.context['requestId']}', e);
        if (_isUnavailable(e)) {
          return errorResponse(
            503,
            ApiErrorCode.unavailable,
            'The table is busy. Try again in a moment.',
            headers: {'retry-after': '2'},
          );
        }
        return internalError();
      }
    };

/// True for database and network trouble that a retry can fix: connection
/// and IO errors, timeouts, a closed pool, and server shutdown, connection
/// or resource-limit SQLSTATEs (classes 08, 53, 57). Anything else is a bug.
bool _isUnavailable(Object e) {
  if (e is ServerException) {
    final c = e.code ?? '';
    return c.startsWith('08') || c.startsWith('53') || c.startsWith('57');
  }
  return e is PgException ||
      e is SocketException ||
      e is TlsException ||
      e is TimeoutException;
}

int _retryAfter(ApiFailure f) {
  final v = f.details?['retryAfter'];
  return v is int && v > 0 ? v : 1;
}

/// A `rate_limited` failure telling the client to wait [wait].
ApiFailure rateLimited(Duration wait) => ApiFailure(
  ApiErrorCode.rateLimited,
  'Too many requests. Try again shortly.',
  details: {'retryAfter': max(1, (wait.inMilliseconds / 1000).ceil())},
);

/// Per-IP request limit (everything except `/healthz`). Stores the IP in the
/// request context for handlers.
Middleware ipLimit(
  RateLimits limits,
  ClientIpSource source, {
  String? originSecret,
}) =>
    (inner) => (request) {
      final ip = clientIp(request, source, originSecret: originSecret);
      if (request.url.path != 'healthz') {
        final wait = limits.ip.take(ip);
        if (wait != null) throw rateLimited(wait);
      }
      return inner(request.change(context: {'ip': ip}));
    };

/// Caps bodies at [maxBodyBytes] (413 `unknown`) and requires a JSON content
/// type on any non-empty body (415 `unknown`). The bounded bytes are passed on.
Middleware bodyLimit() =>
    (inner) => (request) async {
      if (!{'POST', 'PUT', 'DELETE'}.contains(request.method)) {
        return inner(request);
      }
      const tooBig = HttpReject(
        413,
        ApiErrorCode.unknown,
        'Request too large.',
      );
      final declared = request.contentLength;
      if (declared != null && declared > maxBodyBytes) throw tooBig;
      final bytes = <int>[];
      await for (final chunk in request.read()) {
        bytes.addAll(chunk);
        if (bytes.length > maxBodyBytes) throw tooBig;
      }
      String? mime;
      try {
        mime = request.mimeType;
      } on FormatException {
        // A malformed Content-Type counts as a wrong one.
      }
      if (bytes.isNotEmpty && mime != 'application/json') {
        throw const HttpReject(
          415,
          ApiErrorCode.unknown,
          'Content-Type must be application/json.',
        );
      }
      return inner(request.change(body: bytes));
    };

/// The shared middleware stack around [router].
Handler withMiddleware(
  Handler router,
  Config config,
  Log log,
  RateLimits limits, {
  DateTime Function()? now,
}) => const Pipeline()
    .addMiddleware(requestLog(log, now: now))
    .addMiddleware(cors(config.allowedOrigins))
    .addMiddleware(errorMapper(log))
    .addMiddleware(
      ipLimit(limits, config.clientIpSource, originSecret: config.originSecret),
    )
    .addMiddleware(bodyLimit())
    .addMiddleware(config.diagIp ? diagIp() : (inner) => inner)
    .addHandler(router);

/// `GET /_diag/ip` (only added when `DIAG_IP=1`): shows how the request
/// chain looks and what key each candidate source would give. Never logged.
Middleware diagIp() =>
    (inner) => (request) {
      if (request.method != 'GET' || request.url.path != '_diag/ip') {
        return inner(request);
      }
      const names = [
        'x-forwarded-for',
        'cf-connecting-ip',
        'true-client-ip',
        'x-real-ip',
        'forwarded',
      ];
      final xff = request.headers['x-forwarded-for'];
      final sources = {
        'socket': ClientIpSource.socket,
        for (var i = 1; i <= 3; i++) 'xff-right:$i': ClientIpSource.xffRight(i),
        'header:cf-connecting-ip': const ClientIpSource.header(
          'cf-connecting-ip',
        ),
        'header:true-client-ip': const ClientIpSource.header('true-client-ip'),
        'header:x-real-ip': const ClientIpSource.header('x-real-ip'),
      };
      return jsonResponse(200, {
        'xffCount': xff == null ? 0 : xff.split(',').length,
        'headersPresent': [
          for (final n in names)
            if (request.headers.containsKey(n)) n,
        ],
        'resolved': {
          for (final e in sources.entries) e.key: clientIp(request, e.value),
        },
      });
    };

/// Shutdown sequence: stop accepting connections, wait up to [timeout] for
/// in-flight requests, then close the database. Returns true when every
/// request finished in time. With nothing in flight it returns at once.
Future<bool> gracefulShutdown({
  required Future<void> Function() stopAccepting,
  required Future<void> Function() closeDb,
  InFlight? tracker,
  Duration timeout = const Duration(seconds: 10),
}) async {
  final stopped = stopAccepting();
  final drained = await (tracker ?? inFlight).drain(timeout);
  if (drained) {
    // Let the last responses flush; never block exit on idle sockets.
    await stopped.timeout(const Duration(seconds: 2), onTimeout: () {});
  }
  await closeDb();
  return drained;
}
