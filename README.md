# Roulette (prototype)

A European single-zero roulette game in Flutter. The game rules live in a pure Dart engine with no Flutter imports. Spins are provably fair: you can check each pocket against a published commitment. A round survives an app restart, and the only money is free play chips.

> Unofficial prototype, not affiliated with Offsuit. For entertainment only, no real money, no prizes.

## What's in it

- Every inside and outside bet, paid at the SPEC ratios: straight (35 to 1), split (17 to 1), street (11 to 1), corner (8 to 1), six line (5 to 1), dozen and column (2 to 1), and red/black, odd/even and low/high (1 to 1). Trio and first four are included as well.
- La Partage on even-money bets, on by default. Zero halves those bets instead of losing them. Turn it off in the rules.
- Undo, Clear, Double and Rebet for the betting table.
- A 3D wheel that shows the spin and lands on the committed pocket.
- A fairness sheet with the commitment, the client seed, the nonce and the last 20 rounds. Each round has an on-device verifier.
- Out of chips? Take a free top-up. There are no purchases and no ads.

## Run it

You need Flutter stable with Dart 3.12 or newer.

```sh
dart pub get                         # from the repo root (pub workspace)
cd app
flutter run -d "iPhone 16 Pro"       # iOS simulator
flutter run -d chrome                # web
flutter run                          # Android device (builds, not regularly tested)
```

## Tests

```sh
cd packages/roulette_engine
dart test -x slow                    # fast engine suite
dart test                            # adds the 1,000,000-spin uniformity check

cd ../../app
flutter test

cd ..
dart analyze                         # from the root
```

## How the fairness proof works

1. Before you bet, the app shows SHA-256 of a secret server seed. That is the commitment.
2. The pocket is computed as `HMAC-SHA256(key = server seed, message = "clientSeed:nonce")`. Take the first digest byte below 222 and reduce it mod 37. If all 32 bytes are rejected, retry with `:1`, then `:2`, and so on. Every pocket is equally likely.
3. After the round, the server seed is revealed and a new one is committed.
4. The Verify screen recomputes both checks on the device: the seed matches the commitment, and the pocket matches the seed.
5. The same check runs from the command line:

```sh
dart run roulette_engine:verify \
  --server-seed 000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f \
  --commitment 630dcd2966c4336691125448bbb25b4ff412a49c732db2c8abc1b8581bd710dd \
  --client-seed "my seed 🎲" --nonce 3 --pocket 7
```

```
hash ✓
pocket 7
claimed 7 ✓
```

On this offline prototype the device makes the server seed, so this shows how the proof works. In production the server would hold the seed.

## Restart safety

A round is locked before the wheel moves. The pocket is fixed and the stake is taken, and both are saved in one write. If the app is killed mid-spin, it reopens into a short landing on the same pocket and pays once. The betting table is saved too, so a half-built layout survives a restart. A tab that saw an older save is refused when it tries to save, so a second open tab can't overwrite the first tab's balance. Two tabs saving in the same few milliseconds could still race, since browser storage has no compare-and-set.

## Architecture

```mermaid
flowchart TB
  subgraph app["app (Flutter UI)"]
    UI["table · wheel · fairness · info"]
  end
  UI --> C["GameController (ChangeNotifier)"]
  C --> ST["GameStore (shared_preferences, one key)"]
  subgraph engine["roulette_engine (pure Dart)"]
    W["Wheel"]
    B["Bets"]
    S["Settlement"]
    R["Fair RNG"]
    G["Game state"]
  end
  C --> G
  G --> W
  G --> B
  G --> S
  G --> R
```

```
packages/roulette_engine/   pure Dart engine: wheel, bets, settlement, fair RNG, round state, CLI
app/lib/state/              GameController and GameStore
app/lib/table/              betting layout, chip selector, action bar
app/lib/wheel/              3D wheel painter and spin plan
app/lib/fairness/           fairness sheet and verify screen
app/lib/info/               intro and rules
app/lib/theme/              colour and type tokens
docs/                       SPEC, ARCHITECTURE, DECISIONS, PLAN
```

Docs: [SPEC](docs/SPEC.md) (rules, math, prototype scope), [ARCHITECTURE](docs/ARCHITECTURE.md), [DECISIONS](docs/DECISIONS.md), [PLAN](docs/PLAN.md).

## Engine API

The engine exposes the wheel, bets, settlement, the fair RNG and the round state machine through one import, `package:roulette_engine/roulette_engine.dart`. The full API, the JSON save format and the verify CLI are in [`packages/roulette_engine/README.md`](packages/roulette_engine/README.md).

## License

All rights reserved. Shared for review.
