import 'dart:convert';

import 'package:roulette_protocol/roulette_protocol.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What the app remembers between launches in server mode.
abstract interface class AccountStore {
  /// The saved device token and recovery phrase, or null.
  Future<({String token, String phrase})?> loadAccount();

  /// Saves the device token and recovery phrase.
  Future<void> saveAccount(String token, String phrase);

  /// Forgets the account and any pending round.
  Future<void> clearAccount();

  /// The round request sent but not yet answered; unreadable data is
  /// cleared and read as null.
  Future<RoundRequest?> loadPending();

  /// Saves [r] before it is sent, so a restart can resend it unchanged.
  Future<void> savePending(RoundRequest r);

  /// Forgets the pending round.
  Future<void> clearPending();

  /// The La Partage choice; true by default.
  Future<bool> loadLaPartage();

  /// Saves the La Partage choice.
  Future<void> saveLaPartage(bool on);

  /// The last balance and results seen, so a player launching offline sees
  /// their own numbers. Unreadable data reads as null.
  Future<({int balance, List<int> lastResults})?> loadSnapshot();

  /// Saves the last known [balance] and [lastResults].
  Future<void> saveSnapshot(int balance, List<int> lastResults);

  /// Forgets the saved snapshot.
  Future<void> clearSnapshot();
}

/// [AccountStore] on shared preferences.
final class PrefsAccountStore implements AccountStore {
  /// Creates the store. Tests may pass their own [prefs].
  PrefsAccountStore({SharedPreferencesAsync? prefs})
    : _p = prefs ?? SharedPreferencesAsync();

  final SharedPreferencesAsync _p;

  static const _account = 'tableside.account';
  static const _pending = 'tableside.pending';
  static const _partage = 'tableside.laPartage';
  static const _snapshot = 'tableside.snapshot';

  /// A key holding another type reads as absent; real storage errors still
  /// propagate.
  Future<String?> _string(String key) async {
    try {
      return await _p.getString(key);
    } on TypeError {
      return null;
    }
  }

  @override
  Future<({String token, String phrase})?> loadAccount() async {
    final raw = await _string(_account);
    if (raw == null) return null;
    try {
      final m = jsonDecode(raw) as Map;
      final token = m['token'];
      final phrase = m['phrase'];
      if (token is! String || phrase is! String) return null;
      return (token: token, phrase: phrase);
    } on Object {
      return null;
    }
  }

  @override
  Future<void> saveAccount(String token, String phrase) =>
      _p.setString(_account, jsonEncode({'token': token, 'phrase': phrase}));

  @override
  Future<void> clearAccount() async {
    // The account record goes last, so a partial failure never leaves a new
    // account next to the old one's pending round or snapshot.
    await _p.remove(_pending);
    await _p.remove(_snapshot);
    await _p.remove(_account);
  }

  @override
  Future<RoundRequest?> loadPending() async {
    try {
      final raw = await _p.getString(_pending);
      if (raw == null) return null;
      return RoundRequest.fromJson(jsonDecode(raw));
    } on TypeError {
      await _p.remove(_pending);
      return null;
    } on FormatException {
      await _p.remove(_pending);
      return null;
    }
  }

  @override
  Future<void> savePending(RoundRequest r) =>
      _p.setString(_pending, jsonEncode(r.toJson()));

  @override
  Future<void> clearPending() => _p.remove(_pending);

  @override
  Future<bool> loadLaPartage() async {
    try {
      return await _p.getBool(_partage) ?? true;
    } on TypeError {
      return true;
    }
  }

  @override
  Future<void> saveLaPartage(bool on) => _p.setBool(_partage, on);

  @override
  Future<({int balance, List<int> lastResults})?> loadSnapshot() async {
    final raw = await _string(_snapshot);
    if (raw == null) return null;
    try {
      final m = jsonDecode(raw) as Map;
      final b = m['balance'];
      if (b is! int || b < 0) return null;
      final r = <int>[
        for (final x in m['lastResults'] as List)
          if (x is int) x else throw const FormatException('result'),
      ];
      return (balance: b, lastResults: r);
    } on Object {
      return null;
    }
  }

  @override
  Future<void> clearSnapshot() => _p.remove(_snapshot);

  @override
  Future<void> saveSnapshot(int balance, List<int> lastResults) => _p.setString(
    _snapshot,
    jsonEncode({'balance': balance, 'lastResults': lastResults}),
  );
}

/// In-memory [AccountStore] for tests.
final class MemoryAccountStore implements AccountStore {
  ({String token, String phrase})? _account;
  RoundRequest? _pending;
  bool _laPartage = true;
  ({int balance, List<int> lastResults})? _snap;

  @override
  Future<({String token, String phrase})?> loadAccount() async => _account;

  @override
  Future<void> saveAccount(String token, String phrase) async =>
      _account = (token: token, phrase: phrase);

  @override
  Future<void> clearAccount() async {
    _account = null;
    _pending = null;
    _snap = null;
  }

  @override
  Future<RoundRequest?> loadPending() async => _pending;

  @override
  Future<void> savePending(RoundRequest r) async => _pending = r;

  @override
  Future<void> clearPending() async => _pending = null;

  @override
  Future<bool> loadLaPartage() async => _laPartage;

  @override
  Future<void> saveLaPartage(bool on) async => _laPartage = on;

  @override
  Future<({int balance, List<int> lastResults})?> loadSnapshot() async => _snap;

  @override
  Future<void> clearSnapshot() async => _snap = null;

  @override
  Future<void> saveSnapshot(int balance, List<int> lastResults) async =>
      _snap = (balance: balance, lastResults: List.of(lastResults));
}
