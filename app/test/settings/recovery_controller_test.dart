import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:roulette_app/net/account_store.dart';
import 'package:roulette_app/net/api_client.dart';
import 'package:roulette_app/state/game_controller.dart';
import 'package:roulette_app/state/game_store.dart';
import 'package:roulette_engine/roulette_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../server/fake_server.dart';

// Brief P3-B sections 3 and 5: recoveryPhrase, restore and deleteData on the
// controllers.

const _expired =
    "Your table expired, so you're starting fresh with 10,000 chips.";
const _noMatch = "That phrase doesn't match an account.";
const _finish = 'Finish this round first.';
const _welcome = 'Welcome back. Your chips are here.';
const _noReach = "Couldn't reach the table, so nothing was deleted. Try again.";

Future<void> _pump([int n = 20]) async {
  for (var i = 0; i < n; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

final class _Rig {
  _Rig(this.server, this.store);
  final FakeServer server;
  final AccountStore store;

  ServerGameController open() {
    final c = ServerGameController(
      api: TablesideApi(
        Uri.parse('https://tableside.test'),
        client: server.client,
      ),
      accounts: store,
      sleep: (_) => Future<void>.delayed(Duration.zero),
    );
    addTearDown(c.dispose);
    return c;
  }
}

Future<(_Rig, ServerGameController, FakeAccount)> _signedIn({
  int? balance,
}) async {
  final server = FakeServer();
  final store = MemoryAccountStore();
  final a = server.createAccount(balance: balance);
  await store.saveAccount(a.token, a.phrase);
  final rig = _Rig(server, store);
  final c = rig.open();
  await c.init();
  return (rig, c, a);
}

void _bet(GameController c) {
  c.selectChip(100);
  c.place(BetSpot.straight(17));
}

void main() {
  group('local mode defaults', () {
    test('recoveryPhrase is null and restore is false in local mode', () async {
      final c = GameController(MemoryGameStore());
      addTearDown(c.dispose);
      await c.init();
      expect(c.recoveryPhrase, isNull);
      expect(await c.restore('a b c d e f g h i j k l'), isFalse);
    });

    test(
      'deleteData in local mode erases saved play and starts fresh',
      () async {
        SharedPreferencesAsyncPlatform.instance =
            InMemorySharedPreferencesAsync.empty();
        final prefs = SharedPreferencesAsync();
        await prefs.setBool('tableside.autoSpin', false);
        await prefs.setBool('tableside.ageOk', true);
        final c = GameController(PrefsGameStore(prefs: prefs));
        addTearDown(c.dispose);
        await c.init();
        _bet(c);
        c.topUp();
        await _pump();
        expect(await prefs.getString('roulette.state.v1'), isNotNull);

        expect(await c.deleteData(), isTrue);

        // Whatever is stored now is a fresh game, not the old one.
        final again = GameController(PrefsGameStore(prefs: prefs));
        addTearDown(again.dispose);
        await again.init();
        expect(again.state.table.stacks, isEmpty);
        expect(again.state.balance, GameState.startingBalance);
        expect(c.state.balance, GameState.startingBalance);
        expect(c.state.table.stacks, isEmpty);
        expect(c.state.history, isEmpty);
      },
    );
  });

  group('recoveryPhrase', () {
    test('server mode exposes the saved phrase after launch', () async {
      final (_, c, a) = await _signedIn();
      expect(c.recoveryPhrase, a.phrase);
    });

    test('a fresh install exposes the phrase the server issued', () async {
      final server = FakeServer();
      final rig = _Rig(server, MemoryAccountStore());
      final c = rig.open();
      await c.init();
      expect(c.recoveryPhrase, server.account.phrase);
      expect(c.recoveryPhrase!.split(' '), hasLength(12));
    });
  });

  group('restore', () {
    test(
      'success saves the new token with the normalised phrase, once',
      () async {
        final (rig, c, _) = await _signedIn();
        final other = rig.server.createAccount(balance: 7777);
        final messy =
            '  ${other.phrase.toUpperCase().replaceAll(' ', '   ')}\n';
        rig.server.requests.clear();

        expect(await c.restore(messy), isTrue);

        final recover = rig.server.requests.singleWhere(
          (r) => r.path == '/v1/devices/recover',
        );
        expect((recover.json! as Map)['phrase'], other.phrase);
        final saved = (await rig.store.loadAccount())!;
        expect(saved.phrase, other.phrase);
        expect(saved.token, isNot(other.token));
        expect(c.recoveryPhrase, other.phrase);
      },
    );

    test('success reloads the session with the recovered balance', () async {
      final (rig, c, _) = await _signedIn();
      final other = rig.server.createAccount(balance: 7777);
      rig.server.requests.clear();

      expect(await c.restore(other.phrase), isTrue);

      expect(c.state.balance, 7777);
      expect(c.message, _welcome);
      expect(c.state.table.stacks, isEmpty);
      final paths = [for (final r in rig.server.requests) r.path];
      expect(paths.indexOf('/v1/devices/recover'), isNonNegative);
      expect(
        paths.indexOf('/v1/session'),
        greaterThan(paths.indexOf('/v1/devices/recover')),
      );
      expect(rig.server.devicesCreated, 0);
    });

    test('a recovered token sees the same account as the original', () async {
      final (rig, c, a) = await _signedIn();
      expect(await c.restore(a.phrase), isTrue);
      final saved = (await rig.store.loadAccount())!;
      expect(saved.token, isNot(a.token));
      expect(c.state.balance, a.balance);
    });

    test(
      'an unknown phrase (401) says so and leaves the account alone',
      () async {
        final (rig, c, a) = await _signedIn(balance: 4321);
        rig.server.requests.clear();

        final ok = await c.restore(
          'zzz zzz zzz zzz zzz zzz zzz zzz zzz zzz zzz zzz',
        );

        expect(ok, isFalse);
        expect(c.message, _noMatch);
        expect(c.message, isNot(_expired));
        final saved = (await rig.store.loadAccount())!;
        expect((saved.token, saved.phrase), (a.token, a.phrase));
        expect(rig.server.devicesCreated, 0);
        expect(
          rig.server.requests.where((r) => r.path == '/v1/devices'),
          isEmpty,
        );
        expect(c.state.balance, 4321);
        expect(c.recoveryPhrase, a.phrase);
      },
    );

    test('restore 401 does not trigger the table expired reset', () async {
      final (rig, c, a) = await _signedIn();
      final seen = <String>[];
      c.addListener(() {
        final m = c.message;
        if (m != null) seen.add(m);
      });
      await c.restore('zzz zzz zzz zzz zzz zzz zzz zzz zzz zzz zzz zzz');
      expect(seen, isNot(contains(_expired)));
      // The old token still works.
      expect(rig.server.account.token, a.token);
      await c.retry();
      expect(c.state.balance, a.balance);
    });

    test('is refused with a locked round and sends nothing', () async {
      final (rig, c, _) = await _signedIn();
      final other = rig.server.createAccount(balance: 7777);
      _bet(c);
      await c.spin();
      expect(c.state.phase, anyOf(Phase.locked, Phase.spinning));
      rig.server.requests.clear();

      expect(await c.restore(other.phrase), isFalse);

      expect(c.message, _finish);
      expect(rig.server.requests, isEmpty);
    });

    test('is refused while a spin request is in flight', () async {
      final (rig, c, _) = await _signedIn();
      final other = rig.server.createAccount(balance: 7777);
      _bet(c);
      final gate = Completer<void>();
      rig.server.onRequest = (r) async {
        if (isSpin(r)) await gate.future;
      };
      final spin = c.spin();
      await _pump();
      expect(c.busy, isTrue);

      expect(await c.restore(other.phrase), isFalse);
      expect(
        rig.server.requests.where((r) => r.path == '/v1/devices/recover'),
        isEmpty,
      );

      gate.complete();
      await spin;
    });

    test(
      'is refused when the round is settled but not yet acknowledged',
      () async {
        final (rig, c, _) = await _signedIn();
        final other = rig.server.createAccount(balance: 7777);
        _bet(c);
        await c.spin();
        await c.finishSpin();
        expect(c.state.phase, Phase.settled);

        expect(await c.restore(other.phrase), isFalse);
        expect(c.message, _finish);

        c.nextRound();
        await _pump();
        expect(await c.restore(other.phrase), isTrue);
      },
    );

    test('a network failure gives up with the cannot-reach message', () async {
      final (rig, c, a) = await _signedIn();
      final other = rig.server.createAccount(balance: 7777);
      rig.server.injectNetworkErrors(
        1000,
        when: (r) => r.path == '/v1/devices/recover',
      );
      // The injected calls never end by themselves, so a fake clock is not
      // needed: the controller's own 20 s budget is spent by the instant sleep.
      final ok = await c
          .restore(other.phrase)
          .timeout(const Duration(seconds: 30));
      expect(ok, isFalse);
      expect(c.message, "Can't reach the table right now.");
      expect((await rig.store.loadAccount())!.token, a.token);
    });
  });

  group('deleteData (server)', () {
    test(
      'sends DELETE /v1/me, wipes local keys and the server account',
      () async {
        SharedPreferencesAsyncPlatform.instance =
            InMemorySharedPreferencesAsync.empty();
        final prefs = SharedPreferencesAsync();
        await prefs.setBool('tableside.autoSpin', false);
        await prefs.setBool('tableside.ageOk', true);
        final server = FakeServer();
        final store = PrefsAccountStore(prefs: prefs);
        final a = server.createAccount();
        await store.saveAccount(a.token, a.phrase);
        await store.saveLaPartage(false);
        final c = _Rig(server, store).open();
        await c.init();

        expect(await c.deleteData(), isTrue);

        final del = server.requests.singleWhere((r) => r.method == 'DELETE');
        expect(del.path, '/v1/me');
        expect(del.auth, 'Bearer ${a.token}');
        expect(await store.loadAccount(), isNull);
        expect(await store.loadPending(), isNull);
        expect(await store.loadSnapshot(), isNull);
        expect(await store.loadLaPartage(), isTrue, reason: 'back to default');
      },
    );

    test('a 401 (already gone) still wipes local data', () async {
      final server = FakeServer();
      final store = MemoryAccountStore();
      final a = server.createAccount();
      await store.saveAccount(a.token, a.phrase);
      final c = _Rig(server, store).open();
      await c.init();
      server.wipeAccounts();

      expect(await c.deleteData(), isTrue);
      expect(await store.loadAccount(), isNull);
    });

    test('a network failure wipes nothing and says so', () async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      final prefs = SharedPreferencesAsync();
      await prefs.setBool('tableside.autoSpin', false);
      await prefs.setBool('tableside.ageOk', true);
      final server = FakeServer();
      final store = PrefsAccountStore(prefs: prefs);
      final a = server.createAccount();
      await store.saveAccount(a.token, a.phrase);
      await store.saveSnapshot(a.balance, [1, 2]);
      final c = _Rig(server, store).open();
      await c.init();
      server.injectNetworkErrors(1000, when: (r) => r.method == 'DELETE');

      expect(
        await c.deleteData().timeout(const Duration(seconds: 30)),
        isFalse,
      );

      expect(c.message, _noReach);
      final saved = (await store.loadAccount())!;
      expect((saved.token, saved.phrase), (a.token, a.phrase));
      expect(await store.loadSnapshot(), isNotNull);
      expect(await prefs.getBool('tableside.autoSpin'), isFalse);
      expect(await prefs.getBool('tableside.ageOk'), isTrue);
    });

    test('is refused while a round is in flight', () async {
      final (rig, c, _) = await _signedIn();
      _bet(c);
      await c.spin();
      rig.server.requests.clear();

      expect(await c.deleteData(), isFalse);

      expect(rig.server.requests.where((r) => r.method == 'DELETE'), isEmpty);
      expect(await rig.store.loadAccount(), isNotNull);
    });
  });
}
