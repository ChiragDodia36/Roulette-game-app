import 'package:roulette_engine/roulette_engine.dart';
import 'package:roulette_protocol/roulette_protocol.dart';

/// What the player has done so far: history only, never a prediction.
final class PlayStats {
  /// Creates the numbers directly (tests and the empty state).
  const PlayStats({
    required this.rounds,
    required this.staked,
    required this.returned,
    required this.biggestWin,
    required this.hitRounds,
    required this.sample,
    required this.balances,
    required this.pocketCounts,
    required this.allTime,
  });

  /// Builds the stats from the saved game and, in server mode, the server's
  /// all-time totals ([server]).
  ///
  /// The saved game only keeps the last [GameState.historyLimit] rounds, so
  /// without [server] every total covers those rounds ([allTime] is false).
  /// The hit rate and the balance trail always come from the saved rounds.
  factory PlayStats.of(
    GameState state, {
    StatsResponse? server,
    List<int>? pocketCounts,
  }) {
    final recent = state.rounds; // newest first
    var hits = 0, staked = 0, returned = 0, best = 0;
    for (final r in recent) {
      if (r.returned > 0) hits++;
      staked += r.staked;
      returned += r.returned;
      if (r.returned - r.staked > best) best = r.returned - r.staked;
    }
    // Walk back from the balance after the newest round: a locked round's
    // stake is already off the balance but not yet in the records.
    final pending = switch (state.phase) {
      Phase.locked || Phase.spinning => state.committed?.bets.fold<int>(
        0,
        (a, b) => a + b.amount,
      ),
      _ => 0,
    };
    var b = state.balance + (pending ?? 0);
    final trail = <int>[b];
    for (final r in recent) {
      b -= r.returned - r.staked;
      trail.add(b);
    }
    var balances = trail.reversed.toList();
    // Nothing in the saved rounds marks a top-up, so the walk back can only
    // be checked for sense: no negative balance, and every round was staked
    // from what the trail says was there. A trail that fails is not drawn.
    for (var i = 0; i < recent.length; i++) {
      final before = balances[i];
      if (before < 0 || before < recent[recent.length - 1 - i].staked) {
        balances = [balances.last];
        break;
      }
    }
    return PlayStats(
      rounds: server?.rounds ?? recent.length,
      staked: server?.totalStaked ?? staked,
      returned: server?.totalReturned ?? returned,
      biggestWin: server?.biggestWin ?? best,
      hitRounds: hits,
      sample: recent.length,
      balances: balances,
      pocketCounts: pocketCounts,
      allTime: server != null,
    );
  }

  /// Rounds played (all-time with a server, else the saved rounds).
  final int rounds;

  /// Chips staked over [rounds].
  final int staked;

  /// Chips returned over [rounds].
  final int returned;

  /// Biggest single-round net win; 0 if none.
  final int biggestWin;

  /// Saved rounds that returned something.
  final int hitRounds;

  /// Saved rounds counted for [hitRounds] (at most 20).
  final int sample;

  /// The balance after each saved round, oldest first, led by the balance
  /// before the oldest one. One entry when nothing was played.
  final List<int> balances;

  /// How often each pocket came up (37 entries), or null while unknown.
  final List<int>? pocketCounts;

  /// True when the totals cover every round, not just the saved ones.
  final bool allTime;

  /// Rounds on the balance trail.
  int get trailRounds => balances.length - 1;

  /// Whole percent of saved rounds that returned something; null with none.
  int? get hitPercent =>
      sample == 0 ? null : (hitRounds * 100 / sample).round();

  /// Whether the balance trail has enough rounds to draw.
  bool get hasChart => trailRounds >= 3;

  /// The spoken summary of the chart.
  String chartSummary(String Function(int) format) =>
      'Balance went from ${format(balances.first)} to '
      '${format(balances.last)} over $trailRounds rounds';
}
