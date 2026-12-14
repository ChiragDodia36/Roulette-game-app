import 'package:roulette_server/src/config.dart';
import 'package:roulette_server/src/log.dart';
import 'package:test/test.dart';

void main() {
  test('redact strips hex, tokens and 12-word phrases', () {
    final hex = 'ab12' * 16;
    final token = 'Zx_-' * 10 + 'abc';
    const words =
        'one two three four five six seven eight nine ten eleven twelve';
    final out = redact('seed $hex; tok $token; phrase: $words; end');
    expect(out, 'seed [redacted]; tok [redacted]; phrase: [redacted]; end');
  });

  test('redact strips upper and mixed case phrases', () {
    const upper =
        'ONE TWO THREE FOUR FIVE SIX SEVEN EIGHT NINE TEN ELEVEN TWELVE';
    const mixed =
        'One tWo Three four FIVE Six seven Eight nine TEN Eleven twelve';
    expect(redact('x: $upper.'), 'x: [redacted].');
    expect(redact('x: $mixed.'), 'x: [redacted].');
  });

  test('redact leaves ordinary text and short words alone', () {
    const text =
        'GET /v1/session 200 in 12 ms, eleven words are fine here ok yes no';
    expect(redact(text), text);
  });

  test('config defaults and validation', () {
    final c = Config.fromEnv({});
    expect(c.port, 8080);
    expect(c.databaseUrl, isNull);
    expect(c.allowedOrigins, isEmpty);
    expect(Config.fromEnv({'PORT': '9000', 'DATABASE_URL': 'x'}).port, 9000);
    expect(() => Config.fromEnv({'PORT': 'abc'}), throwsFormatException);
    expect(() => Config.fromEnv({'PORT': '0'}), throwsFormatException);
  });
}
