import 'dart:convert';

import 'package:cryptography/dart.dart' show DartSha256;
import 'package:postgres/postgres.dart';
import 'package:roulette_engine/roulette_engine.dart';
import 'package:roulette_protocol/roulette_protocol.dart';
import 'package:roulette_server/src/crypto/seed_vault.dart';
import 'package:roulette_server/src/db/database.dart';
import 'package:roulette_server/src/game/game_api.dart';
import 'package:roulette_server/src/game/pg_game_api.dart';
import 'package:test/test.dart';

/// The SEED_KEY used by every adversarial test (32 bytes, base64).
const String testSeedKey = 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=';

/// Client seed used when a test scripts the pockets with [ScriptedSeeds].
const String scriptedClientSeed = 'scripted';

/// The vault the tests encrypt and decrypt with.
SeedVault testVault() => SeedVault.fromBase64Key(testSeedKey);

/// A real [PgGameApi] over [db].
PgGameApi makeApi(Database db, {DateTime Function()? now, SeedSource? seeds}) =>
    PgGameApi(
      db: db,
      vault: testVault(),
      now: now ?? DateTime.now,
      seeds: seeds,
    );

/// A seed whose pocket for [clientSeed] at [nonce] is [pocket].
List<int> seedForPocket(
  int pocket,
  int nonce, {
  String clientSeed = scriptedClientSeed,
}) {
  final src = FairRng.secureSource();
  while (true) {
    final s = src();
    if (FairRng.pocket(serverSeed: s, clientSeed: clientSeed, nonce: nonce) ==
        pocket) {
      return s;
    }
  }
}

/// Seed source that lands nonce k of ONE account on `pockets[k]` (for
/// [scriptedClientSeed]). Sequential use only: it relies on the order of
/// draws (createDevice: seed, client-seed filler; then one per settled round).
final class ScriptedSeeds {
  /// Scripts [pockets], one per nonce starting at 0.
  ScriptedSeeds(this.pockets);

  /// Wanted pocket per nonce.
  final List<int> pockets;

  final SeedSource _secure = FairRng.secureSource();
  int _draw = 0;

  /// The [SeedSource] to hand to `makeApi`.
  List<int> call() {
    final d = _draw++;
    if (d == 1) return _secure();
    final nonce = d == 0 ? 0 : d - 1;
    return nonce < pockets.length
        ? seedForPocket(pockets[nonce], nonce)
        : _secure();
  }
}

/// A created account.
final class Player {
  /// Wraps a created device.
  Player(this.caller, this.token, this.phrase);

  /// Resolved caller.
  final Caller caller;

  /// Bearer token.
  final String token;

  /// Recovery phrase.
  final String phrase;

  /// Account id.
  String get id => caller.accountId;
}

/// Creates a device through [api].
Future<Player> newPlayer(GameApi api) async {
  final r = await api.createDevice();
  return Player(Caller(r.device.deviceId), r.device.token, r.recoveryPhrase);
}

/// A one-bet shorthand.
BetDto bet(BetSpot spot, int amount) => BetDto(spot: spot.id, amount: amount);

/// Red, black and friends.
BetSpot even(BetKind k) => BetSpot.even(k);

/// Builds the next correct request from a fresh session read. Every
/// parameter overrides the corresponding live value to build bad requests.
Future<RoundRequest> nextRequest(
  GameApi api,
  Caller caller, {
  List<BetDto>? bets,
  String? id,
  String? clientSeed,
  bool laPartage = true,
  int? nonce,
  String? commitment,
  String rulesetId = Ruleset.standardId,
}) async {
  final s = await api.session(caller);
  return RoundRequest(
    roundId: id ?? newRoundId(),
    expectedCommitment: commitment ?? s.commitment,
    expectedNonce: nonce ?? s.nonce,
    clientSeed: clientSeed ?? s.clientSeed,
    rulesetId: rulesetId,
    laPartage: laPartage,
    bets: bets ?? [bet(even(BetKind.red), 100)],
    appVersion: '1.0.0+1',
  );
}

final _rand = FairRng.secureSource();

/// A fresh lowercase UUID v4.
String newRoundId() {
  final b = _rand();
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.take(16).map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}

/// Runs raw SQL in its own transaction.
Future<Result> sql(
  Database db,
  String query, [
  List<Object?> params = const [],
]) => db.withTx((tx) => tx.execute(query, parameters: params));

/// First column of the first row, as int.
Future<int> scalar(
  Database db,
  String query, [
  List<Object?> params = const [],
]) async => (await sql(db, query, params)).first.first! as int;

/// Current balance.
Future<int> balanceOf(Database db, String id) =>
    scalar(db, r'SELECT balance FROM accounts WHERE id = $1', [id]);

/// Current nonce.
Future<int> nonceOf(Database db, String id) =>
    scalar(db, r'SELECT nonce FROM accounts WHERE id = $1', [id]);

/// Sum of the account's ledger.
Future<int> ledgerSum(Database db, String id) => scalar(
  db,
  r'SELECT coalesce(sum(amount), 0)::bigint FROM ledger WHERE account_id = $1',
  [id],
);

/// Sets the balance and books the difference as a `grant` ledger row so the
/// ledger invariant keeps holding.
Future<void> fund(Database db, String id, int balance) => db.withTx((tx) async {
  final cur =
      (await tx.execute(
            r'SELECT balance FROM accounts WHERE id = $1',
            parameters: [id],
          )).first.first!
          as int;
  await tx.execute(
    r'UPDATE accounts SET balance = $2 WHERE id = $1',
    parameters: [id, balance],
  );
  await tx.execute(
    r"INSERT INTO ledger (account_id, kind, amount) VALUES ($1, 'grant', $2)",
    parameters: [id, balance - cur],
  );
});

/// Everything a refused request must leave untouched.
Future<List<Object?>> snapshot(Database db, String id) async {
  final r = await sql(
    db,
    r'''
SELECT a.balance, a.nonce,
  (SELECT count(*) FROM rounds WHERE account_id = a.id),
  (SELECT count(*) FROM ledger WHERE account_id = a.id),
  (SELECT count(*) FROM seeds WHERE account_id = a.id),
  (SELECT commitment FROM seeds WHERE account_id = a.id
     AND consumed_round_id IS NULL)
FROM accounts a WHERE a.id = $1''',
    [id],
  );
  return [for (final v in r.first) v is String ? v.trim() : v];
}

/// Hex of the account's still-unrevealed seed, decrypted with the vault.
Future<String> openSeedHex(Database db, String id) async {
  final r = await sql(
    db,
    r'SELECT seed_ct, seed_iv FROM seeds '
    r'WHERE account_id = $1 AND consumed_round_id IS NULL',
    [id],
  );
  final seed = await testVault().decrypt(
    ciphertext: r.first[0]! as List<int>,
    iv: r.first[1]! as List<int>,
  );
  return seed.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
}

/// Lowercase hex SHA-256 of the seed given as hex.
String sha256Hex(String seedHex) => const DartSha256()
    .hashSync([
      for (var i = 0; i < seedHex.length; i += 2)
        int.parse(seedHex.substring(i, i + 2), radix: 16),
    ])
    .bytes
    .map((x) => x.toRadixString(16).padLeft(2, '0'))
    .join();

/// Matches [ApiFailure] with [code] (and optionally [status]).
TypeMatcher<ApiFailure> failsWith(ApiErrorCode code, {int? status}) =>
    isA<ApiFailure>()
        .having((e) => e.code, 'code', code)
        .having(
          (e) => e.status,
          'status',
          status == null ? anything : equals(status),
        );

/// Compact JSON of a response, for byte-for-byte replay comparisons.
String wire(RoundResponse r) => jsonEncode(r.toJson());

/// Red pockets of the European wheel.
Set<int> get redPockets => even(BetKind.red).pockets.toSet();
