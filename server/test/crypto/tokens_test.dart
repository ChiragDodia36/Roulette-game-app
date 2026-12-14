import 'package:cryptography/dart.dart';
import 'package:roulette_server/src/crypto/bip39_words.dart';
import 'package:roulette_server/src/crypto/tokens.dart';
import 'package:test/test.dart';

void main() {
  test('tokens are 43-char base64url and unique over 10k samples', () {
    final seen = <String>{};
    final re = RegExp(r'^[A-Za-z0-9_-]{43}$');
    for (var i = 0; i < 10000; i++) {
      final t = newToken();
      expect(t, matches(re));
      seen.add(t);
    }
    expect(seen, hasLength(10000));
  });

  test('hashToken is sha256 of the utf-8 text', () {
    expect(
      hashToken('abc').map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    );
  });

  test('uuidV4 format and uniqueness', () {
    final re = RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
    );
    final seen = <String>{};
    for (var i = 0; i < 10000; i++) {
      final u = uuidV4();
      expect(u, matches(re));
      seen.add(u);
    }
    expect(seen, hasLength(10000));
  });

  group('BIP-39 wordlist', () {
    test('2048 sorted unique words matching the official sha256', () {
      expect(bip39Words, hasLength(2048));
      expect(bip39Words.toSet(), hasLength(2048));
      expect([...bip39Words]..sort(), bip39Words);
      final bytes = '${bip39Words.join('\n')}\n'.codeUnits;
      final hex = const DartSha256()
          .hashSync(bytes)
          .bytes
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join();
      expect(
        hex,
        '2f5eed53a4727b4bf8880d8f3f199efc90e58503646d9ff8eff3a2ed3b24dbda',
      );
    });
  });

  group('recovery phrase', () {
    test('official BIP-39 vectors', () {
      expect(
        phraseFromEntropy(List.filled(16, 0x00)),
        '${'abandon ' * 11}about',
      );
      expect(
        phraseFromEntropy(List.filled(16, 0x7f)),
        'legal winner thank year wave sausage worth useful legal winner '
        'thank yellow',
      );
      expect(phraseFromEntropy(List.filled(16, 0xff)), '${'zoo ' * 11}wrong');
    });

    test('generated phrases are 12 valid words, and unique', () {
      final seen = <String>{};
      for (var i = 0; i < 1000; i++) {
        final p = newRecoveryPhrase();
        expect(p.split(' '), hasLength(12));
        expect(isValidPhrase(p), isTrue, reason: p);
        seen.add(p);
      }
      expect(seen, hasLength(1000));
    });

    test('a wrong checksum is rejected', () {
      expect(isValidPhrase('${'abandon ' * 11}about'), isTrue);
      expect(isValidPhrase('${'abandon ' * 11}ability'), isFalse);
      expect(isValidPhrase('${'zoo ' * 11}zoo'), isFalse);
    });

    test('wrong length or unknown words are rejected', () {
      expect(isValidPhrase(''), isFalse);
      expect(isValidPhrase('${'abandon ' * 10}about'), isFalse);
      expect(isValidPhrase('${'abandon ' * 11}notaword'), isFalse);
    });

    test('normalization lowercases and collapses whitespace', () {
      const messy =
          '  ABANDON abandon\tabandon  abandon abandon abandon\n'
          'abandon abandon abandon abandon abandon  About ';
      final clean = '${'abandon ' * 11}about';
      expect(normalizePhrase(messy), clean);
      expect(isValidPhrase(messy), isTrue);
      expect(hashPhrase(messy), hashPhrase(clean));
      expect(hashPhrase(clean), hasLength(32));
    });
  });
}
