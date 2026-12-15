import 'package:flutter/material.dart';

import '../settings/recovery_sheets.dart';
import '../theme/tokens.dart';

/// Opens the three-step "Add to Home Screen" guide for iOS Safari. Drawn
/// entirely in Flutter, so it needs no image assets.
Future<void> showInstallGuide(BuildContext context) => showPanel<void>(
  context,
  const FractionallySizedBox(
    heightFactor: 0.8,
    alignment: Alignment.bottomCenter,
    child: _GuideBody(),
  ),
);

class _GuideBody extends StatefulWidget {
  const _GuideBody();

  @override
  State<_GuideBody> createState() => _GuideBodyState();
}

class _GuideBodyState extends State<_GuideBody>
    with SingleTickerProviderStateMixin {
  static const _step = Duration(milliseconds: 80);
  static const _fade = Duration(milliseconds: 240);

  late final AnimationController _a = AnimationController(
    vsync: this,
    duration: _fade + _step * 2,
    animationBehavior: AnimationBehavior.preserve,
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Reduce Motion (even turned on mid-entry): every step is there at once.
    if (MediaQuery.disableAnimationsOf(context)) {
      _a.value = 1;
      _started = true;
      return;
    }
    if (_started) return;
    _started = true;
    _a.forward();
  }

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  /// Fades a step in and lifts it 6 pt, 80 ms after the one before it.
  Widget _in(int i, Widget child) {
    final total = _a.duration!.inMilliseconds;
    final begin = _step.inMilliseconds * i / total;
    final end = begin + _fade.inMilliseconds / total;
    final curve = Interval(begin, end, curve: Curves.easeOut);
    return AnimatedBuilder(
      animation: _a,
      child: child,
      builder: (_, child) {
        final p = curve.transform(_a.value);
        return Opacity(
          opacity: p,
          child: Transform.translate(
            offset: Offset(0, 6 * (1 - p)),
            child: child,
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Scaffold(
      backgroundColor: t.surface,
      body: ListView(
        padding: const EdgeInsets.all(Space.l),
        children: [
          const PanelHeader('Add to Home Screen'),
          const SizedBox(height: Space.xs),
          Text(
            'Open Tableside like an app, with no browser bars.',
            style: TypeScale.caption.copyWith(color: t.text2),
          ),
          const SizedBox(height: Space.l),
          _in(
            0,
            const _Step(
              number: 1,
              text: 'Tap the Share icon in Safari.',
              art: _ShareArt(),
            ),
          ),
          const SizedBox(height: Space.m),
          _in(
            1,
            const _Step(
              number: 2,
              text: 'Choose Add to Home Screen.',
              art: _MenuRowArt(),
            ),
          ),
          const SizedBox(height: Space.m),
          _in(2, const _Step(number: 3, text: 'Tap Add.', art: _AddArt())),
        ],
      ),
    );
  }
}

/// A numbered card: a drawn picture over one line of words.
class _Step extends StatelessWidget {
  const _Step({required this.number, required this.text, required this.art});

  final int number;
  final String text;
  final Widget art;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Semantics(
      container: true,
      label: 'Step $number. $text',
      child: ExcludeSemantics(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: t.cardRaised,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Padding(
            padding: const EdgeInsets.all(Space.l),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: t.accent,
                        shape: BoxShape.circle,
                      ),
                      child: SizedBox.square(
                        dimension: 24,
                        child: Center(
                          child: Text(
                            '$number',
                            style: TypeScale.caption.copyWith(
                              color: t.ink,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: Space.m),
                    Expanded(
                      child: Text(
                        text,
                        style: TypeScale.body.copyWith(color: t.text),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: Space.m),
                Center(child: art),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A rounded plate the pictures sit on, like a piece of the phone screen.
class _Plate extends StatelessWidget {
  const _Plate({required this.child, this.pad = Space.m});

  final Widget child;
  final double pad;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: context.tokens.surface,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: context.tokens.line),
    ),
    child: Padding(padding: EdgeInsets.all(pad), child: child),
  );
}

/// Safari's bottom bar, with the Share icon ringed.
class _ShareArt extends StatelessWidget {
  const _ShareArt();

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    Widget dim(IconData i) => Icon(i, size: 22, color: t.text2);
    return _Plate(
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          dim(Icons.chevron_left),
          dim(Icons.chevron_right),
          DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: t.accent, width: 2),
            ),
            child: SizedBox.square(
              dimension: 44,
              child: Icon(Icons.ios_share, size: 22, color: t.text),
            ),
          ),
          dim(Icons.menu_book_outlined),
          dim(Icons.filter_none),
        ],
      ),
    );
  }
}

/// The share sheet's "Add to Home Screen" row, ringed.
class _MenuRowArt extends StatelessWidget {
  const _MenuRowArt();

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    Widget row(String label, IconData icon, {bool on = false}) => DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: on ? Border.all(color: t.accent, width: 2) : null,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.m),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: TypeScale.caption.copyWith(
                    color: on ? t.text : t.text2,
                  ),
                ),
              ),
              Icon(icon, size: 22, color: on ? t.text : t.text2),
            ],
          ),
        ),
      ),
    );
    return _Plate(
      pad: Space.xs,
      child: Column(
        children: [
          row('Add Bookmark', Icons.bookmark_border),
          row('Add to Home Screen', Icons.add_box_outlined, on: true),
          row('Find on Page', Icons.search),
        ],
      ),
    );
  }
}

/// The sheet's top bar with the Add button ringed.
class _AddArt extends StatelessWidget {
  const _AddArt();

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final dim = TypeScale.caption.copyWith(color: t.text2);
    return _Plate(
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text('Cancel', style: dim),
          Expanded(
            child: Text(
              'Add to Home Screen',
              textAlign: TextAlign.center,
              style: dim.copyWith(color: t.text, fontWeight: FontWeight.w600),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: t.accent, width: 2),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44, minWidth: 56),
              child: Center(
                child: Text(
                  'Add',
                  style: TypeScale.caption.copyWith(
                    color: t.text,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
