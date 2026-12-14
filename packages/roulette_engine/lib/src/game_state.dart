import 'bet_spot.dart';
import 'call_bets.dart';
import 'fair_rng.dart';
import 'ruleset.dart';
import 'settlement.dart' as s;
import 'settlement.dart' show Settlement;
import 'table_bets.dart';

/// Where a round is.
enum Phase {
  /// Chips may be placed.
  betting,

  /// The round is committed and the result is fixed.
  locked,

  /// The wheel is animating (never persisted; saved as [locked]).
  spinning,

  /// Payouts are done and the server seed is revealed.
  settled,
}

bool _listEq<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

/// The current fairness inputs: the hidden server seed, its commitment, the
/// player's client seed and the next nonce.
final class FairnessState {
  /// Creates a fairness state.
  FairnessState({
    required List<int> serverSeed,
    required this.commitment,
    required this.clientSeed,
    required this.nonce,
  }) : serverSeed = List.unmodifiable(serverSeed);

  /// Hidden until the round settles.
  final List<int> serverSeed;

  /// SHA-256 hex of [serverSeed], shown before the spin.
  final String commitment;

  /// The player's seed.
  final String clientSeed;

  /// Number of rounds played with this client seed history.
  final int nonce;

  @override
  bool operator ==(Object other) =>
      other is FairnessState &&
      _listEq(other.serverSeed, serverSeed) &&
      other.commitment == commitment &&
      other.clientSeed == clientSeed &&
      other.nonce == nonce;

  @override
  int get hashCode =>
      Object.hash(Object.hashAll(serverSeed), commitment, clientSeed, nonce);
}

/// A locked round: everything needed to settle it exactly once.
final class CommittedRound {
  /// Creates a committed round.
  CommittedRound({
    required this.nonce,
    required this.clientSeed,
    required List<int> serverSeed,
    required this.commitment,
    required List<Bet> bets,
    required this.stake,
    required this.pocket,
  }) : serverSeed = List.unmodifiable(serverSeed),
       bets = List.unmodifiable(bets);

  /// Nonce used for this round.
  final int nonce;

  /// Client seed used for this round.
  final String clientSeed;

  /// Server seed for this round.
  final List<int> serverSeed;

  /// SHA-256 hex of [serverSeed].
  final String commitment;

  /// The bets locked in.
  final List<Bet> bets;

  /// Total chips staked (already taken off the balance).
  final int stake;

  /// The winning pocket, fixed at lock time.
  final int pocket;

  @override
  bool operator ==(Object other) =>
      other is CommittedRound &&
      other.nonce == nonce &&
      other.clientSeed == clientSeed &&
      _listEq(other.serverSeed, serverSeed) &&
      other.commitment == commitment &&
      _listEq(other.bets, bets) &&
      other.stake == stake &&
      other.pocket == pocket;

  @override
  int get hashCode => Object.hash(
    nonce,
    clientSeed,
    Object.hashAll(serverSeed),
    commitment,
    Object.hashAll(bets),
    stake,
    pocket,
  );
}

/// One settled round with its revealed server seed, for the verifier.
final class RoundRecord {
  /// Creates a round record.
  const RoundRecord({
    required this.nonce,
    required this.clientSeed,
    required this.serverSeedHex,
    required this.commitment,
    required this.pocket,
    required this.staked,
    required this.returned,
  });

  /// Nonce of the round.
  final int nonce;

  /// Client seed of the round.
  final String clientSeed;

  /// Revealed server seed, lowercase hex.
  final String serverSeedHex;

  /// Commitment shown before the spin.
  final String commitment;

  /// The winning pocket.
  final int pocket;

  /// Chips staked.
  final int staked;

  /// Chips returned.
  final int returned;

  @override
  bool operator ==(Object other) =>
      other is RoundRecord &&
      other.nonce == nonce &&
      other.clientSeed == clientSeed &&
      other.serverSeedHex == serverSeedHex &&
      other.commitment == commitment &&
      other.pocket == pocket &&
      other.staked == staked &&
      other.returned == returned;

  @override
  int get hashCode => Object.hash(
    nonce,
    clientSeed,
    serverSeedHex,
    commitment,
    pocket,
    staked,
    returned,
  );
}

/// The whole game as one immutable value. Every transition returns a new
/// state; a refused action throws [RoundException] and changes nothing.
final class GameState {
  /// Rebuilds a state from stored fields (used by the JSON codec). Callers
  /// should start with [GameState.initial] and use the transitions.
  GameState({
    required this.phase,
    required this.balance,
    required this.table,
    required List<Bet> lastBets,
    required this.laPartage,
    required this.fairness,
    required this.committed,
    required this.lastSettlement,
    required List<int> history,
    required List<RoundRecord> rounds,
    this.rulesetId = Ruleset.standardId,
  }) : lastBets = List.unmodifiable(lastBets),
       history = List.unmodifiable(history),
       rounds = List.unmodifiable(rounds);

  /// A fresh game: 10000 chips, La Partage on, nonce 0. Draws two seeds from
  /// [seeds]: the server seed, then the client seed's first four bytes.
  factory GameState.initial(SeedSource seeds) {
    final server = List<int>.unmodifiable(seeds());
    return GameState(
      phase: Phase.betting,
      balance: startingBalance,
      table: TableBets.empty,
      lastBets: const [],
      laPartage: true,
      fairness: FairnessState(
        serverSeed: server,
        commitment: FairRng.commitment(server),
        clientSeed: _hex(seeds().take(4).toList()),
        nonce: 0,
      ),
      committed: null,
      lastSettlement: null,
      history: const [],
      rounds: const [],
    );
  }

  /// Chips a new or topped-up player starts with.
  static const int startingBalance = 10000;

  /// How many past pockets and rounds are kept.
  static const int historyLimit = 20;

  /// Table limits.
  static const TableLimits limits = TableLimits.standard;

  /// Id of the [Ruleset] this game is played under.
  final String rulesetId;

  /// Current phase.
  final Phase phase;

  /// Chips owned, excluding the stake of a committed round.
  final int balance;

  /// Chips placed this round (betting phase only).
  final TableBets table;

  /// Bets of the previous round, for [rebet].
  final List<Bet> lastBets;

  /// Whether La Partage applies on zero.
  final bool laPartage;

  /// Seeds and nonce for the next round.
  final FairnessState fairness;

  /// The locked round, from [lock] until [nextRound].
  final CommittedRound? committed;

  /// The most recent settlement.
  final Settlement? lastSettlement;

  /// Last 20 pockets, newest first.
  final List<int> history;

  /// Last 20 revealed rounds, newest first.
  final List<RoundRecord> rounds;

  /// Balance minus chips on the table.
  int get available => balance - table.total;

  /// Whether a free top-up is allowed now.
  bool get canTopUp => phase == Phase.betting && balance < limits.minChip;

  GameState _with({
    Phase? phase,
    int? balance,
    TableBets? table,
    List<Bet>? lastBets,
    bool? laPartage,
    FairnessState? fairness,
    CommittedRound? committed,
    bool clearCommitted = false,
    Settlement? lastSettlement,
    List<int>? history,
    List<RoundRecord>? rounds,
  }) => GameState(
    phase: phase ?? this.phase,
    balance: balance ?? this.balance,
    table: table ?? this.table,
    lastBets: lastBets ?? this.lastBets,
    laPartage: laPartage ?? this.laPartage,
    fairness: fairness ?? this.fairness,
    committed: clearCommitted ? null : (committed ?? this.committed),
    lastSettlement: lastSettlement ?? this.lastSettlement,
    history: history ?? this.history,
    rounds: rounds ?? this.rounds,
    rulesetId: rulesetId,
  );

  void _need(Phase p) {
    if (phase != p) throw const RoundException(RoundError.wrongPhase);
  }

  /// Adds [amount] chips on [spot]. Betting only. Throws [ArgumentError]
  /// for a non-positive [amount].
  GameState place(BetSpot spot, int amount) {
    _need(Phase.betting);
    return _with(
      table: table.place(
        Bet(spot, amount),
        available: available,
        limits: limits,
      ),
    );
  }

  /// Places every bet of [bet] at [unit] chips per call-bet chip, all or
  /// nothing. Betting only. Throws [ArgumentError] for a non-positive
  /// [unit].
  GameState placeCallBet(CallBet bet, int unit) {
    _need(Phase.betting);
    return _with(
      table: table.placeAll(
        bet.expand(unit),
        available: available,
        limits: limits,
      ),
    );
  }

  /// Undoes the last table step. Betting only.
  GameState undo() {
    _need(Phase.betting);
    return _with(table: table.undo());
  }

  /// Removes all chips from the table. Betting only.
  GameState clear() {
    _need(Phase.betting);
    return _with(table: table.clear());
  }

  /// Adds the previous round's bets on top of the table. Betting only.
  GameState rebet() {
    _need(Phase.betting);
    if (lastBets.isEmpty) throw const RoundException(RoundError.nothingToRebet);
    return _with(
      table: table.placeAll(lastBets, available: available, limits: limits),
    );
  }

  /// Doubles every stack on the table. Betting only.
  GameState doubleBets() {
    _need(Phase.betting);
    return _with(
      table: table.doubled(available: available, limits: limits),
    );
  }

  /// Sets the client seed: trimmed, 1..64 characters, no control characters,
  /// else [ArgumentError]. Betting only.
  GameState setClientSeed(String seed) {
    _need(Phase.betting);
    final t = seed.trim();
    final n = t.runes.length;
    if (n < 1 ||
        n > 64 ||
        t.runes.any((r) => r < 0x20 || (r >= 0x7F && r <= 0x9F))) {
      throw ArgumentError.value(
        seed,
        'seed',
        'must be 1..64 printable characters',
      );
    }
    return _with(
      fairness: FairnessState(
        serverSeed: fairness.serverSeed,
        commitment: fairness.commitment,
        clientSeed: t,
        nonce: fairness.nonce,
      ),
    );
  }

  /// Turns La Partage on or off. Betting only.
  GameState setLaPartage(bool on) {
    _need(Phase.betting);
    return _with(laPartage: on);
  }

  /// Resets the balance to [startingBalance] when it is below the minimum
  /// chip. Betting only.
  GameState topUp() {
    _need(Phase.betting);
    if (balance >= limits.minChip) {
      throw const RoundException(RoundError.topUpNotNeeded);
    }
    return _with(balance: startingBalance);
  }

  /// Commits the table: fixes the pocket, takes the stake off the balance.
  GameState lock() {
    _need(Phase.betting);
    if (table.isEmpty) throw const RoundException(RoundError.emptyTable);
    if (table.total > balance) {
      throw RoundException(
        RoundError.insufficientBalance,
        limit: balance,
        remaining: balance,
      );
    }
    final pocket = FairRng.pocket(
      serverSeed: fairness.serverSeed,
      clientSeed: fairness.clientSeed,
      nonce: fairness.nonce,
    );
    return _with(
      phase: Phase.locked,
      balance: balance - table.total,
      table: TableBets.empty,
      committed: CommittedRound(
        nonce: fairness.nonce,
        clientSeed: fairness.clientSeed,
        serverSeed: fairness.serverSeed,
        commitment: fairness.commitment,
        bets: List.unmodifiable(table.bets),
        stake: table.total,
        pocket: pocket,
      ),
    );
  }

  /// Starts the spin animation. Locked only.
  GameState beginSpin() {
    _need(Phase.locked);
    return _with(phase: Phase.spinning);
  }

  /// Pays out the committed round, reveals its server seed and draws a new
  /// one from [seeds]. From locked or spinning.
  GameState settle(SeedSource seeds) {
    if (phase != Phase.locked && phase != Phase.spinning) {
      throw const RoundException(RoundError.wrongPhase);
    }
    final c = committed!;
    final result = s.settle(c.bets, c.pocket, laPartage: laPartage);
    final server = List<int>.unmodifiable(seeds());
    return _with(
      phase: Phase.settled,
      balance: balance + result.totalReturned,
      lastSettlement: result,
      history: [c.pocket, ...history].take(historyLimit).toList(),
      rounds: [
        RoundRecord(
          nonce: c.nonce,
          clientSeed: c.clientSeed,
          serverSeedHex: _hex(c.serverSeed),
          commitment: c.commitment,
          pocket: c.pocket,
          staked: result.totalStaked,
          returned: result.totalReturned,
        ),
        ...rounds,
      ].take(historyLimit).toList(),
      fairness: FairnessState(
        serverSeed: server,
        commitment: FairRng.commitment(server),
        clientSeed: c.clientSeed,
        nonce: c.nonce + 1,
      ),
    );
  }

  /// Starts a new betting round; the settled bets become [lastBets].
  GameState nextRound() {
    _need(Phase.settled);
    return _with(
      phase: Phase.betting,
      lastBets: committed!.bets,
      table: TableBets.empty,
      clearCommitted: true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is GameState &&
      other.rulesetId == rulesetId &&
      other.phase == phase &&
      other.balance == balance &&
      other.table == table &&
      _listEq(other.lastBets, lastBets) &&
      other.laPartage == laPartage &&
      other.fairness == fairness &&
      other.committed == committed &&
      other.lastSettlement == lastSettlement &&
      _listEq(other.history, history) &&
      _listEq(other.rounds, rounds);

  @override
  int get hashCode => Object.hash(
    rulesetId,
    phase,
    balance,
    table,
    Object.hashAll(lastBets),
    laPartage,
    fairness,
    committed,
    lastSettlement,
    Object.hashAll(history),
    Object.hashAll(rounds),
  );
}
