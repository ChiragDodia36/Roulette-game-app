import 'dart:convert';
import 'dart:io';

import 'package:roulette_engine/roulette_engine.dart';
import 'package:test/test.dart';

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

Future<ProcessResult> _verify(List<String> args) => Process.run(
  Platform.resolvedExecutable,
  ['run', 'bin/verify.dart', ...args],
);

void main() {
  final seed = List<int>.generate(32, (i) => i);
  final serverHex = _hex(seed);
  final commitment = FairRng.commitment(seed);
  const clientSeed = 'client seed';
  const nonce = 7;
  final pocket = FairRng.pocket(
    serverSeed: seed,
    clientSeed: clientSeed,
    nonce: nonce,
  );
  final base = [
    '--server-seed',
    serverHex,
    '--commitment',
    commitment,
    '--client-seed',
    clientSeed,
    '--nonce',
    '$nonce',
  ];

  test('valid spin prints hash and pocket, exit 0', () async {
    final r = await _verify(base);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    expect(const LineSplitter().convert(r.stdout as String), [
      'hash ✓',
      'pocket $pocket',
    ]);
  });

  test('--pocket is checked against the recomputed pocket', () async {
    final right = await _verify([...base, '--pocket', '$pocket']);
    expect(right.exitCode, 0);
    expect(right.stdout as String, contains('claimed $pocket ✓'));

    final wrongPocket = (pocket + 1) % 37;
    final wrong = await _verify([...base, '--pocket', '$wrongPocket']);
    expect(wrong.exitCode, 1);
    expect(wrong.stdout as String, contains('claimed $wrongPocket ✗'));
  });

  test('wrong commitment fails the hash check, exit 1', () async {
    final r = await _verify([
      ...base.sublist(0, 3),
      '00' * 32,
      ...base.sublist(4),
    ]);
    expect(r.exitCode, 1);
    expect(r.stdout as String, contains('hash ✗'));
  });

  test('--flag=value form, and a client seed with spaces and emoji', () async {
    const emojiSeed = 'my seed 🎲 x';
    final emojiPocket = FairRng.pocket(
      serverSeed: seed,
      clientSeed: emojiSeed,
      nonce: nonce,
    );
    final r = await _verify([
      '--server-seed=$serverHex',
      '--commitment=$commitment',
      '--client-seed=$emojiSeed',
      '--nonce=$nonce',
      '--pocket=$emojiPocket',
    ]);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    expect(r.stdout as String, contains('pocket $emojiPocket'));
    expect(r.stdout as String, contains('claimed $emojiPocket ✓'));
  });

  test('bad usage exits 64 with usage on stderr', () async {
    final missingNonce = await _verify(base.sublist(0, 6));
    expect(missingNonce.exitCode, 64);
    expect(missingNonce.stderr as String, contains('Usage'));

    final negativeNonce = await _verify([
      ...base.sublist(0, 6),
      '--nonce',
      '-1',
    ]);
    expect(negativeNonce.exitCode, 64);

    final unknownFlag = await _verify([...base, '--bogus', 'x']);
    expect(unknownFlag.exitCode, 64);
    expect(unknownFlag.stderr as String, contains('Usage'));
  });

  test('--help prints usage to stdout, exit 0', () async {
    final r = await _verify(['--help']);
    expect(r.exitCode, 0);
    expect(r.stdout as String, contains('Usage'));
  });

  test('malformed seed hex exits 1 with pocket ?', () async {
    final r = await _verify([
      '--server-seed',
      'zz',
      '--commitment',
      commitment,
      '--client-seed',
      clientSeed,
      '--nonce',
      '$nonce',
    ]);
    expect(r.exitCode, 1);
    expect(r.stdout as String, contains('pocket ?'));
  });
}
