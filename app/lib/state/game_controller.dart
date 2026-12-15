import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:roulette_engine/roulette_engine.dart';
import 'package:roulette_protocol/roulette_protocol.dart';

import '../net/account_store.dart';
import '../net/api_client.dart';
import '../version.dart' as version;
import 'game_store.dart';

part 'server_game_controller.dart';

String _n(int v) {
  final s = v.abs().toString();
  final b = StringBuffer(v < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

/// Holds the current [GameState], runs every action through the engine and
/// saves it. Refusals become a [message]; nothing escapes to the UI.
final class GameController extends ChangeNotifier {
  /// Creates a controller. [seeds] defaults to a secure random source.
  GameController(this._store, {SeedSource? seeds})
    : _seeds = seeds ?? FairRng.secureSource();

  /// Chip values the player can pick.
  static const List<int> chipValues = [10, 50, 100, 500, 1000];

  final GameStore _store;
  final SeedSource _seeds;
  GameState _state = GameState.initial(() => List.filled(32, 0));
  int _chip = 10;
  String? _message;
  int _messageId = 0;
  bool _needsResume = false;
  bool _busy = false;
  bool _ready = false;
  Timer? _timer;
  Future<void> _saves = Future.value();

  /// The current game.
  GameState get state => _state;

  /// The chip used by [place] and call bets.
  int get selectedChip => _chip;

  /// The last refusal or notice, as plain text for a toast.
  String? get message => _message;

  /// Increments on every new [message], so repeats can be told apart.
  int get messageId => _messageId;

  /// True when the loaded game was locked; the UI opens the wheel in resume
  /// mode and calls [finishSpin].
  bool get needsResume => _needsResume;

  /// True while [spin] waits for the save. Further spins are ignored.
  bool get busy => _busy;

  /// False until [init] has loaded the game; actions are ignored before then.
  bool get ready => _ready;

  /// True when the server can't be reached; spinning is off. Always false for
  /// the on-device game.
  bool get offline => false;

  /// True while a server request is slow to answer. Always false on device.
  bool get waking => false;

  /// Set while the server refuses this network's launch as `rate_limited`:
  /// how long it asked us to wait. Null otherwise, and always on device.
  Duration? get rateLimitedFor => null;

  /// False while a server game has no session yet; spinning, the auto-spin
  /// countdown and free chips wait for it. Always true on device.
  bool get connected => true;

  /// True when rounds are played on the server.
  bool get isServer => false;

  /// Asks the server for the pocket counts in the background. Failures are
  /// ignored and the last counts stay. Does nothing on device.
  Future<void> refreshStats() async {}

  /// How often each pocket 0..36 came up over the player's spins, or null
  /// until known. On device it counts the saved results (the last 20).
  List<int>? get pocketCounts {
    final counts = List.filled(37, 0);
    for (final p in _state.history) {
      counts[p]++;
    }
    return counts;
  }

  /// The server's all-time totals from `GET /v1/stats`, or null on device and
  /// until the first answer.
  StatsResponse? get serverStats => null;

  /// Tries the server again. Does nothing on device.
  Future<void> retry() async {}

  /// The saved recovery phrase of a server game; null on device.
  String? get recoveryPhrase => null;

  /// Moves a server account to this device from its recovery phrase. Returns
  /// true on success. Always false on device.
  Future<bool> restore(String phrase) async => false;

  /// Erases the player's data and starts over. Returns true when it is gone;
  /// otherwise a [message] says why not. On device it resets the saved game.
  Future<bool> deleteData() async {
    if (_busy || !_ready) return false;
    final fresh = GameState.initial(_seeds);
    try {
      await _enqueue(fresh);
    } on Object {
      _whisper('Couldn\'t erase your data. Try again.');
      return false;
    }
    _timer?.cancel();
    _state = fresh;
    _needsResume = false;
    _chip = 10;
    notifyListeners();
    return true;
  }

  /// Whether [chip] fits in the available balance.
  bool canAfford(int chip) => chip <= _state.available;

  /// Loads the saved game, or starts a new one. Never throws.
  Future<void> init() async {
    GameState? loaded;
    try {
      loaded = await _store.load();
    } on Object {
      loaded = null;
    }
    if (loaded == null) {
      _state = GameState.initial(_seeds);
      await _save(_state, 'Couldn\'t save your game.');
    } else {
      // A settled round was already paid; closing before "Next round"
      // just continues to the next round (its result is in the history).
      _state = loaded.phase == Phase.settled ? loaded.nextRound() : loaded;
      _needsResume = loaded.phase == Phase.locked;
    }
    _fixChip();
    _ready = true;
    notifyListeners();
  }

  /// Picks the chip for the next bets. Ignores values not in [chipValues].
  void selectChip(int value) {
    if (!chipValues.contains(value)) return;
    if (!canAfford(value)) {
      _say('Not enough chips. You have ${_n(_state.available)} available.');
      return;
    }
    _chip = value;
    notifyListeners();
  }

  /// Puts the selected chip on [spot].
  void place(BetSpot spot) => _act((s) => s.place(spot, _chip));

  /// Puts the selected chip per unit on every bet of [bet].
  void placeCallBet(CallBet bet) => _act((s) => s.placeCallBet(bet, _chip));

  /// Undoes the last table step.
  void undo() => _act((s) => s.undo());

  /// Removes all chips from the table.
  void clear() => _act((s) => s.clear());

  /// Repeats the previous round's bets.
  void rebet() => _act((s) => s.rebet());

  /// Doubles every stack on the table.
  void doubleBets() =>
      _act((s) => s.doubleBets(), emptyMessage: 'Nothing to double.');

  /// Sets the client seed. Returns false (with a [message]) if it is invalid.
  FutureOr<bool> setClientSeed(String s) {
    if (_busy || !_ready) return false;
    try {
      final next = _state.setClientSeed(s);
      _apply(next);
      return true;
    } on ArgumentError {
      _say('Use 1 to 64 characters.');
      return false;
    } on RoundException catch (e) {
      _refuse(e);
      return false;
    }
  }

  /// Turns La Partage on or off.
  void setLaPartage(bool on) => _act((s) => s.setLaPartage(on));

  /// Resets a broke player to the starting balance.
  void topUp() => _act((s) => s.topUp());

  /// Locks the round, saves it, then starts the spin. Returns the winning
  /// pocket, or null when refused or the save failed (nothing is debited).
  Future<int?> spin() async {
    if (!_ready || _busy || _state.phase != Phase.betting) return null;
    _busy = true;
    notifyListeners();
    try {
      final GameState locked;
      try {
        locked = _state.lock();
      } on RoundException catch (e) {
        _refuse(e);
        return null;
      }
      _timer?.cancel();
      try {
        await _enqueue(locked);
      } on StaleSaveException {
        _say(_staleMessage);
        return null;
      } on Object {
        _scheduleSave(); // the cancelled betting save still has to happen
        _say(
          'Couldn\'t save this round, so it wasn\'t spun. '
          'Your chips are back.',
        );
        return null;
      }
      _state = locked.beginSpin();
      return locked.committed!.pocket;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// Pays out the locked round and saves. Does nothing if already settled.
  Future<void> finishSpin() async {
    if (_state.phase != Phase.locked && _state.phase != Phase.spinning) return;
    _timer?.cancel();
    _state = _state.settle(_seeds);
    _needsResume = false;
    _fixChip();
    notifyListeners();
    await _save(_state, 'Couldn\'t save your result.');
  }

  /// Starts the next betting round.
  void nextRound() => _act((s) => s.nextRound());

  bool _disposed = false;

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners(); // async work may finish later
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }

  static const _staleMessage =
      'This game changed in another tab. Reload to continue.';

  /// Sets [message] without a toast, for a screen that shows it itself.
  void _whisper(String text) {
    _message = text;
    notifyListeners();
  }

  void _say(String text) {
    _message = text;
    _messageId++;
    notifyListeners();
  }

  void _act(GameState Function(GameState) f, {String? emptyMessage}) {
    if (_busy || !_ready) return;
    try {
      _apply(f(_state));
    } on RoundException catch (e) {
      _refuse(e, emptyMessage: emptyMessage);
    }
  }

  void _apply(GameState next) {
    _state = next;
    _fixChip();
    _scheduleSave(); // before notifying, so a listener's spin() cancels it
    notifyListeners();
  }

  /// R2: saves the betting table 300 ms after the last change.
  void _scheduleSave() {
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 300), () {
      _save(_state, null);
    });
  }

  /// Runs saves one after another, so an older save can never land after a
  /// newer one (a betting save must not overwrite a locked round).
  Future<void> _enqueue(GameState s) {
    final next = _saves.then((_) => _store.save(s));
    _saves = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  /// Saves [s]; [failMessage] null means ignore non-stale errors.
  Future<void> _save(GameState s, String? failMessage) async {
    try {
      await _enqueue(s);
    } on StaleSaveException {
      _say(_staleMessage);
    } on Object {
      if (failMessage != null) _say(failMessage);
    }
  }

  /// R9: drop to the largest chip that still fits.
  void _fixChip() {
    if (canAfford(_chip)) return;
    _chip = chipValues.where(canAfford).fold(10, (a, b) => b > a ? b : a);
  }

  void _refuse(RoundException e, {String? emptyMessage}) {
    final left = e.remaining ?? 0;
    final remaining = _n(left);
    final limit = _n(e.limit ?? 0);
    _say(switch (e.error) {
      RoundError.insufficientBalance =>
        'Not enough chips. You have $remaining available.',
      RoundError.spotLimit =>
        left <= 0
            ? 'Limit reached on this bet.'
            : 'Max $limit on this bet. $remaining more allowed.',
      RoundError.tableLimit =>
        left <= 0
            ? 'Table limit reached.'
            : 'Table max is $limit. $remaining more allowed.',
      RoundError.belowMinimum => 'Minimum bet is $limit.',
      RoundError.emptyTable => emptyMessage ?? 'Place a bet first.',
      RoundError.nothingToRebet => 'No previous bets to repeat.',
      RoundError.topUpNotNeeded => 'You still have chips.',
      RoundError.wrongPhase => 'Wait for this round to finish.',
    });
  }
}
