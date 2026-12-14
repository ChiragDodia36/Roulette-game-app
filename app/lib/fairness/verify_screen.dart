import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:roulette_engine/roulette_engine.dart';

import '../theme/tokens.dart';

/// Copies [text] to the clipboard and shows a brief "Copied" SnackBar.
Future<void> copyWithToast(BuildContext context, String text) async {
  final messenger = ScaffoldMessenger.of(context);
  await Clipboard.setData(ClipboardData(text: text));
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      const SnackBar(
        content: Text('Copied'),
        duration: Duration(milliseconds: 1200),
      ),
    );
}

/// Recomputes a finished round from its revealed seed and shows the result.
class VerifyScreen extends StatelessWidget {
  /// Creates the screen for [record].
  const VerifyScreen({super.key, required this.record});

  /// The settled round to verify.
  final RoundRecord record;

  /// A shell command that verifies [r] with the engine's verify CLI.
  ///
  /// The client seed is POSIX single-quoted, so spaces, emoji and quotes
  /// survive the shell.
  static String cliCommand(RoundRecord r) {
    final seed = "'${r.clientSeed.replaceAll("'", "'\\''")}'";
    return 'dart run roulette_engine:verify --server-seed ${r.serverSeedHex} '
        '--commitment ${r.commitment} --client-seed $seed '
        '--nonce ${r.nonce} --pocket ${r.pocket}';
  }

  /// Whether [r] passes both checks: the seed matches its commitment and
  /// recomputes to the recorded pocket.
  static bool passes(RoundRecord r) {
    final v = FairRng.verify(
      serverSeedHex: r.serverSeedHex,
      commitmentHex: r.commitment,
      clientSeed: r.clientSeed,
      nonce: r.nonce,
      claimedPocket: r.pocket,
    );
    return v.hashMatches && v.pocketMatches;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final result = FairRng.verify(
      serverSeedHex: record.serverSeedHex,
      commitmentHex: record.commitment,
      clientSeed: record.clientSeed,
      nonce: record.nonce,
      claimedPocket: record.pocket,
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Verify spin')),
      body: ListView(
        padding: const EdgeInsets.all(Space.l),
        children: [
          Center(child: MatchHeadline(ok: passes(record))),
          const SizedBox(height: Space.s),
          Text(
            passes(record)
                ? 'Spin ${record.nonce + 1} came out exactly as it was locked '
                      'in before you bet.'
                : 'Spin ${record.nonce + 1} does not match what was locked in '
                      'before you bet.',
            textAlign: TextAlign.center,
            style: TypeScale.body.copyWith(color: t.text2),
          ),
          const SizedBox(height: Space.xl),
          Text(
            'The details',
            style: TypeScale.body.copyWith(
              color: t.text,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: Space.m),
          _ResultRow(
            ok: result.hashMatches,
            title: 'Hash matches commitment',
            detail:
                'SHA-256 of the revealed seed equals the commitment shown '
                'before the spin.',
          ),
          const SizedBox(height: Space.l),
          _ResultRow(
            ok: result.pocketMatches,
            title: 'Pocket ${result.recomputedPocket}',
            detail:
                'HMAC-SHA256(seed, "clientSeed:nonce") picks pocket '
                '${result.recomputedPocket}.',
          ),
          const SizedBox(height: Space.xl),
          _Field(label: 'Server seed (revealed)', value: record.serverSeedHex),
          _Field(label: 'Commitment', value: record.commitment),
          _Field(label: 'Your lucky phrase', value: record.clientSeed),
          _Field(label: 'Nonce', value: '${record.nonce}'),
          _Field(label: 'Pocket', value: '${record.pocket}'),
          const SizedBox(height: Space.l),
          SizedBox(
            height: 48,
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: t.text,
                side: BorderSide(color: t.line),
              ),
              onPressed: () => copyWithToast(context, cliCommand(record)),
              child: const Text(
                'Copy as command',
                style: TextStyle(fontSize: 17),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ResultRow extends StatelessWidget {
  const _ResultRow({
    required this.ok,
    required this.title,
    required this.detail,
  });

  final bool ok;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          label: "$title: ${ok ? 'matches' : "doesn't match"}",
          excludeSemantics: true,
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TypeScale.sheetTitle.copyWith(color: t.text),
                ),
              ),
              CheckGlyph(
                ok: ok,
                size: TypeScale.sheetTitle.fontSize ?? 20,
                okColor: t.text,
              ),
            ],
          ),
        ),
        const SizedBox(height: Space.xs),
        Text(detail, style: TypeScale.caption.copyWith(color: t.text2)),
      ],
    );
  }
}

class _Field extends StatelessWidget {
  const _Field({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return InkWell(
      onTap: () => copyWithToast(context, value),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: Space.s),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: TypeScale.caption.copyWith(color: t.text2)),
              const SizedBox(height: Space.xs),
              Text(value, style: TypeScale.caption.copyWith(color: t.text)),
            ],
          ),
        ),
      ),
    );
  }
}

/// A check or cross icon sized to the text beside it, so it never depends on
/// font fallback. Green-ish [okColor] on success, red on failure.
class CheckGlyph extends StatelessWidget {
  const CheckGlyph({
    super.key,
    required this.ok,
    required this.size,
    this.okColor,
  });

  final bool ok;
  final double size;
  final Color? okColor;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Icon(
      ok ? Icons.check_circle_rounded : Icons.cancel_rounded,
      size: size,
      semanticLabel: ok ? 'Matches' : "Doesn't match",
      color: ok ? (okColor ?? t.win) : t.pocketRed,
    );
  }
}

/// The big "Matches" or "Doesn't match" line with its glyph.
class MatchHeadline extends StatelessWidget {
  const MatchHeadline({super.key, required this.ok});

  final bool ok;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            ok ? 'Matches' : "Doesn't match",
            style: TextStyle(
              color: ok ? t.win : t.pocketRed,
              fontSize: 34,
              fontWeight: FontWeight.w300,
            ),
          ),
        ),
        const SizedBox(width: Space.s),
        ExcludeSemantics(child: CheckGlyph(ok: ok, size: 30)),
      ],
    );
  }
}
