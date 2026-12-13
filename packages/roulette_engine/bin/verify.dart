import 'dart:io';

import 'package:roulette_engine/roulette_engine.dart';

const _usage = '''
Usage: dart run roulette_engine:verify --server-seed <hex> --commitment <hex>
         --client-seed <text> --nonce <int> [--pocket <0-36>]

Recomputes a revealed spin. Flags take a value as "--flag value" or
"--flag=value". Exit codes: 0 verified, 1 mismatch, 64 bad usage.
''';

const _required = ['server-seed', 'commitment', 'client-seed', 'nonce'];
const _known = {..._required, 'pocket'};

/// Entry point. Sets the process exit code; never calls exit().
void main(List<String> args) {
  exitCode = _run(args);
}

int _run(List<String> args) {
  // Only a lone flag: '-h' may also be a client seed value.
  if (args.length == 1 && (args.first == '--help' || args.first == '-h')) {
    stdout.write(_usage);
    return 0;
  }

  final values = <String, String>{};
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (!arg.startsWith('--')) return _badUsage();
    final eq = arg.indexOf('=');
    final name = eq < 0 ? arg.substring(2) : arg.substring(2, eq);
    final String value;
    if (eq >= 0) {
      value = arg.substring(eq + 1);
    } else if (i + 1 < args.length) {
      value = args[++i];
    } else {
      return _badUsage();
    }
    if (!_known.contains(name) || value.isEmpty) return _badUsage();
    values[name] = value;
  }
  if (_required.any((f) => !values.containsKey(f))) return _badUsage();

  final nonce = int.tryParse(values['nonce']!);
  if (nonce == null || nonce < 0) return _badUsage();

  final pocketArg = values['pocket'];
  final claimed = pocketArg == null ? -1 : (int.tryParse(pocketArg) ?? -1);
  if (pocketArg != null && (claimed < 0 || claimed > 36)) return _badUsage();

  final result = FairRng.verify(
    serverSeedHex: values['server-seed']!,
    commitmentHex: values['commitment']!,
    clientSeed: values['client-seed']!,
    nonce: nonce,
    claimedPocket: claimed,
  );
  final recomputed = result.recomputedPocket;
  stdout.writeln('hash ${result.hashMatches ? '✓' : '✗'}');
  stdout.writeln('pocket ${recomputed == -1 ? '?' : recomputed}');
  if (pocketArg != null) {
    stdout.writeln('claimed $claimed ${result.pocketMatches ? '✓' : '✗'}');
  }
  final ok = result.hashMatches && (pocketArg == null || result.pocketMatches);
  return ok ? 0 : 1;
}

int _badUsage() {
  stderr.write(_usage);
  return 64;
}
