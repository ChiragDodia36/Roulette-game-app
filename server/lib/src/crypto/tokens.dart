import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/dart.dart';

import 'bip39_words.dart';

final Random _rng = Random.secure();

List<int> _randomBytes(int n) =>
    Uint8List.fromList(List.generate(n, (_) => _rng.nextInt(256)));

List<int> _sha256(List<int> data) => const DartSha256().hashSync(data).bytes;

/// A bearer token: 32 random bytes as 43-character base64url, no padding.
String newToken() => base64Url.encode(_randomBytes(32)).replaceAll('=', '');

/// The sha256 of [token]'s UTF-8 bytes. Only this is stored.
List<int> hashToken(String token) => _sha256(utf8.encode(token));

/// A random lowercase version-4 UUID.
String uuidV4() {
  final b = _randomBytes(16);
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}

/// A BIP-39 recovery phrase: 12 words encoding 128 random bits plus a 4-bit
/// sha256 checksum.
String newRecoveryPhrase() => phraseFromEntropy(_randomBytes(16));

/// Encodes 16 bytes of [entropy] as 12 BIP-39 words. Exposed for test vectors.
String phraseFromEntropy(List<int> entropy) {
  if (entropy.length != 16) throw ArgumentError('Entropy must be 16 bytes');
  final bits = StringBuffer();
  for (final b in [...entropy, _sha256(entropy)[0]]) {
    bits.write(b.toRadixString(2).padLeft(8, '0'));
  }
  final s = bits.toString();
  return [
    for (var i = 0; i < 12; i++)
      bip39Words[int.parse(s.substring(i * 11, i * 11 + 11), radix: 2)],
  ].join(' ');
}

/// Lowercases [phrase], collapses whitespace runs to single spaces and trims.
String normalizePhrase(String phrase) =>
    phrase.toLowerCase().trim().split(RegExp(r'\s+')).join(' ');

final Map<String, int> _wordIndex = {
  for (var i = 0; i < bip39Words.length; i++) bip39Words[i]: i,
};

/// True when [phrase] is 12 BIP-39 words with a correct checksum.
bool isValidPhrase(String phrase) {
  final words = normalizePhrase(phrase).split(' ');
  if (words.length != 12) return false;
  final bits = StringBuffer();
  for (final w in words) {
    final i = _wordIndex[w];
    if (i == null) return false;
    bits.write(i.toRadixString(2).padLeft(11, '0'));
  }
  final s = bits.toString();
  final entropy = [
    for (var i = 0; i < 16; i++)
      int.parse(s.substring(i * 8, i * 8 + 8), radix: 2),
  ];
  return _sha256(entropy)[0] >> 4 == int.parse(s.substring(128), radix: 2);
}

/// The sha256 of the normalized [phrase]. Only this is stored.
List<int> hashPhrase(String phrase) =>
    _sha256(utf8.encode(normalizePhrase(phrase)));
