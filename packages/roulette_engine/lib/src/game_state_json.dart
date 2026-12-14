import 'bet_spot.dart';
import 'fair_rng.dart';
import 'game_state.dart';
import 'ruleset.dart';
import 'settlement.dart';
import 'table_bets.dart';

/// Version written to, and required from, saved games.
const int schemaVersion = 1;

String _hex(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

List<int> _unhex(Object? v) {
  final h = v as String;
  if (h.length.isOdd || !RegExp(r'^[0-9a-f]*$').hasMatch(h)) {
    throw const FormatException('Bad hex');
  }
  return [
    for (var i = 0; i < h.length; i += 2)
      int.parse(h.substring(i, i + 2), radix: 16),
  ];
}

/// Rejects a save whose stored values disagree with what [GameState.lock]
/// and [GameState.settle] would have produced, so a tampered save can never
/// settle on a pocket the seeds did not pick.
GameState _checked(GameState s, Ruleset rules) {
  void need(bool ok, String what) {
    if (!ok) throw FormatException('Inconsistent save: $what');
  }

  need(
    s.fairness.commitment == FairRng.commitment(s.fairness.serverSeed),
    'commitment',
  );
  need(s.phase != Phase.settled || s.lastSettlement != null, 'settlement');
  final c = s.committed;
  if (c != null) {
    need(c.commitment == FairRng.commitment(c.serverSeed), 'commitment');
    need(
      c.pocket ==
          FairRng.pocket(
            serverSeed: c.serverSeed,
            clientSeed: c.clientSeed,
            nonce: c.nonce,
          ),
      'pocket',
    );
    need(c.stake == c.bets.fold(0, (a, b) => a + b.amount), 'stake');
    // Same placement rules as the live table, under the ruleset the round
    // was saved with, so a later ruleset never invalidates an old save.
    TableBets.empty.placeAll(c.bets, available: c.stake, limits: rules.limits);
    final f = s.fairness;
    if (s.phase == Phase.locked) {
      need(
        f.commitment == c.commitment &&
            f.clientSeed == c.clientSeed &&
            f.nonce == c.nonce,
        'fairness',
      );
    } else {
      need(f.clientSeed == c.clientSeed && f.nonce == c.nonce + 1, 'fairness');
      need(
        s.lastSettlement == settle(c.bets, c.pocket, laPartage: s.laPartage),
        'settlement',
      );
    }
  }
  need(s.fairness.nonce >= 0, 'nonce');
  need(s.balance >= 0 && s.balance <= Ruleset.maxBalance, 'balance');
  need(s.fairness.serverSeed.length == 32, 'server seed');
  need(c == null || c.serverSeed.length == 32, 'server seed');
  for (final r in s.rounds) {
    final v = FairRng.verify(
      serverSeedHex: r.serverSeedHex,
      commitmentHex: r.commitment,
      clientSeed: r.clientSeed,
      nonce: r.nonce,
      claimedPocket: r.pocket,
    );
    need(v.ok, 'round ${r.nonce}');
  }
  return s;
}

Map<String, Object?> _bet(Bet b) => {'spot': b.spot.id, 'amount': b.amount};

Bet _unbet(Object? v) {
  final m = v as Map;
  return Bet(BetSpot.fromId(m['spot'] as String), m['amount'] as int);
}

List<Bet> _bets(Object? v) => [for (final b in v as List) _unbet(b)];

/// Converts [s] to plain JSON data (maps, lists, strings, ints, bools, null).
/// A spinning game is saved as locked. The undo history is not saved.
Map<String, Object?> gameStateToJson(GameState s) {
  final c = s.committed;
  final l = s.lastSettlement;
  return {
    'version': schemaVersion,
    'rulesetId': s.rulesetId,
    'phase': (s.phase == Phase.spinning ? Phase.locked : s.phase).name,
    'balance': s.balance,
    'table': [for (final b in s.table.bets) _bet(b)],
    'lastBets': [for (final b in s.lastBets) _bet(b)],
    'laPartage': s.laPartage,
    'fairness': {
      'serverSeed': _hex(s.fairness.serverSeed),
      'commitment': s.fairness.commitment,
      'clientSeed': s.fairness.clientSeed,
      'nonce': s.fairness.nonce,
    },
    'committed': c == null
        ? null
        : {
            'nonce': c.nonce,
            'clientSeed': c.clientSeed,
            'serverSeed': _hex(c.serverSeed),
            'commitment': c.commitment,
            'bets': [for (final b in c.bets) _bet(b)],
            'stake': c.stake,
            'pocket': c.pocket,
          },
    'lastSettlement': l == null
        ? null
        : {
            'pocket': l.pocket,
            'outcomes': [
              for (final o in l.outcomes)
                {
                  'bet': _bet(o.bet),
                  'won': o.won,
                  'partage': o.partage,
                  'returned': o.returned,
                },
            ],
          },
    'history': s.history,
    'rounds': [
      for (final r in s.rounds)
        {
          'nonce': r.nonce,
          'clientSeed': r.clientSeed,
          'serverSeed': r.serverSeedHex,
          'commitment': r.commitment,
          'pocket': r.pocket,
          'staked': r.staked,
          'returned': r.returned,
        },
    ],
  };
}

/// Rebuilds a game from [gameStateToJson] output. Throws [FormatException]
/// for a wrong version, an unknown ruleset or any malformed field. A save
/// without `rulesetId` is read as [Ruleset.standardId]. The save is checked
/// against the ruleset it names, found with [rulesets] (default
/// [Ruleset.byId]), never against a newer one.
GameState gameStateFromJson(
  Map<String, Object?> json, {
  Ruleset? Function(String id) rulesets = Ruleset.byId,
}) {
  try {
    if (json['version'] != schemaVersion) {
      throw FormatException('Unsupported save version', json['version']);
    }
    final f = json['fairness'] as Map;
    final c = json['committed'] as Map?;
    final l = json['lastSettlement'] as Map?;
    final phase = Phase.values.byName(json['phase'] as String);
    if (phase == Phase.spinning || (phase != Phase.betting) != (c != null)) {
      throw const FormatException('Inconsistent phase');
    }
    final balance = json['balance'] as int;
    final rulesetId = json['rulesetId'] ?? Ruleset.standardId;
    final rules = rulesetId is String ? rulesets(rulesetId) : null;
    if (rules == null) throw FormatException('Unknown ruleset', rulesetId);
    return _checked(
      GameState(
        rulesetId: rules.id,
        phase: phase,
        balance: balance,
        // Same checks as live placement. Undo history is not saved, so the
        // restored table starts without it.
        table: TableBets.empty
            .placeAll(
              _bets(json['table']),
              available: balance,
              limits: rules.limits,
            )
            .withoutHistory(),
        lastBets: _bets(json['lastBets']),
        laPartage: json['laPartage'] as bool,
        fairness: FairnessState(
          serverSeed: _unhex(f['serverSeed']),
          commitment: f['commitment'] as String,
          clientSeed: f['clientSeed'] as String,
          nonce: f['nonce'] as int,
        ),
        committed: c == null
            ? null
            : CommittedRound(
                nonce: c['nonce'] as int,
                clientSeed: c['clientSeed'] as String,
                serverSeed: _unhex(c['serverSeed']),
                commitment: c['commitment'] as String,
                bets: _bets(c['bets']),
                stake: c['stake'] as int,
                pocket: c['pocket'] as int,
              ),
        lastSettlement: l == null
            ? null
            : Settlement(
                pocket: l['pocket'] as int,
                outcomes: [
                  for (final o in l['outcomes'] as List)
                    BetOutcome(
                      bet: _unbet((o as Map)['bet']),
                      won: o['won'] as bool,
                      partage: o['partage'] as bool,
                      returned: o['returned'] as int,
                    ),
                ],
              ),
        history: (json['history'] as List).cast<int>(),
        rounds: [
          for (final r in json['rounds'] as List)
            RoundRecord(
              nonce: (r as Map)['nonce'] as int,
              clientSeed: r['clientSeed'] as String,
              serverSeedHex: r['serverSeed'] as String,
              commitment: r['commitment'] as String,
              pocket: r['pocket'] as int,
              staked: r['staked'] as int,
              returned: r['returned'] as int,
            ),
        ],
      ),
      rules,
    );
  } on FormatException {
    rethrow;
  } on TypeError catch (e) {
    throw FormatException('Malformed save: $e');
  } on ArgumentError catch (e) {
    throw FormatException('Malformed save: $e');
  } on RoundException catch (e) {
    throw FormatException('Malformed save: $e');
  }
}
