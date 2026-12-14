import 'dart:convert';
import 'dart:io';

final RegExp _hex64 = RegExp(r'[0-9a-fA-F]{64}');
final RegExp _phrase = RegExp(
  r'\b[a-z]+(?:\s+[a-z]+){11}\b',
  caseSensitive: false,
);
final RegExp _token = RegExp(
  r'(?<![A-Za-z0-9_-])[A-Za-z0-9_-]{43}(?![A-Za-z0-9_-])',
);

/// Replaces anything shaped like a secret with `[redacted]`: 64-hex strings
/// (seeds, commitments), 12-word sequences in any case (recovery phrases) and
/// 43-character base64url strings (bearer tokens).
String redact(String text) => text
    .replaceAll(_hex64, '[redacted]')
    .replaceAll(_token, '[redacted]')
    .replaceAll(_phrase, '[redacted]');

/// One-line JSON logger. It writes metadata only: never bodies, headers,
/// tokens, seeds or phrases, and every line passes through [redact].
final class Log {
  /// Creates a logger writing to [sink] (default stdout).
  Log({
    void Function(String line)? sink,
    this.level = 'info',
    DateTime Function()? now,
  }) : _sink = sink ?? stdout.writeln,
       _now = now ?? DateTime.now;

  /// `info` or `error`.
  final String level;
  final void Function(String) _sink;
  final DateTime Function() _now;

  void _emit(String severity, Map<String, Object?> fields) => _sink(
    redact(
      jsonEncode({
        't': _now().toUtc().toIso8601String(),
        'level': severity,
        ...fields,
      }),
    ),
  );

  /// Logs one finished request. Skipped below 500 when [level] is `error`.
  void request({
    required String id,
    required String method,
    required String route,
    required int status,
    required int ms,
  }) {
    if (level == 'error' && status < 500) return;
    _emit('info', {
      'msg': 'request',
      'id': id,
      'method': method,
      'route': route,
      'status': status,
      'ms': ms,
    });
  }

  /// Logs an uncaught error: its type and a redacted, truncated message.
  /// Never the stack trace.
  void error(String id, Object error) {
    final text = redact(error.toString());
    _emit('error', {
      'msg': 'unhandled',
      'id': id,
      'type': error.runtimeType.toString(),
      'detail': text.length > 200 ? text.substring(0, 200) : text,
    });
  }

  /// Logs a plain startup or shutdown message.
  void info(String message) => _emit('info', {'msg': message});

  /// Logs a plain fatal message.
  void fatal(String message) => _emit('error', {'msg': message});
}
