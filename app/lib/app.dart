import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'info/intro_screen.dart';
import 'layout/pane_layout.dart';
import 'layout/pane_scope.dart';
import 'layout/reserved_regions.dart';
import 'settings/recovery_sheets.dart';
import 'settings/settings_store.dart';
import 'state/game_controller.dart';
import 'theme/app_theme.dart';
import 'theme/tokens.dart';

/// What the table needs from the root app: the settings and a way back to
/// the 18+ gate after the player's data is deleted.
class AppSession extends InheritedWidget {
  /// Creates the scope around [child].
  const AppSession({
    super.key,
    required this.settings,
    required this.reset,
    required this.textScale,
    required super.child,
  });

  /// Where the player's choices are kept.
  final SettingsStore settings;

  /// Shows the 18+ gate again.
  final VoidCallback reset;

  /// The player's text size factor (1.0 to 1.6) on top of the system's.
  /// Setting it rescales the whole app at once.
  final ValueNotifier<double> textScale;

  /// The nearest scope, or null when the table runs without the root app.
  static AppSession? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppSession>();

  @override
  bool updateShouldNotify(AppSession old) =>
      settings != old.settings ||
      reset != old.reset ||
      textScale != old.textScale;
}

/// The text size factors the Settings slider offers.
const List<double> textScaleSteps = [1.0, 1.15, 1.3, 1.45, 1.6];

/// The most text can grow, system size and the in-app factor together.
const double maxTextScale = 2.0;

/// [base] (the system's scaler) times the player's [factor], capped at
/// [maxTextScale]. A factor of 1 leaves the system scaler as it is.
TextScaler scaledTextScaler(TextScaler base, double factor) {
  final scaler = factor == 1
      ? base
      : TextScaler.linear(base.scale(100) / 100 * factor);
  return scaler.clamp(maxScaleFactor: maxTextScale);
}

/// The widest the game gets, in logical pixels. Wider windows (iPad, desktop)
/// show a centred column with black margins.
const double maxColumnWidth = phoneColumnWidth;

/// Lays the window out: a centred column of at most [maxColumnWidth] (or
/// [widePortraitColumnWidth] for a wide portrait window on iOS), or, when
/// [regions] is enabled and the window is wide, the full window with a
/// [PaneScope] for the table to split. Because it sits above the navigator,
/// sheets and dialogs share the layout too.
class _Column extends StatelessWidget {
  const _Column({required this.regions, required this.child});

  final ReservedRegions regions;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return ValueListenableBuilder<List<ReservedRegion>>(
      valueListenable: regions,
      builder: (context, list, _) {
        final layout = regions.enabled
            ? computePaneLayout(
                size: mq.size,
                padding: mq.padding,
                regions: list,
              )
            : const PaneLayout.single(maxColumnWidth);
        final width = layout.isSplit
            ? mq.size.width
            : math.min(mq.size.width, layout.maxWidth);
        return ColoredBox(
          color: RouletteTokens.dark.bg,
          child: Center(
            child: SizedBox(
              width: width,
              child: MediaQuery(
                data: mq.copyWith(size: Size(width, mq.size.height)),
                child: PaneScope(layout: layout, child: child),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Keeps a full-screen page (the intro) off the fold: inside the control pane
/// when the window is split at an active fold, else in a centred phone-wide
/// column.
class _Narrow extends StatelessWidget {
  const _Narrow({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!PaneScope.of(context).isSplit) return child;
    final mq = MediaQuery.of(context);
    final pane = PaneScope.of(context).control!;
    if (PaneScope.of(context).foldActive) {
      return Padding(
        padding: EdgeInsets.fromLTRB(
          pane.left,
          pane.top,
          mq.size.width - pane.right,
          mq.size.height - pane.bottom,
        ),
        child: MediaQuery(
          data: mq.copyWith(
            size: pane.size,
            padding: EdgeInsets.zero,
            viewPadding: EdgeInsets.zero,
          ),
          child: child,
        ),
      );
    }
    return Center(
      child: SizedBox(
        width: maxColumnWidth,
        child: MediaQuery(
          data: mq.copyWith(size: Size(maxColumnWidth, mq.size.height)),
          child: child,
        ),
      ),
    );
  }
}

/// Root widget: theme, 18+ gate, then [home].
///
/// The gate shows until the player confirms, and is remembered in [settings]
/// (`tableside.ageOk`). Tests can replace that with [readSeen] and
/// [writeSeen]. If reading fails the gate shows, and if writing fails the
/// player still gets in. With a server [controller] the gate also offers
/// "I have a recovery phrase".
class RouletteApp extends StatefulWidget {
  /// Creates the app. [home] is the table screen, built by `main.dart`.
  const RouletteApp({
    super.key,
    required this.home,
    this.controller,
    this.settings,
    this.prefs,
    this.readSeen,
    this.writeSeen,
    this.regions,
  });

  /// The table screen, shown after the gate.
  final Widget home;

  /// The game behind [home]. Needed for restoring a recovery phrase from the
  /// gate and for starting over after "Delete my data".
  final GameController? controller;

  /// Where the gate flag and settings live. Defaults to preferences.
  final SettingsStore? settings;

  /// Preferences for the default [settings]. Defaults to a new
  /// [SharedPreferencesAsync].
  final SharedPreferencesAsync? prefs;

  /// Reads whether the gate was passed. Replaces [settings] when set.
  final Future<bool> Function()? readSeen;

  /// Records that the gate was passed. Replaces [settings] when set.
  final Future<void> Function()? writeSeen;

  /// The fold and camera regions. Defaults to the platform's: on iOS, wide
  /// windows split into two panes; elsewhere the layout is a single column.
  final ReservedRegions? regions;

  @override
  State<RouletteApp> createState() => _RouletteAppState();
}

/// Where the gate is: waiting for the flag, showing the intro, or the table.
enum _Stage { loading, intro, home }

class _RouletteAppState extends State<RouletteApp> {
  final ThemeData _theme = appTheme();
  late final SettingsStore _settings =
      widget.settings ?? PrefsSettingsStore(prefs: widget.prefs);
  late final ReservedRegions _regions =
      widget.regions ?? ReservedRegions.platform();
  final ValueNotifier<double> _textScale = ValueNotifier(1);
  _Stage _stage = _Stage.loading;

  /// True once the controller was started for this pass through the gate. No
  /// server request happens before the player confirms they are 18 or older.
  bool _started = false;

  @override
  void initState() {
    super.initState();
    unawaited(_regions.listen());
    _loadTextScale();
    _load();
  }

  @override
  void dispose() {
    _textScale.dispose();
    super.dispose();
  }

  Future<void> _loadTextScale() async {
    try {
      final v = await _settings.loadTextScale();
      if (mounted && v != null) _textScale.value = v.clamp(1.0, 1.6);
    } on Object {
      // Unreadable: follow the system size.
    }
  }

  Future<bool> _readSeen() async {
    final read = widget.readSeen;
    if (read != null) return read();
    return _settings.loadAgeOk();
  }

  Future<void> _writeSeen() async {
    final write = widget.writeSeen;
    if (write != null) return write();
    await _settings.saveAgeOk(true);
  }

  Future<void> _load() async {
    var seen = false;
    try {
      seen = await _readSeen();
    } on Object {
      // Unreadable flag: show the intro again rather than crash.
      seen = false;
    }
    if (!mounted) return;
    setState(() => _stage = seen ? _Stage.home : _Stage.intro);
    if (seen) _start();
  }

  void _start() {
    if (_started) return;
    _started = true;
    final c = widget.controller;
    if (c != null) unawaited(c.init());
  }

  Future<void> _onContinue() async {
    try {
      await _writeSeen();
    } on Object {
      // Not saved, so the intro returns next launch. Never block play on it.
    }
    _start();
    if (mounted) setState(() => _stage = _Stage.home);
  }

  Future<void> _restoreFromGate(BuildContext context) async {
    final c = widget.controller;
    if (c == null) return;
    final ok = await showRestoreSheet(context, c, fromGate: true);
    if (!ok) return;
    await _onContinue();
  }

  void _reset() {
    _started = false;
    _textScale.value = 1;
    if (mounted) setState(() => _stage = _Stage.intro);
  }

  @override
  Widget build(BuildContext context) {
    final Widget screen = switch (_stage) {
      _Stage.loading => Scaffold(
        key: const ValueKey('loading'),
        backgroundColor: RouletteTokens.dark.bg,
      ),
      _Stage.intro => Builder(
        key: const ValueKey('intro'),
        builder: (context) => _Narrow(
          child: IntroScreen(
            onContinue: _onContinue,
            onRestore: widget.controller?.isServer == true
                ? () => _restoreFromGate(context)
                : null,
          ),
        ),
      ),
      _Stage.home => KeyedSubtree(
        key: const ValueKey('home'),
        child: widget.home,
      ),
    };
    return AppSession(
      settings: _settings,
      reset: _reset,
      textScale: _textScale,
      child: MaterialApp(
        title: 'Tableside Roulette',
        theme: _theme,
        debugShowCheckedModeBanner: false,
        // The text size is applied here, once, for every screen and sheet.
        builder: (context, child) => ValueListenableBuilder<double>(
          valueListenable: _textScale,
          builder: (context, factor, _) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              // iOS reports Reduce Motion apart from Android's "remove
              // animations"; every animation here reads disableAnimations.
              disableAnimations:
                  MediaQuery.disableAnimationsOf(context) ||
                  View.of(
                    context,
                  ).platformDispatcher.accessibilityFeatures.reduceMotion,
              textScaler: scaledTextScaler(
                MediaQuery.textScalerOf(context),
                factor,
              ),
            ),
            child: _Column(regions: _regions, child: child!),
          ),
        ),
        home: Builder(
          // Reduce Motion: the gate and table swap instantly.
          builder: (context) => AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 250),
            child: screen,
          ),
        ),
      ),
    );
  }
}
