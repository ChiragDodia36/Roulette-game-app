import 'package:shared_preferences/shared_preferences.dart';

/// Small player choices kept between launches: the 18+ acknowledgement and
/// the auto-spin switch.
abstract interface class SettingsStore {
  /// True once the player confirmed they are 18 or older.
  Future<bool> loadAgeOk();

  /// Saves the 18+ acknowledgement.
  Future<void> saveAgeOk(bool ok);

  /// The auto-spin choice, or null when the player never chose.
  Future<bool?> loadAutoSpin();

  /// Saves the auto-spin choice.
  Future<void> saveAutoSpin(bool on);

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
  Future<void> clear() async {
    // The gate flag goes first: a partial failure still shows the gate.
    await _p.remove(_ageKey);
    await _p.remove(_autoKey);
    // A fresh start shows the first-use tips again.
    await _p.remove('roulette.betCoachSeen');
    await _p.remove('tableside.installHintSeen');
  }
}

/// In-memory [SettingsStore] for tests.
final class MemorySettingsStore implements SettingsStore {
  /// Creates a store, optionally with starting values.
  MemorySettingsStore({this.ageOk = false, this.autoSpin});

  /// The stored 18+ acknowledgement.
  bool ageOk;

  /// The stored auto-spin choice; null when never chosen.
  bool? autoSpin;

  @override
  Future<bool> loadAgeOk() async => ageOk;

  @override
  Future<void> saveAgeOk(bool ok) async => ageOk = ok;

  @override
  Future<bool?> loadAutoSpin() async => autoSpin;

  @override
  Future<void> saveAutoSpin(bool on) async => autoSpin = on;

  @override
  Future<void> clear() async {
    ageOk = false;
    autoSpin = null;
  }
}
