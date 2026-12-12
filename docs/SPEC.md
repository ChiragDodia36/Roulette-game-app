# Roulette: rules, math and prototype spec for Offsuit

Source of truth for the game. Copied from the research doc written on 2026-12-10. Every payout, house edge, wheel order and call bet placement below was recomputed in Python during research. If anything here looks wrong, flag it to Chirag; do not silently change it.

## Summary

Build European (single zero) roulette first, with La Partage on even money bets as a table option. It has the lowest house edge of any standard roulette (2.70%, or 1.35% on even money with La Partage), which fits Offsuit's "love card games, hate scams" brand.

Roulette is a wheel of numbered pockets and a table of bets. Players place chips on numbers or groups of numbers, the wheel is spun, the ball lands in one pocket, and every bet that covers that pocket is paid at a fixed ratio. Each spin is independent, and every standard bet on a single zero wheel carries the same 2.70% edge.

Key decisions for the prototype:

- **Wheel:** European single zero (37 pockets) by default. American double zero (38 pockets) is a later toggle, since it nearly doubles the edge.
- **Rules:** La Partage on even money bets as a table option, shown in the rules sheet.
- **Bets in v1:** every inside and outside bet. Racetrack call bets (Voisins, Tiers, Orphelins, Jeu Zero, neighbours) in v1.1.
- **Fairness:** a cryptographically secure random pocket, with a shown commitment hash before each spin and the seed revealed after, so players can verify no result was changed.
- **Currency:** play chips only, no cash out. That keeps it in the App Store "simulated gambling" category.

## How a round works

A round is: bet, close betting, spin, settle, clear. Online tables replace the dealer's "No more bets" call with a timer or a Spin button.

1. **Place bets.** The player picks a chip value and taps spots on the layout. Several bets per spin are allowed, and each adds to the total stake.
2. **Close betting.** Nothing can be added, moved or removed after this point.
3. **Spin.** The wheel turns one way and the ball the other. Casino rules typically require at least four ball revolutions for a valid spin.
4. **Result.** The ball settles in one pocket. Its number, colour, odd/even, high/low, dozen and column decide every bet.
5. **Settle.** Losing chips are swept. Winning bets are paid at their ratio and the stake stays with the player (a 35 to 1 win on 10 returns 360). On zero, even money bets lose, or are halved under La Partage.
6. **Clear or repeat.** The winning number is added to history. The player can clear, rebet the same layout, or double it.

Payout ratios are quoted as profit ("35 to 1"). After a win the app shows total return = stake × (ratio + 1).

## The wheel

The engine must store the exact clockwise order, because neighbour and sector bets are defined by wheel position, not table position.

| Wheel | Pockets | Clockwise order from zero |
| --- | --- | --- |
| European (single zero) | 37 | 0, 32, 15, 19, 4, 21, 2, 25, 17, 34, 6, 27, 13, 36, 11, 30, 8, 23, 10, 5, 24, 16, 33, 1, 20, 14, 31, 9, 22, 18, 29, 7, 28, 12, 35, 3, 26 |
| American (double zero) | 38 | 0, 28, 9, 26, 30, 11, 7, 20, 32, 17, 5, 22, 34, 15, 3, 24, 36, 13, 1, 00, 27, 10, 25, 29, 12, 8, 19, 31, 18, 6, 21, 33, 16, 4, 23, 35, 14, 2 |
| Triple zero (rare, avoid) | 39 | 0, 000, 00, then the European order from 32 |

Colours (same on both wheels):

- **Green:** 0 (and 00).
- **Red (18):** 1, 3, 5, 7, 9, 12, 14, 16, 18, 19, 21, 23, 25, 27, 30, 32, 34, 36.
- **Black (18):** 2, 4, 6, 8, 10, 11, 13, 15, 17, 20, 22, 24, 26, 28, 29, 31, 33, 35.
- **Check rule:** in 1–10 and 19–28 odd numbers are red; in 11–18 and 29–36 odd numbers are black.

On the European wheel red and black alternate all the way round; high and low alternate almost everywhere, the one exception being 5 next to 10. The American wheel puts 00 directly opposite 0.

## Table layout and every bet

The layout is 1–36 in 12 rows of three (1, 2, 3 on the first row), with 0 above and outside bets along the edges. Every standard bet pays as if the wheel had 36 pockets, which is where the house edge comes from.

- **Columns:** column 1 = 1, 4, 7 … 34; column 2 = 2, 5, 8 … 35; column 3 = 3, 6, 9 … 36.
- **Streets:** n, n+1, n+2 for n = 1, 4, 7 … 34.
- **Portrait phone:** the grid stands upright, 12 rows × 3 columns.

### Inside bets

| Bet | Covers | Chip placement | Payout | Win % EU | Win % US | Positions EU |
| --- | --- | --- | --- | --- | --- | --- |
| Straight up | 1 number, incl. 0 | On the number | 35 to 1 | 2.70% | 2.63% | 37 |
| Split | 2 adjacent numbers | On the line between | 17 to 1 | 5.41% | 5.26% | 60 (57 + 0/1, 0/2, 0/3) |
| Street | 3 numbers in a row | Outer edge of row | 11 to 1 | 8.11% | 7.89% | 12 |
| Trio | 0,1,2 or 0,2,3 | Where zero meets the two numbers | 11 to 1 | 8.11% | 7.89% (0/00/2 baskets) | 2 |
| Corner | 4 numbers in a square | Where the four meet | 8 to 1 | 10.81% | 10.53% | 22 |
| First four | 0,1,2,3 (EU only) | Outer corner where 0 meets 1 | 8 to 1 | 10.81% | none | 1 |
| Six line | 2 adjacent rows | Outer edge between rows | 5 to 1 | 16.22% | 15.79% | 11 |
| Five number (US only) | 0,00,1,2,3 | Outer corner of top row | 6 to 1 | none | 13.16% | none |

### Outside bets

| Bet | Covers | Payout | Win % EU | Win % US |
| --- | --- | --- | --- | --- |
| Dozen | 1–12, 13–24, 25–36 | 2 to 1 | 32.43% | 31.58% |
| Column | 12 numbers in a column | 2 to 1 | 32.43% | 31.58% |
| Red / Black | 18 numbers | 1 to 1 | 48.65% | 47.37% |
| Odd / Even (Impair / Pair) | 18 numbers | 1 to 1 | 48.65% | 47.37% |
| Low / High (Manque 1–18, Passe 19–36) | 18 numbers | 1 to 1 | 48.65% | 47.37% |

Zero (and 00) is in no outside group, so every outside bet loses on zero, apart from the La Partage case. The app can show English labels with the French as a subtitle.

## Special rules

| Rule | Zero lands on an even money bet | Edge on even money | Where |
| --- | --- | --- | --- |
| Standard | Whole stake loses | 2.70% EU, 5.26% US | Most tables |
| La Partage | Half returned, half lost | 1.35% | French roulette |
| En Prison | Stake imprisoned; next spin win returns stake (no profit), loss loses it | ~1.35%; 1.39% if a second zero loses | European casinos |

- **En Prison + second zero:** casinos differ. La Partage avoids this state, so it is the v1 rule.
- **American five number bet:** 7.89% edge, the worst standard bet. Ship only with American, and flag the edge.
- **Triple zero:** 7.69% edge. Leave out.
- **US tables** play without La Partage or En Prison.

## Racetrack and call bets (v1.1 unless Chirag says v1)

Call bets expand into ordinary splits, corners and straights, so they keep the 2.70% edge. European wheel only. Voisins, Tiers and Orphelins partition the wheel with no overlap; Jeu Zero sits inside Voisins.

| Call bet | Slice | Numbers | Chips | Exact placement |
| --- | --- | --- | --- | --- |
| Voisins du Zero | 22 round to 25 through 0 | 17: 22, 18, 29, 7, 28, 12, 35, 3, 26, 0, 32, 15, 19, 4, 21, 2, 25 | 9 | 2 on trio 0/2/3; 1 each on splits 4/7, 12/15, 18/21, 19/22, 32/35; 2 on corner 25/26/28/29 |
| Tiers du Cylindre | 27 round to 33 | 12: 27, 13, 36, 11, 30, 8, 23, 10, 5, 24, 16, 33 | 6 | 1 each on splits 5/8, 10/11, 13/16, 23/24, 27/30, 33/36 |
| Orphelins | The two leftover gaps | 8: 1, 20, 14, 31, 9 and 17, 34, 6 | 5 | 1 straight on 1; 1 each on splits 6/9, 14/17, 17/20, 31/34 |
| Jeu Zero | 12 round to 15 through 0 | 7: 12, 35, 3, 26, 0, 32, 15 | 4 | 1 each on splits 0/3, 12/15, 32/35; 1 straight on 26 |
| Neighbours | Number ± n pockets (usually 2) | 2n + 1 | 2n + 1 | 1 straight on each |

- **Uneven returns:** in Voisins a hit on 25, 26, 28, 29 pays more (corner has 2 chips); in Orphelins 17 is in two splits. Settle each sub-bet separately.
- **Neighbour example:** "17 and 2 neighbours" on the European wheel = 2, 25, 17, 34, 6.
- **Common source errors:** Orphelins is 8 numbers, not 13; the Voisins corner is 25/26/28/29, not 2/26/28/29.
- **Cost:** chip count × chip value (Voisins at 10 = 90). Show total before confirming.

## House edge math

Every standard bet pays 36/k − 1 to 1 for k numbers, so edge = 1 − 36/N: 2.70% (N=37), 5.26% (N=38).

| Game and bet | Edge | RTP |
| --- | --- | --- |
| European, any standard bet incl. call bets | 2.70% | 97.30% |
| European + La Partage, even money | 1.35% | 98.65% |
| European + En Prison (2nd zero loses), even money | 1.39% | 98.61% |
| American, any bet except five number | 5.26% | 94.74% |
| American five number | 7.89% | 92.11% |
| Triple zero | 7.69% | 92.31% |

No bet or system changes the edge. Hot/cold stats describe the past only; say so in the rules sheet.

## Mobile UX and player complaints

Expected controls: chip selector (4–6 values, tap to place, tap again to add); Undo, Clear, Rebet, Double; Rebet and Spin; last 10–20 numbers strip, coloured; hot/cold and red/black, odd/even stats labelled as history; racetrack toggle; saved bets; payout preview on long press.

Complaints in App Store reviews: "rigged" wheels (players can't check), pressure to buy chips, ads that interrupt, lost state when the app closes mid-spin (Offsuit's own poker reviews mention losing a tournament on restart).

Where this prototype stands out: clean, calm table with no neon (match Offsuit's flat, minimal poker look without copying their assets); provably fair spins; honest stats; spins survive restarts.

## Store rules

- Play chips that can never be cashed out = simulated gambling on both stores. Never add any route to real money or prizes, or wording that suggests one.
- Apple rates frequent/intense simulated gambling 17+. Offsuit Poker is listed 18+.
- Google Play: never promote or link to real money casinos.
- Carry the disclaimer "for entertainment only, no real money gambling, no prizes".
- Prototype ships free chips only; no purchase prompts.

## Prototype spec

A single player European roulette table in Flutter: a pure Dart engine plus a thin UI, so Offsuit could drop the engine into their Flutter codebase. Runs on iOS, Android and web; engine fully unit tested.

### Scope

| Area | v1 | v1.1 | Later |
| --- | --- | --- | --- |
| Wheel | European, 37 pockets | | American toggle |
| Bets | All inside and outside | Racetrack call bets and neighbours | Saved bets |
| Rules | Standard + La Partage toggle | | En Prison |
| Controls | Chip selector, Undo, Clear, Rebet, Double, Spin | Rebet and Spin | Haptics settings |
| Info | Last 20 numbers, rules sheet, payout on long press | Hot/cold stats with "history only" note | |
| Fairness | Commit hash before spin, seed revealed after, verify screen | | Server held seeds |

### Engine (pure Dart, no Flutter imports)

1. **Wheel:** pocket order, colours, lookups (colour, parity, low/high, dozen, column, neighbours).
2. **Bet model:** covered pockets + stake; payout 36/k − 1 to 1. Call bets expand into sub-bets.
3. **Layout resolver:** maps a tap (number centre, line, corner, outer edge) to the matching bet.
4. **Settlement:** pays each bet separately, applies La Partage on zero for even money bets, returns a per-bet breakdown.
5. **Fair RNG:** pocket = HMAC-SHA256(server seed, "client seed:nonce"), mapped to 0–36 by rejection sampling (no modulo bias).
6. **Round state machine:** betting → locked → spinning → settled. Result fixed at lock, before animation.

### Fairness scheme

1. Before the round, show SHA-256(server seed).
2. Mix in the player's editable client seed and a nonce so neither side alone picks the result.
3. After settlement, reveal the server seed; a Verify screen recomputes hash and pocket on device.
4. Honesty note in the UI: offline, the device makes the seed, so this demonstrates the flow only; production needs Offsuit's server to hold the seed.

### Edge cases to handle and test

- Spin with no bets is blocked; stake checked against balance before locking.
- No bet accepted after lock, including taps during the animation.
- Double and Rebet refused if balance can't cover them, with a clear message.
- Undo after Double removes the whole doubling step.
- La Partage on odd stakes: round the returned half down and show it.
- App killed mid-spin: on reopen, the committed result settles once, never re-rolled, never paid twice.
- Stacks on one spot merge into one bet; per-spot and per-table limits enforced.
- Taps near lines pick the intended bet: hit area ≥ 44 pt, highlight before confirming.
- Out of chips: free top-up, never a purchase prompt.

### Definition of done

- [ ] Unit tests prove every bet type's payout and coverage, and the 2.70% edge for each, by exact expected value.
- [ ] A 1,000,000 spin simulation passes a chi-square test of uniform across pockets.
- [ ] Call bet expansions match the placements above.
- [ ] Kill and reopen mid-spin settles exactly once.
- [ ] Runs on iOS, Android and web from one codebase.
- [ ] Clearly labelled as an unofficial prototype built from public information, not Offsuit's product.
