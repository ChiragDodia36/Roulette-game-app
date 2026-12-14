import 'dart:convert';

import 'package:postgres/postgres.dart';
import 'package:roulette_engine/roulette_engine.dart';

import 'database.dart';

/// One schema step. Versions are applied in ascending order, once each.
typedef Migration = ({int version, String sql});

const String _schema = '''
CREATE TABLE accounts (
  id uuid PRIMARY KEY,
  token_hash bytea NOT NULL UNIQUE,
  recovery_hash bytea NOT NULL UNIQUE,
  balance bigint NOT NULL DEFAULT 10000
    CHECK (balance >= 0 AND balance <= 1000000000000),
  nonce int NOT NULL DEFAULT 0 CHECK (nonce >= 0),
  client_seed text,
  created_at timestamptz NOT NULL DEFAULT now(),
  last_seen_at timestamptz NOT NULL DEFAULT now(),
  topup_cooldown_until timestamptz,
  topups_today int NOT NULL DEFAULT 0,
  topups_day date
);
CREATE INDEX accounts_last_seen_idx ON accounts (last_seen_at);

CREATE TABLE seeds (
  id uuid PRIMARY KEY,
  account_id uuid NOT NULL REFERENCES accounts (id) ON DELETE CASCADE,
  commitment char(64) NOT NULL,
  seed_ct bytea NOT NULL,
  seed_iv bytea NOT NULL,
  revealed_seed char(64),
  consumed_round_id uuid UNIQUE,
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK ((consumed_round_id IS NULL) = (revealed_seed IS NULL))
);
CREATE UNIQUE INDEX seeds_one_open_per_account
  ON seeds (account_id) WHERE consumed_round_id IS NULL;

CREATE TABLE rulesets (
  id text PRIMARY KEY,
  json jsonb NOT NULL,
  active boolean NOT NULL DEFAULT true,
  published_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE rounds (
  id uuid PRIMARY KEY,
  account_id uuid NOT NULL REFERENCES accounts (id) ON DELETE CASCADE,
  ruleset_id text NOT NULL REFERENCES rulesets (id),
  seed_id uuid NOT NULL UNIQUE REFERENCES seeds (id) ON DELETE CASCADE,
  client_seed text NOT NULL,
  nonce int NOT NULL,
  pocket smallint NOT NULL CHECK (pocket BETWEEN 0 AND 36),
  stake bigint NOT NULL CHECK (stake > 0),
  payout bigint NOT NULL CHECK (payout >= 0),
  net bigint NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  acked_at timestamptz,
  response_json jsonb,
  UNIQUE (account_id, nonce)
);
CREATE INDEX rounds_history_idx ON rounds (account_id, created_at DESC, id DESC);
CREATE INDEX rounds_created_idx ON rounds (created_at);

CREATE TABLE round_bets (
  round_id uuid NOT NULL REFERENCES rounds (id) ON DELETE CASCADE,
  spot text NOT NULL,
  amount bigint NOT NULL CHECK (amount > 0),
  returned bigint NOT NULL CHECK (returned >= 0),
  partage boolean NOT NULL DEFAULT false,
  PRIMARY KEY (round_id, spot)
);

CREATE TABLE topups (
  id bigserial PRIMARY KEY,
  account_id uuid NOT NULL REFERENCES accounts (id) ON DELETE CASCADE,
  amount bigint NOT NULL CHECK (amount > 0),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX topups_account_idx ON topups (account_id);

-- Signed amounts: stake is negative, payout and topup positive. The
-- per-account sum equals accounts.balance. 'grant' is the opening 10,000.
CREATE TABLE ledger (
  id bigserial PRIMARY KEY,
  account_id uuid NOT NULL REFERENCES accounts (id) ON DELETE CASCADE,
  round_id uuid REFERENCES rounds (id) ON DELETE CASCADE,
  topup_id bigint REFERENCES topups (id) ON DELETE CASCADE,
  kind text NOT NULL CHECK (kind IN ('grant', 'stake', 'payout', 'topup')),
  amount bigint NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (round_id, kind),
  UNIQUE (topup_id)
);
CREATE INDEX ledger_account_idx ON ledger (account_id, id);

CREATE TABLE audit_events (
  id bigserial PRIMARY KEY,
  type text NOT NULL,
  account_id uuid,
  payload jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX audit_events_created_idx ON audit_events (created_at);
''';

// Replay fingerprint for rounds; client idempotency key and result for top-ups.
const String _gameService = '''
ALTER TABLE rounds ADD COLUMN request_hash char(64);
ALTER TABLE topups
  ADD COLUMN client_id uuid,
  ADD COLUMN balance_after bigint;
CREATE UNIQUE INDEX topups_client_idx ON topups (account_id, client_id);
''';

// Several tokens per account, so recovery adds a device instead of replacing one.
const String _deviceTokens = '''
CREATE TABLE device_tokens (
  token_hash bytea PRIMARY KEY,
  account_id uuid NOT NULL REFERENCES accounts (id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  last_used_at timestamptz
);
CREATE INDEX device_tokens_account_idx ON device_tokens (account_id);
INSERT INTO device_tokens (token_hash, account_id, created_at, last_used_at)
  SELECT token_hash, id, created_at, last_seen_at FROM accounts;
ALTER TABLE accounts DROP COLUMN token_hash;
''';

String _sqlLiteral(String s) => "'${s.replaceAll("'", "''")}'";

/// All migrations, in order. Never edit an applied one; append a new version.
final List<Migration> migrations = [
  (
    version: 1,
    sql:
        '$_schema\n'
        'INSERT INTO rulesets (id, json) VALUES '
        '(${_sqlLiteral(Ruleset.standard.id)}, '
        '${_sqlLiteral(jsonEncode(Ruleset.standard.toJson()))}::jsonb);',
  ),
  (version: 2, sql: _gameService),
  (version: 3, sql: _deviceTokens),
];

// Arbitrary constant key for the migration lock.
const int _lockKey = 7461736;

/// Applies any missing [migrations]. Safe to call repeatedly and from several
/// processes at once: the advisory lock serialises runs, and the loser finds
/// everything already applied.
///
/// The lock is transaction-scoped (`pg_advisory_xact_lock`) so it can never
/// leak through a pooled connection.
Future<void> migrate(Database db) => db.withTx((tx) async {
  await tx.execute('SELECT pg_advisory_xact_lock($_lockKey)');
  await tx.execute(
    'CREATE TABLE IF NOT EXISTS schema_migrations ('
    'version int PRIMARY KEY, applied_at timestamptz NOT NULL DEFAULT now())',
  );
  final done = (await tx.execute(
    'SELECT version FROM schema_migrations',
  )).map((r) => r[0] as int).toSet();
  for (final m in migrations) {
    if (done.contains(m.version)) continue;
    await tx.execute(m.sql, queryMode: QueryMode.simple);
    await tx.execute(
      Sql.named('INSERT INTO schema_migrations (version) VALUES (@v)'),
      parameters: {'v': m.version},
    );
  }
});
