import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roulette_app/app.dart';
import 'package:roulette_app/net/account_store.dart';
import 'package:roulette_app/net/api_client.dart';
import 'package:roulette_app/state/game_controller.dart';
import 'package:roulette_app/state/game_store.dart';
import 'package:roulette_app/table/table_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../server/fake_server.dart';

// Brief P3-B acceptance 1, 2, 6, 7: the 18+ gate in the root app.
// ASSUMPTION: RouletteApp takes the game controller as `controller:` so the
// gate can offer "I have a recovery phrase" and Delete my data can reset it.

late SharedPreferencesAsync _prefs;

void _freshPrefs([Map<String, Object> seed = const {}]) {
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.withData(seed);
  _prefs = SharedPreferencesAsync();
}

void _size(WidgetTester tester) {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _settle(WidgetTester tester, [int rounds = 3]) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 300));
  }
}

const _gateBody =
    'Tableside is a roulette simulation for adults (18+). '
    'Play chips only. No real money, no prizes.';

Future<GameController> _local(WidgetTester tester) async {
  final c = GameController(MemoryGameStore());
  addTearDown(c.dispose);
  await c.init();
  return c;
}

Widget _app(GameController c) => RouletteApp(
  controller: c,
  home: TableScreen(controller: c),
);

Future<bool?> _ageOk(WidgetTester tester) async {
  final v = await tester.runAsync<bool?>(
    () => _prefs.getBool('tableside.ageOk'),
  );
  return v;
}

void main() {
  setUp(_freshPrefs);

  group('first launch gate', () {
    testWidgets('shows the gate copy, 18 button and Leave', (tester) async {
      _size(tester);
      final c = await _local(tester);
      await tester.pumpWidget(_app(c));
      await _settle(tester);

      expect(find.text('Roulette'), findsOneWidget);
      expect(find.text(_gateBody), findsOneWidget);
      expect(find.text("I'm 18 or older"), findsOneWidget);
      expect(find.text('Leave'), findsOneWidget);
      expect(find.text('Start playing'), findsNothing);
      expect(find.byKey(const Key('cell-17')), findsNothing);
      // Local mode: no recovery entry.
      expect(find.text('I have a recovery phrase'), findsNothing);
    });

    testWidgets("I'm 18 or older stores tableside.ageOk and opens the table", (
      tester,
    ) async {
      _size(tester);
      final c = await _local(tester);
      await tester.pumpWidget(_app(c));
      await _settle(tester);

      await tester.tap(find.text("I'm 18 or older"));
      await _settle(tester);

      expect(await _ageOk(tester), isTrue);
      expect(find.byKey(const Key('cell-17')), findsOneWidget);
    });

    testWidgets('a relaunch with the acknowledgement skips the gate', (
      tester,
    ) async {
      _size(tester);
      _freshPrefs({'tableside.ageOk': true});
      final c = await _local(tester);
      await tester.pumpWidget(_app(c));
      await _settle(tester);

      expect(find.text("I'm 18 or older"), findsNothing);
      expect(find.byKey(const Key('cell-17')), findsOneWidget);
    });

    testWidgets('the old roulette.introSeen key does not skip the gate', (
      tester,
    ) async {
      _size(tester);
      _freshPrefs({'roulette.introSeen': true});
      final c = await _local(tester);
      await tester.pumpWidget(_app(c));
      await _settle(tester);
      expect(find.text("I'm 18 or older"), findsOneWidget);
    });
  });

  group('Leave', () {
    testWidgets('shows the adults-only screen, Back returns, nothing stored', (
      tester,
    ) async {
      _size(tester);
      final c = await _local(tester);
      await tester.pumpWidget(_app(c));
      await _settle(tester);

      await tester.tap(find.text('Leave'));
      await _settle(tester);
      expect(find.text('Tableside is for adults only.'), findsOneWidget);
      expect(find.text("I'm 18 or older"), findsNothing);
      expect(await _ageOk(tester), isNull);

      await tester.tap(find.text('Back'));
      await _settle(tester);
      expect(find.text("I'm 18 or older"), findsOneWidget);
      expect(find.text('Tableside is for adults only.'), findsNothing);
      expect(await _ageOk(tester), isNull);
    });
  });

  group('server mode gate', () {
    Future<(ServerGameController, FakeServer, MemoryAccountStore, FakeAccount)>
    server(WidgetTester tester) async {
      final fake = FakeServer();
      final store = MemoryAccountStore();
      final a = fake.createAccount();
      await store.saveAccount(a.token, a.phrase);
      final c = ServerGameController(
        api: TablesideApi(
          Uri.parse('https://tableside.test'),
          client: fake.client,
        ),
        accounts: store,
        sleep: (_) async {},
      );
      addTearDown(c.dispose);
      await c.init();
      return (c, fake, store, a);
    }

    testWidgets('a successful restore from the gate passes the gate', (
      tester,
    ) async {
      _size(tester);
      final (c, fake, store, _) = await server(tester);
      final other = fake.createAccount(balance: 7777);
      await tester.pumpWidget(_app(c));
      await _settle(tester);

      expect(find.text('I have a recovery phrase'), findsOneWidget);
      await tester.tap(find.text('I have a recovery phrase'));
      await _settle(tester);
      expect(
        find.text("By restoring you confirm you're 18 or older."),
        findsOneWidget,
      );

      await tester.enterText(find.byType(TextField).last, other.phrase);
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Restore'));
      await _settle(tester, 5);

      expect((await store.loadAccount())!.phrase, other.phrase);
      expect(c.state.balance, 7777);
      expect(await _ageOk(tester), isTrue);
      expect(find.text("I'm 18 or older"), findsNothing);
      expect(find.byKey(const Key('cell-17')), findsOneWidget);
    });

    testWidgets('a failed restore does not pass the gate', (tester) async {
      _size(tester);
      final (c, _, _, _) = await server(tester);
      await tester.pumpWidget(_app(c));
      await _settle(tester);
      await tester.tap(find.text('I have a recovery phrase'));
      await _settle(tester);

      await tester.enterText(find.byType(TextField).last, 'one two three');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Restore'));
      await _settle(tester);

      expect(find.text('Enter all 12 words.'), findsOneWidget);
      expect(await _ageOk(tester), isNot(true));
      expect(find.byKey(const Key('cell-17')), findsNothing);
    });
  });

  group('Delete my data returns to the gate', () {
    Future<void> deleteFlow(WidgetTester tester) async {
      await tester.tap(find.byTooltip('Settings'));
      await _settle(tester);
      await tester.scrollUntilVisible(
        find.text('Delete my data'),
        80,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.text('Delete my data'));
      await _settle(tester);
      await tester.tap(find.widgetWithText(TextButton, 'Delete'));
      await _settle(tester, 5);
    }

    testWidgets('local mode: game reset and the gate is shown', (tester) async {
      _size(tester);
      _freshPrefs({'tableside.ageOk': true});
      final c = await _local(tester);
      await tester.pumpWidget(_app(c));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('cell-17')));
      await tester.pump();

      await deleteFlow(tester);

      expect(find.text("I'm 18 or older"), findsOneWidget);
      expect(await _ageOk(tester), isNot(true));
      expect(c.state.table.stacks, isEmpty);
      expect(c.state.balance, 10000);
    });

    testWidgets('server mode: DELETE sent, keys wiped, gate shown', (
      tester,
    ) async {
      _size(tester);
      _freshPrefs({'tableside.ageOk': true, 'tableside.autoSpin': false});
      final fake = FakeServer();
      final store = MemoryAccountStore();
      final a = fake.createAccount();
      await store.saveAccount(a.token, a.phrase);
      final c = ServerGameController(
        api: TablesideApi(
          Uri.parse('https://tableside.test'),
          client: fake.client,
        ),
        accounts: store,
        sleep: (_) async {},
      );
      addTearDown(c.dispose);
      await c.init();
      await tester.pumpWidget(_app(c));
      await _settle(tester);

      await deleteFlow(tester);

      expect(fake.requests.where((r) => r.method == 'DELETE'), hasLength(1));
      expect(await store.loadAccount(), isNull);
      expect(
        await tester.runAsync(() => _prefs.getBool('tableside.autoSpin')),
        isNull,
      );
      expect(await _ageOk(tester), isNot(true));
      expect(find.text("I'm 18 or older"), findsOneWidget);
    });

    testWidgets('server network failure: nothing wiped, still on the table', (
      tester,
    ) async {
      _size(tester);
      _freshPrefs({'tableside.ageOk': true});
      final fake = FakeServer();
      final store = MemoryAccountStore();
      final a = fake.createAccount();
      await store.saveAccount(a.token, a.phrase);
      final c = ServerGameController(
        api: TablesideApi(
          Uri.parse('https://tableside.test'),
          client: fake.client,
        ),
        accounts: store,
        sleep: (_) async {},
      );
      addTearDown(c.dispose);
      await c.init();
      fake.injectNetworkErrors(1000, when: (r) => r.method == 'DELETE');
      await tester.pumpWidget(_app(c));
      await _settle(tester);

      await deleteFlow(tester);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(await store.loadAccount(), isNotNull);
      expect(await _ageOk(tester), isTrue);
      expect(find.text("I'm 18 or older"), findsNothing);
    });
  });
}
