import 'package:flutter/material.dart';

import '../theme/tokens.dart';

/// The disclaimer shown on the intro and in the rules, word for word.
const String disclaimerText =
    'Unofficial prototype built from public information. '
    'Not affiliated with Offsuit. '
    'For entertainment only, no real money, no prizes.';

/// First-run screen: what the app is, its promises and the disclaimer.
///
/// The "Start playing" button calls [onContinue]. The caller decides what
/// happens next (the root app stores the flag and shows the table).
class IntroScreen extends StatelessWidget {
  /// Creates the intro. [onContinue] runs when the player taps Start playing.
  const IntroScreen({super.key, required this.onContinue});

  /// Called when the player taps "Start playing".
  final VoidCallback onContinue;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Scaffold(
      backgroundColor: t.bg,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.xl),
          child: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(top: Space.xxl),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(
                          'Roulette',
                          style: TypeScale.balance.copyWith(color: t.text),
                        ),
                      ),
                      const SizedBox(height: Space.s),
                      Text(
                        'European single zero. Free chips only.',
                        style: TypeScale.body.copyWith(color: t.text2),
                      ),
                      const SizedBox(height: Space.xxl),
                      _Point(
                        icon: Icons.verified_user_outlined,
                        text:
                            'Every spin is provably fair. '
                            'Check any result in Fairness.',
                        color: t.text2,
                        textColor: t.text,
                      ),
                      _Point(
                        icon: Icons.save_outlined,
                        text:
                            'Your round is saved before the wheel spins, '
                            'so closing the app never loses it.',
                        color: t.text2,
                        textColor: t.text,
                      ),
                      _Point(
                        icon: Icons.block_outlined,
                        text: 'Play chips only. Nothing to buy, ever.',
                        color: t.text2,
                        textColor: t.text,
                      ),
                      const SizedBox(height: Space.xl),
                      Text(
                        disclaimerText,
                        style: TypeScale.caption.copyWith(color: t.text2),
                      ),
                      const SizedBox(height: Space.xl),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: Space.l),
              SizedBox(
                width: double.infinity,
                height: 56,
                child: FilledButton(
                  onPressed: onContinue,
                  style: FilledButton.styleFrom(
                    backgroundColor: t.chalk,
                    foregroundColor: t.ink,
                    textStyle: TypeScale.button,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(Radii.button),
                    ),
                  ),
                  child: const Text('Start playing'),
                ),
              ),
              const SizedBox(height: Space.xl),
            ],
          ),
        ),
      ),
    );
  }
}

/// One bullet on the intro: a small leading glyph and a line of text.
class _Point extends StatelessWidget {
  const _Point({
    required this.icon,
    required this.text,
    required this.color,
    required this.textColor,
  });

  final IconData icon;
  final String text;
  final Color color;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.l),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // The text already says it, so the glyph is hidden from screen readers.
          ExcludeSemantics(child: Icon(icon, size: 20, color: color)),
          const SizedBox(width: Space.m),
          Expanded(
            child: Text(text, style: TypeScale.body.copyWith(color: textColor)),
          ),
        ],
      ),
    );
  }
}
