import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../layout/pane_scope.dart';
import '../state/game_controller.dart';
import '../theme/tokens.dart';

/// Opens [child] in the app's standard bottom sheet (the Fairness look).
Future<T?> showPanel<T>(
  BuildContext context,
  Widget child, {
  bool enableDrag = true,
}) {
  return showPaneSheet<T>(
    context,
    enableDrag: enableDrag,
    builder: (_) => enableDrag ? PullDownToClose(child: child) : child,
  );
}

/// Closes the sheet when its list is pulled down past the top, which the
/// sheet's own drag can't see because the list takes the gesture. A sheet that
/// can't be dismissed (a `PopScope` above refuses) stays put.
class PullDownToClose extends StatefulWidget {
  /// Wraps [child], a sheet with a scrolling list.
  const PullDownToClose({super.key, required this.child});

  /// The sheet content.
  final Widget child;

  /// How far past the top counts as a pull, in points.
  static const distance = 72.0;

  @override
  State<PullDownToClose> createState() => _PullDownToCloseState();
}

class _PullDownToCloseState extends State<PullDownToClose> {
  double _pulled = 0;

  /// Closes if the finger lifted after one pull of at least [distance].
  void _release() {
    final close = _pulled >= PullDownToClose.distance;
    _pulled = 0;
    if (close) Navigator.of(context).maybePop();
  }

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    if (n is OverscrollNotification) {
      // Clamping physics (web, Android): only the finger counts, not a fling.
      if (n.overscroll < 0 && n.dragDetails != null) _pulled += -n.overscroll;
    } else if (n is ScrollUpdateNotification) {
      if (n.dragDetails == null) {
        // The finger is up. On iOS the list now snaps back from above the
        // top, so decide here, before the pull distance shrinks to zero.
        _release();
      } else {
        // Back inside the range ends that pull; the next one starts afresh.
        _pulled = n.metrics.pixels < 0 ? -n.metrics.pixels : 0;
      }
    } else if (n is ScrollEndNotification) {
      _release();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: widget.child,
      );
}

/// A sheet title with a 44 pt close button.
class PanelHeader extends StatelessWidget {
  /// Creates a header showing [title].
  const PanelHeader(this.title, {super.key, this.canClose = true});

  /// The sheet title.
  final String title;

  /// False while the sheet is busy and must not be dismissed.
  final bool canClose;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              title,
              style: TypeScale.sheetTitle.copyWith(color: t.text),
            ),
          ),
        ),
        IconButton(
          tooltip: 'Close',
          icon: const Icon(Icons.close),
          color: t.text2,
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          onPressed: canClose ? () => Navigator.of(context).pop() : null,
        ),
      ],
    );
  }
}

/// A full-width 56 pt primary button in the gate's chalk style.
class _Primary extends StatelessWidget {
  const _Primary({required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return SizedBox(
      width: double.infinity,
      height: 56,
      child: FilledButton(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: t.chalk,
          foregroundColor: t.ink,
          textStyle: TypeScale.button,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Radii.button),
          ),
        ),
        child: Text(label),
      ),
    );
  }
}

/// Opens the recovery phrase sheet: the 12 words, hidden until asked for.
Future<void> showRecoveryPhraseSheet(
  BuildContext context,
  GameController controller,
) => showPanel<void>(
  context,
  FractionallySizedBox(
    heightFactor: 0.9,
    child: _PhraseBody(phrase: controller.recoveryPhrase ?? ''),
  ),
);

class _PhraseBody extends StatefulWidget {
  const _PhraseBody({required this.phrase});

  final String phrase;

  @override
  State<_PhraseBody> createState() => _PhraseBodyState();
}

class _PhraseBodyState extends State<_PhraseBody> {
  bool _shown = false;
  bool _copied = false;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.phrase));
    if (!mounted) return;
    setState(() => _copied = true);
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final words = widget.phrase.split(' ');
    return Scaffold(
      backgroundColor: t.surface,
      body: ListView(
        padding: const EdgeInsets.all(Space.l),
        children: [
          const PanelHeader('Recovery phrase'),
          const SizedBox(height: Space.m),
          Text(
            'Write these 12 words down. They\'re the only way to move your '
            'chips to another device or get them back if this browser '
            'forgets you.',
            style: TypeScale.body.copyWith(color: t.text2),
          ),
          const SizedBox(height: Space.l),
          if (!_shown)
            _Primary(
              label: 'Show phrase',
              onPressed: () => setState(() => _shown = true),
            )
          else ...[
            DecoratedBox(
              decoration: BoxDecoration(
                color: t.cardRaised,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Padding(
                padding: const EdgeInsets.all(Space.l),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var col = 0; col < 2; col++)
                      Expanded(
                        child: Column(
                          children: [
                            for (var i = col * 6; i < col * 6 + 6; i++)
                              _Word(
                                number: i + 1,
                                word: i < words.length ? words[i] : '',
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: Space.l),
            _Primary(label: _copied ? 'Copied' : 'Copy', onPressed: _copy),
          ],
        ],
      ),
    );
  }
}

class _Word extends StatelessWidget {
  const _Word({required this.number, required this.word});

  final int number;
  final String word;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Semantics(
      label: 'Word $number, $word',
      excludeSemantics: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Row(
          children: [
            SizedBox(
              // Wide enough for "12" at the current text size.
              width: MediaQuery.textScalerOf(context).scale(28).clamp(28, 56),
              child: Text(
                '$number',
                softWrap: false,
                style: TypeScale.caption.copyWith(color: t.text2),
              ),
            ),
            Expanded(
              child: Text(word, style: TypeScale.body.copyWith(color: t.text)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Opens the restore sheet. Returns true when the account was restored.
/// [fromGate] adds the 18+ line shown on the first-launch gate.
Future<bool> showRestoreSheet(
  BuildContext context,
  GameController controller, {
  bool fromGate = false,
}) async {
  final done = await showPanel<bool>(
    context,
    _RestoreBody(controller: controller, fromGate: fromGate),
    // Drag-to-dismiss would bypass a restore that must finish.
    enableDrag: false,
  );
  return done ?? false;
}

class _RestoreBody extends StatefulWidget {
  const _RestoreBody({required this.controller, required this.fromGate});

  final GameController controller;
  final bool fromGate;

  @override
  State<_RestoreBody> createState() => _RestoreBodyState();
}

class _RestoreBodyState extends State<_RestoreBody> {
  final TextEditingController _field = TextEditingController();
  String? _error;
  bool _working = false;

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    final c = widget.controller;
    final words = normalizePhrase(_field.text);
    // Checked here first, so no request is made for a short phrase.
    if (words.isEmpty || words.split(' ').length != 12) {
      setState(() => _error = 'Enter all 12 words.');
      return;
    }
    setState(() {
      _error = null;
      _working = true;
    });
    final ok = await c.restore(words);
    if (!mounted) return;
    if (ok) {
      // Nothing can be on top while working, but never pop a foreign route.
      if (ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop(true);
      }
    } else {
      setState(() {
        _working = false;
        _error = c.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return PopScope(
      canPop: !_working,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(Space.l),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PanelHeader('Use a recovery phrase', canClose: !_working),
              const SizedBox(height: Space.m),
              TextField(
                controller: _field,
                autofocus: true,
                minLines: 3,
                maxLines: 4,
                autocorrect: false,
                enableSuggestions: false,
                textCapitalization: TextCapitalization.none,
                keyboardType: TextInputType.multiline,
                style: TypeScale.body.copyWith(color: t.text),
                decoration: InputDecoration(
                  hintText: '12 words, separated by spaces',
                  errorText: _error,
                ),
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
              ),
              if (widget.fromGate) ...[
                const SizedBox(height: Space.m),
                Text(
                  'By restoring you confirm you\'re 18 or older.',
                  style: TypeScale.caption.copyWith(color: t.text2),
                ),
              ],
              const SizedBox(height: Space.l),
              _Primary(label: 'Restore', onPressed: _working ? null : _restore),
              const SizedBox(height: Space.s),
              SizedBox(
                width: double.infinity,
                height: 44,
                child: TextButton(
                  onPressed: _working
                      ? null
                      : () => Navigator.of(context).pop(false),
                  style: TextButton.styleFrom(foregroundColor: t.text2),
                  child: Text('Cancel', style: TypeScale.body),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
