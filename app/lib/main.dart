import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app.dart';
import 'state/game_controller.dart';
import 'state/game_store.dart';
import 'table/table_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!kIsWeb) {
    await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  }
  final controller = GameController(PrefsGameStore());
  runApp(RouletteApp(home: TableScreen(controller: controller)));
  await controller.init();
}
