import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app.dart';
import 'net/account_store.dart';
import 'net/api_client.dart';
import 'state/game_controller.dart';
import 'state/game_store.dart';
import 'table/table_screen.dart';

/// Server origin, set with `--dart-define=API_URL=...`. Empty plays on device.
const _apiUrl = String.fromEnvironment('API_URL');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    final text = await rootBundle.loadString('assets/fonts/Roboto_LICENSE.txt');
    yield LicenseEntryWithLineBreaks(const ['Roboto'], text);
  });
  if (!kIsWeb) {
    await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  }
  final controller = _apiUrl.isEmpty
      ? GameController(PrefsGameStore())
      : ServerGameController(
          api: TablesideApi(Uri.parse(_apiUrl)),
          accounts: PrefsAccountStore(),
        );
  runApp(
    RouletteApp(
      controller: controller,
      home: TableScreen(controller: controller),
    ),
  );
}
