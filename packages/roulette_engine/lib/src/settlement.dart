import 'bet_spot.dart';

/// The result of one [Bet] after the wheel stops.
final class BetOutcome {
  /// Creates an outcome. Prefer [settle] over calling this directly.
  const BetOutcome({
    required this.bet,
    required this.won,
    required this.partage,
    required this.returned,
  });

  /// The bet this outcome belongs to.
  final Bet bet;

  /// Whether the pocket was covered by the bet's spot.
  final bool won;

  /// Whether La Partage applied (pocket 0, even-money bet, rule on).
  final bool partage;

  /// Chips handed back: stake plus winnings if [won], half the stake
  /// (rounded down) if [partage], otherwise 0.
  final int returned;

  /// Profit or loss: [returned] minus the stake.
  int get net => returned - bet.amount;

  @override
  bool operator ==(Object other) =>
      other is BetOutcome &&
      other.bet == bet &&
      other.won == won &&
      other.partage == partage &&
      other.returned == returned;

  @override
  int get hashCode => Object.hash(bet, won, partage, returned);

  @override
  String toString() => 'BetOutcome($bet, won: $won, returned: $returned)';
}

/// The settled result of a whole round for one winning [pocket].
final class Settlement {
  /// Creates a settlement. Prefer [settle] over calling this directly.
  Settlement({required this.pocket, required List<BetOutcome> outcomes})
    : outcomes = List.unmodifiable(outcomes);

  /// The winning pocket, 0 to 36.
  final int pocket;

  /// One outcome per input bet, in input order.
  final List<BetOutcome> outcomes;

  /// Sum of all stakes.
  int get totalStaked => outcomes.fold(0, (s, o) => s + o.bet.amount);

  /// Sum of all chips returned.
  int get totalReturned => outcomes.fold(0, (s, o) => s + o.returned);

  /// Round profit or loss: [totalReturned] minus [totalStaked].
  int get net => totalReturned - totalStaked;

  @override
  bool operator ==(Object other) {
    if (other is! Settlement ||
        other.pocket != pocket ||
        other.outcomes.length != outcomes.length) {
      return false;
    }
    for (var i = 0; i < outcomes.length; i++) {
      if (other.outcomes[i] != outcomes[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(pocket, Object.hashAll(outcomes));

  @override
  String toString() => 'Settlement($pocket, net: $net)';
}

/// Settles [bets] against the winning [pocket] (0 to 36).
///
/// A bet wins when its spot covers the pocket and returns
/// `amount * (payoutRatio + 1)`. On pocket 0 with [laPartage] on, even-money
/// bets lose half their stake instead of all of it (odd stakes round the
/// refund down). Dozens, columns and inside bets are unaffected.
///
/// Throws [ArgumentError] if [pocket] is outside 0..36.
Settlement settle(List<Bet> bets, int pocket, {required bool laPartage}) {
  if (pocket < 0 || pocket > 36) {
    throw ArgumentError.value(pocket, 'pocket', 'must be 0..36');
  }
  return Settlement(
    pocket: pocket,
    outcomes: List.unmodifiable([
      for (final bet in bets) _outcome(bet, pocket, laPartage),
    ]),
  );
}

BetOutcome _outcome(Bet bet, int pocket, bool laPartage) {
  final won = bet.spot.pockets.contains(pocket);
  final partage = !won && pocket == 0 && laPartage && bet.spot.isEvenMoney;
  final returned = won
      ? bet.amount * (bet.spot.payoutRatio + 1)
      : partage
      ? bet.amount ~/ 2
      : 0;
  return BetOutcome(bet: bet, won: won, partage: partage, returned: returned);
}
