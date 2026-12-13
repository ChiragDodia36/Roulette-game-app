# Architecture: Offsuit Roulette prototype

How the engine and app are built, which modules exist, and what each public API looks like. The game rules and numbers live in [`SPEC.md`](SPEC.md). The reasons behind every choice live in [`DECISIONS.md`](DECISIONS.md) (D1–D12). The build order lives in [`PLAN.md`](PLAN.md).

**Contents**

1. [Overview](#1-overview)
2. [Repository layout](#2-repository-layout)
3. [Engine public API](#3-engine-public-api)
4. [Data models](#4-data-models)
5. [Round state machine](#5-round-state-machine)
6. [Persistence and crash safety](#6-persistence-and-crash-safety)
7. [Fairness scheme](#7-fairness-scheme)
8. [Layout tap resolver](#8-layout-tap-resolver)
9. [The 3D wheel and spin plan](#9-the-3d-wheel-and-spin-plan)
10. [App: state, screens and navigation](#10-app-state-screens-and-navigation)
11. [Visual system](#11-visual-system)
12. [Testing strategy](#12-testing-strategy)

---

## 1. Overview

There are two packages in one Dart pub workspace (D2).

- **`roulette_engine`** is pure Dart with no Flutter imports. It owns every rule: the wheel, bets, call bets, settlement, the fair RNG, the tap resolver, and the immutable round state machine with its JSON form. Offsuit could drop it into their Flutter codebase as-is.
- **`app`** is a thin Flutter UI. It holds one `GameState`, calls engine transitions, saves after each one and draws the result. It never computes a payout or a pocket itself.

```mermaid
flowchart LR
  subgraph app["app (Flutter)"]
    UI["table/ · wheel/ · fairness/ · info/"] --> C["state/GameController<br/>(ChangeNotifier)"]
    C --> S["state/GameStore<br/>(shared_preferences)"]
    UI --> T["theme/ tokens"]
  end
  subgraph engine["roulette_engine (pure Dart)"]
    GS["game_state<br/>+ json"] --> SET[settlement]
    GS --> TB[table_bets]
    GS --> RNG[fair_rng]
    TB --> BS[bet_spot]
    SET --> BS
    CB[call_bets] --> BS
    LR[layout_resolver] --> BS
    BS --> W[wheel]
    CB --> W
  end
  C -->|"package:roulette_engine/roulette_engine.dart"| GS
  UI --> LR
  RNG --> CR["package:crypto"]
```

**Dependency rule:** the app imports only `package:roulette_engine/roulette_engine.dart`, never `src/`. The engine imports `dart:core`, `dart:convert`, `dart:math`, `dart:typed_data` and `package:crypto`, nothing else.

## 2. Repository layout

```
offsuit-roulette/
├─ pubspec.yaml                  # workspace root: [packages/roulette_engine, app]
├─ analysis_options.yaml         # strict lints shared by both packages
├─ packages/roulette_engine/
│  ├─ lib/roulette_engine.dart   # the only public entry point (exports)
│  ├─ lib/src/
│  │  ├─ wheel.dart              # EuropeanWheel, PocketColor
│  │  ├─ bet_spot.dart           # BetKind, BetSpot, Bet
│  │  ├─ call_bets.dart          # CallBet expansions (engine only in v1)
│  │  ├─ table_bets.dart         # TableBets, TableLimits, RoundError, RoundException
│  │  ├─ settlement.dart         # settle(), Settlement, BetOutcome
│  │  ├─ fair_rng.dart           # FairRng, VerifyResult
│  │  ├─ layout_resolver.dart    # resolveTap()
│  │  ├─ game_state.dart         # GameState, Phase, records
│  │  └─ game_state_json.dart    # toJson / fromJson, schemaVersion
│  ├─ bin/verify.dart            # `dart run roulette_engine:verify ...`
│  ├─ dart_test.yaml             # declares the `slow` tag
│  └─ test/
└─ app/
   ├─ lib/main.dart              # load state, runApp
   ├─ lib/app.dart               # MaterialApp, theme, intro gate
   ├─ lib/theme/                 # tokens.dart, app_theme.dart
   ├─ lib/state/                 # game_store.dart, game_controller.dart
   ├─ lib/table/                 # table_screen, table_layout, table_geometry, chip_selector, action_bar, result_strip
   ├─ lib/wheel/                 # spin_plan.dart, wheel_painter.dart, wheel_sheet.dart
   ├─ lib/fairness/              # fairness_sheet.dart, verify_screen.dart
   ├─ lib/info/                  # intro_screen.dart, rules_sheet.dart
   └─ test/
```

## 3. Engine public API

All models are immutable (`final` fields, unmodifiable lists and maps, value equality). Chip amounts are `int`. Every public member gets a doc comment. The signatures below are the contract that the code and its tests are both written against.

### 3.1 Wheel (`wheel.dart`)

```dart
enum PocketColor { red, black, green }

abstract final class EuropeanWheel {
  /// Clockwise pocket order from zero (SPEC "The wheel").
  static const List<int> order; // 0, 32, 15, 19, 4, 21, 2, 25, 17, 34, 6, 27, 13, 36, 11, 30, 8, 23, 10, 5, 24, 16, 33, 1, 20, 14, 31, 9, 22, 18, 29, 7, 28, 12, 35, 3, 26
  static const int pocketCount = 37;
  static PocketColor colorOf(int number);
  static int indexOf(int number);              // position in [order]
  static List<int> neighbours(int number, int count); // wheel order, centred: neighbours(17, 2) == [2, 25, 17, 34, 6]
  static int? dozenOf(int number);             // 1..3, null for 0
  static int? columnOf(int number);            // 1..3, null for 0
  static bool isEven(int number);              // false for 0
  static bool isLow(int number);               // 1..18; false for 0
}
```

### 3.2 Bets (`bet_spot.dart`)

```dart
enum BetKind { straight, split, street, trio, corner, firstFour, sixLine,
               dozen, column, red, black, odd, even, low, high }

final class BetSpot {
  final BetKind kind;
  final List<int> pockets;                    // sorted ascending, unmodifiable
  String get id;                              // stable key, e.g. "split:17-20"
  int get payoutRatio;                        // 36 ~/ pockets.length - 1
  bool get isEvenMoney;                       // red/black/odd/even/low/high
  bool get isInside;                          // straight..sixLine

  factory BetSpot.straight(int n);            // 0..36
  factory BetSpot.split(int a, int b);        // adjacent on layout, incl. 0/1, 0/2, 0/3
  factory BetSpot.street(int row);            // row 0..11 -> 3r+1..3r+3
  factory BetSpot.trio012();                  // 0, 1, 2
  factory BetSpot.trio023();                  // 0, 2, 3
  factory BetSpot.corner(int topLeft);        // numbers n, n+1, n+3, n+4; n%3 != 0
  factory BetSpot.firstFour();
  factory BetSpot.sixLine(int row);           // rows row, row+1; 0..10
  factory BetSpot.dozen(int d);               // 1..3
  factory BetSpot.column(int c);              // 1..3
  factory BetSpot.even(BetKind kind);         // red, black, odd, even, low, high
  factory BetSpot.fromId(String id);          // inverse of id; throws FormatException

  /// Every legal spot: 37 straights, 60 splits, 12 streets, 2 trios,
  /// 22 corners, 1 first four, 11 six lines, 3 dozens, 3 columns, 6 even money.
  static List<BetSpot> allSpots();
}

final class Bet {                             // a stake on one spot
  final BetSpot spot;
  final int amount;                           // > 0
}
```

Invalid arguments throw `ArgumentError`. The constructors are the only way to build a spot, so an illegal bet can't exist.

### 3.3 Call bets (`call_bets.dart`, engine only in v1, D1)

```dart
enum CallBetKind { voisins, tiers, orphelins, jeuZero, neighbours }

final class CallBet {
  final CallBetKind kind;
  final int? centre;                          // neighbours only
  final int? count;                           // neighbours only, default 2

  const CallBet.voisins(); const CallBet.tiers();
  const CallBet.orphelins(); const CallBet.jeuZero();
  const CallBet.neighbours(int centre, {int count = 2});

  int get chipCount;                          // 9, 6, 5, 4, 2n+1
  List<int> get numbers;                      // covered numbers, wheel order
  /// Sub-bets exactly as SPEC "Racetrack and call bets", each chip worth [unit].
  /// Voisins: trio 0/2/3 x2, splits 4/7 12/15 18/21 19/22 32/35, corner 25/26/28/29 x2.
  List<Bet> expand(int unit);
}
```

### 3.4 Table bets (`table_bets.dart`)

```dart
enum RoundError { wrongPhase, emptyTable, insufficientBalance, spotLimit,
                  tableLimit, belowMinimum, nothingToRebet, topUpNotNeeded }

/// [limit]: the cap that was hit (spot or table limit, the balance, or the minimum chip).
/// [remaining]: how many more chips that cap allows right now (PLAN R10 messages).
final class RoundException implements Exception {
  const RoundException(this.error, {this.limit, this.remaining});
  final RoundError error; final int? limit; final int? remaining;
}

final class TableLimits {
  final int minChip;            // 10
  final int maxInsideSpot;      // 5,000
  final int maxOutsideSpot;     // 10,000
  final int maxTable;           // 50,000
  static const TableLimits standard;
}

/// Chips on the table this round. Stacks on one spot merge (SPEC edge cases).
/// Every user action is one undo step: place, placeAll (call bet, rebet), double.
final class TableBets {
  static const TableBets empty;
  Map<BetSpot, int> get stacks;               // merged amount per spot
  List<Bet> get bets;                         // stacks as Bets, stable order
  int get total;
  bool get isEmpty;
  bool get canUndo;

  /// Each throws RoundException(spotLimit | tableLimit | insufficientBalance | belowMinimum).
  TableBets place(Bet bet, {required int available, TableLimits limits = TableLimits.standard});
  TableBets placeAll(List<Bet> bets, {required int available, TableLimits limits = TableLimits.standard});
  TableBets doubled({required int available, TableLimits limits = TableLimits.standard});
  TableBets undo();                           // removes the whole last step
  TableBets clear();                          // also clears the undo history
}
```

`available` is the balance minus what is already on the table. Chips are only debited at lock (§5).

### 3.5 Settlement (`settlement.dart`)

```dart
final class BetOutcome {
  final Bet bet;
  final bool won;
  final bool partage;           // true: La Partage applied (zero, even money)
  final int returned;           // won: amount * (ratio + 1); partage: amount ~/ 2; else 0
  int get net;                  // returned - bet.amount
}

final class Settlement {
  final int pocket;
  final List<BetOutcome> outcomes;            // one per stack, same order as input
  int get totalStaked;
  int get totalReturned;
  int get net;
}

/// Pays each bet separately. On zero with [laPartage], even-money bets return
/// half their stake, rounded down (SPEC edge cases). Pure function.
Settlement settle(List<Bet> bets, int pocket, {required bool laPartage});
```

### 3.6 Fair RNG (`fair_rng.dart`, §7)

```dart
typedef SeedSource = List<int> Function();   // returns 32 fresh bytes

abstract final class FairRng {
  static SeedSource secureSource();            // Random.secure()
  static String commitment(List<int> serverSeed);           // lowercase hex SHA-256
  static int pocket({required List<int> serverSeed,
                     required String clientSeed, required int nonce});
  static VerifyResult verify({required String serverSeedHex, required String commitmentHex,
                              required String clientSeed, required int nonce,
                              required int claimedPocket});
}

final class VerifyResult {
  final bool hashMatches;
  final int recomputedPocket;
  final bool pocketMatches;
  bool get ok => hashMatches && pocketMatches;
}
```

### 3.7 Layout resolver (`layout_resolver.dart`, §8)

```dart
/// Maps a point in table units to the bet it selects, or null when the point is
/// outside the number grid and street rail. Outside bets are plain buttons in the UI.
BetSpot? resolveTap(double x, double y, {double tolX = 0.2, double tolY = 0.25});
```

### 3.8 Game state (`game_state.dart`, §5)

```dart
enum Phase { betting, locked, spinning, settled }

// RoundError and RoundException live in table_bets.dart (its first user) and are exported from the barrel.

final class GameState {
  final Phase phase;
  final int balance;                 // excludes the stake of a committed round
  final TableBets table;             // betting phase only
  final List<Bet> lastBets;          // for Rebet
  final bool laPartage;             // on by default (D16)
  final FairnessState fairness;      // hidden server seed, commitment, client seed, nonce
  final CommittedRound? committed;   // set from lock until nextRound
  final Settlement? lastSettlement;  // set by settle
  final List<int> history;           // last 20 pockets, newest first
  final List<RoundRecord> rounds;    // last 20 revealed rounds, newest first

  static const int startingBalance = 10000;
  factory GameState.initial(SeedSource seeds);

  int get available;                 // balance - table.total
  bool get canTopUp;                 // betting && balance < minChip

  // betting only
  GameState place(BetSpot spot, int amount);
  GameState placeCallBet(CallBet bet, int unit);   // v1.1 UI, engine ready now
  GameState undo();
  GameState clear();
  GameState rebet();
  GameState doubleBets();                         // `double` would shadow the type
  GameState setClientSeed(String seed);            // trimmed, 1..64 chars, no control chars (PLAN R15)
  GameState setLaPartage(bool on);
  GameState topUp();                               // balance := startingBalance

  GameState lock();                    // betting -> locked: validate, compute pocket, debit stake
  GameState beginSpin();               // locked -> spinning (not persisted)
  GameState settle(SeedSource seeds);  // locked|spinning -> settled: pay, reveal, rotate seed, nonce+1
  GameState nextRound();               // settled -> betting, lastBets := committed bets
}

final class CommittedRound {          // everything needed to settle after a restart
  final int nonce; final String clientSeed;
  final List<int> serverSeed; final String commitment;
  final List<Bet> bets; final int stake; final int pocket;
}

final class RoundRecord {            // shown and checked on the Verify screen
  final int nonce; final String clientSeed; final String serverSeedHex;
  final String commitment; final int pocket; final int staked; final int returned;
}
```

Every transition called in the wrong phase throws `RoundException(RoundError.wrongPhase)`. Every transition returns a new state and never mutates.

### 3.9 JSON (`game_state_json.dart`)

```dart
const int schemaVersion = 1;
Map<String, Object?> gameStateToJson(GameState s);
GameState gameStateFromJson(Map<String, Object?> json); // throws FormatException on bad or unknown version
```

Bets serialise as `{"spot": spot.id, "amount": n}`. Server seeds serialise as hex. `spinning` is written as `locked`.

## 4. Data models

| Model | Holds | Lives in |
|---|---|---|
| `BetSpot` | kind + covered pockets | engine |
| `Bet` | spot + amount | engine |
| `TableBets` | merged stacks + undo steps | engine |
| `FairnessState` | server seed (hidden), commitment, client seed, nonce | engine |
| `CommittedRound` | seeds, nonce, bets, stake, **pocket** | engine, persisted |
| `Settlement` / `BetOutcome` | per-bet breakdown | engine, persisted with the settled state |
| `RoundRecord` | revealed seed + result for Verify | engine, persisted (20 kept) |
| `GameState` | everything above + balance, history, phase | engine, persisted as one JSON string |

Economy (D11): start at 10,000. Chips are 10 / 50 / 100 / 500 / 1,000. The minimum chip is 10. The limit is 5,000 per inside spot, 10,000 per outside spot and 50,000 per table. When the balance falls under 10, a free top-up back to 10,000 appears.

## 5. Round state machine

```mermaid
stateDiagram-v2
  [*] --> betting: initial / topUp
  betting --> betting: place · undo · clear · rebet · double · setClientSeed · setLaPartage
  betting --> locked: lock()<br/>bets valid, stake ≤ balance<br/>pocket computed, stake debited
  locked --> spinning: beginSpin()<br/>(UI only, never persisted)
  locked --> settled: settle()<br/>(resume after restart)
  spinning --> settled: settle()<br/>pay, reveal seed, new seed, nonce+1
  settled --> betting: nextRound()
```

Rules from SPEC "Edge cases":

- `lock()` on an empty table → `emptyTable`. Stake above balance → `insufficientBalance`.
- Every betting transition in `locked`, `spinning` or `settled` → `wrongPhase`, so taps during the animation are refused.
- `double()` and `rebet()` check balance and limits first and refuse with a typed error, which the UI turns into a clear message.
- `undo()` after `double()` removes the whole doubling step.
- `settle()` is reachable only from `locked`/`spinning`, so a settled round can't be paid twice.

## 6. Persistence and crash safety

The `GameStore` saves the whole `GameState` as **one JSON string under one key** (`roulette.state.v1`) in `shared_preferences`. A single-key write is atomic on iOS (NSUserDefaults), Android and web (localStorage), so the stored state is always either the old state or the new one (D4).

```mermaid
sequenceDiagram
  actor P as Player
  participant C as GameController
  participant E as Engine (GameState)
  participant S as GameStore
  participant W as Wheel sheet
  P->>C: Spin
  C->>E: lock()
  E-->>C: locked (pocket fixed, stake debited)
  C->>S: await save(locked)
  Note over C,S: nothing animates before this save completes
  C->>E: beginSpin()
  C->>W: play SpinPlan.forPocket(pocket)
  W-->>C: animation done
  C->>E: settle(seeds)
  E-->>C: settled (paid, seed revealed, new commitment)
  C->>S: await save(settled)
  Note over C,S: killed before this save → reopen in locked → 1.5 s landing → settle the same pocket
```

On launch the controller loads the state:

- `locked` (or legacy `spinning`) → open the wheel sheet in **resume** mode: a short landing on the stored pocket, then settle and save.
- `settled` → show the result.
- Missing or unreadable data → a fresh `GameState.initial`, with the bad string copied to `roulette.state.corrupt` for debugging. Because the stake is debited inside the same write that commits the pocket, no state exists where chips are lost or paid twice.

## 7. Fairness scheme

1. **Before bets:** the betting screen shows `commitment = SHA-256(serverSeed)` (shortened, tap to see it in full). The server seed is 32 bytes from `Random.secure()`. A new one is used every round.
2. **Client seed:** editable in the betting phase only. It defaults to 8 random hex characters. **Nonce:** starts at 0 and goes up by 1 per settled round.
3. **Pocket:** `digest = HMAC-SHA256(key: serverSeed, message: utf8("$clientSeed:$nonce"))`. Walk the digest bytes in order and take the first byte `b < 222` (222 = 37 × 6); the pocket is `b % 37`. If all 32 bytes are rejected (probability ≈ 10⁻²⁸), repeat with message `"$clientSeed:$nonce:1"`, then `:2`, and so on. That gives no modulo bias.
4. **After settle:** the server seed is revealed in the `RoundRecord`. The Verify screen recomputes the hash and the pocket on device and shows ✓ or ✗ for each.
5. **Anyone can check:** `dart run roulette_engine:verify --server-seed <hex> --commitment <hex> --client-seed <s> --nonce <n>` prints the hash check and the pocket.
6. **Honesty note** (on the Fairness sheet): "On this offline prototype the device makes the server seed, so this shows how the proof works. In production the server would hold the seed."

## 8. Layout tap resolver

The number grid works in **table units**. `x` runs 0–3 across the three columns (column 0 holds 1, 4, 7 …), and `y` runs 0–12 down the twelve rows (row 0 holds 1, 2, 3). The zero band is `y ∈ [−1, 0)`. The **street rail** is `x ∈ [−0.4, 0)`, on the left edge beside the 1-column, which is the table's "outer edge". The first four corner sits where the rail meets the zero line, as on a real layout (SPEC "Inside bets").

```
            x: -0.4   0      1      2      3
               rail ┌──────────────────────┐ y = -1
                    │          0           │
       first four ● ├──────●──────●────────┤ y = 0   ● trios at x=1 (0/1/2), x=2 (0/2/3)
                    │  1   │  2   │  3     │         zero splits on the rest of y=0
    street row 0  ▐ │      ┼      ┼        │
       six line   ● ├──────●──────●────────┤ y = 1   ● corners at interior crossings
                    │  4   │  5   │  6     │         line bands = splits
                    …                      …
                    │ 34   │ 35   │ 36     │ y = 12
                    └──────────────────────┘
```

The resolution order (`tolX`, `tolY` are half-band widths in cell units, which the UI derives from points):

1. **Rail** (`x < 0`): near the line `y = 0` → first four. Near the line `y = k` for k = 1..11 → six line (rows k−1, k). Otherwise → street of row `floor(y)`.
2. **Zero line** (`|y| ≤ tolY`, `x ≥ 0`): near `x = 1` → trio 0/1/2. Near `x = 2` → trio 0/2/3. Otherwise → split 0/(column number).
3. **Zero band** (`y < −tolY`) → straight 0.
4. **Grid:** near an interior vertical line (x = 1, 2) **and** an interior horizontal line (y = 1..11) → corner. Only vertical → split across. Only horizontal → split down. Neither → straight. The outer border lines (x = 0 from inside, x = 3, y = 12) belong to the cell.

These rules produce exactly 37 straights, 60 splits, 12 streets, 2 trios, 22 corners, 1 first four and 11 six lines (tested by sweeping the plane).

**Touch UX (D5):**

- On pointer-down, the covered numbers highlight and a small label shows the bet name and payout ("Corner 17·18·20·21 · 8 to 1").
- As the finger slides, the highlight follows the resolved spot.
- On pointer-up, the chip is placed. Sliding off the table cancels.
- A long press shows a payout preview without placing (SPEC "payout on long press").

The bands are about 12 pt for vertical lines and 9 pt for horizontal lines on each side. The live highlight is what makes small targets reliable, so the effective target is the whole drag area, not the band.

## 9. The 3D wheel and spin plan

**Rendering (D6): perspective-projected 2.5D in `CustomPainter`, with no assets and nothing that only works on some platforms.**

```
           ┌─────────────── wheel sheet (slides up over the table) ────────────────┐
  layers:  1 bowl    static: dark wood-free slate ring, 8 deflector diamonds, fixed specular arc
           2 rotor   pockets drawn once into a ui.Picture, rotated by rotorAngle
           3 cone    centre turret, radial gradient, static highlight (sells the depth)
           4 ball    sphere gradient + soft contact shadow, at (ballAngle, ballRadius)
  camera:  Matrix4.identity()..setEntry(3, 2, 0.0011)..rotateX(-0.96)  (~55° tilt)
```

Layers 1–3 are painted in the wheel plane and projected through the same matrix. The ball's position is projected, but the ball itself is drawn as an unprojected circle so it stays round. Lighting stays fixed while the rotor turns, which is what makes it read as a physical 3D object. The rotor picture is cached, so a frame costs one rotate, one projection and two small paints.

**`SpinPlan` (pure Dart, `app/lib/wheel/spin_plan.dart`):**

```dart
final class SpinPlan {
  factory SpinPlan.forPocket(int pocket, {double rotorStart = 0, double ballStart = 0,
      Duration total = const Duration(seconds: 6), int ballRevolutions = 5});
  factory SpinPlan.resume(int pocket, {double rotorStart = 0});      // 1.5 s landing
  factory SpinPlan.reducedMotion(int pocket, {double rotorStart = 0}); // 1.2 s, no hops
  Duration get total;
  double rotorAngle(double t);   // t in 0..1, radians, clockwise
  double ballAngle(double t);    // radians, counter-clockwise until capture
  double ballRadius(double t);   // 1.0 = ball track, 0.72 = pocket ring
  int pocketUnderBall(double t); // for the haptic tick
}
```

- The rotor eases out (cubic) through about 1.25 turns.
- The ball runs the track counter-clockwise for at least 5 revolutions (SPEC asks for ≥ 4), decelerating. At `t ≈ 0.65` it leaves the track, takes two small decorative hops, and is **captured** at `t = 0.8`. From then on `ballAngle(t) = rotorAngle(t) + pocketAngle(pocket)`, where `pocketAngle = indexOf(pocket) · 2π / 37`.
- The free-flight segment is solved backwards from the capture angle, so the travel is continuous and the landing is exact.
- Tested: for all 37 pockets and random start angles, `ballAngle(1) − rotorAngle(1) ≡ pocketAngle(pocket) (mod 2π)` within 1e-9, `ballAngle` is continuous, and the revolution count is ≥ 4.

## 10. App: state, screens and navigation

**State (D3):** one `GameController extends ChangeNotifier`.

```dart
abstract interface class GameStore {        // prefs implementation + in-memory test fake
  Future<GameState?> load();
  Future<void> save(GameState state);
}

final class GameController extends ChangeNotifier {
  GameController(this._store, {SeedSource? seeds});
  GameState get state;  int get selectedChip;  String? get message; // last refusal, for a toast
  Future<void> init();                       // load; resume a locked round if needed
  void selectChip(int value);
  void place(BetSpot spot); void undo(); void clear(); void rebet(); void doubleBets();
  void setClientSeed(String s); void setLaPartage(bool on); void topUp();
  Future<int> spin();                        // lock + await save + beginSpin; returns pocket
  Future<void> finishSpin();                 // settle + await save
  void nextRound();
}
```

Every `RoundException` becomes a plain message (for example, "Not enough chips to double. You have 1,240 available."). The UI uses `ListenableBuilder`. There is no other state library.

**Navigation (D9):** Navigator 1.0 and modal sheets, with no router package.

```mermaid
flowchart TD
  L[Launch] -->|first run| I[Intro: what it is + disclaimer]
  L -->|seen| T
  I --> T[Table screen]
  T -->|Spin| WS[Wheel sheet<br/>non-dismissible while spinning]
  WS -->|settled| T
  T -->|shield button| F[Fairness sheet<br/>commitment · client seed · last 20 rounds]
  F --> V[Verify screen<br/>hash ✓ · pocket ✓]
  T -->|info button| R[Rules sheet<br/>payouts · La Partage toggle · history-only note · disclaimer]
  L -->|state is locked| WS
```

**Table screen (portrait, about 390 × 844 pt):**

```
┌──────────────────────────────────────────┐
│ 10,000                        ⛉    ⓘ     │  balance 34pt · fairness · rules
│ commit 3f9a…c21e                         │  caption, tap → Fairness sheet
│ ● 17  ● 4  ● 0  ● 32  ● 21 …             │  last 20 results, coloured dots
├────┬─────────────────────┬───────┬───────┤
│    │          0          │       │       │
│ ▐  ├──────┬──────┬───────┤ 1st   │ 1-18  │
│ ▐  │  1   │  2   │  3    │ 12    │ Even  │  rail = streets/six lines
│ ▐  │  4   │  5   │  6    │       │ Red   │  grid 3×12 ≈ 78×36pt cells
│ ▐  │  …   │  …   │  …    │ 2nd   │ Black │  dozens: 4 rows each
│ ▐  │  34  │  35  │  36   │ 3rd   │ 19-36 │  even money: 2 rows each
│    ├──────┼──────┼───────┤       │       │
│    │ 2:1  │ 2:1  │ 2:1   │       │       │  columns
├────┴──────┴──────┴───────┴───────┴───────┤
│   (10)  (50)  (100)  (500)  (1K)         │  chip selector, selected ring
│  Undo    Clear    Double    Rebet        │  text buttons, 44pt
│ ┌──────────────────────────────────────┐ │
│ │                 Spin                 │ │  chalk primary, 56pt, thumb zone
│ └──────────────────────────────────────┘ │
└──────────────────────────────────────────┘
```

The outside strips sit on the right, inside thumb reach. The rail sits on the left next to the 1-column, so streets, six lines and the first four sit where they do on a real table.

## 11. Visual system

**Direction: "Quiet table."** It's a calm, flat, dark slate table in the spirit of Offsuit's recolourable dark themes, with none of their assets, fonts or exact colours (D8). No felt green, no gold, no neon, no glow. The **one bold element is the 3D wheel**, and everything around it stays quiet.

**Colour tokens** (all in one `RouletteTokens extends ThemeExtension`, so recolour themes are cheap later):

| Token | Hex | Use |
|---|---|---|
| `bg` | `#0F1626` | screen |
| `surface` | `#18233A` | strips, sheets, chip tray |
| `line` | `#2A3756` | dividers, 2 pt grid gaps (decorative) |
| `text` | `#EEF2F8` | primary text |
| `text2` | `#8C9AB5` | secondary text, captions |
| `pocketRed` | `#D94F4F` | red numbers, result dots |
| `pocketBlack` | `#232A3A` | black numbers (graphite, so it stays visible on `bg`) |
| `pocketGreen` | `#2E8B6A` | zero |
| `chalk` / `ink` | `#EEF2F8` / `#0F1626` | Spin button / its label |
| `chip10…1K` | `#5B7DB1` `#3A9C8F` `#E9E4D8` `#8E5BA8` `#D8A24A` | chip faces |
| `highlight` | `text` at 18% | covered-number preview |

**Contrast** (WCAG, computed): text/bg 16.1, text2/bg 6.4, text2/surface 5.5, text/pocketRed 3.6 and text/pocketGreen 3.7 (grid numbers are 20 pt semibold, so they're large text and need 3:1), ink/chalk 16.1. Chip labels: text on chip10 3.7, ink on chip50 5.4 (white fails at 2.95, so chip 50 uses ink), ink on chip100 14.2, text on chip500 4.4, ink on chip1K 7.9. Colour never carries meaning alone: every pocket has a number and a Semantics label ("17, black").

**Type:** the system font (SF Pro on iOS, Roboto on Android and web) with `FontFeature.tabularFigures()` on every number. There's no font dependency.

| Role | Size / weight |
|---|---|
| Balance | 34 semibold |
| Sheet title | 22 semibold |
| Grid number | 20 semibold |
| Body, buttons | 17 regular / semibold |
| Caption, commitment | 13 regular |
| Minimum anywhere | 11 |

Text scales with the system setting up to 1.3× on the table (the grid is size-constrained). Sheets scale fully.

**Spacing and shape:** a 4 pt grid (4 / 8 / 12 / 16 / 24 / 32). Radii follow hierarchy: cells 6, buttons 14, sheets 20, chips round. No shadows on the table and no gradients outside the wheel.

**Motion:**

- UI springs are critically damped (Apple's damping 1.0, response 0.35 s).
- The sheet slides in and dismisses along the same path.
- Placing a chip is an instant scale from 0.9 to 1 with no bounce.
- A win gets one moment: the winning number pulses once and the net counts up over 600 ms.
- With `MediaQuery.disableAnimations` on, the reduced-motion spin plan is used and the count-up is skipped.

**Haptics** (`HapticFeedback`, no package): a selection click on each chip placed, a light tick when the ball passes a pocket (at most one per 60 ms), a medium impact on landing, and none on refusals (the refusal message is enough).

**Copy:** sentence case, plain verbs, and the same name through each flow ("Spin" → "Spinning…" → result). The disclaimer, word for word on the intro and rules: "Unofficial prototype, not affiliated with Offsuit. For entertainment only, no real money, no prizes."

## 12. Testing strategy

| Layer | What | How |
|---|---|---|
| Engine unit | Wheel order, colours (odd/red rule), neighbours, dozen/column | `package:test`, written from SPEC independently of the code |
| Engine unit | Every spot: coverage, counts (37/60/12/2/22/1/11), payout ratio | `allSpots()` + constructor checks |
| Engine exact EV | For every spot, Σ over 37 pockets of return per unit stake = 36, so edge = 1/37 exactly (2.70%). Even money with La Partage: 36.5/37 → edge 1.35% | integer arithmetic only, no doubles |
| Engine unit | Call bet expansions match the SPEC placements, Voisins/Tiers/Orphelins partition the wheel, uneven returns | expansion tables |
| Engine unit | Settlement, La Partage odd stakes rounded down | table-driven |
| Engine unit | TableBets merging, limits, undo after double, rebet/double refusals | table-driven |
| Engine unit | Resolver: a plane sweep yields exactly the legal spot set; targeted points per rule | grid sweep |
| Engine unit | Fair RNG: deterministic, commitment matches, verify detects tampering, fixed vectors | fixed seeds |
| Engine slow | 1,000,000 spins, chi-square uniform at 36 df (p > 0.001) | `@Tags(['slow'])`, skipped by `dart test -x slow` |
| Engine state | Every edge case in SPEC; kill/reopen = JSON round-trip at every phase, settled once | simulated restarts |
| App unit | `GameController` with an in-memory store: save happens before `spin()` returns; resume settles once | `flutter test` |
| App unit | `SpinPlan` lands on all 37 pockets, continuous, ≥ 4 revolutions | pure Dart |
| App widget | Table tap → highlight → place; taps ignored while spinning; refusal messages | `WidgetTester` |
| App widget | Kill mid-spin: pump, lock, dispose the tree before settle, rebuild with the same store, then exactly one settlement | `WidgetTester` |
| Manual | iPhone 16 Pro simulator (+ Chrome) screenshots after each UI task; no Android emulator (D13) | PLAN.md |

There are no golden tests (fonts differ across machines). The definition-of-done checklist in SPEC maps to: EV suite (E10), chi-square (E10), call bets (E4t), kill/reopen (E8t, A8), three platforms (A6, A7 checks), disclaimer (A10).
