/// Where the client IP comes from (`CLIENT_IP_SOURCE`).
final class ClientIpSource {
  const ClientIpSource._(this.xffFromRight, this.header);

  /// Ignore headers; use the socket address.
  static const ClientIpSource socket = ClientIpSource._(null, null);

  /// The [n]th entry from the right of `X-Forwarded-For` (1 = last).
  const ClientIpSource.xffRight(int n) : this._(n, null);

  /// The value of request header [name] (lowercase).
  const ClientIpSource.header(String name) : this._(null, name);

  /// Parses `socket`, `xff-right:N` or `header:<name>`; throws
  /// [FormatException] otherwise.
  factory ClientIpSource.parse(String value) {
    if (value == 'socket') return socket;
    final xff = RegExp(r'^xff-right:([1-9][0-9]?)$').firstMatch(value);
    if (xff != null) return ClientIpSource.xffRight(int.parse(xff[1]!));
    final h = RegExp(r'^header:([A-Za-z0-9-]{1,64})$').firstMatch(value);
    if (h != null) return ClientIpSource.header(h[1]!.toLowerCase());
    throw const FormatException(
      'CLIENT_IP_SOURCE must be socket, xff-right:N or header:<name>',
    );
  }

  /// N for `xff-right:N`, else null.
  final int? xffFromRight;

  /// Header name for `header:<name>`, else null.
  final String? header;
}

/// Server settings, read once from the environment.
final class Config {
  /// Creates a config. Prefer [Config.fromEnv].
  const Config({
    this.port = 8080,
    this.databaseUrl,
    this.seedKey,
    this.allowedOrigins = const {},
    this.logLevel = 'info',
    this.version = '0.1.0',
    this.clientIpSource = ClientIpSource.socket,
    this.diagIp = false,
    this.originSecret,
  });

  /// Reads `PORT`, `DATABASE_URL`, `SEED_KEY`, `ALLOWED_ORIGINS` (comma
  /// separated exact origins), `LOG_LEVEL` (`info` or `error`) and
  /// `APP_VERSION`, `CLIENT_IP_SOURCE` and `DIAG_IP`. Throws [FormatException] for a bad port or a wildcard
  /// origin; the message never contains a secret.
  factory Config.fromEnv(Map<String, String> env) {
    final port = int.tryParse(env['PORT'] ?? '8080');
    if (port == null || port < 1 || port > 65535) {
      throw const FormatException('PORT must be 1..65535');
    }
    final origins = <String>{
      for (final o in (env['ALLOWED_ORIGINS'] ?? '').split(','))
        if (o.trim().isNotEmpty) o.trim(),
    };
    if (origins.any((o) => o.contains('*'))) {
      throw const FormatException('ALLOWED_ORIGINS must not contain wildcards');
    }
    String? nonEmpty(String? v) => v == null || v.isEmpty ? null : v;
    final secret = nonEmpty(env['ORIGIN_SECRET']);
    if (secret != null && secret.length < 32) {
      throw const FormatException(
        'ORIGIN_SECRET must be at least 32 characters',
      );
    }
    return Config(
      port: port,
      databaseUrl: nonEmpty(env['DATABASE_URL']),
      seedKey: nonEmpty(env['SEED_KEY']),
      allowedOrigins: origins,
      logLevel: env['LOG_LEVEL'] == 'error' ? 'error' : 'info',
      version: nonEmpty(env['APP_VERSION']) ?? '0.1.0',
      clientIpSource: ClientIpSource.parse(
        nonEmpty(env['CLIENT_IP_SOURCE']) ?? 'socket',
      ),
      diagIp: env['DIAG_IP'] == '1',
      originSecret: secret,
    );
  }

  /// TCP port to listen on.
  final int port;

  /// Postgres connection string, or null when unset.
  final String? databaseUrl;

  /// Base64 seed-vault key (32 bytes), or null when unset.
  final String? seedKey;

  /// Exact origins allowed by CORS (for example `https://tableside.app`).
  final Set<String> allowedOrigins;

  /// `info` logs every request; `error` logs only 5xx and errors.
  final String logLevel;

  /// Version string reported by `/healthz`.
  final String version;

  /// How the per-IP rate limit finds the caller.
  final ClientIpSource clientIpSource;

  /// Enables `GET /_diag/ip` (`DIAG_IP=1`). Off by default.
  final bool diagIp;

  /// Shared secret (`ORIGIN_SECRET`, 32+ chars) the Vercel proxy sends as
  /// `x-origin-secret`; only then is `x-real-ip` trusted. Never logged.
  final String? originSecret;
}
