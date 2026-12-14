import 'package:roulette_protocol/roulette_protocol.dart';
import 'package:test/test.dart';

void main() {
  test('round-trips', () {
    const r = RecoverRequest(phrase: 'abandon ability able');
    expect(RecoverRequest.fromJson(r.toJson()), r);
  });

  test('accepts exactly 256 characters', () {
    final r = RecoverRequest.fromJson({'phrase': 'a' * 256});
    expect(r.phrase.length, 256);
  });

  test('rejects bad input', () {
    for (final bad in <Object?>[
      null,
      'abandon',
      <Object?>[],
      <String, Object?>{},
      {'phrase': null},
      {'phrase': 5},
      {'phrase': ''},
      {'phrase': 'a' * 257},
      {
        'phrase': <Object?>['a'],
      },
    ]) {
      expect(
        () => RecoverRequest.fromJson(bad),
        throwsFormatException,
        reason: '$bad',
      );
    }
  });
}
