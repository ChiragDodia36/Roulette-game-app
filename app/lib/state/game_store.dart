import 'dart:convert';

import 'package:roulette_engine/roulette_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Thrown by [GameStore.save] when another tab or instance has written newer
/// data (PLAN R6).
final class StaleSaveException implements Exception {
  /// Creates the exception.
  const StaleSaveException();

  @override
  String toString() => 'StaleSaveException';
}

/// Where the game is saved between launches.
abstract interface class GameStore {
  /// Loads the saved game, or null when there is none or it is unreadable.
  Future<GameState?> load();

  /// Saves atomically. Throws [StaleSaveException] if the stored revision
  /// moved on since this store's last load or save. Other failures propagate.
  Future<void> save(GameState state);
}

/// Shared revision logic. Subclasses only move raw strings.
abstract base class _RevStore implements GameStore {
  int _known = 0;

  Future<String?> _read();
  Future<void> _write(String raw);
  Future<void> _writeCorrupt(String raw);

  static int _revOf(String? raw) {
    if (raw == null) return 0;
    try {
      final rev = (jsonDecode(raw) as Map)['rev'];
      return rev is int ? rev : 0;
    } on Object {
      return 0;
    }
  }

  @override
  Future<GameState?> load() async {
    final raw = await _read();
    _known = _revOf(raw);
    if (raw == null) return null;
    try {
      final m = jsonDecode(raw) as Map;
      return gameStateFromJson((m['state'] as Map).cast<String, Object?>());
    } on Object {
      // Keep the unreadable value for inspection; the next save replaces it.
      await _writeCorrupt(raw);
      return null;
    }
  }

  @override
  Future<void> save(GameState state) async {
    if (_revOf(await _read()) > _known) throw const StaleSaveException();
    final next = _known + 1;
    await _write(jsonEncode({'rev': next, 'state': gameStateToJson(state)}));
    _known = next;
  }
}

/// Saves to `shared_preferences` under one key, so a save is one write.
final class PrefsGameStore extends _RevStore {
  /// Creates a store; [prefs] is injectable for tests.
  PrefsGameStore({SharedPreferencesAsync? prefs})
    : _prefs = prefs ?? SharedPreferencesAsync();

  static const _key = 'roulette.state.v1';
  static const _corruptKey = 'roulette.state.corrupt';

  final SharedPreferencesAsync _prefs;

  @override
  Future<String?> _read() => _prefs.getString(_key);

  @override
  Future<void> _write(String raw) => _prefs.setString(_key, raw);

  @override
  Future<void> _writeCorrupt(String raw) => _prefs.setString(_corruptKey, raw);
}

/// The storage behind a [MemoryGameStore]. Two stores sharing one backing
/// behave like two tabs.
final class MemoryBacking {
  /// The stored JSON string, or null.
  String? raw;

  /// The last unreadable value that was set aside.
  String? corrupt;
}

/// In-memory store for tests and as a fallback.
final class MemoryGameStore extends _RevStore {
  /// Creates a store over [backing] (a fresh one when omitted).
  MemoryGameStore({MemoryBacking? backing})
    : backing = backing ?? MemoryBacking();

  /// The shared storage.
  final MemoryBacking backing;

  /// The stored JSON string (shortcut for [backing]).
  String? get raw => backing.raw;
  set raw(String? v) => backing.raw = v;

  /// Number of successful saves through this store.
  int saves = 0;

  /// When true, the next save throws a [StateError] and clears the flag.
  bool failNextSave = false;

  /// Awaited at the start of every save, so a test can hold a save open.
  Future<void> Function()? beforeSave;

  @override
  Future<String?> _read() async => backing.raw;

  @override
  Future<void> _write(String raw) async => backing.raw = raw;

  @override
  Future<void> _writeCorrupt(String raw) async => backing.corrupt = raw;

  @override
  Future<void> save(GameState state) async {
    await beforeSave?.call();
    if (failNextSave) {
      failNextSave = false;
      throw StateError('save failed');
    }
    await super.save(state);
    saves++;
  }
}
