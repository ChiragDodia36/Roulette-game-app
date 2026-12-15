import 'package:flutter_test/flutter_test.dart';
import 'package:roulette_app/net/api_client.dart';

void main() {
  test('joinUrl keeps the base path', () {
    expect(
      joinUrl(Uri.parse('https://x.test/api'), '/v1/devices').toString(),
      'https://x.test/api/v1/devices',
    );
    expect(
      joinUrl(Uri.parse('https://x.test/api/'), '/v1/devices').toString(),
      'https://x.test/api/v1/devices',
    );
  });

  test('joinUrl works with a base without a path', () {
    expect(
      joinUrl(Uri.parse('https://x.test'), '/v1/devices').toString(),
      'https://x.test/v1/devices',
    );
  });
}
