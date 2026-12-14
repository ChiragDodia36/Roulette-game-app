import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roulette_app/net/account_store.dart';
import 'package:roulette_app/net/api_client.dart';
import 'package:roulette_app/state/game_controller.dart';
import 'package:roulette_app/table/table_screen.dart';
import 'package:roulette_app/theme/app_theme.dart';
import 'package:roulette_engine/roulette_engine.dart';
import 'package:roulette_protocol/roulette_protocol.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_server.dart';

ServerGameController _open(
  FakeServer server,
  AccountStore store, {
  Future<void> Function(Duration)? sleep,
  Duration Function()? clock,
}) {
  final c = ServerGameController(
    clock: clock,
    api: TablesideApi(
      Uri.parse('https://tableside.test'),
      client: server.client,
    ),
    accounts: store,
    sleep: sleep ?? (_) => Future<void>.delayed(Duration.zero),
  );
  addTearDown(c.dispose);
  return c;
}

Future<void> _pump() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

/// An [AccountStore] over memory whose calls can be hooked or made to fail.
final class _HookStore implements AccountStore {
  final MemoryAccountStore inner = MemoryAccountStore();
  bool failClearPending = false;
  bool failLoadAccount = false;
  bool failClearAccount = false;
  void Function()? onSaveSnapshot;

  @override
  Future<({String token, String phrase})?> loadAccount() async {
    if (failLoadAccount) throw StateError('disk');
    return inner.loadAccount();
  }

  @override
  Future<void> saveAccount(String t, String p) => inner.saveAccount(t, p);
  @override
  Future<void> clearAccount() async {
    if (failClearAccount) throw StateError('disk');
    await inner.clearAccount();
  }

  @override
  Future<RoundRequest?> loadPending() => inner.loadPending();
  @override
  Future<void> savePending(RoundRequest r) => inner.savePending(r);
  @override
  Future<void> clearPending() async {
    if (failClearPending) throw StateError('disk');
    await inner.clearPending();
  }

  @override
  Future<bool> loadLaPartage() => inner.loadLaPartage();

  @override
  Future<void> saveLaPartage(bool on) => inner.saveLaPartage(on);
  @override
  Future<({int balance, List<int> lastResults})?> loadSnapshot() =>
      inner.loadSnapshot();
  @override
  Future<void> clearSnapshot() => inner.clearSnapshot();
  @override
  Future<void> saveSnapshot(int b, List<int> r) {
    onSaveSnapshot?.call();
    return inner.saveSnapshot(b, r);
  }
}

Future<(FakeServer, FakeAccount, _HookStore)> _signedIn({int? balance}) async {
  final server = FakeServer();
  final store = _HookStore();
  final a = server.createAccount(balance: balance);
  await store.saveAccount(a.token, a.phrase);
  return (server, a, store);
}

ServerGameController? c0;

void main() {
  group('round 2', _round2);

  test('a refusal refresh ignores another tab\'s unacked round', () async {
    final server = FakeServer();
    final store = MemoryAccountStore();
    final a = server.createAccount();
    await store.saveAccount(a.token, a.phrase);
    final c = _open(server, store);
    await c.init();
    c.selectChip(100);
    c.place(BetSpot.straight(17));
    // Another tab spun, so our commitment is stale and its round is unacked.
    server.settleDirect(a, [Bet(BetSpot.straight(1), 10)]);
    expect(a.unacked, isNotNull);

    expect(await c.spin(), isNull);
    expect(c.state.phase, Phase.betting);
    expect(c.needsResume, isFalse);
    expect(c.state.table.total, 100);
    expect(c.state.fairness.nonce, 1);
  });

  test('launching offline shows the last known balance and results', () async {
    final server = FakeServer();
    final store = MemoryAccountStore();
    final a = server.createAccount(balance: 7000);
    await store.saveAccount(a.token, a.phrase);
    await store.saveSnapshot(7000, [5, 12]);
    server.networkDown = true;
    final c = _open(server, store);
    await c.init();
    expect(c.offline, isTrue);
    expect(c.state.balance, 7000);
    expect(c.state.history, [5, 12]);
  });

  test('a fresh offline install keeps the starting balance', () async {
    final server = FakeServer()..networkDown = true;
    final c = _open(server, MemoryAccountStore());
    await c.init();
    expect(c.offline, isTrue);
    expect(c.state.balance, 10000);
  });

  test('sessions, spins and top-ups refresh the snapshot', () async {
    final server = FakeServer();
    final store = MemoryAccountStore();
    final a = server.createAccount();
    await store.saveAccount(a.token, a.phrase);
    final c = _open(server, store);
    await c.init();
    await _pump();
    expect((await store.loadSnapshot())!.balance, 10000);

    c.selectChip(100);
    c.place(BetSpot.straight(17));
    await c.spin();
    await c.finishSpin();
    await _pump();
    final snap = (await store.loadSnapshot())!;
    expect(snap.balance, c.state.balance);
    expect(snap.lastResults, c.state.history);

    await store.clearAccount();
    expect(await store.loadSnapshot(), isNull);
  });

  testWidgets('needsResume turning true after launch opens the sheet once', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final server = FakeServer();
    final store = MemoryAccountStore();
    final a = server.createAccount();
    await store.saveAccount(a.token, a.phrase);
    final c = _open(server, store);
    await tester.runAsync(c.init);
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: TableScreen(
          controller: c,
          readCoachSeen: () async => true,
          writeCoachSeen: () async {},
        ),
      ),
    );
    expect(c.needsResume, isFalse);

    bool sheetOpen() =>
        Navigator.of(tester.element(find.byType(TableScreen))).canPop();

    Future<void> otherTabRound() async {
      await tester.runAsync(() async {
        c.selectChip(10);
        c.place(BetSpot.straight(3));
        server.settleDirect(a, [Bet(BetSpot.straight(3), 10)]);
        server.injectError(ApiErrorCode.roundInProgress, 409, when: isSpin);
        await c.spin();
      });
      expect(c.needsResume, isTrue);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(sheetOpen(), isTrue);
    }

    await otherTabRound();
    // Let the 1.2 s reduced-motion spin run, then continue.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1300)),
    );
    await tester.pump(const Duration(milliseconds: 16));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Next round'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(c.needsResume, isFalse);
    expect(sheetOpen(), isFalse);

    // The guard re-arms: a second flip opens the sheet again.
    server.account.unacked = null;
    await otherTabRound();
  });
}

void _round2() {
  test('link flags stay up until the session is installed', () async {
    final (server, _, store) = await _signedIn();
    server.injectNetworkErrors(5, when: isSession);
    final c = _open(server, store);
    bool? wakingWhileInstalling;
    store.onSaveSnapshot = () => wakingWhileInstalling ??= c.waking;
    await c.init();
    expect(wakingWhileInstalling, isTrue);
    expect(c.waking, isFalse);
    expect(c.offline, isFalse);
    expect(c.connected, isTrue);
  });

  test('the table is ready before the session; spin waits for it', () async {
    final (server, _, store) = await _signedIn();
    final gate = Completer<void>();
    server.onRequest = (r) async {
      if (isSession(r)) await gate.future;
    };
    final c = _open(server, store);
    final f = c.init();
    await _pump();
    expect(c.ready, isTrue);
    expect(c.connected, isFalse);
    c.selectChip(100);
    c.place(BetSpot.straight(17));
    expect(c.state.table.total, 100); // edits stay allowed
    expect(await c.spin(), isNull);
    expect(server.requests.where(isSpin), isEmpty);
    gate.complete();
    await f;
    expect(c.connected, isTrue);
    expect(c.state.table.total, 100);
    expect(await c.spin(), isNotNull);
  });

  testWidgets('the table renders and spin is off before the session', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (server, _, store) = await _signedIn();
    final gate = Completer<void>();
    server.onRequest = (r) async {
      if (isSession(r)) await gate.future;
    };
    final c = _open(server, store);
    late Future<void> init;
    await tester.runAsync(() async {
      init = c.init();
      await _pump();
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(),
        home: TableScreen(
          controller: c,
          readCoachSeen: () async => true,
          writeCoachSeen: () async {},
        ),
      ),
    );
    expect(find.bySemanticsLabel('Balance 10,000'), findsOneWidget);
    c.place(BetSpot.straight(17));
    await tester.pump(const Duration(seconds: 1));
    // Spin is dimmed and shows no countdown while the session is missing.
    expect(find.text('Connecting…'), findsOneWidget);
    expect(find.textContaining('Spin ·'), findsNothing);
    await tester.pump(const Duration(seconds: 25)); // past the auto-spin
    await tester.runAsync(_pump);
    expect(server.requests.where(isSpin), isEmpty);
    await tester.runAsync(() async {
      gate.complete();
      await init;
    });
    await tester.pump();
    expect(c.connected, isTrue);
    // The bet placed earlier is still there; Spin is live with its countdown.
    expect(find.textContaining('Spin ·'), findsOneWidget);
  });

  test('waking follows elapsed time, including slow requests', () async {
    final (server, _, store) = await _signedIn();
    var now = Duration.zero;
    final seen = <bool>[];
    late final ServerGameController c;
    server.onRequest = (r) {
      if (isSession(r)) now += const Duration(seconds: 6); // a slow request
    };
    server.injectNetworkErrors(1, when: isSession);
    c = _open(
      server,
      store,
      clock: () => now,
      sleep: (d) async {
        seen.add(c.waking);
        now += d;
      },
    );
    await c.init();
    expect(seen.first, isTrue); // 6 s of request time already counted
  });

  test('Retry-After is capped at 30 s on a live spin', () async {
    final (server, _, store) = await _signedIn();
    final sleeps = <Duration>[];
    final c = _open(server, store, sleep: (d) async => sleeps.add(d));
    await c.init();
    server.injectError(
      ApiErrorCode.unavailable,
      503,
      retryAfter: const Duration(seconds: 120),
      when: isSpin,
    );
    c.place(BetSpot.straight(17));
    expect(await c.spin(), isNotNull);
    expect(sleeps.first, const Duration(seconds: 30));
  });

  test('a Retry-After beyond the launch budget ends the attempt', () async {
    final (server, _, store) = await _signedIn();
    final sleeps = <Duration>[];
    server.injectError(
      ApiErrorCode.unavailable,
      503,
      retryAfter: const Duration(seconds: 30),
      when: isSession,
    );
    final c = _open(server, store, sleep: (d) async => sleeps.add(d));
    await c.init();
    expect(c.offline, isTrue);
    expect(sleeps, isEmpty);
    expect(server.requests.where(isSession), hasLength(1));
  });

  test('a tampered replay reports once, not again on resume', () async {
    final (server, a, store) = await _signedIn();
    final req = server.requestFor(a, [Bet(BetSpot.straight(17), 100)]);
    await store.savePending(req);
    server.tamper = Tamper.pocket;
    final c = _open(server, store);
    await c.init();
    expect(c.message, 'This spin failed its fairness check.');
    expect(c.messageId, 1);
    expect(c.needsResume, isTrue);
  });

  test('a failing clearPending never hides a result or a refusal', () async {
    final (server, a, store) = await _signedIn();
    store.failClearPending = true;
    final c = _open(server, store);
    await c.init();
    c.selectChip(100);
    c.place(BetSpot.straight(17));
    expect(await c.spin(), isNotNull);
    await c.finishSpin();
    c.nextRound();
    c.place(BetSpot.straight(5));
    a.nonce += 1; // stale on purpose
    expect(await c.spin(), isNull);
    expect(c.message, contains('moved on'));
  });

  test('setClientSeed holds the table for the whole request', () async {
    final (server, _, store) = await _signedIn();
    final c = _open(server, store);
    await c.init();
    c.selectChip(50);
    c.place(BetSpot.straight(9));
    int? spun = -1;
    bool? busy;
    server.onRequest = (r) async {
      if (r.method == 'PUT') {
        busy = c.busy;
        spun = await c.spin();
      }
    };
    expect(await c.setClientSeed('fresh seed'), isTrue);
    expect(busy, isTrue);
    expect(spun, isNull);
    expect(server.requests.where(isSpin), isEmpty);
    expect(c.busy, isFalse);
    expect(c.state.table.total, 50);
    expect(c.state.fairness.clientSeed, 'fresh seed');
  });

  test('La Partage preference returns after a resumed round', () async {
    final (server, a, store) = await _signedIn();
    await store.saveLaPartage(false);
    server.settleDirect(a, [Bet(BetSpot.straight(17), 100)]); // laPartage on
    final c = _open(server, store);
    await c.init();
    expect(c.needsResume, isTrue);
    expect(c.state.laPartage, isTrue); // the round's own
    await c.finishSpin();
    expect(c.state.laPartage, isFalse);
    c.nextRound();
    c.place(BetSpot.straight(1));
    await c.spin();
    expect(
      RoundRequest.fromJson(server.requests.where(isSpin).last.json).laPartage,
      isFalse,
    );
  });

  test('storage failures during connect end offline, still ready', () async {
    final (server, _, store) = await _signedIn();
    store.failLoadAccount = true;
    final c = _open(server, store);
    await c.init();
    expect(c.ready, isTrue);
    expect(c.offline, isTrue);
    expect(c.connected, isFalse);
  });

  test('an older unacked round is acked, not resumed', () async {
    final (server, a, store) = await _signedIn();
    final first = server.settleDirect(a, [Bet(BetSpot.straight(1), 10)]);
    server.settleDirect(a, [Bet(BetSpot.straight(2), 10)]);
    a.unacked = first; // the session reports the older round
    final c = _open(server, store);
    await c.init();
    await _pump();
    expect(c.needsResume, isFalse);
    expect(c.state.phase, Phase.betting);
    expect(c.state.balance, a.balance);
    expect(c.state.fairness.nonce, a.nonce);
    expect(server.acks, contains(first.roundId));
  });

  test('bets placed while the session loads are kept (A)', () async {
    final (server, _, store) = await _signedIn();
    server.onRequest = (r) {
      if (isSession(r)) {
        c0?.selectChip(50);
        c0?.place(BetSpot.straight(9));
      }
    };
    c0 = _open(server, store);
    await c0!.init();
    expect(c0!.state.table.total, 50);
  });

  group('prefs store (B)', () {
    late SharedPreferencesAsync prefs;
    late PrefsAccountStore store;
    setUp(() {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      prefs = SharedPreferencesAsync();
      store = PrefsAccountStore(prefs: prefs);
    });

    test('a snapshot with a non-int result reads as null', () async {
      await prefs.setString(
        'tableside.snapshot',
        jsonEncode({
          'balance': 5,
          'lastResults': [5, 'bad'],
        }),
      );
      expect(await store.loadSnapshot(), isNull);
    });

    test('keys holding the wrong type read as unreadable', () async {
      await prefs.setInt('tableside.snapshot', 3);
      await prefs.setInt('tableside.pending', 3);
      await prefs.setString('tableside.laPartage', 'x');
      await prefs.setInt('tableside.account', 1);
      expect(await store.loadSnapshot(), isNull);
      expect(await store.loadPending(), isNull);
      expect(await prefs.containsKey('tableside.pending'), isFalse);
      expect(await store.loadLaPartage(), isTrue);
      expect(await store.loadAccount(), isNull);
    });

    test('token and phrase are one record', () async {
      await store.saveAccount('tok', 'a b c');
      final raw = await prefs.getString('tableside.account');
      expect(jsonDecode(raw!), {'token': 'tok', 'phrase': 'a b c'});
      expect(await store.loadAccount(), (token: 'tok', phrase: 'a b c'));
      await store.clearAccount();
      expect(await store.loadAccount(), isNull);
    });
  });

  test('a resumed round keeps the session balance and history (C)', () async {
    final (server, a, store) = await _signedIn();
    final res = server.settleDirect(a, [Bet(BetSpot.straight(17), 100)]);
    a.balance = 777; // a top-up elsewhere changed it
    final c = _open(server, store);
    await c.init();
    expect(c.needsResume, isTrue);
    await c.finishSpin();
    expect(c.state.balance, 777);
    expect(c.state.history, [res.pocket]);
    expect(c.state.fairness.nonce, a.nonce);
    expect(c.state.fairness.commitment, a.commitment);
    expect(c.state.rounds, hasLength(1));
    c.nextRound();
    c.place(BetSpot.straight(1));
    expect(await c.spin(), isNotNull);
  });

  testWidgets('waking shows at 5 s while a request is still in flight (D)', (
    tester,
  ) async {
    final (server, _, store) = await _signedIn();
    final gate = Completer<void>();
    server.onRequest = (r) async {
      if (isSession(r)) await gate.future;
    };
    final c = _open(server, store);
    final init = c.init();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(c.waking, isFalse);
    await tester.pump(const Duration(seconds: 2));
    expect(c.waking, isTrue);
    gate.complete();
    await tester.pump();
    await init;
    expect(c.waking, isFalse);
    expect(c.connected, isTrue);
  });

  test(
    'a disposed controller stops retrying and keeps the pending (F)',
    () async {
      final (server, _, store) = await _signedIn();
      late final ServerGameController c;
      c = _open(server, store, sleep: (_) async => c.dispose());
      await c.init();
      c.place(BetSpot.straight(17));
      server.networkDown = true;
      final before = server.requests.length;
      expect(await c.spin(), isNull);
      expect(server.requests.length, before + 1);
      expect(await store.loadPending(), isNotNull);
    },
  );

  test(
    'an expired token whose record cannot be cleared is replaced (G)',
    () async {
      final (server, _, store) = await _signedIn();
      store.failClearAccount = true;
      server.wipeAccounts();
      final c = _open(server, store);
      await c.init();
      expect(server.devicesCreated, 1);
      expect(c.connected, isTrue);
      expect(c.message, contains('expired'));
    },
  );

  test(
    'a resumed round that differs from the replay is verified (H)',
    () async {
      final (server, a, store) = await _signedIn();
      await store.savePending(
        server.requestFor(a, [Bet(BetSpot.straight(17), 100)]),
      );
      server.onRequest = (r) {
        final u = a.unacked;
        if (isSession(r) && u != null) {
          a.unacked = RoundResponse.fromJson({
            ...u.toJson(),
            'pocket': (u.pocket + 1) % 37,
          });
        }
      };
      final c = _open(server, store);
      await c.init();
      expect(c.needsResume, isTrue);
      expect(c.message, 'This spin failed its fairness check.');
    },
  );
}
