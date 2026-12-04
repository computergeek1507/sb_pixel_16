import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sb_show_builder/core/controllers.dart';
import 'package:sb_show_builder/core/show.dart';
import 'package:sb_show_builder/services/discovery.dart';
import 'package:sb_show_builder/ui/discover_dialog.dart';

const _pixelReply =
    '{"sb":1,"type":"sbpixel16","name":"SBPixel16-A1B2","mac":"aa:bb:cc:dd:a1:b2",'
    '"version":"1.0.0","build":22,"port":80}';

void main() {
  test('parses a reply; IP comes from the sender', () {
    final d = parseDiscoveryReply(utf8.encode(_pixelReply), '10.0.0.7')!;
    expect(d.kind, DeviceKind.sbPixel16);
    expect(d.ip, '10.0.0.7');
    expect(d.name, 'SBPixel16-A1B2');
    expect(d.mac, 'AA:BB:CC:DD:A1:B2');
    expect(d.firmware, 'v1.0.0 build 22');
  });

  test('ignores anything that is not a reply', () {
    expect(parseDiscoveryReply(utf8.encode('SBDISCOVER'), '1.2.3.4'), isNull);
    expect(parseDiscoveryReply(utf8.encode('{"sb":2}'), '1.2.3.4'), isNull);
    expect(parseDiscoveryReply([0xff, 0xfe], '1.2.3.4'), isNull);
  });

  test('normalizeMac', () {
    expect(normalizeMac('aabbccddeeff'), 'AA:BB:CC:DD:EE:FF');
    expect(normalizeMac('AA-BB-CC-DD-EE-FF'), 'AA:BB:CC:DD:EE:FF');
    expect(normalizeMac('nope'), '');
  });

  test('finds a device answering on the loopback', () async {
    // A fake device: answers "SBDISCOVER" like the firmware does.
    final dev = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    dev.listen((e) {
      final d = dev.receive();
      if (d != null && ascii.decode(d.data) == sbDiscoveryMagic) {
        dev.send(utf8.encode(_pixelReply), d.address, d.port);
      }
    });
    final found = await discoverDevices(
      timeout: const Duration(milliseconds: 400),
      targets: [InternetAddress.loopbackIPv4],
      port: dev.port,
    );
    dev.close();
    expect(found, hasLength(1)); // asked 3 times, listed once
    expect(found.single.ip, '127.0.0.1');
    expect(found.single.name, 'SBPixel16-A1B2');
  });

  test('matches a controller by MAC after its IP changed', () {
    final show = Show();
    final c = show.controllers.first
      ..ip = '10.0.0.5'
      ..mac = 'AA:BB:CC:DD:A1:B2';
    final d = parseDiscoveryReply(utf8.encode(_pixelReply), '10.0.0.9')!;
    expect(controllerFor(show, d), same(c));
    assignController(c, d);
    expect(c.ip, '10.0.0.9');
    expect(c.modelId, sbPixel16Id);
    // Saved with the show.
    final back = Controller.fromJson(c.toJson());
    expect(back.mac, 'AA:BB:CC:DD:A1:B2');
  });

  test('a controller without a MAC matches by IP', () {
    final show = Show();
    show.controllers.first.ip = '10.0.0.7';
    final d = parseDiscoveryReply(utf8.encode(_pixelReply), '10.0.0.7')!;
    expect(controllerFor(show, d), same(show.controllers.first));
    show.controllers.first.ip = '10.0.0.8';
    expect(controllerFor(show, d), isNull);
  });

  test('SB Player is remembered by MAC', () {
    final show = Show();
    final p = parseDiscoveryReply(
      utf8.encode(
        '{"sb":1,"type":"sbplayer","name":"sb-player-0C1D","mac":"11:22:33:44:0C:1D","version":"1.0.0","build":2}',
      ),
      '10.0.0.20',
    )!;
    expect(p.kind, DeviceKind.sbPlayer);
    expect(isShowPlayer(show, p), isFalse);
    assignPlayer(show, p);
    expect(show.settings.playerIp, '10.0.0.20');
    final s = ShowSettings.fromJson(show.settings.toJson());
    expect(s.playerMac, '11:22:33:44:0C:1D');
    final moved = parseDiscoveryReply(
      utf8.encode(
        '{"sb":1,"type":"sbplayer","name":"x","mac":"11:22:33:44:0c:1d"}',
      ),
      '10.0.0.21',
    )!;
    expect(isShowPlayer(show, moved), isTrue);
  });
}
