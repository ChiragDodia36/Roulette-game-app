import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app.dart';
import '../fairness/fairness_sheet.dart';
import '../layout/pane_scope.dart';
import '../state/game_controller.dart';
import '../stats/stats_sheet.dart';
import '../theme/tokens.dart';
import '../version.dart';
import 'recovery_sheets.dart';
import 'settings_store.dart';

const _siteBase = 'https://tableside-roulette.vercel.app';

/// Opens a web page: the same-origin path in this tab on the web, the in-app
/// browser on iOS. Tests replace it. Returns false when it couldn't open.
@visibleForTesting
Future<bool> Function(Uri url) openPage = (url) async {
  try {
    return kIsWeb
        ? await launchUrl(Uri(path: url.path), webOnlyWindowName: '_self')
        : await launchUrl(url, mode: LaunchMode.inAppBrowserView);
  } on Object {
    return false;
  }
};

/// Opens the Settings sheet. [autoSpin] is the current auto-spin value and
/// [onAutoSpin] runs when the player flips it. [onReset] runs after "Delete my
/// data" succeeds (the root app shows the gate again).
Future<void> showSettingsSheet(
  BuildContext context, {
  required GameController controller,
  required SettingsStore settings,
  required bool autoSpin,
  required ValueChanged<bool> onAutoSpin,
  required VoidCallback onReset,
}) => showPanel<void>(
  context,
  FractionallySizedBox(
    heightFactor: 0.9,
    child: _SettingsBody(
      controller: controller,
      settings: settings,
      autoSpin: autoSpin,
      onAutoSpin: onAutoSpin,
      onReset: onReset,
    ),
  ),
);

class _SettingsBody extends StatefulWidget {
  const _SettingsBody({
    required this.controller,
    required this.settings,
    required this.autoSpin,
    required this.onAutoSpin,
    required this.onReset,
  });

  final GameController controller;
  final SettingsStore settings;
  final bool autoSpin;
  final ValueChanged<bool> onAutoSpin;
  final VoidCallback onReset;

  @override
  State<_SettingsBody> createState() => _SettingsBodyState();
}

class _SettingsBodyState extends State<_SettingsBody> {
  late bool _auto = widget.autoSpin;

  /// Text size factor shown on the slider; applied to the app when a drag
  /// ends, so the sheet doesn't reflow under the finger.
  late double _scale = AppSession.maybeOf(context)?.textScale.value ?? 1;
  bool _dragging = false;

  void _applyScale(double factor) {
    setState(() => _scale = factor);
    AppSession.maybeOf(context)?.textScale.value = factor;
    widget.settings
        .saveTextScale(factor)
        .then<void>((_) {}, onError: (Object _) {});
  }

  GameController get _c => widget.controller;

  void _setAuto(bool on) {
    setState(() => _auto = on);
    widget.onAutoSpin(on);
    widget.settings.saveAutoSpin(on).then<void>((_) {}, onError: (Object _) {});
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      useSafeArea: false,
      builder: (_) => InControlPane(
        child: AlertDialog(
          title: const Text('Delete your data?'),
          content: Text(
            _c.isServer
                ? 'This erases your chips, your rounds and your recovery phrase '
                      'from our server and this browser. It can\'t be undone.'
                : 'This erases your chips and rounds from this device. '
                      'It can\'t be undone.',
          ),
          actions: [
            TextButton(
              autofocus: true,
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Delete'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final route = ModalRoute.of(context);
    // A small dialog on top keeps the sheet from being dismissed meanwhile.
    unawaited(
      showDialog<void>(
        context: context,
        useSafeArea: false,
        barrierDismissible: false,
        builder: (_) => const InControlPane(
          child: PopScope(
            canPop: false,
            child: AlertDialog(
              content: Row(
                children: [
                  SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  SizedBox(width: Space.l),
                  Text('Deleting\u2026'),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final done = await _c.deleteData();
    if (!done) {
      navigator.pop(); // the progress dialog
      final why = _c.message;
      if (why != null) messenger.showSnackBar(SnackBar(content: Text(why)));
      return;
    }
    var cleared = true;
    try {
      await widget.settings.clear();
    } on Object {
      cleared = false; // the server delete succeeded, so the gate still returns
    }
    navigator.pop(); // the progress dialog
    // Close this sheet, not whatever is on top.
    if (route != null && route.isActive) navigator.removeRoute(route);
    if (!cleared) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Some settings couldn\'t be cleared.')),
      );
    }
    widget.onReset();
  }

  Future<void> _openLink(BuildContext context, String path) async {
    final messenger = ScaffoldMessenger.of(context);
    final ok = await openPage(Uri.parse('$_siteBase$path'));
    if (!ok) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Couldn\'t open the page')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Scaffold(
      backgroundColor: t.surface,
      body: ListenableBuilder(
        listenable: _c,
        builder: (context, _) => ListView(
          padding: const EdgeInsets.all(Space.l),
          children: [
            const PanelHeader('Settings'),
            const SizedBox(height: Space.m),
            _Group(
              title: 'Play',
              rows: [
                _Row(
                  title: 'Auto-spin',
                  subtitle: 'Spins 20 s after your first bet.',
                  trailing: Switch.adaptive(
                    value: _auto,
                    activeTrackColor: t.accent,
                    onChanged: _setAuto,
                  ),
                  onTap: () => _setAuto(!_auto),
                ),
                _TextSizeRow(
                  factor: _scale,
                  onChanged: (f) =>
                      _dragging ? setState(() => _scale = f) : _applyScale(f),
                  onChangeStart: () => _dragging = true,
                  onChangeEnd: (f) {
                    _dragging = false;
                    _applyScale(f);
                  },
                ),
                _Row(
                  title: 'Your stats',
                  chevron: true,
                  onTap: () => showStatsSheet(context, _c),
                ),
                _Row(
                  title: 'Lucky phrase',
                  value: _c.state.fairness.clientSeed,
                  chevron: true,
                  onTap: () => editLuckyPhrase(context, _c),
                ),
              ],
            ),
            if (_c.isServer)
              _Group(
                title: 'Your account',
                rows: [
                  _Row(
                    title: 'Recovery phrase',
                    chevron: _c.recoveryPhrase != null,
                    value: _c.recoveryPhrase == null ? 'Loading\u2026' : null,
                    onTap: _c.recoveryPhrase == null
                        ? null
                        : () => showRecoveryPhraseSheet(context, _c),
                  ),
                  _Row(
                    title: 'Use a recovery phrase',
                    chevron: true,
                    onTap: () => showRestoreSheet(context, _c),
                  ),
                ],
              ),
            _Group(
              title: 'Data',
              rows: [_Row(title: 'Delete my data', onTap: _delete)],
            ),
            _Group(
              title: 'About',
              rows: [
                _Row(title: 'Version', value: appVersion),
                _Row(
                  title: 'Licences',
                  chevron: true,
                  onTap: () => showLicensePage(
                    context: context,
                    applicationName: 'Tableside',
                    applicationVersion: appVersion,
                  ),
                ),
                for (final (title, path) in const [
                  ('Privacy', '/privacy'),
                  ('Terms', '/terms'),
                  ('FAQ', '/faq'),
                ])
                  _Row(
                    title: title,
                    link: true,
                    onTap: () => _openLink(context, path),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: Space.s),
              child: Text(
                'Play chips only. No real money, no prizes.',
                textAlign: TextAlign.center,
                style: TypeScale.caption.copyWith(color: t.text2),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The "Text size" row: five steps from 100% to 160%.
class _TextSizeRow extends StatelessWidget {
  const _TextSizeRow({
    required this.factor,
    required this.onChanged,
    required this.onChangeStart,
    required this.onChangeEnd,
  });

  final double factor;
  final ValueChanged<double> onChanged;
  final VoidCallback onChangeStart;
  final ValueChanged<double> onChangeEnd;

  static String _pct(double f) => '${(f * 100).round()}%';

  double _step(double v) => textScaleSteps[v.round().clamp(0, 4)];

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final index = textScaleSteps
        .indexWhere((f) => (f - factor).abs() < 0.01)
        .clamp(0, 4);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Text size',
                  style: TypeScale.body.copyWith(color: t.text),
                ),
              ),
              Text(
                _pct(textScaleSteps[index]),
                style: TypeScale.body.copyWith(color: t.text2),
              ),
            ],
          ),
          Slider(
            value: index.toDouble(),
            min: 0,
            max: 4,
            divisions: 4,
            activeColor: t.accent,
            inactiveColor: t.line,
            semanticFormatterCallback: (v) => _pct(_step(v)),
            onChangeStart: (_) => onChangeStart(),
            onChanged: (v) => onChanged(_step(v)),
            onChangeEnd: (v) => onChangeEnd(_step(v)),
          ),
        ],
      ),
    );
  }
}

/// A small heading over a rounded card of rows.
class _Group extends StatelessWidget {
  const _Group({required this.title, required this.rows});

  final String title;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: Space.xs, bottom: Space.s),
            child: Text(
              title,
              style: TypeScale.caption.copyWith(color: t.text2),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              color: t.cardRaised,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              children: [
                for (var i = 0; i < rows.length; i++) ...[
                  if (i > 0)
                    Padding(
                      padding: const EdgeInsets.only(left: Space.l),
                      child: Container(height: 1, color: t.line),
                    ),
                  rows[i],
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One settings row: a title, an optional subtitle and a value or control on
/// the right. At least 56 pt tall.
class _Row extends StatelessWidget {
  const _Row({
    required this.title,
    this.subtitle,
    this.value,
    this.trailing,
    this.chevron = false,
    this.link = false,
    this.onTap,
  });

  final String title;
  final String? subtitle;
  final String? value;
  final Widget? trailing;
  final bool chevron;

  /// A web page: read as a link, with an external-link icon.
  final bool link;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    // Large text: the value gets its own full-width line under the title.
    final stacked =
        value != null && MediaQuery.textScalerOf(context).scale(1) > 1.3;
    return Semantics(
      button: onTap != null && !link,
      link: link,
      hint: link ? 'Opens in your browser' : null,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: Space.l,
              vertical: Space.s,
            ),
            child: Row(
              children: [
                Flexible(
                  flex: value == null || stacked ? 1 : 0,
                  fit: value == null || stacked ? FlexFit.tight : FlexFit.loose,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TypeScale.body.copyWith(color: t.text),
                      ),
                      if (subtitle != null)
                        Text(
                          subtitle!,
                          style: TypeScale.caption.copyWith(color: t.text2),
                        ),
                      if (stacked)
                        Text(
                          value!,
                          style: TypeScale.body.copyWith(color: t.text2),
                        ),
                    ],
                  ),
                ),
                if (value != null && !stacked)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(left: Space.m),
                      child: Text(
                        value!,
                        maxLines: 1,
                        textAlign: TextAlign.end,
                        overflow: TextOverflow.ellipsis,
                        style: TypeScale.body.copyWith(color: t.text2),
                      ),
                    ),
                  ),
                ?trailing,
                if (link)
                  Padding(
                    padding: const EdgeInsets.only(left: Space.xs),
                    child: Icon(Icons.open_in_new, size: 18, color: t.text2),
                  ),
                if (chevron)
                  Padding(
                    padding: const EdgeInsets.only(left: Space.xs),
                    child: Icon(Icons.chevron_right, size: 22, color: t.text2),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
