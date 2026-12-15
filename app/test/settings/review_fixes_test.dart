import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roulette_app/app.dart';
import 'package:roulette_app/net/account_store.dart';
import 'package:roulette_app/net/api_client.dart';
import 'package:roulette_app/settings/settings_store.dart';
import 'package:roulette_engine/roulette_engine.dart';
import 'package:roulette_protocol/roulette_protocol.dart';
import 'package:roulette_app/state/game_controller.dart';
import 'package:roulette_app/state/game_store.dart';
import 'package:roulette_app/table/table_screen.dart';
import 'package:roulette_app/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../server/fake_server.dart';

// Review fixes: exclusive restore and delete, idempotent init, store order,
// and a stored auto-spin value that never overrides a choice made this session.

bool _isRecover(Recorded r) => r.path == '/v1/devices/recover';

ServerGameController _open(FakeServer server, AccountStore store) {
  final c = ServerGameController(
    api: TablesideApi(
      Uri.parse('https://tableside.test'),
      client: server.client,
    ),
    accounts: store,
    sleep: (_) async {},
  );
  addTearDown(c.dispose);
  return c;
}

Future<void> _settle(WidgetTester tester, [int rounds = 3]) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 300));
  }
}

void _size(WidgetTester tester) {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// A settings store with hooks for the reads and clear.
final class _HookSettings implements SettingsStore {
  _HookSettings({this.failClear = false, this.autoSpinRead});

  final bool failClear;
  final Future<bool?>? autoSpinRead;
  final MemorySettingsStore inner = MemorySettingsStore(ageOk: true);

  @override
  Future<bool> loadAgeOk() => inner.loadAgeOk();
  @override
  Future<void> saveAgeOk(bool ok) => inner.saveAgeOk(ok);
  @override
  Future<bool?> loadAutoSpin() => autoSpinRead ?? inner.loadAutoSpin();
  @override
  Future<void> saveAutoSpin(bool on) => inner.saveAutoSpin(on);
  @override
  Future<double?> loadTextScale() => inner.loadTextScale();
  @override
  Future<void> saveTextScale(double? factor) => inner.saveTextScale(factor);
  @override
  Future<void> clear() async {
    if (failClear) throw StateError('disk');
    await inner.clear();
  }
}

/// An account store whose pending-round read can throw or change over time.
final class _PendStore implements AccountStore {
  _PendStore(this.inner);
  final MemoryAccountStore inner;

  /// Reads of the pending round so far, and what each one returns.
  int reads = 0;
  RoundRequest? Function(int read)? onRead;
  bool failRead = false;

  @override
  Future<RoundRequest?> loadPending() async {
    reads++;
    if (failRead) throw StateError('disk');
    return onRead?.call(reads) ?? await inner.loadPending();
  }

  @override
  Future<({String token, String phrase})?> loadAccount() => inner.loadAccount();
  @override
  Future<void> saveAccount(String t, String p) => inner.saveAccount(t, p);
  @override
  Future<void> clearAccount() => inner.clearAccount();
  @override
  Future<void> savePending(RoundRequest r) => inner.savePending(r);
  @override
  Future<void> clearPending() => inner.clearPending();
  @override
  Future<bool> loadLaPartage() => inner.loadLaPartage();
  @override
  Future<void> saveLaPartage(bool on) => inner.saveLaPartage(on);
  @override
  Future<({int balance, List<int> lastResults})?> loadSnapshot() =>
      inner.loadSnapshot();
  @override
  Future<void> saveSnapshot(int b, List<int> r) => inner.saveSnapshot(b, r);
  @override
  Future<void> clearSnapshot() => inner.clearSnapshot();
}

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test('a second restore while one is pending sends one request', () async {
    final server = FakeServer();
    final store = MemoryAccountStore();
    final mine = server.createAccount();
    await store.saveAccount(mine.token, mine.phrase);
    final other = server.createAccount(balance: 7777);
    final c = _open(server, store);
    await c.init();

    final gate = Completer<void>();
    server.onRequest = (r) async {
      if (_isRecover(r)) await gate.future;
    };
    final first = c.restore(other.phrase);
    await Future<void>.delayed(Duration.zero);
    expect(await c.restore(other.phrase), isFalse);
    expect(await c.deleteData(), isFalse);
    gate.complete();
    expect(await first, isTrue);
    expect(server.requests.where(_isRecover), hasLength(1));
  });

  test('init is a no-op once connected: no second session fetch', () async {
    final server = FakeServer();
    final store = MemoryAccountStore();
    final mine = server.createAccount();
    await store.saveAccount(mine.token, mine.phrase);
    final other = server.createAccount(balance: 7777);
    final c = _open(server, store);
    await c.init();

    expect(await c.restore(other.phrase), isTrue);
    final sessions = server.requests.where(isSession).length;
    await c.init(); // what the app does after a gate restore
    expect(server.requests.where(isSession).length, sessions);
    expect(c.state.balance, 7777);
  });

  test('restore before init lets init load the session once', () async {
    final server = FakeServer();
    final store = MemoryAccountStore();
    final other = server.createAccount(balance: 7777);
    final c = _open(server, store);

    expect(await c.restore(other.phrase), isTrue);
    expect(server.requests.where(isSession), isEmpty);
    await c.init();
    await c.init();
    expect(server.requests.where(isSession), hasLength(1));
    expect(server.devicesCreated, 0);
    expect(c.state.balance, 7777);
  });

  test('SettingsStore.clear removes the gate flag', () async {
    final prefs = SharedPreferencesAsync();
    await prefs.setBool('tableside.ageOk', true);
    await prefs.setBool('tableside.autoSpin', false);
    await PrefsSettingsStore(prefs: prefs).clear();
    expect(await prefs.getBool('tableside.ageOk'), isNull);
    expect(await prefs.getBool('tableside.autoSpin'), isNull);
  });

  testWidgets('a pending restore cannot be dismissed', (tester) async {
    _size(tester);
    final server = FakeServer();
    final store = MemoryAccountStore();
    final mine = server.createAccount();
    await store.saveAccount(mine.token, mine.phrase);
    final other = server.createAccount(balance: 7777);
    final c = _open(server, store);
    await c.init();
    final gate = Completer<void>();
    server.onRequest = (r) async {
      if (_isRecover(r)) await gate.future;
    };

    await tester.pumpWidget(
      RouletteApp(
        controller: c,
        settings: MemorySettingsStore(ageOk: false),
        home: TableScreen(controller: c),
      ),
    );
    await _settle(tester);
    await tester.tap(find.text('I have a recovery phrase'));
    await _settle(tester);
    await tester.enterText(find.byType(TextField).last, other.phrase);
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Restore'));
    await _settle(tester);

    // Back button, scrim tap and the Cancel button all do nothing.
    await tester.binding.handlePopRoute();
    await _settle(tester);
    await tester.tapAt(const Offset(195, 20));
    await _settle(tester);
    expect(find.widgetWithText(TextButton, 'Cancel'), findsOneWidget);
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Cancel'))
          .onPressed,
      isNull,
    );
    expect(find.text('Use a recovery phrase'), findsOneWidget);

    gate.complete();
    await _settle(tester, 6);
    expect(find.text('Use a recovery phrase'), findsNothing);
    expect(c.recoveryPhrase, other.phrase);
  });

  testWidgets(
    'delete with a failing settings clear still returns to the gate',
    (tester) async {
      _size(tester);
      final c = GameController(MemoryGameStore());
      addTearDown(c.dispose);
      await c.init();
      await tester.pumpWidget(
        RouletteApp(
          controller: c,
          settings: _HookSettings(failClear: true),
          home: TableScreen(controller: c),
        ),
      );
      await _settle(tester);
      await tester.tap(find.byTooltip('Settings'));
      await _settle(tester);
      await tester.tap(find.text('Delete my data'));
      await _settle(tester);
      await tester.tap(find.widgetWithText(TextButton, 'Delete'));
      await _settle(tester, 5);

      expect(find.text("I'm 18 or older"), findsOneWidget);
      expect(find.text("Some settings couldn't be cleared."), findsOneWidget);
    },
  );

  testWidgets(
    'a stored auto-spin value never overrides a choice this session',
    (tester) async {
      _size(tester);
      final c = GameController(MemoryGameStore());
      addTearDown(c.dispose);
      await c.init();
      final slow = Completer<bool?>();
      final settings = _HookSettings(autoSpinRead: slow.future);
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: TableScreen(controller: c, settings: settings),
        ),
      );
      await _settle(tester);
      await tester.tap(find.byTooltip('Settings'));
      await _settle(tester);
      // The player turns it off before the stored value (on) arrives.
      await tester.tap(find.byType(Switch));
      await _settle(tester);
      slow.complete(true);
      await _settle(tester);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
      await tester.tap(find.byTooltip('Close'));
      await _settle(tester);
      await tester.tap(find.byTooltip('Settings'));
      await _settle(tester);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    },
  );

  group('review round 2', () {
    Future<(FakeServer, _PendStore, FakeAccount, FakeAccount)> rig() async {
      final server = FakeServer();
      final store = _PendStore(MemoryAccountStore());
      final mine = server.createAccount();
      await store.saveAccount(mine.token, mine.phrase);
      return (server, store, mine, server.createAccount(balance: 7777));
    }

    test('an unreadable pending round refuses restore and delete', () async {
      final (server, store, _, other) = await rig();
      final c = _open(server, store);
      await c.init();
      store.failRead = true;
      server.requests.clear();

      expect(await c.restore(other.phrase), isFalse);
      expect(c.message, 'Finish this round first.');
      expect(await c.deleteData(), isFalse);
      expect(server.requests, isEmpty);
    });

    test('a round left during the wait is rechecked after it', () async {
      final (server, store, _, other) = await rig();
      final c = _open(server, store);
      await c.init();
      final req = server.requestFor(server.createAccount(), [
        Bet(BetSpot.straight(17), 10),
      ]);
      // The first look finds nothing; the look after the wait finds a round.
      store.onRead = (n) => n >= 2 ? req : null;
      store.reads = 0;
      server.requests.clear();

      expect(await c.restore(other.phrase), isFalse);
      expect(c.message, 'Finish this round first.');
      expect(server.requests.where(_isRecover), isEmpty);
    });

    testWidgets('a connection failing during a restore arms no reconnect', (
      tester,
    ) async {
      final (server, store, _, _) = await rig();
      server.onRequest = (r) async {
        if (isSession(r)) {
          await Future<void>.delayed(const Duration(seconds: 1));
          throw StateError('down');
        }
      };
      final c = _open(server, store);
      unawaited(c.init());
      await tester.pump();
      var done = false;
      unawaited(
        c
            .restore(
              'one two three four five six seven eight nine ten '
              'eleven twelve',
            )
            .then((_) => done = true),
      );
      for (var i = 0; i < 200 && !done; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(done, isTrue);
      final sessions = server.requests.where(isSession).length;
      await tester.pump(const Duration(seconds: 60));
      expect(server.requests.where(isSession).length, sessions);
    });

    testWidgets('Recovery phrase is disabled until the phrase is known', (
      tester,
    ) async {
      _size(tester);
      final server = FakeServer();
      var down = true;
      server.onRequest = (r) async {
        if (down) throw StateError('down');
      };
      final c = _open(server, MemoryAccountStore());
      // Offline with no account yet: ready, but no phrase.
      await tester.runAsync(c.init);
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: TableScreen(controller: c, settings: MemorySettingsStore()),
        ),
      );
      await _settle(tester);
      await tester.tap(find.byTooltip('Settings'));
      await _settle(tester);
      expect(find.text('Loading\u2026'), findsOneWidget);
      await tester.tap(find.text('Recovery phrase'));
      await _settle(tester);
      expect(find.text('Show phrase'), findsNothing);

      down = false;
      await tester.runAsync(c.retry);
      await _settle(tester);
      expect(find.text('Loading\u2026'), findsNothing);
      await tester.tap(find.text('Recovery phrase'));
      await _settle(tester);
      expect(find.text('Show phrase'), findsOneWidget);
    });
  });
}
