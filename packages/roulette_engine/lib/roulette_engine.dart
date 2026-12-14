/// Pure Dart European roulette engine: wheel, bets, settlement, provably
/// fair RNG and round state machine. No Flutter imports.
library;

export 'src/bet_spot.dart' show BetKind, BetSpot, Bet;
export 'src/call_bets.dart' show CallBetKind, CallBet;
export 'src/fair_rng.dart' show SeedSource, FairRng, VerifyResult;
export 'src/game_state.dart'
    show Phase, FairnessState, CommittedRound, RoundRecord, GameState;
export 'src/game_state_json.dart'
    show schemaVersion, gameStateToJson, gameStateFromJson;
export 'src/layout_resolver.dart' show resolveTap;
export 'src/ruleset.dart' show Ruleset;
export 'src/settlement.dart' show BetOutcome, Settlement, settle;
export 'src/table_bets.dart'
    show RoundError, RoundException, TableLimits, TableBets;
export 'src/wheel.dart' show PocketColor, EuropeanWheel;
