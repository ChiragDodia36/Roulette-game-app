import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roulette_app/net/account_store.dart';
import 'package:roulette_app/net/api_client.dart';
import 'package:roulette_app/settings/settings_sheet.dart';
import 'package:roulette_app/settings/settings_store.dart';
import 'package:roulette_app/state/game_controller.dart';
import 'package:roulette_app/state/game_store.dart';
import 'package:roulette_app/table/table_screen.dart';
import 'package:roulette_app/theme/app_theme.dart';
import 'package:roulette_engine/roulette_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../server/fake_server.dart';

// Brief P3-B acceptance 3, 4, 5, 7, 8: the settings sheet on the table screen.
// Settings live on SharedPreferencesAsync (in memory here) under
// `tableside.autoSpin` and `tableside.ageOk`.

const _words12 =
    'one two three four five six seven eight nine ten eleven twelve';

late SharedPreferencesAsync _prefs;

void _freshPrefs([Map<String, Object> seed = const {}]) {
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.withData(seed);
  _prefs = SharedPreferencesAsync();
}

Widget _app(
  GameController c, {
  Duration Function()? clock,
  bool accessibleNavigation = false,
}) => MaterialApp(
  theme: appTheme(),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(
      disableAnimations: true,
      accessibleNavigation: accessibleNavigation,
    ),
    child: child!,
  ),
  home: TableScreen(
    controller: c,
    clock: clock,
    settings: PrefsSettingsStore(prefs: _prefs),
    // Round one has no countdown; these tests are about later rounds.
    readCoachSeen: () async => true,
    writeCoachSeen: () async {},
  ),
);

Duration Function() _clockOf(WidgetTester tester) {
  final origin = tester.binding.clock.now();
  return () => tester.binding.clock.now().difference(origin);
}

void _size(WidgetTester tester) {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Lets real async work (prefs, the mock HTTP client) finish, then rebuilds.
Future<void> _settle(WidgetTester tester, [int rounds = 3]) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<GameController> _local(WidgetTester tester) async {
  final c = GameController(MemoryGameStore());
  addTearDown(c.dispose);
  await c.init();
  return c;
}

final class _Srv {
  _Srv(this.server, this.store, this.c, this.account);
  final FakeServer server;
  final MemoryAccountStore store;
  final ServerGameController c;
  final FakeAccount account;
}

Future<_Srv> _server(WidgetTester tester, {int? balance}) async {
  final server = FakeServer();
  final store = MemoryAccountStore();
  final a = server.createAccount(balance: balance);
  await store.saveAccount(a.token, a.phrase);
  final c = ServerGameController(
    api: TablesideApi(
      Uri.parse('https://tableside.test'),
      client: server.client,
    ),
    accounts: store,
    sleep: (_) async {},
  );
  addTearDown(c.dispose);
  await c.init();
  return _Srv(server, store, c, a);
}

Future<void> _openSettings(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Settings'));
  await _settle(tester);
}

Future<void> _scrollTo(WidgetTester tester, Finder f) async {
  await tester.scrollUntilVisible(
    f,
    80,
    scrollable: find.byType(Scrollable).last,
  );
}

final _spinCountdown = find.textContaining(RegExp(r'Spin · \d+s'));

void main() {
  setUp(_freshPrefs);

  group('web links', () {
    Future<List<Uri>> open(WidgetTester tester, {bool ok = true}) async {
      _size(tester);
      final opened = <Uri>[];
      final before = openPage;
      openPage = (u) async {
        opened.add(u);
        return ok;
      };
      addTearDown(() => openPage = before);
      final c = await _local(tester);
      await tester.pumpWidget(_app(c));
      await _settle(tester);
      await _openSettings(tester);
      return opened;
    }

    testWidgets('Privacy, Terms and FAQ rows open their pages', (tester) async {
      final opened = await open(tester);
      for (final (title, path) in [
        ('Privacy', '/privacy'),
        ('Terms', '/terms'),
        ('FAQ', '/faq'),
      ]) {
        await _scrollTo(tester, find.text(title));
        expect(tester.getSize(find.text(title)).height, greaterThan(0));
        final row = find.ancestor(
          of: find.text(title),
          matching: find.byType(InkWell),
        );
        expect(tester.getSize(row.first).height, greaterThanOrEqualTo(44));
        await tester.tap(find.text(title));
        await tester.pump();
        expect(
          opened.last,
          Uri.parse('https://tableside-roulette.vercel.app$path'),
        );
      }
      expect(opened, hasLength(3));
      expect(find.text("Couldn't open the page"), findsNothing);
    });

    testWidgets('the rows read as links', (tester) async {
      await open(tester);
      await _scrollTo(tester, find.text('Privacy'));
      final handle = tester.ensureSemantics();
      final node = tester.getSemantics(find.text('Privacy'));
      expect(node.flagsCollection.isLink, isTrue);
      expect(node.hint, 'Opens in your browser');
      handle.dispose();
    });

    testWidgets('a page that cannot open says so', (tester) async {
      await open(tester, ok: false);
      await _scrollTo(tester, find.text('FAQ'));
      await tester.ensureVisible(find.text('FAQ'));
      await tester.pump();
      await tester.tap(find.text('FAQ'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text("Couldn't open the page"), findsWidgets);
      await tester.pump(const Duration(seconds: 5));
    });
  });

  group('auto-spin setting', () {
    testWidgets('on: the countdown starts after the first bet', (tester) async {
      _size(tester);
      _freshPrefs({'tableside.autoSpin': true});
      final c = await _local(tester);
      await tester.pumpWidget(_app(c, clock: _clockOf(tester)));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('cell-17')));
      await tester.pump();
      expect(find.text('Spin · 20s'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 400)); // betting save
    });

    testWidgets('off: no countdown after a bet', (tester) async {
      _size(tester);
      _freshPrefs({'tableside.autoSpin': false});
      final c = await _local(tester);
      await tester.pumpWidget(_app(c, clock: _clockOf(tester)));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('cell-17')));
      await tester.pump();
      expect(_spinCountdown, findsNothing);
      await tester.pump(const Duration(seconds: 25));
      expect(_spinCountdown, findsNothing);
      expect(c.state.phase, Phase.betting, reason: 'must not auto-spin');
    });

    testWidgets('unset defaults to on', (tester) async {
      _size(tester);
      final c = await _local(tester);
      await tester.pumpWidget(_app(c, clock: _clockOf(tester)));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('cell-17')));
      await tester.pump();
      expect(find.text('Spin · 20s'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 400)); // betting save
    });

    testWidgets('unset defaults to off with accessible navigation', (
      tester,
    ) async {
      _size(tester);
      final c = await _local(tester);
      await tester.pumpWidget(
        _app(c, clock: _clockOf(tester), accessibleNavigation: true),
      );
      await _settle(tester);
      await tester.tap(find.byKey(const Key('cell-17')));
      await tester.pump();
      expect(_spinCountdown, findsNothing);
      await tester.pump(const Duration(milliseconds: 400)); // betting save
    });

    testWidgets('an explicit choice beats the accessibility default', (
      tester,
    ) async {
      _size(tester);
      _freshPrefs({'tableside.autoSpin': true});
      final c = await _local(tester);
      await tester.pumpWidget(
        _app(c, clock: _clockOf(tester), accessibleNavigation: true),
      );
      await _settle(tester);
      await tester.tap(find.byKey(const Key('cell-17')));
      await tester.pump();
      expect(find.text('Spin · 20s'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 400)); // betting save
    });

    testWidgets('the switch in the sheet saves tableside.autoSpin', (
      tester,
    ) async {
      _size(tester);
      final c = await _local(tester);
      await tester.pumpWidget(_app(c));
      await _settle(tester);
      await _openSettings(tester);
      expect(find.text('Auto-spin'), findsOneWidget);
      expect(find.text('Spins 20 s after your first bet.'), findsOneWidget);
      expect(tester.widget<Switch>(find.byType(Switch).first).value, isTrue);

      await tester.tap(find.byType(Switch).first);
      await _settle(tester);

      expect(tester.widget<Switch>(find.byType(Switch).first).value, isFalse);
      expect(
        await tester.runAsync(() => _prefs.getBool('tableside.autoSpin')),
        isFalse,
      );
    });
  });

  group('settings sheet rows', () {
    testWidgets('local mode: no Your account section', (tester) async {
      _size(tester);
      final c = await _local(tester);
      await tester.pumpWidget(_app(c));
      await _settle(tester);
      await _openSettings(tester);

      for (final t in [
        'Play',
        'Lucky phrase',
        'Data',
        'Delete my data',
        'About',
      ]) {
        await _scrollTo(tester, find.text(t));
        expect(find.text(t), findsOneWidget, reason: t);
      }
      expect(find.text('Your account'), findsNothing);
      expect(find.text('Recovery phrase'), findsNothing);
      expect(find.text('Use a recovery phrase'), findsNothing);
    });

    testWidgets('server mode shows the account section', (tester) async {
      _size(tester);
      final s = await _server(tester);
      await tester.pumpWidget(_app(s.c));
      await _settle(tester);
      await _openSettings(tester);
      await _scrollTo(tester, find.text('Use a recovery phrase'));
      expect(find.text('Your account'), findsOneWidget);
      expect(find.text('Recovery phrase'), findsOneWidget);
      expect(find.text('Use a recovery phrase'), findsOneWidget);
    });

    testWidgets('about: version, licences and the footer', (tester) async {
      _size(tester);
      final c = await _local(tester);
      await tester.pumpWidget(_app(c));
      await _settle(tester);
      await _openSettings(tester);
      await _scrollTo(
        tester,
        find.text('Play chips only. No real money, no prizes.'),
      );
      expect(find.text('Version'), findsOneWidget);
      expect(find.text('0.1.0'), findsOneWidget);
      expect(find.text('Licences'), findsOneWidget);
      expect(
        find.text('Play chips only. No real money, no prizes.'),
        findsOneWidget,
      );
    });

    testWidgets('lucky phrase row shows the current client seed', (
      tester,
    ) async {
      _size(tester);
      final c = await _local(tester);
      await tester.pumpWidget(_app(c));
      await _settle(tester);
      await _openSettings(tester);
      expect(find.text(c.state.fairness.clientSeed), findsWidgets);
    });
  });

  group('recovery phrase sheet', () {
    late List<MethodCall> clip;
    setUp(() {
      clip = [];
    });

    void mockClipboard(WidgetTester tester) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') clip.add(call);
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
    }

    Future<_Srv> open(WidgetTester tester) async {
      _size(tester);
      final s = await _server(tester);
      await tester.pumpWidget(_app(s.c));
      await _settle(tester);
      await _openSettings(tester);
      await tester.tap(find.text('Recovery phrase'));
      await _settle(tester);
      return s;
    }

    testWidgets('words stay hidden until Show phrase', (tester) async {
      final s = await open(tester);
      final words = s.account.phrase.split(' ').toSet();
      for (final w in words) {
        expect(find.text(w), findsNothing, reason: 'hidden: $w');
        expect(find.textContaining(s.account.phrase), findsNothing);
      }
      await tester.tap(find.text('Show phrase'));
      await _settle(tester);
      for (final w in words) {
        expect(find.textContaining(w), findsWidgets, reason: 'shown: $w');
      }
      expect(find.textContaining('Write these 12 words down.'), findsOneWidget);
    });

    testWidgets('shows twelve numbered entries', (tester) async {
      await open(tester);
      await tester.tap(find.text('Show phrase'));
      await _settle(tester);
      for (var i = 1; i <= 12; i++) {
        expect(
          find.textContaining(RegExp('^$i\\b')),
          findsWidgets,
          reason: '$i',
        );
      }
    });

    testWidgets(
      'Copy puts the exact phrase on the clipboard, then says Copied',
      (tester) async {
        mockClipboard(tester);
        final s = await open(tester);
        await tester.tap(find.text('Show phrase'));
        await _settle(tester);

        await tester.tap(find.text('Copy'));
        await tester.pump();

        expect(clip, hasLength(1));
        expect((clip.single.arguments as Map)['text'], s.account.phrase);
        expect(find.text('Copied'), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 2100));
        expect(find.text('Copied'), findsNothing);
        expect(find.text('Copy'), findsOneWidget);
      },
    );
  });

  group('restore sheet', () {
    Future<void> openRestore(WidgetTester tester) async {
      await _openSettings(tester);
      await _scrollTo(tester, find.text('Use a recovery phrase'));
      await tester.tap(find.text('Use a recovery phrase'));
      await _settle(tester);
    }

    Future<void> submit(WidgetTester tester, String text) async {
      await tester.enterText(find.byType(TextField).last, text);
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Restore'));
      await _settle(tester, 4);
    }

    testWidgets('field has its hint, no autocorrect, no suggestions', (
      tester,
    ) async {
      _size(tester);
      final s = await _server(tester);
      await tester.pumpWidget(_app(s.c));
      await _settle(tester);
      await openRestore(tester);

      expect(find.text('12 words, separated by spaces'), findsOneWidget);
      final f = tester.widget<TextField>(find.byType(TextField).last);
      expect(f.autocorrect, isFalse);
      expect(f.enableSuggestions, isFalse);
      expect(f.textCapitalization, TextCapitalization.none);
      expect(f.maxLines == null || f.maxLines! > 1, isTrue);
      expect(find.text('Cancel'), findsWidgets);
    });

    testWidgets('wrong word count shows an inline error and sends no request', (
      tester,
    ) async {
      _size(tester);
      final s = await _server(tester);
      await tester.pumpWidget(_app(s.c));
      await _settle(tester);
      await openRestore(tester);
      s.server.requests.clear();

      await submit(tester, 'one two three');

      expect(find.text('Enter all 12 words.'), findsOneWidget);
      expect(s.server.requests, isEmpty);
    });

    testWidgets('unknown phrase: message shown, account unchanged', (
      tester,
    ) async {
      _size(tester);
      final s = await _server(tester, balance: 4321);
      await tester.pumpWidget(_app(s.c));
      await _settle(tester);
      await openRestore(tester);

      await submit(tester, _words12);

      expect(find.text("That phrase doesn't match an account."), findsWidgets);
      final saved = (await s.store.loadAccount())!;
      expect((saved.token, saved.phrase), (s.account.token, s.account.phrase));
      expect(s.c.state.balance, 4321);
      expect(s.server.devicesCreated, 0);
    });

    testWidgets('success: new token saved with the phrase, balance reloaded', (
      tester,
    ) async {
      _size(tester);
      final s = await _server(tester);
      final other = s.server.createAccount(balance: 7777);
      await tester.pumpWidget(_app(s.c));
      await _settle(tester);
      await openRestore(tester);

      await submit(tester, '  ${other.phrase.toUpperCase()}  ');

      final saved = (await s.store.loadAccount())!;
      expect(saved.phrase, other.phrase);
      expect(saved.token, isNot(other.token));
      expect(saved.token, isNot(s.account.token));
      expect(s.c.state.balance, 7777);
      expect(find.text('Enter all 12 words.'), findsNothing);
    });

    testWidgets('refused mid-round with Finish this round first.', (
      tester,
    ) async {
      _size(tester);
      final s = await _server(tester);
      final other = s.server.createAccount(balance: 7777);
      s.c.selectChip(100);
      s.c.place(BetSpot.straight(17));
      await s.c.spin();
      await tester.pumpWidget(_app(s.c));
      await _settle(tester);
      await openRestore(tester);
      s.server.requests.clear();

      await submit(tester, other.phrase);

      expect(find.text('Finish this round first.'), findsWidgets);
      expect(
        s.server.requests.where((r) => r.path == '/v1/devices/recover'),
        isEmpty,
      );
      expect((await s.store.loadAccount())!.token, s.account.token);
    });
  });

  group('delete my data', () {
    Future<void> openDelete(WidgetTester tester) async {
      await _openSettings(tester);
      await _scrollTo(tester, find.text('Delete my data'));
      await tester.tap(find.text('Delete my data'));
      await _settle(tester);
    }

    testWidgets('server body copy and Cancel does nothing', (tester) async {
      _size(tester);
      final s = await _server(tester);
      await tester.pumpWidget(_app(s.c));
      await _settle(tester);
      await openDelete(tester);

      expect(find.text('Delete your data?'), findsOneWidget);
      expect(
        find.text(
          'This erases your chips, your rounds and your recovery phrase from '
          "our server and this browser. It can't be undone.",
        ),
        findsOneWidget,
      );
      s.server.requests.clear();
      await tester.tap(find.text('Cancel'));
      await _settle(tester);
      expect(find.text('Delete your data?'), findsNothing);
      expect(s.server.requests, isEmpty);
      expect(await s.store.loadAccount(), isNotNull);
    });

    testWidgets('local body copy', (tester) async {
      _size(tester);
      final c = await _local(tester);
      await tester.pumpWidget(_app(c));
      await _settle(tester);
      await openDelete(tester);
      expect(
        find.text(
          "This erases your chips and rounds from this device. It can't be undone.",
        ),
        findsOneWidget,
      );
    });

    testWidgets('server Delete sends DELETE /v1/me and wipes the account', (
      tester,
    ) async {
      _size(tester);
      final s = await _server(tester);
      await tester.pumpWidget(_app(s.c));
      await _settle(tester);
      await openDelete(tester);

      await tester.tap(find.widgetWithText(TextButton, 'Delete'));
      await _settle(tester, 4);

      final del = s.server.requests.where((r) => r.method == 'DELETE').single;
      expect(del.path, '/v1/me');
      expect(await s.store.loadAccount(), isNull);
    });

    testWidgets('network failure: nothing wiped, message shown', (
      tester,
    ) async {
      _size(tester);
      _freshPrefs({'tableside.ageOk': true, 'tableside.autoSpin': false});
      final s = await _server(tester);
      s.server.injectNetworkErrors(1000, when: (r) => r.method == 'DELETE');
      await tester.pumpWidget(_app(s.c));
      await _settle(tester);
      await openDelete(tester);

      await tester.tap(find.widgetWithText(TextButton, 'Delete'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await _settle(tester, 4);

      expect(await s.store.loadAccount(), isNotNull);
      expect(
        await tester.runAsync(() => _prefs.getBool('tableside.ageOk')),
        isTrue,
      );
      expect(
        await tester.runAsync(() => _prefs.getBool('tableside.autoSpin')),
        isFalse,
      );
      expect(
        find.text(
          "Couldn't reach the table, so nothing was deleted. Try again.",
        ),
        findsWidgets,
      );
    });
  });
}
