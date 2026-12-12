# Plan: Offsuit Roulette prototype

The build order, split into small tasks of 1 to 3 files each. Each task names what it depends on, what it can run in parallel with, and its acceptance criteria. The architecture lives in [`ARCHITECTURE.md`](ARCHITECTURE.md), the decisions in [`DECISIONS.md`](DECISIONS.md) and the rules in [`SPEC.md`](SPEC.md).

**Legend**
- **∥** = can run at the same time as the named task. Two tasks never touch the same files at once.
- **E1t, A2t…** = the tests for that task, written from SPEC independently of the code.
- **Every task's definition of done:** `dart format .` clean, `dart analyze` with zero warnings, tests green, review against SPEC and the edge cases with every finding triaged, one commit (author: Chirag only), ticked here, pushed.

**Contents:** [Phase 0: Setup](#phase-0-setup) · [Phase 1: Engine](#phase-1-engine) · [Checkpoint 2](#checkpoint-2) · [Phase 2: App](#phase-2-app) · [Checkpoint 3](#checkpoint-3) · [Phase 3: Wheel, fairness, polish](#phase-3-wheel-fairness-and-polish) · [Checkpoint 4](#checkpoint-4) · [Coverage map](#coverage-map) · [Real-world edge cases](#real-world-edge-cases)

## Build graph

```mermaid
flowchart LR
  S1 --> E1 & E2
  E3 --> E4 & E5 & E6 & E7
  E2 & E5 & E6 --> E8
  E1 --> E3
  E4 & E7 & E8 --> E9 --> E10 --> CP2((CP2))
  CP2 --> A1 & A2 & A3
  A1 & A2 --> A4 --> A5 --> A6 --> CP3((CP3))
  CP3 --> A7
  A3 --> A7 --> A8
  CP3 --> A9 & A10
  A8 & A9 & A10 --> A11 --> A12 --> CP4((CP4))
```

---

## Phase 0: Setup

- [x] **S0. Git and docs**. Git initialised, docs committed.
- [x] **S1. Workspace scaffold**. Generated files are an allowed exception to the 3-file limit.
  - Files: root `pubspec.yaml` (workspace), root `analysis_options.yaml`, `packages/roulette_engine/` via `dart create -t package` (then trim the sample code), `packages/roulette_engine/dart_test.yaml`, `app/` via `flutter create --platforms ios,android,web --org dev.chiragdodia --project-name roulette_app app`.
  - Accept:
    - `dart pub get` at the root resolves both packages with one lockfile.
    - `analysis_options.yaml` includes `package:lints/recommended.yaml` with `strict-casts`, `strict-inference` and `strict-raw-types`, and the app's file extends `flutter_lints`.
    - `dart_test.yaml` declares the `slow` tag.
    - The engine has `crypto` as its only dependency, and the app depends on `roulette_engine` (workspace) and `shared_preferences`.
    - `dart analyze` is clean, and `flutter run -d chrome` shows the template.
    - The app's display name is "Roulette (prototype)". Nowhere uses the name "Offsuit".

## Phase 1: Engine

All under `packages/roulette_engine/`. Signatures: ARCHITECTURE §3. Code and tests are written against the **same signatures**, independently.

- [x] **E1. Wheel** ∥ **E1t** ∥ E2
  - Files: `lib/src/wheel.dart` · test: `test/wheel_test.dart`
  - SPEC: "The wheel", "Table layout".
  - Accept: order matches SPEC exactly; 18 red / 18 black / 1 green; the odd/red check rule holds for all 36; `neighbours(17, 2) == [2, 25, 17, 34, 6]` and it wraps around 0; dozen/column/parity/low-high return null or false for 0; red and black alternate all the way round the wheel.
- [x] **E2. Fair RNG** ∥ **E2t** ∥ E1
  - Files: `lib/src/fair_rng.dart` · test: `test/fair_rng_test.dart`
  - SPEC: "Fairness scheme". ARCHITECTURE §7.
  - Accept: same inputs give the same pocket; `commitment` is lowercase hex SHA-256; the pocket uses the first byte < 222 mod 37, with the `:1`, `:2` counter fallback (tested with a stubbed digest path or a found vector); `verify` flags a changed seed, a wrong commitment or a wrong pocket; `secureSource` returns 32 bytes; 3 fixed test vectors computed independently in the test (with `package:crypto`) and pinned.
- [x] **E3. Bet spots** ∥ **E3t**. Depends on E1.
  - Files: `lib/src/bet_spot.dart` · test: `test/bet_spot_test.dart`
  - SPEC: "Inside bets", "Outside bets".
  - Accept: `allSpots()` has 37 straights, 60 splits, 12 streets, 2 trios, 22 corners, 1 first four, 11 six lines, 3 dozens, 3 columns and 6 even-money spots; `payoutRatio` is 35/17/11/11/8/8/5/2/2/1; invalid constructors throw `ArgumentError` (split 3/4, corner from 3, street row 12…); `fromId(spot.id) == spot` for every spot; value equality.
- [x] **E4. Call bets** ∥ **E4t** ∥ E5, E6, E7. Depends on E3.
  - Files: `lib/src/call_bets.dart` · test: `test/call_bets_test.dart`
  - SPEC: "Racetrack and call bets" (D1: engine only).
  - Accept: each expansion matches the placements table chip for chip; chip counts 9/6/5/4/2n+1; Voisins, Tiers and Orphelins partition all 37 numbers with no overlap; Jeu Zero ⊂ Voisins; uneven returns (Voisins pays more on 25/26/28/29; Orphelins pays more on 17); "17 and 2 neighbours" = 2, 25, 17, 34, 6; cost = chips × unit.
- [x] **E5. Settlement** ∥ **E5t** ∥ E4, E6, E7. Depends on E3.
  - Files: `lib/src/settlement.dart` · test: `test/settlement_test.dart`
  - SPEC: "How a round works" step 5, "Special rules".
  - Accept: a win returns stake × (ratio + 1) (35 to 1 on 10 → 360); losses return 0; on 0 with La Partage, even money returns `amount ~/ 2` (15 → 7) and is flagged `partage`; dozens, columns and inside bets are unaffected by La Partage; per-bet outcomes are in input order; the totals add up.
- [ ] **E6. Table bets** ∥ **E6t** ∥ E4, E5, E7. Depends on E3.
  - Files: `lib/src/table_bets.dart` · test: `test/table_bets_test.dart`
  - SPEC: "Edge cases". D11 limits.
  - Accept: stacks on one spot merge; spot, table, balance and minimum limits raise the right `RoundError`; `doubled` is one undo step and is refused (state unchanged) if it can't be covered; `placeAll` is one step; `undo` on empty is a no-op; `clear` resets the undo history; immutable (the old instance is unchanged).
- [ ] **E7. Layout resolver** ∥ **E7t** ∥ E4, E5, E6. Depends on E3.
  - Files: `lib/src/layout_resolver.dart` · test: `test/layout_resolver_test.dart`
  - ARCHITECTURE §8.
  - Accept: a sweep over the plane at 0.01 steps yields exactly the inside spot set (37/60/12/2/22/1/11) and nothing else; targeted points: (1.5, 0.5) → straight 2, (1.0, 0.5) → split 1/2, (1.0, 1.0) → corner 1/2/4/5, (−0.2, 0.5) → street 1–3, (−0.2, 1.0) → six line 1–6, (−0.2, 0.0) → first four, (1.0, 0.0) → trio 0/1/2, (2.0, 0.0) → trio 0/2/3, (0.5, 0.0) → split 0/1, (1.5, −0.5) → 0; points outside return null.
- [ ] **E8. Game state + JSON** ∥ **E8t**. Depends on E2, E5, E6.
  - Files: `lib/src/game_state.dart`, `lib/src/game_state_json.dart` · tests: `test/game_state_test.dart`, `test/restart_test.dart`
  - SPEC: "How a round works", "Edge cases", "Fairness scheme". ARCHITECTURE §5–6.
  - Accept:
    - Every transition is legal only in its phase (`wrongPhase` otherwise).
    - An empty lock is refused, the stake must be ≤ balance, and lock debits the stake.
    - The pocket equals `FairRng.pocket` for the committed seeds.
    - Settle credits the returns, reveals the seed in `RoundRecord`, rotates the seed, does nonce+1, and caps history and rounds at 20.
    - Rebet and double are refused with a typed error when they can't be covered; undo after double restores the pre-double table.
    - `topUp` works only when the balance is < 10.
    - JSON round-trips equal for every phase, and `spinning` is saved as `locked`.
    - **Restart test:** serialise at every point of a round, restore, finish the round, and the balance changes exactly once with the same pocket.
- [ ] **E9. Public API, verify CLI, engine README**. Depends on E4, E7, E8.
  - Files: `lib/roulette_engine.dart`, `bin/verify.dart`, `README.md` (engine)
  - Accept: the barrel exports only the ARCHITECTURE §3 API (no `src/` leaks); `dart run roulette_engine:verify --server-seed … --commitment … --client-seed … --nonce …` prints `hash ✓/✗` and `pocket N`, exits 1 on a mismatch and prints usage on bad arguments; the README shows install, the API overview and how to verify.
- [ ] **E10. Edge and fairness suite**. Depends on E9.
  - Files: `test/house_edge_test.dart`, `test/uniformity_test.dart`
  - SPEC: "House edge math", "Definition of done".
  - Accept: for every spot in `allSpots()`, the sum of returns over all 37 pockets for a 1-chip stake == 36 (exact integers, so edge = 1/37); even money with La Partage returns 36.5 per 37 (checked with a stake of 2: Σ = 73, so the edge is 1/74 = 1.35%); call bets have the same 36/37 ratio; a 1,000,000-spin chi-square over sequential nonces is < 67.99 (36 df, p = 0.001), tagged `slow`; `dart test -x slow` runs in under 10 s.

### Checkpoint 2
Stop and show Chirag the engine test summary (counts, slow suite result), the API barrel and a `verify` CLI run. Wait for go.

## Phase 2: App

All under `app/`. ARCHITECTURE §10–11.

- [ ] **A1. Theme tokens** ∥ A2, A3
  - Files: `lib/theme/tokens.dart`, `lib/theme/app_theme.dart`
  - Accept: `RouletteTokens extends ThemeExtension` with exactly the §11 colours, spacing, radii and type scale; `appTheme()` is dark, uses the system font and tabular figures on number styles; nothing outside these files hard-codes a colour (enforced at review).
- [ ] **A2. Store + controller** ∥ **A2t** ∥ A1, A3
  - Files: `lib/state/game_store.dart`, `lib/state/game_controller.dart` · test: `test/game_controller_test.dart`
  - D3, D4.
  - Accept:
    - `PrefsGameStore` keeps the state in one key, `roulette.state.v1`, and copies a corrupt value to `roulette.state.corrupt`.
    - `spin()` doesn't return until `save(locked)` has completed (tested with a store whose save is gated).
    - `finishSpin()` saves the settled state.
    - `init()` with a stored locked state exposes `needsResume`.
    - Every `RoundError` maps to a plain message that includes the amounts.
    - No widget imports.
- [ ] **A3. Spin plan** ∥ **A3t** ∥ A1, A2
  - Files: `lib/wheel/spin_plan.dart` · test: `test/spin_plan_test.dart`
  - D6, ARCHITECTURE §9.
  - Accept: for all 37 pockets × 20 random starts, `ballAngle(1) − rotorAngle(1) ≡ pocketAngle (mod 2π)` within 1e-9; the ball path is continuous (no step > 0.2 rad per 1/240 s); ≥ 4 ball revolutions before capture; `resume` and `reducedMotion` land the same way; pure Dart, no Flutter imports.
- [ ] **A4. Table grid + touch**. Depends on A1, A2.
  - Files: `lib/table/table_geometry.dart`, `lib/table/table_layout.dart` · test: `test/table_layout_test.dart`
  - D5, ARCHITECTURE §8 and the §10 wireframe.
  - Accept:
    - The geometry maps widget points ↔ table units and the outside-strip rects.
    - Pointer-down highlights the resolved spot's numbers and shows the bet name and payout; the highlight follows a drag; pointer-up places the bet; sliding off cancels.
    - Chip stacks render per spot with the amount.
    - Taps do nothing when the phase isn't betting.
    - Widget test: a tap at the centre of 17 places straight 17, and a drag from 17 to the 17/20 line places split 17/20.
- [ ] **A5. Chips + actions**. Depends on A4.
  - Files: `lib/table/chip_selector.dart`, `lib/table/action_bar.dart`
  - Accept: 5 chips, 44 pt minimum, a selected ring, labels with contrast per §11 (chip 50 uses ink); Undo, Clear, Double and Rebet are disabled when not possible and show the controller's message when refused; the Spin button is chalk, 56 pt, and disabled on an empty table.
- [ ] **A6. Table screen**. Depends on A5.
  - Files: `lib/table/table_screen.dart`, `lib/table/result_strip.dart`, `lib/main.dart`
  - Accept:
    - Matches the §10 wireframe in portrait on the iPhone 16 Pro simulator and a 375 pt-wide Chrome window, with no overflow at 1.3× text.
    - The header has the balance, the commitment caption and the fairness and rules buttons (stubbed).
    - The result strip shows the last 20 results as coloured dots.
    - The "Get 10,000 free chips" banner appears when `canTopUp`.
    - Spin without the wheel (temporary): lock → a result card with the per-bet breakdown → next round.
    - Runs on the iPhone 16 Pro simulator and Chrome.

### Checkpoint 3
Send Chirag iPhone 16 Pro simulator screenshots (plus one from Chrome) of the playable table (bets placed, result card). Wait for go.

## Phase 3: Wheel, fairness and polish

- [ ] **A7. 3D wheel**. Depends on A3, CP3.
  - Files: `lib/wheel/wheel_painter.dart`, `lib/wheel/wheel_sheet.dart`
  - D6, ARCHITECTURE §9.
  - Accept: the layered painter (bowl, cached rotor `ui.Picture`, cone, ball with shadow) under a perspective tilt; pocket numbers readable on the near side; the sheet is non-dismissible while spinning, plays the `SpinPlan`, calls `finishSpin`, then shows the result; 60 fps in profile mode on the iPhone 16 Pro simulator and Chrome (DevTools frame chart screenshot); reviewed visually against Apple's HIG before commit.
- [ ] **A8. Resume after kill** ∥ **A8t**. Depends on A7.
  - Files: `lib/main.dart` (resume hook), `lib/wheel/wheel_sheet.dart` (resume mode) · test: `test/restart_widget_test.dart`
  - SPEC: "App killed mid-spin".
  - Accept: launching with a stored locked state opens the wheel sheet in resume mode and settles once; widget test: lock, dispose the tree, rebuild with the same store, and there's exactly one settlement with the same pocket and the balance correct; manual: kill the app on the iPhone 16 Pro simulator mid-spin and reopen (recorded for the demo).
- [ ] **A9. Fairness + verify** ∥ A10. Depends on CP3.
  - Files: `lib/fairness/fairness_sheet.dart`, `lib/fairness/verify_screen.dart`
  - SPEC: "Fairness scheme". D7.
  - Accept: shows the current commitment (full, copyable), the client seed editor (betting only, 1–64 printable characters), the nonce and the honesty note word for word; the last 20 rounds list; Verify recomputes on device with `FairRng.verify` and shows hash ✓ and pocket ✓; a "Copy as CLI command" button.
- [ ] **A10. Intro + rules** ∥ A9. Depends on CP3.
  - Files: `lib/info/intro_screen.dart`, `lib/info/rules_sheet.dart`, `lib/app.dart`
  - Accept: the intro shows once (flag in prefs) with the disclaimer word for word; the rules sheet has the payout table from `BetSpot` (not hard-coded numbers), the La Partage toggle (betting only), the "history only, every spin is independent" note and the disclaimer; `app.dart` holds the `MaterialApp` and the intro gate.
- [ ] **A11. Feel and access**. Depends on A8, A9, A10.
  - Files: `lib/table/table_layout.dart`, `lib/wheel/wheel_sheet.dart`, `lib/table/table_screen.dart`
  - ARCHITECTURE §11 motion and haptics.
  - Accept: haptics as specified (rate-limited tick); reduced motion uses `SpinPlan.reducedMotion` and skips the count-up; Semantics labels on every cell ("17, black, 100 on it"), spot and button; long press shows the payout preview without placing; the win count-up and single pulse.
- [ ] **A12. README**
  - Files: `README.md`
  - Accept: what it is, the disclaimer, how to run on each platform, how the fairness proof works and how to verify with the CLI, an engine API overview, the architecture diagram, and how to run the tests (`-x slow`).

### Checkpoint 4
Confirm with Chirag what goes in the 30–60 s video and the email. Then record: place bets, spin, settle, verify, kill and reopen mid-spin. Commits stay solely Chirag's (D12).

---

## Coverage map

Every SPEC edge case and definition-of-done item maps to a task.

| SPEC item | Task(s) |
|---|---|
| Spin with no bets blocked; stake vs balance | E8, A5 |
| No bets after lock, taps during animation | E8, A4 |
| Double/Rebet refused with a clear message | E6, E8, A2, A5 |
| Undo after Double removes the whole step | E6 |
| La Partage odd stakes rounded down and shown | E5, A6 |
| Kill mid-spin settles once | E8, A2, A8 |
| Stacks merge; per-spot and per-table limits | E6 |
| Taps near lines: ≥ 44 pt intent, highlight before confirming | E7, A4 |
| Out of chips: free top-up, no purchase | E8, A6 |
| DoD: every bet's payout, coverage and exact 2.70% edge | E3, E10 |
| DoD: 1M-spin chi-square | E10 |
| DoD: call bet expansions | E4 |
| DoD: iOS, Android, web | A6, A7, CP3 (iPhone 16 Pro + Chrome run; Android compiles only, D13) |
| DoD: labelled unofficial prototype | A10, A12 |
| Rules sheet, last 20 numbers, payout on long press | A10, A6, A11 |
| Commit before spin, reveal after, verify screen, honesty note | E2, E8, A9 |

## Real-world edge cases

What happens to a real player on a real phone, beyond the SPEC list. Each row is built and checked in its task, and the reviewer ticks the row off when that task lands. D15 has the reasoning for the two design changes.

| # | Scenario | Expected behaviour | Task(s) |
|---|---|---|---|
| R1 | A call or notification arrives, or the app goes to the background, mid-spin | The animation is time-based. On return it jumps to the landing (or the result) on the committed pocket and settles once | A7, A8 |
| R2 | The OS kills the app while chips are on the table (not locked yet) | The table is restored on reopen, with undo history cleared. No chips are debited, since debit happens only at lock (D15) | A2 |
| R3 | Saving the locked round fails (disk full, storage error) | No spin starts. The round goes back to betting with the stake refunded in memory, and a plain message says the round couldn't be saved | A2 |
| R4 | Data from an older version, or unreadable data | Corrupt data is kept as now. Unknown future versions are not overwritten blindly: the app starts fresh and keeps the old value under `.corrupt` | A2 |
| R5 | Web: the page is refreshed mid-spin | Same as R1/kill: reopen in resume mode and settle once | A8 |
| R6 | Web: the game is open in two tabs | Each save carries a revision number. A tab with a stale revision refuses to lock and asks for a reload, so one tab can't overwrite another's balance (D15) | A2 |
| R7 | Double-tapping Spin, or tapping during the sheet transition | Exactly one lock. The button disables on the first tap | A5 |
| R8 | Two fingers on the table at once | Only the first pointer previews and places. The second is ignored | A4 |
| R9 | The selected chip costs more than the remaining balance | Unaffordable chips are dimmed. The selection drops to the largest affordable chip, and a refused tap says "You have N available" | A5 |
| R10 | Hitting a spot or table limit | The message names the limit and what's left ("Max 5,000 on a number. 1,000 more allowed.") | A2, A5 |
| R11 | Small or large phones, notch and Dynamic Island, landscape | Portrait-locked on phones. Layout holds from a 375 × 667 pt iPhone SE to Pro Max with safe areas respected, and no overflow | A6 |
| R12 | Accessibility text sizes up to 3× | Numbers inside the grid are clamped so cells don't break. Everything else scales. Nothing is cut off | A6, A11 |
| R13 | VoiceOver / TalkBack | Every cell, spot and chip has a label and an "add chip" action, so bets can be placed without seeing the grid | A11 |
| R14 | Colour-blind players | Red and black pockets differ in lightness, not just hue (checked in greyscale), and the result is always spoken and written as "17 black" | A1, A6 |
| R15 | Client seed with emoji, spaces or a huge paste | Accepted if 1–64 printable characters after trimming. UTF-8 bytes match the CLI. "Copy as CLI command" shell-quotes the seed | A9 |
| R16 | Balance grows very large | Grouped digits ("12,480,000"), with no overflow in the header at 1.3× text | A6 |
| R17 | Low Power Mode or dropped frames | The spin runs on elapsed time, not a frame count, so it still lands on time and on the right pocket | A3, A7 |
| R18 | Airplane mode / no network | Everything works offline. There are no network calls | A6 (checked on simulator) |
| R19 | Silent mode or haptics turned off | No sound in v1. Haptics follow the system setting | A11 |
| R20 | Rebet after a restart | The last round's bets survive restarts and still go through balance and limit checks | E8, A2 |
