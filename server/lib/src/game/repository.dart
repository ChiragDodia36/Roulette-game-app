import 'dart:typed_data';

import 'package:postgres/postgres.dart';

/// The locked account row a transaction works on.
typedef AccountRow = ({
  int balance,
  int nonce,
  String? clientSeed,
  DateTime? cooldownUntil,
  int topupsToday,
  String? topupsDay,
});

/// The account's one unconsumed seed, still encrypted.
typedef SeedRow = ({
  String id,
  String commitment,
  List<int> ciphertext,
  List<int> iv,
});

/// A stored round: who owns it, its request fingerprint and its response.
typedef StoredRound = ({
  String accountId,
  String? requestHash,
  Object? responseJson,
});

/// A stored top-up, for replays.
typedef StoredTopup = ({int amount, int balanceAfter, DateTime createdAt});

/// Aggregates over an account's rounds.
typedef StatsRow = ({
  int rounds,
  int totalStaked,
  int totalReturned,
  int biggestWin,
});

Uint8List _bytes(List<int> b) => Uint8List.fromList(b);

/// Every SQL statement of the game service. Each method runs on the
/// transaction it is given; none commits.
abstract final class Repo {
  /// Inserts a fresh account with its opening 10,000-chip `grant` ledger row.
  static Future<void> insertAccount(
    TxSession tx, {
    required String id,
    required List<int> recoveryHash,
    required String clientSeed,
    required int balance,
    required DateTime now,
  }) async {
    await tx.execute(
      Sql.named(
        'INSERT INTO accounts (id, recovery_hash, balance, '
        'client_seed, created_at, last_seen_at) '
        'VALUES (@id, @r, @b, @c, @now, @now)',
      ),
      parameters: {
        'id': id,
        'r': _bytes(recoveryHash),
        'b': balance,
        'c': clientSeed,
        'now': now,
      },
    );
    await tx.execute(
      Sql.named(
        "INSERT INTO ledger (account_id, kind, amount, created_at) "
        "VALUES (@id, 'grant', @b, @now)",
      ),
      parameters: {'id': id, 'b': balance, 'now': now},
    );
  }

  /// Inserts an unconsumed encrypted seed.
  static Future<void> insertSeed(
    TxSession tx, {
    required String id,
    required String accountId,
    required String commitment,
    required List<int> ciphertext,
    required List<int> iv,
    required DateTime now,
  }) => tx.execute(
    Sql.named(
      'INSERT INTO seeds (id, account_id, commitment, seed_ct, seed_iv, '
      'created_at) VALUES (@id, @a, @c, @ct, @iv, @now)',
    ),
    parameters: {
      'id': id,
      'a': accountId,
      'c': commitment,
      'ct': _bytes(ciphertext),
      'iv': _bytes(iv),
      'now': now,
    },
  );

  /// Most tokens one account keeps; adding more drops the least recently used.
  static const int maxTokens = 10;

  /// Registers a device token for [accountId], then drops the oldest tokens
  /// beyond [maxTokens].
  static Future<void> addToken(
    TxSession tx,
    String accountId,
    List<int> tokenHash,
    DateTime now,
  ) async {
    // Serialises concurrent additions for this account so the cap holds.
    await tx.execute(
      Sql.named('SELECT 1 FROM accounts WHERE id = @a FOR UPDATE'),
      parameters: {'a': accountId},
    );
    await tx.execute(
      Sql.named(
        'INSERT INTO device_tokens (token_hash, account_id, created_at, '
        'last_used_at) VALUES (@h, @a, @now, @now)',
      ),
      parameters: {'h': _bytes(tokenHash), 'a': accountId, 'now': now},
    );
    await tx.execute(
      Sql.named(
        'DELETE FROM device_tokens WHERE account_id = @a AND token_hash NOT IN '
        '(SELECT token_hash FROM device_tokens WHERE account_id = @a '
        'ORDER BY coalesce(last_used_at, created_at) DESC LIMIT @n)',
      ),
      parameters: {'a': accountId, 'n': maxTokens},
    );
  }

  /// The account id for a token hash. Refreshes `last_used_at` (and the
  /// account's `last_seen_at`) only when older than [staleAfter], so most
  /// requests do not write.
  static Future<String?> authenticate(
    TxSession tx,
    List<int> tokenHash,
    DateTime now,
    Duration staleAfter,
  ) async {
    final r = await tx.execute(
      Sql.named(
        'WITH a AS (SELECT account_id FROM device_tokens '
        'WHERE token_hash = @h), '
        'u AS (UPDATE device_tokens SET last_used_at = @now '
        'WHERE token_hash = @h AND '
        '(last_used_at IS NULL OR last_used_at < @cutoff) '
        'RETURNING account_id), '
        's AS (UPDATE accounts SET last_seen_at = @now '
        'WHERE id IN (SELECT account_id FROM u)) '
        'SELECT account_id::text FROM a',
      ),
      parameters: {
        'h': _bytes(tokenHash),
        'now': now,
        'cutoff': now.subtract(staleAfter),
      },
    );
    return r.isEmpty ? null : r.first[0] as String;
  }

  /// The id of the account owning [recoveryHash], or null.
  static Future<String?> accountByRecovery(
    TxSession tx,
    List<int> recoveryHash,
  ) async {
    final r = await tx.execute(
      Sql.named('SELECT id::text FROM accounts WHERE recovery_hash = @r'),
      parameters: {'r': _bytes(recoveryHash)},
    );
    return r.isEmpty ? null : r.first[0] as String;
  }

  /// Locks and reads the account row, or null if it no longer exists.
  static Future<AccountRow?> lockAccount(TxSession tx, String id) async {
    final r = await tx.execute(
      Sql.named(
        'SELECT balance, nonce, client_seed, topup_cooldown_until, '
        'topups_today, topups_day::text FROM accounts WHERE id = @id '
        'FOR UPDATE',
      ),
      parameters: {'id': id},
    );
    if (r.isEmpty) return null;
    final x = r.first;
    return (
      balance: x[0] as int,
      nonce: x[1] as int,
      clientSeed: x[2] as String?,
      cooldownUntil: x[3] as DateTime?,
      topupsToday: x[4] as int,
      topupsDay: x[5] as String?,
    );
  }

  /// Everything `session` shows, read by one statement so it comes from one
  /// snapshot: a spin committing meanwhile cannot pair a new commitment with
  /// an old nonce.
  static Future<
    ({
      int balance,
      int nonce,
      String? clientSeed,
      String commitment,
      List<int> lastResults,
      Object? unacked,
    })?
  >
  sessionSnapshot(TxSession tx, String accountId) async {
    final r = await tx.execute(
      Sql.named(
        'SELECT a.balance, a.nonce, a.client_seed, '
        '(SELECT commitment FROM seeds WHERE account_id = a.id '
        'AND consumed_round_id IS NULL), '
        "(SELECT coalesce(jsonb_agg(pocket ORDER BY created_at DESC, id DESC), "
        "'[]'::jsonb) FROM (SELECT pocket, created_at, id FROM rounds "
        'WHERE account_id = a.id ORDER BY created_at DESC, id DESC '
        'LIMIT 20) x), '
        '(SELECT response_json FROM rounds WHERE account_id = a.id '
        'AND acked_at IS NULL AND response_json IS NOT NULL '
        'ORDER BY created_at DESC, id DESC LIMIT 1) '
        'FROM accounts a WHERE a.id = @id',
      ),
      parameters: {'id': accountId},
    );
    if (r.isEmpty) return null;
    final x = r.first;
    if (x[3] == null) return null;
    return (
      balance: x[0] as int,
      nonce: x[1] as int,
      clientSeed: x[2] as String?,
      commitment: (x[3] as String).trim(),
      lastResults: [for (final p in x[4] as List) p as int],
      unacked: x[5],
    );
  }

  /// Locks the unconsumed seed row.
  static Future<SeedRow?> lockOpenSeed(TxSession tx, String accountId) async {
    final r = await tx.execute(
      Sql.named(
        'SELECT id::text, commitment, seed_ct, seed_iv FROM seeds '
        'WHERE account_id = @a AND consumed_round_id IS NULL FOR UPDATE',
      ),
      parameters: {'a': accountId},
    );
    if (r.isEmpty) return null;
    final x = r.first;
    return (
      id: x[0] as String,
      commitment: (x[1] as String).trim(),
      ciphertext: x[2] as List<int>,
      iv: x[3] as List<int>,
    );
  }

  /// Marks the seed consumed by [roundId] and stores the revealed seed.
  static Future<void> consumeSeed(
    TxSession tx, {
    required String seedId,
    required String roundId,
    required String revealedHex,
  }) => tx.execute(
    Sql.named(
      'UPDATE seeds SET consumed_round_id = @r, revealed_seed = @s '
      'WHERE id = @id',
    ),
    parameters: {'id': seedId, 'r': roundId, 's': revealedHex},
  );

  /// True when [rulesetId] exists and is active.
  static Future<bool> rulesetActive(TxSession tx, String rulesetId) async {
    final r = await tx.execute(
      Sql.named('SELECT active FROM rulesets WHERE id = @id'),
      parameters: {'id': rulesetId},
    );
    return r.isNotEmpty && r.first[0] == true;
  }

  /// A stored round by id, for replays.
  static Future<StoredRound?> storedRound(TxSession tx, String roundId) async {
    final r = await tx.execute(
      Sql.named(
        'SELECT account_id::text, request_hash, response_json '
        'FROM rounds WHERE id = @id',
      ),
      parameters: {'id': roundId},
    );
    if (r.isEmpty) return null;
    final x = r.first;
    return (
      accountId: x[0] as String,
      requestHash: (x[1] as String?)?.trim(),
      responseJson: x[2],
    );
  }

  /// Inserts the settled round, its bets and its two ledger rows.
  static Future<void> insertRound(
    TxSession tx, {
    required String id,
    required String accountId,
    required String rulesetId,
    required String seedId,
    required String clientSeed,
    required int nonce,
    required int pocket,
    required int stake,
    required int payout,
    required DateTime now,
    required String requestHash,
    required Map<String, Object?> responseJson,
    required List<({String spot, int amount, int returned, bool partage})> bets,
  }) async {
    await tx.execute(
      Sql.named(
        'INSERT INTO rounds (id, account_id, ruleset_id, seed_id, '
        'client_seed, nonce, pocket, stake, payout, net, created_at, '
        'request_hash, response_json) VALUES (@id, @a, @rs, @seed, @cs, @n, '
        '@p, @stake, @payout, @net, @now, @h, @resp)',
      ),
      parameters: {
        'id': id,
        'a': accountId,
        'rs': rulesetId,
        'seed': seedId,
        'cs': clientSeed,
        'n': nonce,
        'p': pocket,
        'stake': stake,
        'payout': payout,
        'net': payout - stake,
        'now': now,
        'h': requestHash,
        'resp': responseJson,
      },
    );
    for (final b in bets) {
      await tx.execute(
        Sql.named(
          'INSERT INTO round_bets (round_id, spot, amount, returned, partage) '
          'VALUES (@r, @s, @a, @ret, @p)',
        ),
        parameters: {
          'r': id,
          's': b.spot,
          'a': b.amount,
          'ret': b.returned,
          'p': b.partage,
        },
      );
    }
    await tx.execute(
      Sql.named(
        'INSERT INTO ledger (account_id, round_id, kind, amount, created_at) '
        "VALUES (@a, @r, 'stake', @s, @now), (@a, @r, 'payout', @p, @now)",
      ),
      parameters: {
        'a': accountId,
        'r': id,
        's': -stake,
        'p': payout,
        'now': now,
      },
    );
  }

  /// Applies a settled round to the account: new balance, nonce + 1.
  static Future<void> advanceAccount(
    TxSession tx, {
    required String accountId,
    required int balance,
    required DateTime now,
  }) => tx.execute(
    Sql.named(
      'UPDATE accounts SET balance = @b, nonce = nonce + 1, '
      'last_seen_at = @now WHERE id = @id',
    ),
    parameters: {'id': accountId, 'b': balance, 'now': now},
  );

  /// Appends an audit event. Payloads must hold no secrets.
  static Future<void> audit(
    TxSession tx,
    String type,
    String? accountId,
    Map<String, Object?> payload,
    DateTime now,
  ) => tx.execute(
    Sql.named(
      'INSERT INTO audit_events (type, account_id, payload, created_at) '
      'VALUES (@t, @a, @p, @now)',
    ),
    parameters: {'t': type, 'a': accountId, 'p': payload, 'now': now},
  );

  /// Marks a round shown. A no-op for an unknown or foreign id.
  static Future<void> ack(
    TxSession tx,
    String accountId,
    String roundId,
    DateTime now,
  ) => tx.execute(
    Sql.named(
      'UPDATE rounds SET acked_at = @now '
      'WHERE id = @r AND account_id = @a AND acked_at IS NULL',
    ),
    parameters: {'r': roundId, 'a': accountId, 'now': now},
  );

  /// Up to [limit] rounds older than the cursor, newest first.
  static Future<List<({DateTime createdAt, String id, Object? json})>> history(
    TxSession tx,
    String accountId, {
    required int limit,
    DateTime? beforeTime,
    String? beforeId,
  }) async {
    final keyset = beforeTime == null
        ? ''
        : 'AND (created_at, id) < (@t::timestamptz, @bid::uuid) ';
    final r = await tx.execute(
      Sql.named(
        'SELECT created_at, id::text, response_json FROM rounds '
        'WHERE account_id = @a AND response_json IS NOT NULL $keyset'
        'ORDER BY created_at DESC, id DESC LIMIT @n',
      ),
      parameters: {
        'a': accountId,
        'n': limit,
        't': ?beforeTime,
        'bid': ?beforeId,
      },
    );
    return [
      for (final x in r)
        (createdAt: x[0] as DateTime, id: x[1] as String, json: x[2]),
    ];
  }

  /// Totals over the account's rounds.
  static Future<StatsRow> stats(TxSession tx, String accountId) async {
    final r = await tx.execute(
      Sql.named(
        'SELECT count(*)::bigint, coalesce(sum(stake), 0)::bigint, '
        'coalesce(sum(payout), 0)::bigint, '
        'coalesce(max(net) FILTER (WHERE net > 0), 0)::bigint '
        'FROM rounds WHERE account_id = @a',
      ),
      parameters: {'a': accountId},
    );
    final x = r.first;
    return (
      rounds: x[0] as int,
      totalStaked: x[1] as int,
      totalReturned: x[2] as int,
      biggestWin: x[3] as int,
    );
  }

  /// How often each pocket came up: pocket to count.
  static Future<Map<int, int>> pocketCounts(
    TxSession tx,
    String accountId,
  ) async {
    final r = await tx.execute(
      Sql.named(
        'SELECT pocket, count(*)::bigint FROM rounds '
        'WHERE account_id = @a GROUP BY pocket',
      ),
      parameters: {'a': accountId},
    );
    return {for (final x in r) x[0] as int: x[1] as int};
  }

  /// Stores a new lucky phrase.
  static Future<void> setClientSeed(
    TxSession tx,
    String accountId,
    String clientSeed,
  ) => tx.execute(
    Sql.named('UPDATE accounts SET client_seed = @c WHERE id = @id'),
    parameters: {'id': accountId, 'c': clientSeed},
  );

  /// A top-up already applied under this client key, for replays.
  static Future<StoredTopup?> storedTopup(
    TxSession tx,
    String accountId,
    String clientId,
  ) async {
    final r = await tx.execute(
      Sql.named(
        'SELECT amount, balance_after, created_at FROM topups '
        'WHERE account_id = @a AND client_id = @c',
      ),
      parameters: {'a': accountId, 'c': clientId},
    );
    if (r.isEmpty) return null;
    final x = r.first;
    return (
      amount: x[0] as int,
      balanceAfter: x[1] as int,
      createdAt: x[2] as DateTime,
    );
  }

  /// Applies a top-up: row, ledger entry, balance, cooldown and daily count.
  static Future<void> applyTopup(
    TxSession tx, {
    required String accountId,
    required String clientId,
    required int amount,
    required int balanceAfter,
    required DateTime now,
    required DateTime cooldownUntil,
    required String day,
    required int topupsToday,
  }) async {
    final r = await tx.execute(
      Sql.named(
        'INSERT INTO topups (account_id, amount, created_at, client_id, '
        'balance_after) VALUES (@a, @amt, @now, @c, @after) RETURNING id',
      ),
      parameters: {
        'a': accountId,
        'amt': amount,
        'now': now,
        'c': clientId,
        'after': balanceAfter,
      },
    );
    await tx.execute(
      Sql.named(
        'INSERT INTO ledger (account_id, topup_id, kind, amount, created_at) '
        "VALUES (@a, @t, 'topup', @amt, @now)",
      ),
      parameters: {
        'a': accountId,
        't': r.first[0] as int,
        'amt': amount,
        'now': now,
      },
    );
    await tx.execute(
      Sql.named(
        'UPDATE accounts SET balance = @after, topup_cooldown_until = @cd, '
        'topups_day = @day::date, topups_today = @n, last_seen_at = @now '
        'WHERE id = @a',
      ),
      parameters: {
        'a': accountId,
        'after': balanceAfter,
        'cd': cooldownUntil,
        'day': day,
        'n': topupsToday,
        'now': now,
      },
    );
  }

  /// Erases the account and everything that cascades from it, including its
  /// audit events.
  static Future<void> deleteAccount(TxSession tx, String accountId) async {
    await tx.execute(
      Sql.named('DELETE FROM audit_events WHERE account_id = @id'),
      parameters: {'id': accountId},
    );
    await tx.execute(
      Sql.named('DELETE FROM accounts WHERE id = @id'),
      parameters: {'id': accountId},
    );
  }
}
