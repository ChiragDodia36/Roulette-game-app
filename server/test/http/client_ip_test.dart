import 'dart:convert';
import 'dart:io';

import 'package:roulette_server/src/config.dart';
import 'package:roulette_server/src/http/app.dart';
import 'package:roulette_server/src/http/middleware.dart';
import 'package:roulette_server/src/log.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import '../support/fake_game_api.dart';

final class _Conn implements HttpConnectionInfo {
  _Conn(String ip) : remoteAddress = InternetAddress(ip);
  @override
  final InternetAddress remoteAddress;
  @override
  int get remotePort => 1;
  @override
  int get localPort => 2;
}

Request req(Map<String, String> headers, {String sock = '10.0.0.1'}) => Request(
  'GET',
  Uri.parse('http://x/v1/rulesets/eu-std-1'),
  headers: headers,
  context: {'shelf.io.connection_info': _Conn(sock)},
);

void main() {
  const xff = {'x-forwarded-for': '1.1.1.1, 2.2.2.2, 3.3.3.3'};

  group('CLIENT_IP_SOURCE', () {
    test('socket (default) ignores headers', () {
      expect(Config.fromEnv({}).clientIpSource.xffFromRight, isNull);
      expect(
        clientIp(
          req({...xff, 'cf-connecting-ip': '9.9.9.9'}),
          ClientIpSource.socket,
        ),
        '10.0.0.1',
      );
    });

    test('xff-right:N picks from the right, falls back to socket', () {
      final s = Config.fromEnv({
        'CLIENT_IP_SOURCE': 'xff-right:2',
      }).clientIpSource;
      expect(clientIp(req(xff), s), '2.2.2.2');
      expect(clientIp(req(xff), const ClientIpSource.xffRight(1)), '3.3.3.3');
      expect(clientIp(req(xff), const ClientIpSource.xffRight(3)), '1.1.1.1');
      expect(clientIp(req(xff), const ClientIpSource.xffRight(4)), '10.0.0.1');
      expect(clientIp(req({}), s), '10.0.0.1');
    });

    test('header:<name> reads the header, falls back to socket', () {
      final s = Config.fromEnv({
        'CLIENT_IP_SOURCE': 'header:CF-Connecting-IP',
      }).clientIpSource;
      expect(clientIp(req({'cf-connecting-ip': '9.9.9.9'}), s), '9.9.9.9');
      expect(clientIp(req({}), s), '10.0.0.1');
      expect(clientIp(req({'cf-connecting-ip': ' '}), s), '10.0.0.1');
    });

    test('invalid values are startup errors', () {
      for (final v in [
        'xff',
        'xff-right:0',
        'xff-right:x',
        'header:',
        'header:a b',
        'wildcard',
      ]) {
        expect(
          () => Config.fromEnv({'CLIENT_IP_SOURCE': v}),
          throwsFormatException,
          reason: v,
        );
      }
    });

    test('each source drives its own rate-limit bucket', () async {
      final api = FakeGameApi();
      Future<int> hit(Config c, Map<String, String> h) async =>
          (await buildHandler(api, c, log: Log(sink: (_) {}))(
            req(h),
          )).statusCode;
      // socket mode: different XFF values still share one bucket.
      final socket = buildHandler(api, const Config(), log: Log(sink: (_) {}));
      var last = 200;
      for (var i = 0; i < 301; i++) {
        last = (await socket(req({'x-forwarded-for': '7.7.7.$i'}))).statusCode;
      }
      expect(last, 429);
      // header mode: distinct header values get distinct buckets.
      final c = const Config(
        clientIpSource: ClientIpSource.header('cf-connecting-ip'),
      );
      expect(await hit(c, {'cf-connecting-ip': '1.2.3.4'}), 200);
    });
  });

  group('ORIGIN_SECRET (web proxy)', () {
    const secret = 'a-very-long-origin-secret-0123456789';
    const src = ClientIpSource.header('cf-connecting-ip');
    String ip(Map<String, String> h, {String? s = secret}) =>
        clientIp(req(h), src, originSecret: s);
    const viaProxy = {
      'x-origin-secret': secret,
      'x-real-ip': '5.6.7.8',
      'cf-connecting-ip': '9.9.9.9',
    };

    test('a matching secret uses x-real-ip', () {
      expect(ip(viaProxy), '5.6.7.8');
      expect(ip({...viaProxy, 'x-real-ip': '2001:db8::1'}), '2001:db8::1');
    });

    test('wrong, missing or unconfigured secret ignores x-real-ip', () {
      expect(ip({...viaProxy, 'x-origin-secret': 'nope'}), '9.9.9.9');
      expect(ip({...viaProxy, 'x-origin-secret': '${secret}x'}), '9.9.9.9');
      expect(ip({...viaProxy}..remove('x-origin-secret')), '9.9.9.9');
      expect(ip(viaProxy, s: null), '9.9.9.9');
    });

    test('an invalid x-real-ip falls back', () {
      for (final bad in ['', 'not-an-ip', '1.2.3']) {
        expect(ip({...viaProxy, 'x-real-ip': bad}), '9.9.9.9', reason: bad);
      }
    });

    test('without x-real-ip, the other Vercel headers name the visitor', () {
      final noReal = {...viaProxy}..remove('x-real-ip');
      expect(ip({...noReal, 'x-vercel-forwarded-for': '6.6.6.6'}), '6.6.6.6');
      // A proxy in front appends its own hop; the visitor stays first.
      expect(
        ip({...noReal, 'x-forwarded-for': '7.7.7.7, 76.76.21.1'}),
        '7.7.7.7',
      );
      // Never trusted without the secret.
      expect(
        ip({
          ...noReal,
          'x-origin-secret': 'nope',
          'x-forwarded-for': '7.7.7.7',
        }),
        '9.9.9.9',
      );
    });

    test('visitors sharing a cf-connecting-ip get separate buckets', () async {
      final handler = buildHandler(
        FakeGameApi(),
        const Config(clientIpSource: src, originSecret: secret),
        log: Log(sink: (_) {}),
      );
      Future<int> create(String real) async => (await handler(
        Request(
          'POST',
          Uri.parse('http://x/v1/devices'),
          headers: {...viaProxy, 'x-real-ip': real},
          context: {'shelf.io.connection_info': _Conn('10.0.0.1')},
        ),
      )).statusCode;
      for (var i = 0; i < 30; i++) {
        expect(await create('5.6.7.8'), 201);
      }
      expect(await create('5.6.7.8'), 429);
      expect(await create('5.6.7.9'), 201);
    });

    test('config rejects a short secret', () {
      expect(
        () => Config.fromEnv({'ORIGIN_SECRET': 'short'}),
        throwsFormatException,
      );
      expect(Config.fromEnv({'ORIGIN_SECRET': secret}).originSecret, secret);
      expect(Config.fromEnv({}).originSecret, isNull);
    });
  });

  group('GET /_diag/ip', () {
    Future<Response> diag(Config c, {String method = 'GET'}) async =>
        buildHandler(FakeGameApi(), c, log: Log(sink: (_) {}))(
          Request(
            method,
            Uri.parse('http://x/_diag/ip'),
            headers: {...xff, 'cf-connecting-ip': '9.9.9.9'},
            context: {'shelf.io.connection_info': _Conn('10.0.0.1')},
          ),
        );

    test('is a 404 unless DIAG_IP=1', () async {
      expect((await diag(const Config())).statusCode, 404);
      expect((await diag(Config.fromEnv({'DIAG_IP': 'true'}))).statusCode, 404);
    });

    test('reports counts, header names and each source', () async {
      final r = await diag(Config.fromEnv({'DIAG_IP': '1'}));
      expect(r.statusCode, 200);
      final b = jsonDecode(await r.readAsString()) as Map<String, Object?>;
      expect(b['xffCount'], 3);
      expect(b['headersPresent'], ['x-forwarded-for', 'cf-connecting-ip']);
      expect(b['resolved'], {
        'socket': '10.0.0.1',
        'xff-right:1': '3.3.3.3',
        'xff-right:2': '2.2.2.2',
        'xff-right:3': '1.1.1.1',
        'header:cf-connecting-ip': '9.9.9.9',
        'header:true-client-ip': '10.0.0.1',
        'header:x-real-ip': '10.0.0.1',
      });
    });

    test('values are not logged', () async {
      final logs = <String>[];
      await buildHandler(
        FakeGameApi(),
        Config.fromEnv({'DIAG_IP': '1'}),
        log: Log(sink: logs.add),
      )(Request('GET', Uri.parse('http://x/_diag/ip'), headers: xff));
      expect(logs.join(), isNot(contains('1.1.1.1')));
    });
  });

  group('graceful shutdown', () {
    test('exits at once with nothing in flight', () async {
      var closed = 0, stopped = 0;
      final ok = await gracefulShutdown(
        tracker: InFlight(),
        stopAccepting: () async => stopped++,
        closeDb: () async => closed++,
      );
      expect((ok, stopped, closed), (true, 1, 1));
    });

    test('waits for an in-flight request, then closes the db', () async {
      final t = InFlight()..enter();
      var closed = false;
      final done = gracefulShutdown(
        tracker: t,
        stopAccepting: () async {},
        closeDb: () async => closed = true,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(closed, isFalse);
      t.leave();
      expect(await done, isTrue);
      expect(closed, isTrue);
    });

    test('gives up after the timeout but still closes the db', () async {
      final t = InFlight()..enter();
      var closed = false;
      final ok = await gracefulShutdown(
        tracker: t,
        timeout: const Duration(milliseconds: 50),
        stopAccepting: () async {},
        closeDb: () async => closed = true,
      );
      expect((ok, closed), (false, true));
    });

    test('requests are counted while running', () async {
      final before = inFlight.count;
      final gate = ((Request _) async {
        expect(inFlight.count, before + 1);
        return Response.ok('');
      });
      await requestLog(Log(sink: (_) {}))(gate)(
        Request('GET', Uri.parse('http://x/healthz')),
      );
      expect(inFlight.count, before);
    });
  });
}
