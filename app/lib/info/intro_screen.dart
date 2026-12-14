import 'package:flutter/material.dart';

import '../theme/tokens.dart';

/// The line under the gate's promises.
const String ageText =
    'Tableside is a roulette simulation for adults (18+). '
    'Play chips only. No real money, no prizes.';

/// The disclaimer shown in the rules, word for word.
const String disclaimerText =
    'Tableside is a free roulette simulation for entertainment. '
    'Play chips only: no real money, no prizes, nothing to buy.';

/// The 18+ gate shown on first launch: what the app is, its promises and the
/// age acknowledgement.
///
/// "I'm 18 or older" calls [onContinue]; the caller decides what happens next
/// (the root app stores the flag and shows the table). "Leave" shows a quiet
/// adults-only message with a way back; nothing is stored. [onRestore], when
/// given, adds "I have a recovery phrase" (server games only).
class IntroScreen extends StatefulWidget {
  /// Creates the gate. [onContinue] runs when the player confirms they are 18
  /// or older.
  const IntroScreen({super.key, required this.onContinue, this.onRestore});

  /// Called when the player taps "I'm 18 or older".
  final VoidCallback onContinue;

  /// Called when the player taps "I have a recovery phrase". Null hides it.
  final VoidCallback? onRestore;

  @override
  State<IntroScreen> createState() => _IntroScreenState();
}

class _IntroScreenState extends State<IntroScreen> {
  bool _left = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    if (_left) {
      return Scaffold(
        backgroundColor: t.bg,
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.xl),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      'Tableside is for adults only.',
                      textAlign: TextAlign.center,
                      style: TypeScale.sheetTitle.copyWith(color: t.text),
                    ),
                  ),
                  const SizedBox(height: Space.l),
                  _GateLink(
                    label: 'Back',
                    onPressed: () => setState(() => _left = false),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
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
                        ageText,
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
                  onPressed: widget.onContinue,
                  style: FilledButton.styleFrom(
                    backgroundColor: t.chalk,
                    foregroundColor: t.ink,
                    textStyle: TypeScale.button,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(Radii.button),
                    ),
                  ),
                  child: const Text('I\'m 18 or older'),
                ),
              ),
              const SizedBox(height: Space.s),
              _GateLink(
                label: 'Leave',
                onPressed: () => setState(() => _left = true),
              ),
              if (widget.onRestore != null)
                _GateLink(
                  label: 'I have a recovery phrase',
                  onPressed: widget.onRestore!,
                ),
              const SizedBox(height: Space.l),
            ],
          ),
        ),
      ),
    );
  }
}

/// A quiet full-width text button, 44 pt tall.
class _GateLink extends StatelessWidget {
  const _GateLink({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: 44,
      child: TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(foregroundColor: context.tokens.text2),
        child: Text(label, style: TypeScale.body),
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
