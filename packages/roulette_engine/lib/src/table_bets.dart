import 'bet_spot.dart';

/// Why a round action was refused.
enum RoundError {
  /// The action is not allowed in the current phase.
  wrongPhase,

  /// There are no chips on the table.
  emptyTable,

  /// The balance cannot cover the chips.
  insufficientBalance,

  /// A spot would go over its limit.
  spotLimit,

  /// The table would go over its limit.
  tableLimit,

  /// A bet is under the minimum chip.
  belowMinimum,

  /// There is no previous round to repeat.
  nothingToRebet,

  /// A free top-up was asked for while the balance is high enough.
  topUpNotNeeded,
}

/// Thrown when a round action is refused. State is never changed.
final class RoundException implements Exception {
  /// Creates an exception for [error] with optional cap details.
  const RoundException(this.error, {this.limit, this.remaining});

  /// What went wrong.
  final RoundError error;

  /// The cap that was hit: spot or table limit, available balance, or the
  /// minimum chip.
  final int? limit;

  /// How many more chips that cap allows right now (>= 0).
  final int? remaining;

  @override
  String toString() =>
      'RoundException(${error.name}, limit: $limit, remaining: $remaining)';
}

/// Chip and stake limits for one table.
final class TableLimits {
  /// Creates a set of limits.
  const TableLimits({
    required this.minChip,
    required this.maxInsideSpot,
    required this.maxOutsideSpot,
    required this.maxTable,
  });

  /// Smallest bet.
  final int minChip;

  /// Largest stack on one inside spot.
  final int maxInsideSpot;

  /// Largest stack on one outside spot.
  final int maxOutsideSpot;

  /// Largest total on the table.
  final int maxTable;

  /// The standard table limits.
  static const TableLimits standard = TableLimits(
    minChip: 10,
    maxInsideSpot: 5000,
    maxOutsideSpot: 10000,
    maxTable: 50000,
  );

  /// The stack limit for [spot].
  int maxFor(BetSpot spot) => spot.isInside ? maxInsideSpot : maxOutsideSpot;

  /// Plain JSON data for these limits.
  Map<String, Object?> toJson() => {
    'minChip': minChip,
    'maxInsideSpot': maxInsideSpot,
    'maxOutsideSpot': maxOutsideSpot,
    'maxTable': maxTable,
  };

  /// Rebuilds limits from [toJson] output. Throws [FormatException] if
  /// [json] is not a map or any field is missing, not an int or not positive.
  static TableLimits fromJson(Object? json) {
    if (json is! Map) throw FormatException('Limits must be a map', json);
    int field(String k) {
      final v = json[k];
      if (v is! int || v <= 0) {
        throw FormatException('Bad limit "$k"', v);
      }
      return v;
    }

    return TableLimits(
      minChip: field('minChip'),
      maxInsideSpot: field('maxInsideSpot'),
      maxOutsideSpot: field('maxOutsideSpot'),
      maxTable: field('maxTable'),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TableLimits &&
      other.minChip == minChip &&
      other.maxInsideSpot == maxInsideSpot &&
      other.maxOutsideSpot == maxOutsideSpot &&
      other.maxTable == maxTable;

  @override
  int get hashCode =>
      Object.hash(minChip, maxInsideSpot, maxOutsideSpot, maxTable);
}

/// Chips on the table this round. Stacks on one spot merge. Every successful
/// [place], [placeAll] or [doubled] is one undo step. Immutable.
final class TableBets {
  const TableBets._(this._stacks, this._history);

  /// No chips, no undo history.
  static const TableBets empty = TableBets._({}, []);

  final Map<BetSpot, int> _stacks;
  final List<Map<BetSpot, int>> _history;

  /// Merged amount per spot, unmodifiable, in order of first placement.
  Map<BetSpot, int> get stacks => Map.unmodifiable(_stacks);

  /// [stacks] as bets, same order.
  List<Bet> get bets => [for (final e in _stacks.entries) Bet(e.key, e.value)];

  /// Total chips on the table.
  int get total => _stacks.values.fold(0, (a, b) => a + b);

  /// Whether the table has no chips.
  bool get isEmpty => _stacks.isEmpty;

  /// Whether there is a step to undo.
  bool get canUndo => _history.isNotEmpty;

  /// Adds one bet. [available] is the balance minus chips already on the
  /// table. Throws [RoundException] and changes nothing if it is refused.
  TableBets place(
    Bet bet, {
    required int available,
    TableLimits limits = TableLimits.standard,
  }) => placeAll([bet], available: available, limits: limits);

  /// Adds all [bets] as one undo step, or none of them if any is refused.
  /// An empty list returns this unchanged.
  TableBets placeAll(
    List<Bet> bets, {
    required int available,
    TableLimits limits = TableLimits.standard,
  }) {
    if (bets.isEmpty) return this;
    return _add(bets, available, limits);
  }

  /// Adds a copy of every stack as one undo step. Throws
  /// [RoundError.emptyTable] when there is nothing to double.
  TableBets doubled({
    required int available,
    TableLimits limits = TableLimits.standard,
  }) {
    if (isEmpty) throw const RoundException(RoundError.emptyTable);
    return _add(bets, available, limits);
  }

  /// Restores the stacks from before the last step; returns this when there
  /// is nothing to undo.
  TableBets undo() => _history.isEmpty
      ? this
      : TableBets._(_history.last, _history.sublist(0, _history.length - 1));

  /// Removes every chip and the undo history.
  TableBets clear() => empty;

  /// The same stacks with no undo history, for a table restored after a
  /// restart (PLAN R2).
  TableBets withoutHistory() => TableBets._(_stacks, const []);

  TableBets _add(List<Bet> adds, int available, TableLimits limits) {
    for (final b in adds) {
      if (b.amount < limits.minChip) {
        throw RoundException(RoundError.belowMinimum, limit: limits.minChip);
      }
    }
    final added = adds.fold(0, (a, b) => a + b.amount);
    if (added > available) {
      throw RoundException(
        RoundError.insufficientBalance,
        limit: available,
        remaining: available,
      );
    }
    final next = Map<BetSpot, int>.of(_stacks);
    for (final b in adds) {
      next[b.spot] = (next[b.spot] ?? 0) + b.amount;
    }
    for (final e in next.entries) {
      final max = limits.maxFor(e.key);
      if (e.value > max) {
        throw RoundException(
          RoundError.spotLimit,
          limit: max,
          remaining: (max - (_stacks[e.key] ?? 0)).clamp(0, max),
        );
      }
    }
    if (total + added > limits.maxTable) {
      throw RoundException(
        RoundError.tableLimit,
        limit: limits.maxTable,
        remaining: (limits.maxTable - total).clamp(0, limits.maxTable),
      );
    }
    return TableBets._(next, [..._history, _stacks]);
  }

  @override
  bool operator ==(Object other) =>
      other is TableBets &&
      other._stacks.length == _stacks.length &&
      _stacks.entries.every((e) => other._stacks[e.key] == e.value);

  @override
  int get hashCode => Object.hashAllUnordered(
    _stacks.entries.map((e) => Object.hash(e.key, e.value)),
  );
}
