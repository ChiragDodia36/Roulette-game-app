# roulette_engine

A European single-zero roulette engine in pure Dart. It has no Flutter
dependency. Models are immutable, money is integer chips, and every spin can
be checked against a published commitment. The engine covers the wheel,
straight, outside and call bets, table limits, settlement with La Partage,
the fair RNG, the round state machine and a JSON codec for saving a round
mid-flight.

## Install

From a workspace or by path, in the consuming package's `pubspec.yaml`:

```yaml
dependencies:
  roulette_engine:
    path: ../packages/roulette_engine
```

## API overview

| Type | What it does |
| --- | --- |
| `EuropeanWheel` | Pocket order, colours, neighbours, dozens and columns for 0..36. |
| `BetSpot`, `Bet` | A bet location (`BetSpot.straight(17)`, `BetSpot.dozen(1)`, ...) and a stake on it. |
| `CallBet`, `CallBetKind` | Racetrack call bets that expand into ordinary `Bet`s. |
| `TableLimits`, `TableBets` | Minimum chip and per-spot and per-table caps; the bets on the table with undo and clear. |
| `RoundException`, `RoundError` | Thrown when an action is refused. State is never changed on a refusal. |
| `settle`, `Settlement`, `BetOutcome` | Pays a list of bets for a winning pocket. |
| `FairRng`, `VerifyResult` | HMAC-SHA256 pocket, SHA-256 commitment, seed sources and the verifier. |
| `GameState` | The whole game as one immutable value. |
| `GameState.place`, `placeCallBet` | Add a straight/outside bet or a call bet on the table. |
| `GameState.undo`, `clear` | Remove the last table step, or everything on the table. |
| `GameState.rebet`, `doubleBets` | Repeat the previous round's bets, or double every stack. |
| `GameState.setClientSeed`, `setLaPartage`, `topUp` | Client seed, La Partage toggle, free chips when broke. |
| `GameState.lock`, `beginSpin` | Commit the table and fix the pocket; start the spin animation. |
| `GameState.settle`, `nextRound` | Pay out, reveal the server seed, then start the next betting round. |
| `gameStateToJson`, `gameStateFromJson`, `schemaVersion` | Save and restore a `GameState`, including a committed round. |
| `resolveTap` | Maps a tap on the table grid to a `BetSpot`, or null. |

Example:

```dart
import 'package:roulette_engine/roulette_engine.dart';

void main() {
  var game = GameState.initial(FairRng.secureSource());
  game = game.place(BetSpot.straight(17), 100);
  game = game.lock();
  final pocket = game.committed!.pocket;
  game = game.settle(FairRng.secureSource());
  final paid = game.lastSettlement!.totalReturned;
  print('pocket $pocket, returned $paid chips');
  game = game.nextRound();
}
```

## How fairness works

1. Before a round, the app shows the commitment: SHA-256 of the server seed.
   The server seed itself stays hidden.
2. The pocket is computed from the seeds and a nonce:
   `HMAC-SHA256(key = server seed, message = "clientSeed:nonce")`.
   The first digest byte below 222 is taken and reduced mod 37. Bytes 222 to
   255 are rejected so the result is uniform. If all 32 bytes are rejected
   (about 1 in 10^28), the message gets `:1`, then `:2`, and so on appended.
3. After the round, the server seed is revealed and a new one is committed.
   Anyone can check that the revealed seed hashes to the earlier commitment,
   and that it produces the pocket that was shown.

## How to verify

Run the verifier from the package directory with the values shown in the app:

```sh
dart run roulette_engine:verify \
  --server-seed <revealed server seed, hex> \
  --commitment <commitment shown before the round, hex> \
  --client-seed "<client seed>" \
  --nonce <nonce> \
  --pocket <pocket shown by the app>
```

`--flag value` and `--flag=value` are both accepted. The client seed may
contain spaces and emoji when quoted.

Example, with a server seed of bytes 0..31 (`000102...1f`) and its commitment:

```sh
dart run roulette_engine:verify \
  --server-seed 000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f \
  --commitment 630dcd2966c4336691125448bbb25b4ff412a49c732db2c8abc1b8581bd710dd \
  --client-seed "my seed 🎲" --nonce 3 --pocket 7
```

Output:

```
hash ✓
pocket 7
claimed 7 ✓
```

The first line checks SHA-256 of the revealed seed against the commitment.
The second line is the pocket recomputed from the seeds. The third line,
printed only when `--pocket` is given, compares the claimed pocket with the
recomputed one. Exit code 0 means every check passed. Exit code 1 means a
check failed, and exit code 64 means bad usage (usage goes to stderr).

## Tests

```sh
dart test -x slow   # fast suite
dart test           # includes the 1,000,000-spin uniformity check
```

Unofficial prototype, not affiliated with Offsuit. For entertainment only, no real money, no prizes.
