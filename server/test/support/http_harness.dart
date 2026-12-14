import 'dart:convert';

import 'package:roulette_server/src/config.dart';
import 'package:roulette_server/src/game/game_api.dart';
import 'package:roulette_server/src/http/app.dart';
import 'package:roulette_server/src/log.dart';
import 'package:shelf/shelf.dart';

/// The one origin the harness allows.
const String allowedOrigin = 'https://tableside.example';

/// A decoded reply.
final class Reply {
  /// Wraps a reply.
  Reply(this.status, this.headers, this.raw);

  /// HTTP status.
  final int status;

  /// Response headers.
  final Map<String, String> headers;

  /// Raw body text.
  final String raw;

  /// Decoded JSON body (null for an empty body).
  Object? get json => raw.isEmpty ? null : jsonDecode(raw);

  /// Body as a map.
  Map<String, Object?> get map => json! as Map<String, Object?>;

  /// The `code` of an error body.
  String? get code => raw.isEmpty ? null : map['code'] as String?;
}

/// One captured exchange.
typedef Exchange = ({String method, String path, int status, String body});

/// shelf app over a real [GameApi] with a controllable clock, capturing
/// every response body and every log line.
final class Http {
  /// Builds the app.
  Http(GameApi api, {DateTime? start, String? seedKey})
    : clock = start ?? DateTime.utc(2026, 12, 14, 8) {
    handler = buildHandler(
      api,
      Config(
        allowedOrigins: const {allowedOrigin},
        seedKey: seedKey,
        version: '9.9.9',
      ),
      log: Log(sink: logs.add, now: () => clock),
      now: () => clock,
    );
  }

  /// The rate-limit clock.
  DateTime clock;

  /// The shelf handler.
  late final Handler handler;

  /// Every log line written.
  final List<String> logs = [];

  /// Every response seen.
  final List<Exchange> seen = [];

  /// Moves the clock.
  void advance(Duration d) => clock = clock.add(d);

  /// Sends one request.
  Future<Reply> call(
    String method,
    String path, {
    String? token,
    Object? body,
    String? rawBody,
    String ip = '10.0.0.1',
    Map<String, String> headers = const {},
  }) async {
    final res = await handler(
      Request(
        method,
        Uri.parse('http://localhost$path'),
        headers: {
          'x-forwarded-for': ip,
          if (token != null) 'authorization': 'Bearer $token',
          if (body != null || rawBody != null)
            'content-type': 'application/json',
          ...headers,
        },
        body: rawBody ?? (body == null ? null : jsonEncode(body)),
      ),
    );
    final text = await res.readAsString();
    seen.add((
      method: method,
      path: Uri.parse(path).path,
      status: res.statusCode,
      body: text,
    ));
    return Reply(res.statusCode, res.headers, text);
  }
}
