import 'package:roulette_engine/roulette_engine.dart';
import 'package:roulette_protocol/roulette_protocol.dart';
import 'package:test/test.dart';

import 'support.dart';

RoundResponse withResponse(
  RoundResponse r, {
  String? roundId,
  bool? laPartage,
  int? nonce,
  String? commitment,
  String? seed,
  int? pocket,
  List<OutcomeDto>? outcomes,
  int? totalStaked,
  int? totalReturned,
  int? net,
  String? clientSeed,
  String? rulesetId,
}) => RoundResponse(
  roundId: roundId ?? r.roundId,
  rulesetId: rulesetId ?? r.rulesetId,
  laPartage: laPartage ?? r.laPartage,
  clientSeed: clientSeed ?? r.clientSeed,
  nonce: nonce ?? r.nonce,
  commitment: commitment ?? r.commitment,
  revealedServerSeed: seed ?? r.revealedServerSeed,
  pocket: pocket ?? r.pocket,
  outcomes: outcomes ?? r.outcomes,
  totalStaked: totalStaked ?? r.totalStaked,
  totalReturned: totalReturned ?? r.totalReturned,
  net: net ?? r.net,
  balance: r.balance,
  nextCommitment: r.nextCommitment,
  settledAt: r.settledAt,
);

void main() {
  test('fixtures are usable', () {
    expect(fairVectors.length, greaterThanOrEqualTo(50));
    expect(settlementVectors.length, greaterThanOrEqualTo(50));
  });

  test('settlement golden outcomes survive the DTO mapping', () {
    // The golden settlement vectors are keyed by pocket and bets, so they are
    // checked here by parsing their outcomes as OutcomeDto and totals as a
    // RoundResponse-style sum.
    for (final v in settlementVectors) {
      final outs = [
        for (final o in v['outcomes']! as List) OutcomeDto.fromJson(o),
      ];
      expect(outs.fold<int>(0, (s, o) => s + o.amount), v['totalStaked']);
      expect(outs.fold<int>(0, (s, o) => s + o.returned), v['totalReturned']);
    }
  });

  group('valid rounds verify ok', () {
    test('all fixtures, both La Partage settings', () {
      for (var i = 0; i < fairVectors.length; i++) {
        for (final lp in [true, false]) {
          final r = buildRound(
            i,
            j: i % settlementVectors.length,
            laPartage: lp,
          );
          final v = verifyRound(r.request, r.response);
          expect(v.ok, isTrue, reason: 'vector $i laPartage=$lp');
        }
      }
    });
    test('survives a JSON round trip', () {
      final r = buildRound(3);
      final req = RoundRequest.fromJson(r.request.toJson());
      final res = RoundResponse.fromJson(r.response.toJson());
      expect(verifyRound(req, res).ok, isTrue);
    });
    test('pocket 0 with La Partage verifies and flipping it is caught', () {
      final zeros = [
        for (var i = 0; i < fairVectors.length; i++)
          if (fairVectors[i]['pocket'] == 0) i,
      ];
      expect(zeros, isNotEmpty);
      var sawPartage = false;
      for (final i in zeros) {
        for (var j = 0; j < settlementVectors.length; j++) {
          final r = buildRound(i, j: j);
          expect(verifyRound(r.request, r.response).ok, isTrue);
          if (r.response.outcomes.any((o) => o.partage)) {
            sawPartage = true;
            final off = withResponse(r.response, laPartage: false);
            expect(verifyRound(r.request, off).outcomesMatch, isFalse);
          }
        }
      }
      expect(sawPartage, isTrue);
    });
  });

  group('tampering is caught by the specific check', () {
    final base = buildRound(0);
    final req = base.request;
    final res = base.response;

    test('pocket flipped', () {
      final v = verifyRound(
        req,
        withResponse(res, pocket: (res.pocket + 1) % 37),
      );
      expect(v.pocketMatches, isFalse);
      expect(v.ok, isFalse);
    });

    test('one returned amount', () {
      final o = [...res.outcomes];
      o[0] = OutcomeDto(
        spot: o[0].spot,
        amount: o[0].amount,
        won: o[0].won,
        partage: o[0].partage,
        returned: o[0].returned + 1,
      );
      final v = verifyRound(req, withResponse(res, outcomes: o));
      expect(v.outcomesMatch, isFalse);
      expect(v.pocketMatches, isTrue);
      expect(v.seedHashMatches, isTrue);
    });

    test('outcome won flag, spot, amount, order and length', () {
      final o = res.outcomes;
      final flipped = [
        OutcomeDto(
          spot: o[0].spot,
          amount: o[0].amount,
          won: !o[0].won,
          partage: false,
          returned: o[0].returned,
        ),
        ...o.skip(1),
      ];
      expect(
        verifyRound(req, withResponse(res, outcomes: flipped)).outcomesMatch,
        isFalse,
      );
      expect(
        verifyRound(
          req,
          withResponse(res, outcomes: o.reversed.toList()),
        ).outcomesMatch,
        isFalse,
      );
      expect(
        verifyRound(
          req,
          withResponse(res, outcomes: o.sublist(1)),
        ).outcomesMatch,
        isFalse,
      );
    });

    test('server seed', () {
      final v = verifyRound(req, withResponse(res, seed: hexA));
      expect(v.seedHashMatches, isFalse);
      expect(v.ok, isFalse);
    });

    test('commitment (response only)', () {
      final v = verifyRound(req, withResponse(res, commitment: hexA));
      expect(v.seedHashMatches, isFalse);
      expect(v.commitmentMatchesRequest, isFalse);
    });

    test('request expects a different commitment', () {
      final other = RoundRequest(
        roundId: req.roundId,
        expectedCommitment: hexA,
        expectedNonce: req.expectedNonce,
        clientSeed: req.clientSeed,
        rulesetId: req.rulesetId,
        laPartage: req.laPartage,
        bets: req.bets,
        appVersion: req.appVersion,
      );
      final v = verifyRound(other, res);
      expect(v.commitmentMatchesRequest, isFalse);
      expect(v.seedHashMatches, isTrue);
    });

    test('nonce', () {
      final v = verifyRound(req, withResponse(res, nonce: res.nonce + 1));
      expect(v.pocketMatches, isFalse);
      expect(v.seedHashMatches, isTrue);
    });

    test('nonce attack: consistent response for a different nonce', () {
      // The server tries nonces until the pocket suits it, then reveals a
      // fully consistent response for that nonce. Only the request's
      // expectedNonce exposes it.
      for (var n = 1; n < 40; n++) {
        final nonce = req.expectedNonce + n;
        final pocket = FairRng.pocket(
          serverSeed: [
            for (var i = 0; i < 64; i += 2)
              int.parse(res.revealedServerSeed.substring(i, i + 2), radix: 16),
          ],
          clientSeed: req.clientSeed,
          nonce: nonce,
        );
        final s = settle(
          [for (final b in req.bets) Bet(BetSpot.fromId(b.spot), b.amount)],
          pocket,
          laPartage: res.laPartage,
        );
        final forged = withResponse(
          res,
          nonce: nonce,
          pocket: pocket,
          outcomes: [
            for (final o in s.outcomes)
              OutcomeDto(
                spot: o.bet.spot.id,
                amount: o.bet.amount,
                won: o.won,
                partage: o.partage,
                returned: o.returned,
              ),
          ],
          totalReturned: s.totalReturned,
          net: s.net,
        );
        final v = verifyRound(req, forged);
        expect(v.pocketMatches, isTrue);
        expect(v.outcomesMatch, isTrue);
        expect(v.totalsMatch, isTrue);
        expect(v.nonceMatchesRequest, isFalse);
        expect(v.ok, isFalse);
      }
    });

    test('laPartage', () {
      final v = verifyRound(req, withResponse(res, laPartage: !res.laPartage));
      expect(v.requestEchoMatches, isFalse);
      expect(v.ok, isFalse);
    });

    test('roundId', () {
      final v = verifyRound(req, withResponse(res, roundId: uuidB));
      expect(v.roundIdMatches, isFalse);
      expect(v.pocketMatches, isTrue);
    });

    test('client seed and ruleset echo', () {
      expect(
        verifyRound(
          req,
          withResponse(res, clientSeed: 'other'),
        ).requestEchoMatches,
        isFalse,
      );
      expect(
        verifyRound(
          req,
          withResponse(res, rulesetId: 'eu-std-2'),
        ).requestEchoMatches,
        isFalse,
      );
    });

    test('totals', () {
      expect(
        verifyRound(
          req,
          withResponse(res, totalStaked: res.totalStaked + 1),
        ).totalsMatch,
        isFalse,
      );
      expect(
        verifyRound(
          req,
          withResponse(res, totalReturned: res.totalReturned + 1),
        ).totalsMatch,
        isFalse,
      );
      expect(
        verifyRound(req, withResponse(res, net: res.net + 1)).totalsMatch,
        isFalse,
      );
    });

    test('untouched sibling checks stay true', () {
      final v = verifyRound(
        req,
        withResponse(res, pocket: (res.pocket + 1) % 37),
      );
      expect(v.roundIdMatches, isTrue);
      expect(v.commitmentMatchesRequest, isTrue);
      expect(v.requestEchoMatches, isTrue);
      expect(v.seedHashMatches, isTrue);
    });
  });

  group('wellFormed', () {
    final r = buildRound(0);
    RoundRequest withBets(List<BetDto> bets) => RoundRequest(
      roundId: r.request.roundId,
      expectedCommitment: r.request.expectedCommitment,
      expectedNonce: r.request.expectedNonce,
      clientSeed: r.request.clientSeed,
      rulesetId: r.request.rulesetId,
      laPartage: r.request.laPartage,
      bets: bets,
      appVersion: r.request.appVersion,
    );

    test('valid is well formed', () {
      expect(verifyRound(r.request, r.response).wellFormed, isTrue);
    });

    test('empty bets and outcomes with zero totals are not ok', () {
      final v = verifyRound(
        withBets(const []),
        withResponse(
          r.response,
          outcomes: const [],
          totalStaked: 0,
          totalReturned: 0,
          net: 0,
        ),
      );
      expect(v.wellFormed, isFalse);
      expect(v.ok, isFalse);
    });

    test('more than 157 bets or outcomes is not well formed', () {
      final spots = BetSpot.allSpots();
      final many = [
        for (final s in spots) BetDto(spot: s.id, amount: 1),
        const BetDto(spot: 'straight:0', amount: 1),
      ];
      expect(many, hasLength(158));
      expect(verifyRound(withBets(many), r.response).wellFormed, isFalse);
      final outs = [
        for (final b in many)
          OutcomeDto(
            spot: b.spot,
            amount: 1,
            won: false,
            partage: false,
            returned: 0,
          ),
      ];
      final v = verifyRound(
        r.request,
        withResponse(
          r.response,
          outcomes: outs,
          totalStaked: 158,
          totalReturned: 0,
          net: -158,
        ),
      );
      expect(v.wellFormed, isFalse);
      expect(v.ok, isFalse);
    });

    test('duplicate spots are not well formed', () {
      final b = r.request.bets.first;
      expect(verifyRound(withBets([b, b]), r.response).wellFormed, isFalse);
    });
  });

  test('never throws on hand-built garbage', () {
    final r = buildRound(0);
    const junk = BetDto(spot: 'nonsense', amount: -5);
    final badReq = RoundRequest(
      roundId: r.request.roundId,
      expectedCommitment: r.request.expectedCommitment,
      expectedNonce: r.request.expectedNonce,
      clientSeed: r.request.clientSeed,
      rulesetId: r.request.rulesetId,
      laPartage: true,
      bets: const [junk],
      appVersion: 'x',
    );
    final v = verifyRound(badReq, r.response);
    expect(v.ok, isFalse);
    expect(v.outcomesMatch, isFalse);
    final badRes = withResponse(r.response, pocket: 99, seed: 'zz', nonce: -1);
    expect(verifyRound(r.request, badRes).ok, isFalse);
  });
}
