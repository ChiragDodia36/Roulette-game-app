import 'package:flutter/material.dart';
import 'package:roulette_engine/roulette_engine.dart';

import '../state/game_controller.dart';
import '../theme/tokens.dart';
import 'verify_screen.dart';

/// Opens the Fairness bottom sheet for [controller].
Future<void> showFairnessSheet(
  BuildContext context,
  GameController controller,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: context.tokens.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.sheet)),
    ),
    clipBehavior: Clip.antiAlias,
    builder: (_) => FractionallySizedBox(
      heightFactor: 0.9,
      child: _FairnessBody(controller: controller),
    ),
  );
}

class _FairnessBody extends StatefulWidget {
  const _FairnessBody({required this.controller});

  final GameController controller;

  @override
  State<_FairnessBody> createState() => _FairnessBodyState();
}

class _FairnessBodyState extends State<_FairnessBody> {
  bool _advanced = false;

  /// The round last checked, and whether it matched.
  RoundRecord? _checked;
  bool _ok = false;

  void _check(RoundRecord r) => setState(() {
    _checked = r;
    _ok = VerifyScreen.passes(r);
  });

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final controller = widget.controller;
    // Own Scaffold so the "Copied" SnackBar shows above the sheet content.
    return Scaffold(
      backgroundColor: t.surface,
      body: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final s = controller.state;
          final f = s.fairness;
          final canEdit = s.phase == Phase.betting && !controller.busy;
          final rounds = s.rounds.take(20).toList();
          final last = rounds.isEmpty ? null : rounds.first;
          // The round the user tapped, else the latest.
          final picked = _checked ?? last;
          return ListView(
            padding: const EdgeInsets.all(Space.l),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Fairness',
                      style: TypeScale.sheetTitle.copyWith(color: t.text),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    icon: const Icon(Icons.close),
                    color: t.text2,
                    constraints: const BoxConstraints(
                      minWidth: 44,
                      minHeight: 44,
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: Space.m),
              Text(
                'Every spin is fair',
                style: TextStyle(
                  color: t.text,
                  fontSize: 28,
                  fontWeight: FontWeight.w300,
                ),
              ),
              const SizedBox(height: Space.s),
              Text(
                'The result of each spin is locked in before you bet. '
                'You can check any past spin yourself.',
                style: TypeScale.body.copyWith(color: t.text2),
              ),
              const SizedBox(height: Space.l),
              if (last == null)
                Text(
                  'No rounds yet. Spin once to check a result here.',
                  style: TypeScale.caption.copyWith(color: t.text2),
                )
              else ...[
                _PillButton(
                  label: 'Verify last spin',
                  onTap: () => _check(last),
                ),
                if (_checked != null) ...[
                  const SizedBox(height: Space.l),
                  _CheckResult(record: _checked!, ok: _ok),
                ],
                const SizedBox(height: Space.xl),
                Text(
                  'Last rounds',
                  style: TypeScale.body.copyWith(
                    color: t.text,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: Space.s),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: t.cardRaised,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    children: [
                      for (var i = 0; i < rounds.length; i++) ...[
                        if (i > 0)
                          Padding(
                            padding: const EdgeInsets.only(left: Space.l),
                            child: Container(height: 1, color: t.line),
                          ),
                        _RoundRow(
                          record: rounds[i],
                          checked: identical(_checked, rounds[i]),
                          ok: _ok,
                          onTap: () => _check(rounds[i]),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              const SizedBox(height: Space.xl),
              _AdvancedRow(
                open: _advanced,
                onTap: () => setState(() => _advanced = !_advanced),
              ),
              if (_advanced) ...[
                const SizedBox(height: Space.m),
                _Section(
                  title: 'Locked in for the next spin',
                  value: f.commitment,
                  caption:
                      'This is the SHA-256 hash of the server seed, fixed '
                      'before you bet.',
                  trailing: IconButton(
                    tooltip: 'Copy commitment',
                    icon: const Icon(Icons.copy, size: 20),
                    color: t.text2,
                    constraints: const BoxConstraints(
                      minWidth: 44,
                      minHeight: 44,
                    ),
                    onPressed: () => copyWithToast(context, f.commitment),
                  ),
                ),
                _Section(
                  title: 'Server seed',
                  value:
                      last?.serverSeedHex ?? 'Revealed after your first spin',
                  caption: 'Shown once a spin is done, so you can check it.',
                ),
                _Section(
                  title: 'Spin number',
                  value: '${f.nonce}',
                  caption: 'Spin ${f.nonce}',
                ),
                _Section(
                  title: 'Your lucky phrase',
                  value: f.clientSeed,
                  caption:
                      "Mixed into every spin, so the game can't pick your "
                      'result alone. Changing it starts a new seed.',
                  trailing: TextButton(
                    onPressed: canEdit
                        ? () => editLuckyPhrase(context, controller)
                        : null,
                    child: const Text('Edit'),
                  ),
                ),
                if (picked != null) ...[
                  SizedBox(
                    height: 48,
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: t.text,
                        side: BorderSide(color: t.line),
                      ),
                      onPressed: () => copyWithToast(
                        context,
                        VerifyScreen.cliCommand(picked),
                      ),
                      child: const Text(
                        'Copy as command',
                        style: TextStyle(fontSize: 17),
                      ),
                    ),
                  ),
                  SizedBox(
                    height: 48,
                    child: TextButton(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => VerifyScreen(record: picked),
                        ),
                      ),
                      child: Text(
                        'See the full check for spin ${picked.nonce}',
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: Space.m),
                Text(
                  'Each spin is picked by HMAC-SHA256 of the server seed, '
                  'your lucky phrase and the spin number, with rejection '
                  'sampling so every pocket is equally likely. The '
                  'commitment is the SHA-256 hash of the server seed.',
                  style: TypeScale.caption.copyWith(color: t.text2),
                ),
                const SizedBox(height: Space.s),
                Text(
                  controller.isServer
                      ? 'Every spin is locked in on our server before you '
                            'bet. After it lands, you get the key to check '
                            'it.'
                      : 'Right now Tableside runs on your device, so the '
                            'device also makes the server seed. The code is '
                            'open source, so you can check exactly how every '
                            'spin is made.',
                  style: TypeScale.caption.copyWith(color: t.text2),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// Thousands separators.
String _n(int v) {
  final s = v.abs().toString();
  final b = StringBuffer(v < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

String _colourWord(int pocket) => switch (EuropeanWheel.colorOf(pocket)) {
  PocketColor.red => 'Red',
  PocketColor.black => 'Black',
  PocketColor.green => 'Green',
};

class _PillButton extends StatefulWidget {
  const _PillButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  State<_PillButton> createState() => _PillButtonState();
}

class _PillButtonState extends State<_PillButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Semantics(
      button: true,
      label: widget.label,
      excludeSemantics: true,
      onTap: widget.onTap,
      child: FocusableActionDetector(
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onTap();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            width: double.infinity,
            height: 54,
            alignment: Alignment.center,
            foregroundDecoration: _focused
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: t.text, width: 2),
                  )
                : null,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              gradient: LinearGradient(colors: [t.accent, t.accentEnd]),
            ),
            child: Text(
              widget.label,
              style: TextStyle(
                color: t.ink,
                fontSize: 17,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The inline outcome of a check: a big "Matches" or "Doesn't match".
class _CheckResult extends StatelessWidget {
  const _CheckResult({required this.record, required this.ok});

  final RoundRecord record;
  final bool ok;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Column(
      children: [
        Text(
          ok ? 'Matches ✓' : "Doesn't match",
          style: TextStyle(
            color: ok ? t.win : t.pocketRed,
            fontSize: 34,
            fontWeight: FontWeight.w300,
          ),
        ),
        const SizedBox(height: Space.xs),
        Text(
          ok
              ? 'Spin ${record.nonce} came out exactly as it was locked in.'
              : 'Spin ${record.nonce} does not match what was locked in.',
          textAlign: TextAlign.center,
          style: TypeScale.caption.copyWith(color: t.text2),
        ),
      ],
    );
  }
}

class _AdvancedRow extends StatelessWidget {
  const _AdvancedRow({required this.open, required this.onTap});

  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Semantics(
      button: true,
      expanded: open,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Advanced',
                  style: TypeScale.body.copyWith(
                    color: t.text,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Icon(
                open ? Icons.expand_less : Icons.expand_more,
                color: t.text2,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.value,
    required this.caption,
    this.trailing,
  });

  final String title;
  final String value;
  final String caption;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TypeScale.body.copyWith(
                    color: t.text,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              ?trailing,
            ],
          ),
          Text(value, style: TypeScale.caption.copyWith(color: t.text)),
          const SizedBox(height: Space.xs),
          Text(caption, style: TypeScale.caption.copyWith(color: t.text2)),
        ],
      ),
    );
  }
}

class _RoundRow extends StatelessWidget {
  const _RoundRow({
    required this.record,
    required this.checked,
    required this.ok,
    required this.onTap,
  });

  final RoundRecord record;
  final bool checked;
  final bool ok;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.l),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '${record.pocket} · ${_colourWord(record.pocket)}',
                  style: TypeScale.body.copyWith(color: t.text),
                ),
              ),
              Text(
                '${_n(record.staked)} → ${_n(record.returned)}',
                style: TypeScale.caption.copyWith(color: t.text2),
              ),
              if (checked) ...[
                const SizedBox(width: Space.s),
                Icon(
                  ok ? Icons.check_circle : Icons.cancel,
                  size: 18,
                  color: ok ? t.win : t.pocketRed,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Opens the lucky phrase dialog for [c].
Future<void> editLuckyPhrase(BuildContext context, GameController c) {
  return showDialog<void>(
    context: context,
    builder: (_) => _SeedDialog(controller: c),
  );
}

class _SeedDialog extends StatefulWidget {
  const _SeedDialog({required this.controller});

  final GameController controller;

  @override
  State<_SeedDialog> createState() => _SeedDialogState();
}

class _SeedDialogState extends State<_SeedDialog> {
  late final TextEditingController _field = TextEditingController(
    text: widget.controller.state.fairness.clientSeed,
  );
  String? _error;

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  bool get _valid {
    final n = _field.text.trim().runes.length;
    return n >= 1 && n <= 64;
  }

  Future<void> _save() async {
    // Checked here first, so the table never shows its own message too.
    if (!_valid) {
      setState(() => _error = 'Use 1 to 64 characters.');
      return;
    }
    final c = widget.controller;
    final ok = await c.setClientSeed(_field.text.trim());
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
    } else {
      setState(() => _error = c.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Your lucky phrase'),
      content: TextField(
        controller: _field,
        autofocus: true,
        maxLength: 64,
        decoration: InputDecoration(errorText: _error),
        onChanged: (_) {
          if (_error != null && _valid) setState(() => _error = null);
        },
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}
