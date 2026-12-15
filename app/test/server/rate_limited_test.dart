import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roulette_app/net/account_store.dart';
import 'package:roulette_app/net/api_client.dart';
import 'package:roulette_app/state/game_controller.dart';
import 'package:roulette_app/table/table_screen.dart';
import 'package:roulette_app/theme/app_theme.dart';
import 'package:roulette_protocol/roulette_protocol.dart';

import 'fake_server.dart';

Future<ServerGameController> _launch(
  FakeServer server,
  WidgetTester? tester,
) async {
  final c = ServerGameController(
    api: TablesideApi(
      Uri.parse('https://tableside.test'),
      client: server.client,
    ),
    accounts: MemoryAccountStore(),
    sleep: (_) async => await Future<void>.delayed(Duration.zero),
  );
  if (tester == null) {
    await c.init();
    return c;
  }
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.runAsync(c.init);
  await tester.pumpWidget(
    MaterialApp(
      theme: appTheme(),
      home: TableScreen(controller: c),
    ),
  );
  await tester.pump(const Duration(milliseconds: 400));
  return c;
}

FakeServer _limited(int retryAfterSecs) => FakeServer()
  ..injectError(
    ApiErrorCode.rateLimited,
    429,
    retryAfter: Duration(seconds: retryAfterSecs),
    times: 100,
  );

void main() {
  test('a rate_limited launch reports how long to wait', () async {
    final c = await _launch(_limited(90), null);
    addTearDown(c.dispose);
    expect(c.offline, isTrue);
    expect(c.rateLimitedFor, const Duration(seconds: 90));
  });

  testWidgets('the status line says why, in whole minutes', (tester) async {
    final c = await _launch(_limited(90), tester);
    expect(
      find.text('Too many new tables from this network. Try again in 2 min.'),
      findsOneWidget,
    );
    expect(find.textContaining('offline'), findsNothing);
    c.dispose();
    await tester.pump();
  });

  testWidgets('a short wait still says 1 min; plain offline is unchanged', (
    tester,
  ) async {
    final c = await _launch(_limited(5), tester);
    expect(find.textContaining('Try again in 1 min.'), findsOneWidget);
    c.dispose();
    await tester.pump();

    final down = FakeServer()..injectNetworkErrors(100);
    final d = await _launch(down, tester);
    expect(d.rateLimitedFor, isNull);
    expect(find.text('You\'re offline. Your chips are safe.'), findsOneWidget);
    d.dispose();
    await tester.pump();
  });
}
