import 'package:roulette_engine/roulette_engine.dart';

/// Largest integer every JSON implementation represents exactly (2^53 - 1).
const int maxSafeInt = 9007199254740991;

final RegExp _uuid4 = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);
final RegExp _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);
final RegExp _hex64 = RegExp(r'^[0-9a-f]{64}$');
final RegExp _token = RegExp(r'^[A-Za-z0-9_-]{43}$');

/// Strict, field-by-field reader over one decoded JSON object. Every failure
/// is a [FormatException] naming the field. Values are never echoed in
/// messages, so seeds and tokens cannot leak through an error.
final class JsonReader {
  JsonReader._(this._map, this.path);

  /// Reads [json] as an object named [path] (used in messages).
  factory JsonReader(Object? json, String path) {
    if (json is! Map) throw FormatException('$path must be an object');
    return JsonReader._(json, path);
  }

  final Map<dynamic, dynamic> _map;

  /// Name of this object in error messages.
  final String path;

  FormatException _bad(String key, String why) =>
      FormatException('$path.$key $why');

  Object _required(String key) {
    final Object? v = _map[key];
    if (v == null) throw _bad(key, 'is required');
    return v;
  }

  /// The raw value at [key], or null if missing or null.
  Object? optional(String key) => _map[key];

  /// An integer in [min]..[max]; doubles, booleans and strings are rejected.
  int integer(String key, {int min = 0, int max = maxSafeInt}) {
    final v = _required(key);
    if (v is! int) throw _bad(key, 'must be an integer');
    if (v < min || v > max) throw _bad(key, 'must be in $min..$max');
    return v;
  }

  /// A boolean.
  bool boolean(String key) {
    final v = _required(key);
    if (v is! bool) throw _bad(key, 'must be a boolean');
    return v;
  }

  /// A string of [minLength]..[maxLength] UTF-16 units.
  String string(String key, {int minLength = 1, int maxLength = 256}) {
    final v = _required(key);
    if (v is! String) throw _bad(key, 'must be a string');
    if (v.length < minLength || v.length > maxLength) {
      throw _bad(key, 'must be $minLength..$maxLength characters');
    }
    return v;
  }

  /// A lowercase UUID v4.
  String uuid4(String key) {
    final v = string(key, minLength: 36, maxLength: 36);
    if (!_uuid4.hasMatch(v)) throw _bad(key, 'must be a lowercase UUID v4');
    return v;
  }

  /// A lowercase UUID of any version.
  String uuid(String key) {
    final v = string(key, minLength: 36, maxLength: 36);
    if (!_uuid.hasMatch(v)) throw _bad(key, 'must be a lowercase UUID');
    return v;
  }

  /// 64 lowercase hex characters.
  String hex64(String key) {
    final v = string(key, minLength: 64, maxLength: 64);
    if (!_hex64.hasMatch(v)) throw _bad(key, 'must be 64 lowercase hex digits');
    return v;
  }

  /// A device token: 32 bytes as unpadded base64url (43 characters).
  String token(String key) {
    final v = string(key, minLength: 43, maxLength: 43);
    if (!_token.hasMatch(v)) throw _bad(key, 'must be 43 base64url characters');
    return v;
  }

  /// A lucky phrase: already trimmed, 1..64 runes.
  String clientSeed(String key) {
    final v = _required(key);
    if (v is! String) throw _bad(key, 'must be a string');
    if (v != v.trim()) throw _bad(key, 'must not have surrounding whitespace');
    _checkSeedChars(key, v);
    final runes = v.runes.length;
    if (runes < 1 || runes > 64) throw _bad(key, 'must be 1..64 characters');
    return v;
  }

  // Rejects C0 controls (including tab and newline), DEL, and unpaired
  // UTF-16 surrogates, which cannot be stored as UTF-8 text or jsonb.
  void _checkSeedChars(String key, String v) {
    final u = v.codeUnits;
    for (var i = 0; i < u.length; i++) {
      final c = u[i];
      if (c < 0x20 || c == 0x7f) {
        throw _bad(key, 'must not contain control characters');
      }
      if (c >= 0xD800 && c <= 0xDBFF) {
        if (i + 1 < u.length && u[i + 1] >= 0xDC00 && u[i + 1] <= 0xDFFF) {
          i++;
          continue;
        }
        throw _bad(key, 'must not contain unpaired surrogates');
      }
      if (c >= 0xDC00 && c <= 0xDFFF) {
        throw _bad(key, 'must not contain unpaired surrogates');
      }
    }
  }

  /// A list with [minLength]..[maxLength] entries; each is parsed by [parse]
  /// with a path like `RoundRequest.bets[2]`.
  List<T> list<T>(
    String key,
    T Function(Object? item, String itemPath) parse, {
    int minLength = 0,
    int maxLength = 1000,
  }) {
    final v = _required(key);
    if (v is! List) throw _bad(key, 'must be an array');
    if (v.length < minLength || v.length > maxLength) {
      throw _bad(key, 'must have $minLength..$maxLength entries');
    }
    return List.unmodifiable([
      for (var i = 0; i < v.length; i++) parse(v[i], '$path.$key[$i]'),
    ]);
  }

  /// A list of integers in [min]..[max].
  List<int> ints(
    String key, {
    required int min,
    required int max,
    int minLength = 0,
    int maxLength = 1000,
  }) => list<int>(
    key,
    (item, p) {
      if (item is! int) throw FormatException('$p must be an integer');
      if (item < min || item > max) {
        throw FormatException('$p must be in $min..$max');
      }
      return item;
    },
    minLength: minLength,
    maxLength: maxLength,
  );

  /// Parses a nested object with [parse], naming it `path.key` in errors.
  T object<T>(String key, T Function(Object? json, String path) parse) =>
      parse(_required(key), '$path.$key');
}

/// Parses a [BetSpot] id, rethrowing a bad one as a [FormatException] that
/// names [path].
BetSpot parseSpot(String id, String path) {
  try {
    return BetSpot.fromId(id);
  } on FormatException {
    throw FormatException('$path is not a legal bet spot');
  }
}

/// True if two lists hold equal elements in order.
bool listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
