import 'dart:convert';

import 'package:roulette_server/src/crypto/seed_vault.dart';
import 'package:test/test.dart';

String _key(int fill, [int len = 32]) => base64.encode(List.filled(len, fill));

void main() {
  final seed = List.generate(32, (i) => i);

  test('round trip', () async {
    final v = SeedVault.fromBase64Key(_key(1));
    final sealed = await v.encrypt(seed);
    expect(sealed.iv, hasLength(12));
    expect(sealed.ciphertext, hasLength(48));
    expect(await v.decrypt(ciphertext: sealed.ciphertext, iv: sealed.iv), seed);
  });

  test('every seal uses a fresh IV', () async {
    final v = SeedVault.fromBase64Key(_key(1));
    final a = await v.encrypt(seed);
    final b = await v.encrypt(seed);
    expect(a.iv, isNot(b.iv));
    expect(a.ciphertext, isNot(b.ciphertext));
  });

  test('wrong key fails', () async {
    final sealed = await SeedVault.fromBase64Key(_key(1)).encrypt(seed);
    await expectLater(
      SeedVault.fromBase64Key(
        _key(2),
      ).decrypt(ciphertext: sealed.ciphertext, iv: sealed.iv),
      throwsA(anything),
    );
  });

  test('tampered ciphertext or iv fails', () async {
    final v = SeedVault.fromBase64Key(_key(1));
    final sealed = await v.encrypt(seed);
    final bad = [...sealed.ciphertext]..[0] ^= 1;
    await expectLater(
      v.decrypt(ciphertext: bad, iv: sealed.iv),
      throwsA(anything),
    );
    final badIv = [...sealed.iv]..[0] ^= 1;
    await expectLater(
      v.decrypt(ciphertext: sealed.ciphertext, iv: badIv),
      throwsA(anything),
    );
  });

  test('missing, short, long or malformed key throws StateError', () {
    for (final k in [
      null,
      '',
      '   ',
      _key(1, 16),
      _key(1, 33),
      '!!not base64',
    ]) {
      expect(() => SeedVault.fromBase64Key(k), throwsStateError, reason: '$k');
    }
  });

  test('error messages never contain the key', () {
    final k = _key(7, 16);
    expect(
      () => SeedVault.fromBase64Key(k),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          isNot(contains(k)),
        ),
      ),
    );
  });
}
