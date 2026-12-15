import 'package:shared_preferences/shared_preferences.dart';

/// Small player choices kept between launches: the 18+ acknowledgement and
/// the auto-spin switch and the text size.
abstract interface class SettingsStore {
  /// True once the player confirmed they are 18 or older.
  Future<bool> loadAgeOk();

  /// Saves the 18+ acknowledgement.
  Future<void> saveAgeOk(bool ok);

  /// The auto-spin choice, or null when the player never chose.
  Future<bool?> loadAutoSpin();

  /// Saves the auto-spin choice.
  Future<void> saveAutoSpin(bool on);

  /// The in-app text size factor (1.0 to 1.6), or null to follow the system.
  Future<double?> loadTextScale();

  /// Saves the text size factor; null goes back to following the system.
  Future<void> saveTextScale(double? factor);

  /// Forgets every setting, so the next launch starts from the gate.
  Future<void> clear();
}

/// [SettingsStore] on shared preferences.
final class PrefsSettingsStore implements SettingsStore {
  /// Creates the store. Tests may pass their own [prefs].
  // ignore: prefer_initializing_formals
  PrefsSettingsStore({SharedPreferencesAsync? prefs}) : _prefs = prefs;

  final SharedPreferencesAsync? _prefs;

  /// Created on first use, so a test that never touches storage needs none.
  late final SharedPreferencesAsync _p = _prefs ?? SharedPreferencesAsync();

  static const _ageKey = 'tableside.ageOk';
  static const _autoKey = 'tableside.autoSpin';
  static const _scaleKey = 'tableside.textScale';

  /// A key holding another type reads as absent; real storage errors still
  /// propagate.
  Future<bool?> _bool(String key) async {
    try {
      return await _p.getBool(key);
    } on TypeError {
      return null;
    }
  }

  @override
  Future<bool> loadAgeOk() async => await _bool(_ageKey) ?? false;

  @override
  Future<void> saveAgeOk(bool ok) => _p.setBool(_ageKey, ok);

  @override
  Future<bool?> loadAutoSpin() => _bool(_autoKey);

  @override
  Future<void> saveAutoSpin(bool on) => _p.setBool(_autoKey, on);

  @override
  Future<double?> loadTextScale() async {
    try {
      return await _p.getDouble(_scaleKey);
    } on TypeError {
      return null;
    }
  }

  @override
  Future<void> saveTextScale(double? factor) =>
      factor == null ? _p.remove(_scaleKey) : _p.setDouble(_scaleKey, factor);

  @override
  Future<void> clear() async {
    // The gate flag goes first: a partial failure still shows the gate.
    await _p.remove(_ageKey);
    await _p.remove(_autoKey);
    await _p.remove(_scaleKey);
    // A fresh start shows the first-use tips again.
    await _p.remove('roulette.betCoachSeen');
    await _p.remove('tableside.installHintSeen');
  }
}

/// In-memory [SettingsStore] for tests.
final class MemorySettingsStore implements SettingsStore {
  /// Creates a store, optionally with starting values.
  MemorySettingsStore({this.ageOk = false, this.autoSpin, this.textScale});

  /// The stored 18+ acknowledgement.
  bool ageOk;

  /// The stored auto-spin choice; null when never chosen.
  bool? autoSpin;

  /// The stored text size factor; null follows the system.
  double? textScale;

  @override
  Future<bool> loadAgeOk() async => ageOk;

  @override
  Future<void> saveAgeOk(bool ok) async => ageOk = ok;

  @override
  Future<bool?> loadAutoSpin() async => autoSpin;

  @override
  Future<void> saveAutoSpin(bool on) async => autoSpin = on;

  @override
  Future<double?> loadTextScale() async => textScale;

  @override
  Future<void> saveTextScale(double? factor) async => textScale = factor;

  @override
  Future<void> clear() async {
    ageOk = false;
    autoSpin = null;
    textScale = null;
  }
}
