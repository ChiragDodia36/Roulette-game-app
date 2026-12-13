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

class _FairnessBody extends StatelessWidget {
  const _FairnessBody({required this.controller});

  final GameController controller;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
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
              const SizedBox(height: Space.l),
              _Section(
                title: 'Next spin is committed',
                value: f.commitment,
                caption:
                    'This is SHA-256 of the server seed, fixed before you bet.',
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
                title: 'Your client seed',
                value: f.clientSeed,
                caption:
                    'Mixed into every spin, so neither side picks the result '
                    'alone.',
                trailing: TextButton(
                  onPressed: canEdit
                      ? () => _editSeed(context, controller)
                      : null,
                  child: const Text('Edit'),
                ),
              ),
              _Section(
                title: 'Nonce',
                value: '${f.nonce}',
                caption: 'Spin #${f.nonce} with this seed',
              ),
              Text(
                'On this offline prototype the device makes the server seed, '
                'so this shows how the proof works. In production the server '
                'would hold the seed.',
                style: TypeScale.caption.copyWith(color: t.text2),
              ),
              const SizedBox(height: Space.xl),
              Text(
                'Last rounds',
                style: TypeScale.body.copyWith(
                  color: t.text,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: Space.s),
              if (rounds.isEmpty)
                Text(
                  'No rounds yet. Spin once to see the revealed seed.',
                  style: TypeScale.caption.copyWith(color: t.text2),
                )
              else
                for (final r in rounds) _RoundRow(record: r),
            ],
          );
        },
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
  const _RoundRow({required this.record});

  final RoundRecord record;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return InkWell(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => VerifyScreen(record: record)),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: t.pocketColor(record.pocket),
                shape: BoxShape.circle,
              ),
              child: Text(
                '${record.pocket}',
                style: TypeScale.caption.copyWith(
                  color: t.text,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: Space.m),
            Expanded(
              child: Text(
                'Spin #${record.nonce}',
                style: TypeScale.body.copyWith(color: t.text),
              ),
            ),
            Text(
              '${record.staked} → ${record.returned}',
              style: TypeScale.caption.copyWith(color: t.text2),
            ),
            Icon(Icons.chevron_right, color: t.text2),
          ],
        ),
      ),
    );
  }
}

Future<void> _editSeed(BuildContext context, GameController c) {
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

  void _save() {
    final c = widget.controller;
    if (c.setClientSeed(_field.text.trim())) {
      Navigator.of(context).pop();
    } else {
      setState(() => _error = c.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Client seed'),
      content: TextField(
        controller: _field,
        autofocus: true,
        maxLength: 64,
        decoration: InputDecoration(errorText: _error),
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
