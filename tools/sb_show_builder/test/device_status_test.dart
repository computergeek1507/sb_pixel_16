import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sb_show_builder/services/device_status.dart';

void main() {
  test('SB Pixel 16 online reports its firmware build', () async {
    Uri? asked;
    final s = await probeDevice(
      '10.0.0.1',
      sbPixel16: true,
      client: MockClient((r) async {
        asked = r.url;
        return http.Response('{"fps":40,"version":"1.0.0","build":18}', 200);
      }),
    );
    expect(asked.toString(), 'http://10.0.0.1/api/status');
    expect(s.reach, Reach.online);
    expect(s.ms, isNotNull);
    expect(s.detail, 'Firmware v1.0.0 build 18');
  });

  test('other devices are online on any HTTP answer', () async {
    Uri? asked;
    final s = await probeDevice(
      '10.0.0.2',
      client: MockClient((r) async {
        asked = r.url;
        return http.Response('nope', 404);
      }),
    );
    expect(asked.toString(), 'http://10.0.0.2/');
    expect(s.reach, Reach.online);
    expect(s.detail, isNull);
  });

  test('non-JSON status is still online', () async {
    final s = await probeDevice(
      '10.0.0.3',
      sbPixel16: true,
      client: MockClient((_) async => http.Response('<html>', 200)),
    );
    expect(s.reach, Reach.online);
    expect(s.detail, isNull);
  });

  test('connection error is offline', () async {
    final s = await probeDevice(
      '10.0.0.4',
      client: MockClient((_) async => throw http.ClientException('refused')),
    );
    expect(s.reach, Reach.offline);
  });

  test('no answer within the timeout is offline', () async {
    final s = await probeDevice(
      '10.0.0.5',
      timeout: const Duration(milliseconds: 50),
      client: MockClient((_) => Completer<http.Response>().future),
    );
    expect(s.reach, Reach.offline);
  });
}
