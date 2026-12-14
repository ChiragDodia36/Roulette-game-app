import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// Encrypts 32-byte round seeds at rest with AES-256-GCM.
///
/// Stored `ciphertext` is the sealed seed followed by the 16-byte GCM tag.
final class SeedVault {
  SeedVault._(this._key);

  /// Builds a vault from a base64 32-byte key (the `SEED_KEY` setting).
  /// Throws [StateError] if [key] is missing or not 32 bytes, so the server
  /// fails closed. The message never includes the key.
  factory SeedVault.fromBase64Key(String? key) {
    if (key == null || key.trim().isEmpty) {
      throw StateError('SEED_KEY is not set');
    }
    final List<int> bytes;
    try {
      bytes = base64.decode(key.trim());
    } on FormatException {
      throw StateError('SEED_KEY is not valid base64');
    }
    if (bytes.length != 32) {
      throw StateError('SEED_KEY must decode to 32 bytes');
    }
    return SeedVault._(SecretKey(Uint8List.fromList(bytes)));
  }

  final SecretKey _key;
  static final AesGcm _aes = AesGcm.with256bits();

  /// Seals [seed32] under a fresh random 12-byte IV.
  Future<({List<int> ciphertext, List<int> iv})> encrypt(
    List<int> seed32,
  ) async {
    if (seed32.length != 32) throw ArgumentError('Seed must be 32 bytes');
    final box = await _aes.encrypt(seed32, secretKey: _key);
    return (ciphertext: [...box.cipherText, ...box.mac.bytes], iv: box.nonce);
  }

  /// Opens a seed sealed by [encrypt]. Throws if the key is wrong or the
  /// data was altered.
  Future<List<int>> decrypt({
    required List<int> ciphertext,
    required List<int> iv,
  }) async {
    if (ciphertext.length < 16) throw ArgumentError('Ciphertext too short');
    final split = ciphertext.length - 16;
    final box = SecretBox(
      ciphertext.sublist(0, split),
      nonce: iv,
      mac: Mac(ciphertext.sublist(split)),
    );
    return _aes.decrypt(box, secretKey: _key);
  }
}
