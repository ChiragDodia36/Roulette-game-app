/// Whether this is Safari on an iPhone or iPad, in a browser tab rather than
/// an installed Home Screen app.
///
/// Pure, so it can be tested without a browser. [platform] and [touchPoints]
/// catch iPadOS, which reports itself as a Mac. Safari must be positively
/// identified (`Version/` and `Safari/` tokens), which rules out in-app web
/// views, and other iOS browsers (Chrome, Firefox, Edge, Opera) are excluded.
bool isIosSafariTab({
  required String userAgent,
  required String platform,
  required int touchPoints,
  required bool standalone,
}) {
  if (standalone) return false;
  final ios =
      RegExp(r'iPhone|iPad|iPod').hasMatch(userAgent) ||
      (platform == 'MacIntel' && touchPoints > 1);
  final other = RegExp(r'CriOS|FxiOS|EdgiOS|OPiOS|GSA/').hasMatch(userAgent);
  final safari =
      userAgent.contains('Safari/') && userAgent.contains('Version/');
  return ios && safari && !other;
}

/// Non-web builds never show the install hint.
bool installHintEligible() => false;
