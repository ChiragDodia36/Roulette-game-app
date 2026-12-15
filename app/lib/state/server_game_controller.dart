// Named parameters can't be private, so the fields are assigned by hand.
// ignore_for_file: prefer_initializing_formals

part of 'game_controller.dart';

/// Thrown inside the launch chain when its retry budget is spent.
final class _GaveUp implements Exception {
  const _GaveUp([this.retryAfter, this.rateLimited = false]);

  /// The server's own wait that did not fit the budget, if any.
  final Duration? retryAfter;

  /// True when the last refusal was `rate_limited`.
  final bool rateLimited;
}

/// Thrown when the controller was disposed while a request chain ran.
final class _Disposed implements Exception {
  const _Disposed();
}

/// Plays every round on the Tableside server. The server owns the seeds, the
/// balance and the settlement; this class only sends requests, verifies each
/// answer with the protocol's [verifyRound] and shows the result.
///
/// Server states hold an empty `FairnessState.serverSeed` (the seed stays on
/// the server until the round is revealed) and are never saved with a
/// `GameStore`.
final class ServerGameController extends GameController {
  /// Creates the controller. [sleep] is injected so tests skip the backoff.
  ServerGameController({
    required TablesideApi api,
    required AccountStore accounts,
    Future<void> Function(Duration) sleep = Future.delayed,
    String appVersion = version.appVersion,
    Duration Function()? clock,
  }) : _api = api,
       _clock = clock,
       _accounts = accounts,
       _sleep = sleep,
       _appVersion = appVersion,
       super(_NoStore());

  final TablesideApi _api;
  final AccountStore _accounts;
  final Future<void> Function(Duration) _sleep;
  final String _appVersion;

  /// Monotonic time source for the retry chains. Without one, a stopwatch
  /// is used, or the sum of the sleeps when that is larger (tests that skip
  /// the real sleeping).
  final Duration Function()? _clock;

  /// The player's La Partage choice; a resumed round may show its own.
  bool _partage = true;

  /// The replay of a pending request and its answer, already verified.
  RoundRequest? _replayReq;
  RoundResponse? _replayRes;

  /// True while the locked round came from the session's `unacked`.
  bool _isResume = false;

  /// The session balance when that round was resumed.
  int _resumeBalance = 0;

  /// A token the server rejected whose record could not be cleared.
  String? _expiredToken;

  /// The recovery phrase of the saved account, for the Settings sheet.
  String? _phrase;

  bool _offline = false;
  Duration? _limitedFor;
  bool _waking = false;
  bool _connecting = false;
  bool _starting = false;

  /// True for the whole of a restore or delete: nothing reconnects meanwhile.
  bool _changingAccount = false;

  /// True once a session was read, so the offline snapshot isn't needed.
  bool _synced = false;
  Timer? _retryTimer;

  /// The verified answer for the round on the wheel, until it settles.
  RoundResponse? _result;

  /// The settled round still to acknowledge when the next one starts.
  String? _toAck;

  /// Bets of a refused pending round, put back on the table after the session
  /// loads.
  List<Bet>? _keep;

  static const _expiredMessage =
      'Your table expired, so you\'re starting fresh with 10,000 chips.';
  static const _failedCheckMessage = 'This spin failed its fairness check.';
  static const _firstWake = Duration(seconds: 5);
  static const _firstOffline = Duration(seconds: 20);
  static const _maxDelay = Duration(seconds: 8);
  static const _maxRetryAfter = Duration(seconds: 30);
  static const _recheck = Duration(seconds: 15);

  @override
  bool get offline => _offline;

  @override
  bool get waking => _waking;

  /// Counts from `GET /v1/stats`; null until the first answer.
  List<int>? _counts;

  @override
  List<int>? get pocketCounts => _counts;

  StatsResponse? _stats;

  @override
  StatsResponse? get serverStats => _stats;

  @override
  Duration? get rateLimitedFor => _limitedFor;

  @override
  bool get isServer => true;

  @override
  String? get recoveryPhrase => _phrase;

  @override
  bool get connected => _synced;

  @override
  Future<void> init() async {
    // A second call while starting, connecting or connected changes nothing,
    // so it can never fetch a session over a round already on the table.
    if (_starting || _connecting || (_ready && _synced)) return;
    _starting = true;
    try {
      await _init();
    } finally {
      _starting = false;
    }
  }

  Future<void> _init() async {
    // Local and fast: show the table at once, then talk to the server.
    try {
      await _showSnapshot();
      _partage = await _accounts.loadLaPartage();
      _state = _make(laPartage: _partage);
    } on Object {
      // The defaults will do until the session arrives.
    }
    _fixChip();
    _ready = true;
    notifyListeners();
    await _connect();
    _fixChip();
    notifyListeners();
  }

  @override
  Future<void> retry() async {
    if (!_offline || _busy) return;
    _retryTimer?.cancel();
    await _connect();
    notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _retryTimer?.cancel();
    super.dispose();
  }

  // Table edits are not saved in server mode.
  @override
  void _scheduleSave() {}

  // ---- connecting -------------------------------------------------------

  /// Steps 1 to 3 of launch: account, pending round, session. Sets [offline]
  /// and schedules another try when the server stays out of reach.
  Future<void> _connect() async {
    if (_connecting || _changingAccount) return;
    _connecting = true;
    try {
      for (var fresh = true; ; fresh = false) {
        try {
          await _ensureAccount();
          _partage = await _accounts.loadLaPartage();
          await _resendPending();
          _applySession(await _retrying(_api.session, budget: _firstOffline));
          _setLink(offline: false, waking: false);
          return;
        } on ApiException catch (e) {
          if (e.error.code != ApiErrorCode.unauthenticated || !fresh) rethrow;
          await _forgetAccount();
        }
      }
    } on _Disposed {
      return;
    } on _GaveUp catch (g) {
      _goOffline(g.retryAfter, g.rateLimited);
    } on ApiException catch (e) {
      // Not something waiting will fix (for example an old app version).
      _say(
        e.error.code == ApiErrorCode.upgradeRequired
            ? 'A new version is ready. Reload to update.'
            : 'Can\'t reach the table right now.',
      );
      _goOffline();
    } on Object {
      // Storage failed; treat it like being offline and try again later.
      _goOffline();
    } finally {
      _connecting = false;
    }
  }

  /// Offline at launch: show the last balance and results we knew.
  Future<void> _showSnapshot() async {
    if (_synced) return;
    try {
      final snap = await _accounts.loadSnapshot();
      if (snap != null) {
        _state = _make(balance: snap.balance, history: snap.lastResults);
        _fixChip();
      }
    } on Object {
      // Keep the starting balance.
    }
  }

  void _saveSnapshot(int balance, List<int> lastResults) {
    _accounts
        .saveSnapshot(balance, lastResults)
        .then<void>((_) {}, onError: (Object _) {});
  }

  void _goOffline([Duration? retryAfter, bool rateLimited = false]) {
    if (_disposed) return;
    final limited = rateLimited ? (retryAfter ?? _recheck) : null;
    final changed = limited != _limitedFor;
    _limitedFor = limited;
    _setLink(offline: true, waking: false);
    if (changed) notifyListeners();
    _retryTimer?.cancel();
    if (_changingAccount) return;
    final wait = retryAfter != null && retryAfter > _recheck
        ? retryAfter
        : _recheck;
    _retryTimer = Timer(wait, () async {
      await _connect();
      notifyListeners();
    });
  }

  Future<void> _forgetAccount() async {
    try {
      await _accounts.clearAccount();
    } on Object {
      // A stale record is replaced by the next sign-in.
    }
    _synced = false;
    _newAccount();
    _phrase = null;
    _expiredToken = _api.token;
    _api.token = null;
    _say(_expiredMessage);
  }

  Future<void> _ensureAccount() async {
    final saved = await _accounts.loadAccount();
    if (saved != null && saved.token != _expiredToken) {
      _api.token = saved.token;
      _phrase = saved.phrase;
      return;
    }
    final made = await _retrying(_api.createDevice, budget: _firstOffline);
    await _accounts.saveAccount(made.device.token, made.phrase);
    _api.token = made.device.token;
    _phrase = made.phrase;
  }

  /// Step 2 of launch: sends a round that was saved but never answered.
  Future<void> _resendPending() async {
    _replayReq = _replayRes = null;
    final p = await _accounts.loadPending();
    if (p == null) return;
    try {
      final res = await _retrying(() => _api.spin(p), budget: _firstOffline);
      _replayReq = p;
      _replayRes = res;
      if (!verifyRound(p, res).ok) _say(_failedCheckMessage);
    } on ApiException catch (e) {
      if (e.error.code == ApiErrorCode.unauthenticated) rethrow;
      _keep = [for (final b in p.bets) Bet(BetSpot.fromId(b.spot), b.amount)];
      _say(_refusalText(e, null));
    }
    await _clearPending();
  }

  /// A stale pending record is safe (the next launch replays it), so a failed
  /// clear never hides a result or a refusal.
  Future<void> _clearPending() async {
    try {
      await _accounts.clearPending();
    } on Object {
      // Ignored on purpose.
    }
  }

  // ---- state ------------------------------------------------------------

  GameState _make({
    Phase? phase,
    int? balance,
    TableBets? table,
    bool? laPartage,
    FairnessState? fairness,
    CommittedRound? committed,
    Settlement? lastSettlement,
    List<int>? history,
    List<RoundRecord>? rounds,
    String? rulesetId,
  }) {
    final s = _state;
    return GameState(
      phase: phase ?? s.phase,
      balance: balance ?? s.balance,
      table: table ?? s.table,
      lastBets: s.lastBets,
      laPartage: laPartage ?? s.laPartage,
      fairness: fairness ?? s.fairness,
      committed: committed ?? s.committed,
      lastSettlement: lastSettlement ?? s.lastSettlement,
      history: history ?? s.history,
      rounds: rounds ?? s.rounds,
      rulesetId: rulesetId ?? s.rulesetId,
    );
  }

  /// Builds the betting state from [s], keeping the table. Runs without
  /// awaiting, so nothing placed meanwhile is lost. A round the server still
  /// holds as unacknowledged is resumed when it is the latest one.
  void _applySession(SessionResponse s, {bool resume = true}) {
    if (_disposed) return;
    var table = _state.table;
    final keep = _keep;
    if (keep != null) {
      try {
        table = table.placeAll(
          keep,
          available: s.balance - table.total,
          limits: s.ruleset.limits,
        );
      } on RoundException {
        // The bets no longer fit; start without them.
      }
    }
    _state = GameState(
      phase: Phase.betting,
      balance: s.balance,
      table: table,
      lastBets: _state.lastBets,
      laPartage: _partage,
      fairness: FairnessState(
        serverSeed: const [],
        commitment: s.commitment,
        clientSeed: s.clientSeed,
        nonce: s.nonce,
      ),
      committed: null,
      lastSettlement: _state.lastSettlement,
      history: s.lastResults,
      rounds: _state.rounds,
      rulesetId: s.ruleset.id,
    );
    _keep = null;
    _isResume = false;
    final u = s.unacked;
    if (u != null) {
      if (u.nextCommitment != s.commitment) {
        // Older than the latest round (another tab moved on): just ack it.
        _api.ack(u.roundId).then<void>((_) {}, onError: (Object _) {});
      } else if (resume) {
        _resume(u, s.balance);
      }
    }
    _synced = true;
    _saveSnapshot(s.balance, s.lastResults);
    _fixChip();
  }

  /// Puts an answered but unacknowledged round back on the wheel.
  void _resume(RoundResponse u, int settledBalance) {
    final bets = [
      for (final o in u.outcomes) Bet(BetSpot.fromId(o.spot), o.amount),
    ];
    var req = RoundRequest(
      roundId: u.roundId,
      expectedCommitment: u.commitment,
      expectedNonce: u.nonce,
      clientSeed: u.clientSeed,
      rulesetId: u.rulesetId,
      laPartage: u.laPartage,
      bets: [
        for (final o in u.outcomes) BetDto(spot: o.spot, amount: o.amount),
      ],
      appVersion: _appVersion,
    );
    final replayed = _replayRes;
    final saved = _replayReq;
    // Already verified when it is the very answer the replay returned.
    final seen =
        replayed != null &&
        jsonEncode(replayed.toJson()) == jsonEncode(u.toJson());
    if (saved != null && saved.roundId == u.roundId) req = saved;
    _replayReq = _replayRes = null;
    _lock(req, u, bets, settledBalance - u.totalReturned, verify: !seen);
    _isResume = true;
    _resumeBalance = settledBalance;
    _needsResume = true;
  }

  /// Verifies [res] against [req] and shows it as the locked round. A failed
  /// check is reported, but the server's numbers still win.
  void _lock(
    RoundRequest req,
    RoundResponse res,
    List<Bet> bets,
    int balance, {
    bool verify = true,
  }) {
    if (verify && !verifyRound(req, res).ok) _say(_failedCheckMessage);
    _result = res;
    _state = _make(
      phase: Phase.locked,
      balance: balance,
      table: TableBets.empty,
      laPartage: res.laPartage,
      committed: CommittedRound(
        nonce: res.nonce,
        clientSeed: res.clientSeed,
        serverSeed: _bytes(res.revealedServerSeed),
        commitment: res.commitment,
        bets: bets,
        stake: res.totalStaked,
        pocket: res.pocket,
      ),
    );
  }

  /// Best-effort session refresh after a refusal; the table is kept.
  ///
  /// Only launch and `round_in_progress` pass [resume]: after any other
  /// refusal an unacknowledged round belongs to another tab.
  Future<void> _refresh({bool resume = false}) async {
    try {
      _applySession(await _api.session(), resume: resume);
    } on Object {
      // Keep what is on screen; the next action will try again.
    }
  }

  void _setLink({required bool offline, required bool waking}) {
    if (_offline == offline && _waking == waking) return;
    _offline = offline;
    _waking = waking;
    if (!offline) _limitedFor = null;
    notifyListeners();
  }

  // ---- requests ---------------------------------------------------------

  /// Runs [f], backing off on transient failures: 0.5, 1, 2, 4 then 8 s,
  /// honouring `Retry-After`. Flags [waking] after 5 s and [offline] after
  /// 20 s. Without a [budget] it never gives up (committed chips depend on
  /// it); with one it throws [_GaveUp] once that much waiting is spent.
  Future<T> _retrying<T>(Future<T> Function() f, {Duration? budget}) async {
    final clock = _clock;
    final start = clock?.call() ?? Duration.zero;
    final watch = Stopwatch()..start();
    var slept = Duration.zero;
    Duration elapsed() => clock != null
        ? clock() - start
        : (watch.elapsed > slept ? watch.elapsed : slept);
    // Real-time flags, so a request that hangs still shows its status.
    final wake = Timer(_firstWake, () {
      if (!_disposed) _setLink(offline: _offline, waking: true);
    });
    final off = Timer(_firstOffline, () {
      if (!_disposed) _setLink(offline: true, waking: true);
    });
    var delay = const Duration(milliseconds: 500);
    try {
      while (true) {
        if (_disposed) throw const _Disposed();
        final Duration wait;
        Duration? ra;
        var limited = false;
        try {
          final r = await f();
          if (_disposed) throw const _Disposed();
          return r;
        } on NetworkException {
          wait = delay;
        } on ApiException catch (e) {
          if (!e.transient) rethrow;
          ra = e.retryAfter;
          limited = e.error.code == ApiErrorCode.rateLimited;
          wait = ra == null
              ? delay
              : (ra > _maxRetryAfter ? _maxRetryAfter : ra);
        }
        final now = elapsed();
        if (budget != null && now + wait > budget) throw _GaveUp(ra, limited);
        _flag(now);
        await _sleep(wait);
        slept += wait;
        _flag(elapsed());
        delay = delay * 2 > _maxDelay ? _maxDelay : delay * 2;
      }
    } finally {
      wake.cancel();
      off.cancel();
    }
  }

  /// Raises the status flags once [at] elapsed time passes 5 s and 20 s.
  void _flag(Duration at) {
    if (at >= _firstWake) {
      _setLink(offline: at >= _firstOffline, waking: true);
    }
  }

  // ---- actions ----------------------------------------------------------

  @override
  Future<int?> spin() async {
    if (!_ready || _busy || !_synced || _state.phase != Phase.betting) {
      return null;
    }
    final s = _state;
    if (s.table.isEmpty) {
      _refuse(const RoundException(RoundError.emptyTable));
      return null;
    }
    if (s.table.total > s.balance) {
      _refuse(
        RoundException(
          RoundError.insufficientBalance,
          limit: s.balance,
          remaining: s.balance,
        ),
      );
      return null;
    }
    _busy = true;
    notifyListeners();
    try {
      final req = RoundRequest(
        roundId: _uuid4(),
        expectedCommitment: s.fairness.commitment,
        expectedNonce: s.fairness.nonce,
        clientSeed: s.fairness.clientSeed,
        rulesetId: s.rulesetId,
        laPartage: s.laPartage,
        bets: [
          for (final b in s.table.bets)
            BetDto(spot: b.spot.id, amount: b.amount),
        ],
        appVersion: _appVersion,
      );
      try {
        await _accounts.savePending(req);
      } on Object {
        _say('Couldn\'t save this round, so it wasn\'t spun.');
        return null;
      }
      _timer?.cancel();
      final RoundResponse res;
      try {
        res = await _retrying(() => _api.spin(req));
      } on _Disposed {
        return null; // the pending record stays for the next launch
      } on ApiException catch (e) {
        _setLink(offline: false, waking: false);
        await _clearPending();
        await _refused(e, s);
        return null;
      }
      await _clearPending();
      _lock(req, res, s.table.bets, res.balance - res.totalReturned);
      _isResume = false;
      _setLink(offline: false, waking: false);
      _state = _state.beginSpin();
      return res.pocket;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// Steps 4 to 8 of `spin()`: the server refused the round. Bets stay on the
  /// table (or the interrupted round resumes).
  Future<void> _refused(ApiException e, GameState s) async {
    switch (e.error.code) {
      case ApiErrorCode.unauthenticated:
        await _forgetAccount();
        await _connect();
      case ApiErrorCode.roundInProgress:
        await _refresh(resume: true);
      case ApiErrorCode.upgradeRequired:
        _say(_refusalText(e, s));
      default:
        await _refresh();
        _say(_refusalText(e, s));
    }
  }

  /// Plain words for a refusal, in the local controller's wording.
  String _refusalText(ApiException e, GameState? s) {
    final d = e.error.details;
    int? n(String k) => d?[k] is int ? d![k] as int : null;
    switch (e.error.code) {
      case ApiErrorCode.staleCommitment || ApiErrorCode.rulesetChanged:
        return 'The table moved on in another tab. Your bets are still here.';
      case ApiErrorCode.insufficientBalance:
        final a = n('available') ?? s?.balance ?? 0;
        return 'Not enough chips. You have ${_n(a)} available.';
      case ApiErrorCode.spotLimit:
        final l = n('limit');
        return l == null
            ? 'Limit reached on this bet.'
            : 'Max ${_n(l)} on this bet.';
      case ApiErrorCode.tableLimit:
        final l = n('limit');
        return l == null ? 'Table limit reached.' : 'Table max is ${_n(l)}.';
      case ApiErrorCode.upgradeRequired:
        return 'A new version is ready. Reload to update.';
      default:
        return 'Couldn\'t place that round. Your bets are still here.';
    }
  }

  @override
  Future<void> finishSpin() async {
    final res = _result;
    if (res == null ||
        (_state.phase != Phase.locked && _state.phase != Phase.spinning)) {
      return;
    }
    _timer?.cancel();
    final c = _state.committed!;
    final resumed = _isResume;
    _result = null;
    _isResume = false;
    _toAck = res.roundId;
    final record = RoundRecord(
      nonce: c.nonce,
      clientSeed: c.clientSeed,
      serverSeedHex: res.revealedServerSeed,
      commitment: c.commitment,
      pocket: c.pocket,
      staked: res.totalStaked,
      returned: res.totalReturned,
    );
    final known = _state.rounds.any(
      (r) => r.commitment == record.commitment && r.nonce == record.nonce,
    );
    // A resumed round's pocket is already in the session's history and the
    // session's balance and fairness are the current ones.
    final balance = resumed ? _resumeBalance : res.balance;
    _state = _make(
      phase: Phase.settled,
      balance: balance,
      laPartage: _partage,
      lastSettlement: settle(c.bets, c.pocket, laPartage: res.laPartage),
      history: resumed
          ? _state.history
          : [c.pocket, ..._state.history].take(GameState.historyLimit).toList(),
      rounds: known
          ? _state.rounds
          : [record, ..._state.rounds].take(GameState.historyLimit).toList(),
      fairness: resumed
          ? _state.fairness
          : FairnessState(
              serverSeed: const [],
              commitment: res.nextCommitment,
              clientSeed: _state.fairness.clientSeed,
              nonce: res.nonce + 1,
            ),
    );
    _needsResume = false;
    _fixChip();
    _saveSnapshot(balance, _state.history);
    notifyListeners();
    unawaited(refreshStats());
  }

  /// Bumped when the player's account changes, so a late stats answer for
  /// the old account is dropped.
  int _generation = 0;

  /// Number of the latest stats request; older answers are dropped.
  int _statsSeq = 0;

  /// Forgets the counts of the account that was just left.
  void _newAccount() {
    _generation++;
    _counts = null;
    _stats = null;
  }

  @override
  Future<void> refreshStats() async {
    final seq = ++_statsSeq;
    final generation = _generation;
    try {
      final s = await _api.stats();
      if (_disposed || seq != _statsSeq || generation != _generation) return;
      _counts = s.pocketCounts;
      _stats = s;
      notifyListeners();
    } on Object {
      // Keep the last counts.
    }
  }

  @override
  void nextRound() {
    final id = _toAck;
    super.nextRound();
    if (id != null && _state.phase == Phase.betting) {
      _toAck = null;
      // Idempotent; if it fails the round simply resumes once more later.
      _api.ack(id).then<void>((_) {}, onError: (Object _) {});
    }
  }

  @override
  Future<void> topUp() async {
    if (_busy || !_ready || !_synced) return;
    try {
      _state.topUp(); // same eligibility check as on device
    } on RoundException catch (e) {
      _refuse(e);
      return;
    }
    _busy = true;
    notifyListeners();
    try {
      final id = _uuid4();
      final r = await _retrying(() => _api.topup(id));
      _state = _make(balance: r.balance);
      _setLink(offline: false, waking: false);
      _saveSnapshot(r.balance, _state.history);
      _fixChip();
    } on _Disposed {
      return;
    } on ApiException catch (e) {
      _setLink(offline: false, waking: false);
      if (e.error.code == ApiErrorCode.topupNotEligible) {
        final at = e.error.details?['nextEligibleAt'];
        final ms = at is int ? at - DateTime.now().millisecondsSinceEpoch : 0;
        final min = (ms / 60000).ceil().clamp(1, 1 << 30);
        _say('Free chips again in $min min.');
      } else if (e.error.code == ApiErrorCode.unauthenticated) {
        await _forgetAccount();
        await _connect();
      } else {
        _say('Couldn\'t get free chips right now. Try again soon.');
      }
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  @override
  Future<bool> setClientSeed(String s) async {
    if (_busy || !_ready) return false;
    if (!_synced) {
      _say('Can\'t reach the table right now.');
      return false;
    }
    final GameState next;
    try {
      next = _state.setClientSeed(s);
    } on ArgumentError {
      _say('Use 1 to 64 characters.');
      return false;
    } on RoundException catch (e) {
      _refuse(e);
      return false;
    }
    _busy = true;
    notifyListeners();
    try {
      try {
        await _api.setClientSeed(next.fairness.clientSeed);
      } on NetworkException {
        // The PUT may have landed: show what the server has.
        if (_state.phase == Phase.betting) await _refresh();
        _say('Couldn\'t save your lucky phrase. Try again.');
        return false;
      } on Object {
        _say('Couldn\'t save your lucky phrase. Try again.');
        return false;
      }
      if (_state.phase == Phase.betting) {
        try {
          _state = _state.setClientSeed(next.fairness.clientSeed);
        } on Object {
          // The refresh below brings the server's value anyway.
        }
        await _refresh();
      }
      return true;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  // ---- account ----------------------------------------------------------

  /// Stops background reconnecting and waits for a running connect, so an
  /// account change never races it. False when disposed meanwhile.
  Future<bool> _quiet() async {
    _retryTimer?.cancel();
    while (_connecting) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (_disposed) return false;
    }
    return !_disposed;
  }

  /// True when nothing may change the account: a round is on the wheel,
  /// waiting for "Next round", or was sent and not answered.
  Future<bool> _roundInFlight() async {
    if (_state.phase != Phase.betting || _needsResume || _result != null) {
      return true;
    }
    try {
      return await _accounts.loadPending() != null;
    } on Object {
      return true; // unreadable: never assume nothing was sent
    }
  }

  /// Leaves the link flags as they were before a failed account request.
  void _afterFailure(bool wasOffline) {
    _changingAccount = false;
    if (wasOffline) {
      _goOffline();
    } else {
      _setLink(offline: false, waking: false);
    }
  }

  @override
  Future<bool> restore(String phrase) async {
    if (_busy) return false;
    final words = normalizePhrase(phrase);
    if (words.split(' ').length != 12) {
      _whisper('Enter all 12 words.');
      return false;
    }
    final wasOffline = _offline;
    _busy = true; // before the first await: a second call is refused
    _changingAccount = true;
    notifyListeners();
    try {
      if (await _roundInFlight()) {
        _whisper('Finish this round first.');
        return false;
      }
      if (!await _quiet()) return false;
      // A connection that finished during the wait may have left a round.
      if (await _roundInFlight()) {
        _afterFailure(wasOffline);
        _whisper('Finish this round first.');
        return false;
      }
      final DeviceCreated device;
      try {
        device = await _retrying(
          () => _api.recover(words),
          budget: _firstOffline,
        );
      } on _Disposed {
        return false;
      } on _GaveUp {
        _afterFailure(wasOffline);
        _whisper('Can\'t reach the table right now.');
        return false;
      } on ApiException catch (e) {
        // A wrong phrase is a 401, but it never means our own account expired.
        _afterFailure(wasOffline);
        _whisper(
          e.error.code == ApiErrorCode.unauthenticated
              ? 'That phrase doesn\'t match an account.'
              : 'Can\'t reach the table right now.',
        );
        return false;
      }
      try {
        await _accounts.saveAccount(device.token, words);
      } on Object {
        _afterFailure(wasOffline);
        _whisper('Couldn\'t save your account on this device. Try again.');
        return false;
      }
      // Saved: switch in memory at once, so both always name the same account.
      _api.token = device.token;
      _newAccount();
      _phrase = words;
      _expiredToken = null;
      _synced = false;
      _keep = null;
      _replayReq = _replayRes = null;
      _toAck = null;
      _state = GameState.initial(() => List.filled(32, 0));
      _state = _make(laPartage: _partage);
      _setLink(offline: false, waking: false);
      await _clearPending();
      try {
        await _accounts.clearSnapshot();
      } on Object {
        // A stale snapshot is overwritten by the first session.
      }
      // Before the first init the launch path connects instead.
      _changingAccount = false;
      if (_ready) await _connect();
      if (_synced) _say('Welcome back. Your chips are here.');
      return true;
    } finally {
      _changingAccount = false;
      _busy = false;
      notifyListeners();
    }
  }

  @override
  Future<bool> deleteData() async {
    if (_busy || !_ready) return false;
    final wasOffline = _offline;
    _busy = true; // before the first await: a second call is refused
    _changingAccount = true;
    notifyListeners();
    try {
      if (await _roundInFlight()) {
        _whisper('Finish this round first.');
        return false;
      }
      if (!await _quiet()) return false;
      // A connection that finished during the wait may have left a round.
      if (await _roundInFlight()) {
        _afterFailure(wasOffline);
        _whisper('Finish this round first.');
        return false;
      }
      const notDeleted =
          'Couldn\'t reach the table, so nothing was deleted. Try again.';
      try {
        await _retrying(_api.deleteMe, budget: _firstOffline);
      } on _Disposed {
        return false;
      } on _GaveUp {
        _afterFailure(wasOffline);
        _whisper(notDeleted);
        return false;
      } on ApiException catch (e) {
        // Already gone counts as deleted.
        if (e.error.code != ApiErrorCode.unauthenticated) {
          _afterFailure(wasOffline);
          _whisper(notDeleted);
          return false;
        }
      }
      try {
        await _accounts.clearAccount();
        await _accounts.saveLaPartage(true);
      } on Object {
        _whisper('Deleted on the server, but this device kept some data.');
      }
      _api.token = null;
      _newAccount();
      _phrase = null;
      _expiredToken = null;
      _synced = false;
      _keep = null;
      _replayReq = _replayRes = null;
      _toAck = null;
      _partage = true;
      _chip = 10;
      _state = GameState.initial(() => List.filled(32, 0));
      _state = _make(laPartage: true);
      _setLink(offline: false, waking: false);
      return true;
    } finally {
      _changingAccount = false;
      _busy = false;
      notifyListeners();
    }
  }

  @override
  void setLaPartage(bool on) {
    super.setLaPartage(on);
    if (_state.laPartage == on) {
      _partage = on;
      _accounts.saveLaPartage(on).then<void>((_) {}, onError: (Object _) {});
    }
  }
}

/// A recovery phrase as the server expects it: lower case, single spaces.
String normalizePhrase(String raw) =>
    raw.trim().toLowerCase().split(RegExp(r'\s+')).join(' ');

/// Server states are never saved on device.
final class _NoStore implements GameStore {
  @override
  Future<GameState?> load() async => null;

  @override
  Future<void> save(GameState state) async {}
}

String _uuid4() {
  final r = Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}

List<int> _bytes(String hex) => [
  for (var i = 0; i < hex.length; i += 2)
    int.parse(hex.substring(i, i + 2), radix: 16),
];
