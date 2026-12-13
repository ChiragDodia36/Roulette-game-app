# Decisions: Offsuit Roulette prototype

One entry per decision: the context, the options considered, the choice and why. New decisions, code review "won't fix" triage and dependency justifications are added at the end. Architecture details live in [`ARCHITECTURE.md`](ARCHITECTURE.md), and the tasks in [`PLAN.md`](PLAN.md).

| ID | Decision | Choice | Date |
|---|---|---|---|
| [D1](#d1-racetrack-call-bets-scope) | Racetrack call bets scope | Engine in v1, UI in v1.1 | 2026-12-12 |
| [D2](#d2-repository-and-package-structure) | Repository and package structure | Dart pub workspace | 2026-12-12 |
| [D3](#d3-state-management) | State management | Built-in `ChangeNotifier` | 2026-12-12 |
| [D4](#d4-round-state-machine-and-crash-safe-persistence) | Round state machine and crash-safe persistence | Debit at lock, one-key atomic JSON in `shared_preferences` | 2026-12-12 |
| [D5](#d5-layout-tap-resolver) | Layout tap resolver | Engine geometry + press-drag preview | 2026-12-12 |
| [D6](#d6-3d-wheel-spin-animation) | 3D wheel spin animation | Perspective-projected 2.5D painter + `SpinPlan` | 2026-12-12 |
| [D7](#d7-fairness-verification) | Fairness verification | On-device Verify + CLI | 2026-12-12 |
| [D8](#d8-visual-direction) | Visual direction | "Quiet table": dark slate, system font, wheel as the one bold element | 2026-12-12 |
| [D9](#d9-navigation) | Navigation | Navigator 1.0 + modal sheets | 2026-12-12 |
| [D10](#d10-dependencies) | Dependencies | `crypto`, `shared_preferences` only | 2026-12-12 |
| [D11](#d11-economy-and-limits) | Economy and limits | 10,000 start, chips 10–1K | 2026-12-12 |
| [D12](#d12-build-loop-and-attribution) | Build loop and attribution | Small reviewed tasks, one commit each; commits solely Chirag's | 2026-12-12 |
| [D13](#d13-device-checks) | Device checks | iPhone 16 Pro simulator + Chrome; no Android emulator | 2026-12-12 |
| [D14](#d14-review-wont-fix-log) | Review won't-fix log | One line per skipped finding | 2026-12-12 |
| [D15](#d15-real-world-robustness) | Real-world robustness | Persist the betting table; revision guard for web tabs | 2026-12-12 |
| [D16](#d16-la-partage-default) | La Partage default | On | 2026-12-12 |

---

## D1. Racetrack call bets scope

**Context.** SPEC puts call bets (Voisins, Tiers, Orphelins, Jeu Zero, neighbours) in v1.1. The project brief asked Chirag to decide at the start.
**Options.** (a) Everything in v1.1, as SPEC says. (b) Engine and tests in v1, racetrack UI in v1.1. (c) Engine and UI in v1.
**Choice.** **(b)**, decided by Chirag.
**Why.** The expansion is pure data and exact tests (common source errors: Orphelins is 8 numbers, and the Voisins corner is 25/26/28/29), so it shows rigour for little cost. Leaving the racetrack UI out keeps the demo table small and polished. `GameState.placeCallBet` exists, so the v1.1 UI is a widget task only.

## D2. Repository and package structure

**Context.** The engine must be a pure Dart package Offsuit could drop into their codebase. The app depends on it.
**Options.** (a) A Dart pub workspace: a root `pubspec.yaml` with `workspace: [packages/roulette_engine, app]`, one lockfile, one `dart analyze`. (b) Two independent packages linked by a path dependency. (c) Melos.
**Choice.** **(a)**.
**Why.** Native since Dart 3.6 (we're on 3.12), with no extra tooling. It still behaves as a path package to anyone copying `packages/roulette_engine/` out. Melos adds a tool for something the SDK now does.

## D3. State management

**Context.** The project brief asks for one approach, used consistently. All the game logic lives in an immutable engine state machine.
**Options.** (a) Built-in `ChangeNotifier` + `ListenableBuilder`. (b) Riverpod. (c) Bloc/Cubit.
**Choice.** **(a)**: one `GameController` holds the `GameState`.
**Why.** The controller only forwards calls to pure engine transitions and saves the result, so a state library would add a dependency and boilerplate with nothing to manage. It also avoids clashing with whatever Offsuit uses: the engine plugs into Riverpod or Bloc just as easily.

## D4. Round state machine and crash-safe persistence

**Context.** Players complain about lost state on restart. SPEC: the result is fixed at lock; a kill and reopen must settle exactly once, never re-roll, never pay twice. It must work on iOS, Android and web.
**Options (storage).** (a) `shared_preferences`, with the whole state as one versioned JSON string under one key. (b) A JSON file via `path_provider` with temp-write + rename. (c) Hive or SQLite.
**Choice.** **(a)**, with this protocol:
- `lock()` computes the pocket and **debits the stake in the same new state**. The controller awaits `save()` before any animation starts.
- `settle()` pays, reveals the seed, rotates the seed and increments the nonce in one new state, saved in one write.
- Only `betting`, `locked` and `settled` are persisted. `spinning` is UI-only and restores as `locked`.
**Why.** A single-key write is atomic on all three platforms, so the stored state is always the before or the after, never a half-written mix. Debiting at lock means that no stored state has chips both on the table and in the balance. A `locked` state on reopen replays a short landing and settles the stored pocket. A `settled` state can't be settled again. (b) has no web support. (c) is heavy for one small document.

## D5. Layout tap resolver

**Context.** SPEC: taps near lines must pick the intended bet, hit areas ≥ 44 pt, highlight before confirming. In portrait, cells are only about 78 × 36 pt, so line bands are thinner than 44 pt.
**Options.** (a) A geometric classifier in the engine (point in table units → `BetSpot`). (b) Invisible overlay hit widgets per spot. (c) A mode toggle (split mode, corner mode…).
**Choice.** **(a) plus a press-drag preview**: highlight on touch-down, follow the finger, place on touch-up, cancel by sliding off. A long press shows the payout preview.
**Why.** (a) is pure and testable by sweeping the plane to prove exactly 37/60/12/2/22/1/11 positions. With the live preview, the whole drag area works as the target, which meets the 44 pt intent where a static band can't. (b) creates 150+ overlapping widgets with fragile z-order. (c) adds a mode, which Apple's guidance and players both dislike.
**Note.** The street rail sits on the **left**, beside the 1-column. That's the table's "outer edge", where SPEC places streets, six lines and the first four ("outer corner where 0 meets 1"). The planning draft had it on the right; moving it keeps the geometry faithful to a real layout. The outside strips move to the right, inside thumb reach.

## D6. 3D wheel spin animation

**Context.** Chirag asked for a 3D wheel. The animation must land on a pocket committed before it starts, show at least 4 ball revolutions, and run on iOS, Android and web.
**Options.** (a) Perspective-projected 2.5D: `CustomPainter` layers (static bowl, cached rotor picture, cone, shaded ball with contact shadow) under one `Matrix4` perspective tilt, with fixed lighting. (b) Real 3D with `flutter_scene` / Flutter GPU. (c) Pre-rendered 3D sprite frames.
**Choice.** **(a)**, driven by a pure `SpinPlan` that solves the ball path backwards from the capture point.
**Why.** (a) reads as a physical 3D wheel (tilt, depth, a static specular while the rotor turns) and runs on all three targets with no assets. (b) is experimental, Impeller-only and has no web support. (c) adds megabytes of assets and can't land on an arbitrary pocket without many sequences. Separating `SpinPlan` from painting makes the landing exactly testable for all 37 pockets.

## D7. Fairness verification

**Context.** "Rigged" is the top complaint. SPEC: commit `SHA-256(serverSeed)` before the spin, mix in an editable client seed and a nonce, reveal after, verify on device, and show an honesty note that offline the device makes the seed.
**Options.** (a) On-device Verify screen only. (b) (a) + a `dart run roulette_engine:verify` CLI. (c) (b) + a hosted web verifier.
**Choice.** **(b)**. The RNG is HMAC-SHA256(serverSeed, "clientSeed:nonce"), taking the first digest byte < 222, mod 37, with a counter suffix if all bytes are rejected. It's specified exactly in ARCHITECTURE §7.
**Why.** A verifier that ships separately from the app is the honest version of "you can check it yourself", and the CLI costs about 40 lines. A hosted page adds deployment for a prototype. The commitment shows **before** bets go down, so the player knows the seed was fixed before choosing.

## D8. Visual direction

**Context.** Offsuit's look (from offsuit.app and the Poker and Blackjack store pages, Dec 2026): dark, flat, recolourable themes (slate, blue, indigo, black), one geometric sans, a 4 pt grid, big readable numbers. Poker 3.1 added "themes that recolor the whole app". We must match the feel without copying any asset, font, colour or name. Chirag asked for a clean, sleek, Apple-quality result.
**Options.** (a) "Quiet table": dark slate, system font, flat surfaces, with the 3D wheel as the single bold element. (b) A classic felt green casino table, done cleanly. (c) A light, paper-like table.
**Choice.** **(a)**. The tokens are in ARCHITECTURE §11.
**Why.**
- (b) reads as the casino look Offsuit positions against.
- (c) breaks with their dark family and makes red/black pockets harder to tune.
- The system font (SF Pro / Roboto) feels native and needs no dependency. Using Offsuit's own typeface would look like copying.
- Contrast was computed: chip 50 needed ink text (white was 2.95:1), and black pockets use graphite `#232A3A` so they stay visible on the background.
- Following Apple's Human Interface Guidelines: spend the boldness in one place, keep motion purposeful and interruptible, use critically damped springs, respect reduced motion.
- A single dark theme ships in v1, with every colour in one `ThemeExtension` so Offsuit-style recolour themes would be a small change.

## D9. Navigation

**Context.** One table, plus a few secondary surfaces (wheel, fairness, verify, rules, intro).
**Options.** (a) Navigator 1.0 + modal sheets. (b) `go_router`. (c) A tab bar.
**Choice.** **(a)**.
**Why.** There are no deep links and no tabs, just one screen plus short tasks, which is what sheets are for (Apple HIG: a modal for one short task with an obvious way out). A router package adds a dependency for no gain.

## D10. Dependencies

**Context.** The project brief: keep dependencies minimal and justify each one here.

| Package | Where | Why it can't be a few lines |
|---|---|---|
| `crypto` | engine | HMAC-SHA256 and SHA-256 required by SPEC; maintained by the Dart team |
| `shared_preferences` | app | One atomic key-value store on iOS, Android and web (D4); maintained by the Flutter team |
| `test`, `lints` | engine dev | Standard test runner and lints |
| `flutter_lints` | app dev | Standard lints |

Haptics (`HapticFeedback`), springs, sheets and painting come from the Flutter SDK. No state, router, font or animation packages.

## D11. Economy and limits

**Context.** SPEC requires per-spot and per-table limits and free top-ups, but gives no numbers.
**Options.** (a) 1,000 start, chips 1–500. (b) 10,000 start, chips 10 / 50 / 100 / 500 / 1,000. (c) Custom.
**Choice.** **(b)**, decided by Chirag. Minimum chip 10. Limits: 5,000 per inside spot, 10,000 per outside spot, 50,000 per table. When the balance is under 10, a "Get 10,000 free chips" button appears (betting phase only). There is never a purchase prompt.
**Why.** Bigger round numbers feel like a real table, and the inside/outside split mirrors real limits (outside bets carry less variance).

## D12. Build loop and attribution

**Context.** Work should land in small, verifiable steps, and the history pushed to GitHub must be solely Chirag's (username ChiragDodia36).
**Choice.**
- **The loop per task:** a written brief with signatures and acceptance criteria → code and tests written independently against the same signatures → `dart format` / `dart analyze` / tests → review against SPEC and the edge cases → fix loop → one commit → tick it in PLAN.md → push.
- **Attribution.** The repo-local git identity is `Chirag Dodia <65960333+ChiragDodia36@users.noreply.github.com>` (his GitHub noreply address). Commits carry no co-author trailers.

**Why.** Small tasks with tests written apart from the code catch spec drift early, and the project is Chirag's proof of work, so the history must be his.

## D13. Device checks

**Context.** The project brief asked for runs on an iOS simulator, an Android emulator and Chrome after every UI task. Chirag narrowed this.
**Options.** (a) iOS, Android and Chrome after every UI task. (b) The iPhone 16 Pro simulator only, plus a quick Chrome run for web. (c) iOS only.
**Choice.** **(b)**, decided by Chirag. All simulator checks, screenshots and the demo recording use the **iPhone 16 Pro** simulator. Android is not run or tested on an emulator. The `android/` platform folder stays, so the codebase still targets all three platforms.
**Why.** The demo and the outreach centre on iOS, where Offsuit's ratings live. Dropping emulator runs saves time on every UI task, and removes the Android SDK install as a blocker. Flutter's single codebase plus the engine's pure Dart tests cover Android logic.

## D14. Review won't-fix log

One line per finding we chose not to fix.

- **S1, empty engine barrel** (major): the API is built in E1 to E9; the scaffold is meant to be empty.
- **S1, `DEVELOPMENT_TEAM` pinned in `project.pbxproj`** (minor): Chirag is the only developer and needs his team for device builds. Simulator and web builds don't use it. Contributors change it locally in Xcode.
- **E8, rename the restart test as an engine snapshot test** (minor): PLAN names it the restart test; the app-level kill and reopen test is A8.
- **E9, allow an empty `--client-seed` in the verify CLI** (minor): the game only produces 1 to 64 character seeds, so an empty value means a broken copy and is reported as bad usage.
- **A2, make the cross-tab revision check atomic** (major): preferences and localStorage have no compare-and-set. The check refuses any tab that saw an older revision; only two tabs saving in the same few milliseconds could both pass, which a single player can't realistically do.
- **A2, wait for a durable disk acknowledgement before spinning** (major): `SharedPreferencesAsync` writes through `cfprefsd` on iOS (survives an app crash), DataStore on Android (completes after the disk write) and synchronous localStorage on web. The remaining gap is power loss mid-write, which no app-level change closes.
- **A9, seed field counts characters as the engine does** (minor): the field counts what the player sees and the engine counts code points, so a seed of skin-toned emoji can show under 64 and still be refused. Save shows "Use 1 to 64 characters", so nothing is lost.
- **A7, perspective-aware vertical fit in the wheel painter** (minor): the sheet always sizes the wheel box to the wheel's projected aspect, so the extreme wide-and-short case doesn't occur.

## D15. Real-world robustness

**Context.** Chirag asked for every real-life scenario to be covered so the game feels effortless. The plan only saved state at lock and settle, so chips placed but not spun were lost if the OS killed the app. Two web tabs could also overwrite each other's balance.
**Options.** (a) Save only at lock and settle. (b) Also save the betting table on every change (debounced 300 ms). Store a revision number with every save, and refuse to lock if the stored revision moved on.
**Choice.** **(b)**.
**Why.** Losing a carefully placed layout to a phone call is the kind of "lost state" complaint Offsuit's players already make. The save is the same one-key atomic write, so it adds no risk. No chips are debited before lock, so a restored table can never cost or create chips. The revision check is a few lines and closes the only way a balance could be overwritten. The full list of scenarios is in PLAN.md, "Real-world edge cases".

## D16. La Partage default

**Context.** SPEC makes La Partage a toggle but doesn't say where it starts.
**Options.** (a) Off, the plain 2.70% European game. (b) On, which halves the edge on even-money bets to 1.35%.
**Choice.** **(b)**, on by default. Players can turn it off in the rules sheet during betting.
**Why.** It's the better deal for the player, which fits Offsuit's "love card games, hate scams" stance. It's also the rule SPEC recommends for v1 over En Prison.
