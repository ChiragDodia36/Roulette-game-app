/// The wire contract between the Tableside client and server: DTOs with
/// strict JSON parsing, API error codes and client-side round verification.
/// Pure Dart, no Flutter imports.
library;

export 'src/api_error.dart' show ApiErrorCode, ApiError;
export 'src/dtos.dart'
    show
        protocolSchemaVersion,
        BetDto,
        DeviceCreated,
        OutcomeDto,
        RoundResponse,
        RoundRequest,
        SessionResponse,
        HistoryPage,
        StatsResponse,
        ClientSeedRequest,
        RecoverRequest,
        TopupRequest,
        TopupResponse;
export 'src/verify.dart' show RoundVerification, verifyRound;
