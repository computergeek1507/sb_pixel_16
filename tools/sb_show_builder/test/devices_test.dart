import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sb_show_builder/core/controllers.dart';
import 'package:sb_show_builder/core/setup_sheet.dart';
import 'package:sb_show_builder/core/show.dart';
import 'package:sb_show_builder/models/wired_model.dart';
import 'package:sb_show_builder/services/device_upload.dart';

LayoutModel strip(int n, String name) => LayoutModel.fromWired(
  WiredModel.fromNodes(
    name: name,
    displayAs: 'Single Line',
    nodes: [
      for (var i = 0; i < n; i++) WiredNode(node: i + 1, x: i.toDouble(), y: 0),
    ],
  ),
  source: 'test',
);

LayoutModel on(
  Controller c,
  LayoutModel m, {
  required int port,
  int ports = 1,
  required int px,
}) => m
  ..controllerId = c.id
  ..startPort = port
  ..portCount = ports
  ..pixelsPerPort = px;

/// Garage: SB Pixel 16, E1.31 (A on ports 2-3, B on port 5).
/// Roof: Falcon F16V4, DDP (C on ports 1-2).
/// Yard: Genius Pro 16, E1.31 (D on port 4).
Show mixedShow() {
  final g = Controller(name: 'Garage', ip: '10.0.0.1');
  final r = Controller(
    name: 'Roof',
    ip: '10.0.0.2',
    modelId: 'falcon_f16v4',
    protocol: InputProtocol.ddp,
  );
  final y = Controller(name: 'Yard', ip: '10.0.0.3', modelId: 'genius_pro16');
  return Show(
    controllers: [g, r, y],
    settings: ShowSettings(target: ExportTarget.player, playerIp: '10.0.0.9'),
    models: [
      on(g, strip(400, 'A'), port: 2, ports: 2, px: 200),
      on(g, strip(30, 'B'), port: 5, px: 30),
      on(r, strip(1600, 'C'), port: 1, ports: 2, px: 800),
      on(y, strip(100, 'D'), port: 4, px: 100),
    ],
  );
}

void main() {
  group('controller types', () {
    test('catalog is consistent', () {
      final ids = controllerModels.map((m) => m.id).toSet();
      expect(ids, hasLength(controllerModels.length));
      for (final m in controllerModels) {
        expect(m.ports, greaterThan(0));
        expect(m.maxPixels, greaterThan(0));
        expect(
          m.falconBoardMode != null,
          m.autoConfig == AutoConfig.falconV4,
          reason: m.id,
        );
      }
      expect(controllerModelById('nope').id, sbPixel16Id);
    });

    test('limits follow the controller type', () {
      final show = mixedShow();
      final c = show.models[2]; // C on the Falcon: 800 px/port is fine
      expect(planPorts(show).ok, isTrue);
      c.pixelsPerPort = 1025;
      expect(planPorts(show).errors.single, contains('1-1024'));
      c.pixelsPerPort = 800;
      final a = show.models[0]; // A on the SB Pixel 16
      a.pixelsPerPort = 341;
      expect(planPorts(show).errors.single, contains('1-340'));
      a
        ..pixelsPerPort = 200
        ..startPort = 16;
      expect(planPorts(show).errors.first, contains('outside 1-16'));
    });

    test('fitTo spreads a model over the controller', () {
      final falcon = Controller(modelId: 'falcon_f48v4');
      final m = strip(3000, 'Tree')..startPort = 47;
      m.fitTo(falcon);
      expect(m.portCount, 2, reason: 'only ports 47-48 left');
      expect(m.pixelsPerPort, 704);
      m
        ..startPort = 1
        ..fitTo(falcon);
      expect(m.portCount, 5); // 3000 / 704
      expect(m.pixelsPerPort, 600);
    });

    test('only an SB Pixel 16 plays its own card', () {
      final c = Controller(modelId: 'genius_p16', ip: '10.0.0.5');
      final show = Show(
        controllers: [c],
        models: [strip(10, 'X')..controllerId = c.id],
      );
      expect(planPorts(show).errors.single, contains('only an SB Pixel 16'));
      show.settings.target = ExportTarget.player;
      expect(planPorts(show).ok, isTrue);
    });

    test('the player has 8 outputs per protocol', () {
      final cs = [
        for (var i = 0; i < 9; i++)
          Controller(name: 'C$i', ip: '10.0.1.$i', protocol: InputProtocol.ddp),
      ];
      final show = Show(
        controllers: cs,
        settings: ShowSettings(target: ExportTarget.player),
        models: [for (final c in cs) strip(10, c.name)..controllerId = c.id],
      );
      expect(planPorts(show).errors.single, contains('8 DDP outputs'));
      cs.last.protocol = InputProtocol.e131;
      expect(planPorts(show).ok, isTrue);
    });

    test('controllers round-trip through the project', () {
      final c = Controller(
        name: 'Odd',
        modelId: genericControllerId,
        protocol: InputProtocol.ddp,
        customPorts: 40,
        customMaxPixels: 900,
      );
      final back = Show.fromProjectJson(Show(controllers: [c]).toProjectJson())
          .controllers
          .single;
      expect(back.modelId, genericControllerId);
      expect(back.protocol, InputProtocol.ddp);
      expect(back.portCount, 40);
      expect(back.maxPixelsPerPort, 900);
    });
  });

  group('mixed E1.31 / DDP plan', () {
    test('universes skip DDP controllers; DDP keeps frame channels', () {
      final plan = planPorts(mixedShow());
      expect(plan.ok, isTrue, reason: '${plan.errors}');
      final [g, r, y] = plan.controllers;
      expect(g.universeStart, 1);
      expect(g.universeEnd, 3); // 1290 ch
      expect(r.channelStart, 1290);
      expect(r.universeCount, 0);
      expect(r.inputBase, 1290);
      expect(y.channelStart, 1290 + 4800);
      expect(y.universeStart, 4, reason: 'right after Garage');

      final out = jsonDecode(buildPlayerOutputsJson(plan));
      final e131 = (out['e131'] as List).cast<Map>();
      final ddp = (out['ddp'] as List).cast<Map>();
      expect(e131.map((e) => e['unicast_ip']), ['10.0.0.1', '10.0.0.3']);
      expect(e131.last['universe_start'], 4);
      expect(e131.last['channel_start'], 6090);
      expect(ddp.single, {
        'enabled': true,
        'ip': '10.0.0.2',
        'channel_start': 1290,
        'channel_count': 4800,
      });
      // Only SB Pixel 16s get a config.json; everyone gets a setup sheet.
      expect(controllerConfigPaths(plan).values, [
        'sb_pixel_16/Garage/config.json',
      ]);
      expect(setupSheetPaths(plan).values, [
        'setup/Garage.txt',
        'setup/Roof.txt',
        'setup/Yard.txt',
      ]);
    });

    test('SB Pixel 16 on DDP receives the player\'s frame offsets', () {
      final show = mixedShow();
      show.controllers[1].modelId = sbPixel16Id; // Roof: SB Pixel 16 on DDP
      final c = show.models[2]
        ..portCount = 5
        ..pixelsPerPort = 320;
      final plan = planPorts(show);
      expect(plan.ok, isTrue, reason: '${plan.errors}');
      final r = plan.controllers[1];
      final cfg = jsonDecode(buildControllerNetConfigJson(r));
      expect(cfg['protocol'], 1, reason: 'PROTO_DDP');
      expect(cfg.containsKey('universeStart'), isFalse);
      final ports = (cfg['ports'] as List).cast<Map<String, dynamic>>();
      expect(ports[0]['startChannel'], r.channelStart + 1);

      final frame = [for (var i = 0; i < plan.channels; i++) i % 253];
      final raw = [
        for (final p in ports) List.filled((p['pixelCount'] as int) * 3, -1),
      ];
      // DDPSender::sendFrame (sb_player_esp ddp.h): 1440-byte chunks, offset
      // counted from the start of the frame ...
      final out = jsonDecode(buildPlayerOutputsJson(plan))['ddp'][0] as Map;
      final start = out['channel_start'] as int;
      final count = out['channel_count'] as int;
      for (var sent = 0; sent < count; sent += 1440) {
        final len = (count - sent).clamp(0, 1440);
        final offset = start + sent;
        final data = frame.sublist(offset, offset + len);
        // ... parsed by parseDDP() (SBPixel16.ino).
        for (var port = 0; port < ports.length; port++) {
          final p0 = (ports[port]['startChannel'] as int) - 1;
          final p1 = p0 + (ports[port]['pixelCount'] as int) * 3 - 1;
          final a0 = offset, a1 = offset + len - 1;
          for (var a = p0 > a0 ? p0 : a0; a <= (p1 < a1 ? p1 : a1); a++) {
            raw[port][a - p0] = data[a - a0];
          }
        }
      }
      final map = plan.channelOf[c.id]!;
      for (var i = 0; i < c.nodeCount; i++) {
        final port = i ~/ 320, off = (i % 320) * 3;
        expect(raw[port][off], frame[map[i]], reason: 'node $i');
      }
    });
  });

  group('start universe and universe size', () {
    test('set per controller; auto ones number on', () {
      final show = mixedShow();
      final [g, r, y] = show.controllers;
      r.protocol = InputProtocol.e131;
      g
        ..universeStart = 100
        ..universeSize = 512;
      final plan = planPorts(show);
      expect(plan.ok, isTrue, reason: '${plan.errors}');
      final [pg, pr, py] = plan.controllers;
      expect(pg.universeStart, 100);
      expect(pg.universeCount, 3, reason: '1290 ch / 512');
      expect(pr.universeStart, 103, reason: 'auto: right after Garage');
      expect(py.universeStart, 103 + 10, reason: '4800 ch / 510 = 10');
      expect(pg.universeOf(513), (101, 1));

      final out = jsonDecode(buildPlayerOutputsJson(plan))['e131'] as List;
      expect(out[0]['universe_start'], 100);
      expect(out[0]['universe_size'], 512);
      expect(out[1]['universe_size'], 510);
      final cfg = jsonDecode(buildControllerNetConfigJson(pg));
      expect(cfg['universeStart'], 100);
      expect(cfg['universeSize'], 512);
      expect(
        buildSetupSheet(pg, sequence: 's'),
        contains('Channels/universe 512'),
      );
      expect(falconV4Strings(pr, 1, const [])[1], containsPair('u', 103 + 4));

      final back = Show.fromProjectJson(show.toProjectJson()).controllers;
      expect([back[0].universeStart, back[0].universeSize], [100, 512]);
      expect([back[1].universeStart, back[1].universeSize], [null, 510]);
    });

    test('universe per port starts each port on channel 1', () {
      final show = mixedShow();
      show.controllers[0].universePerPort = true; // Garage: A 2x200, B 30
      final plan = planPorts(show);
      expect(plan.ok, isTrue, reason: '${plan.errors}');
      final g = plan.controllers[0];
      final starts = {
        for (final s in g.slots)
          if (s.model != null) s.port: g.universeOf(s.startChannel),
      };
      expect(starts, {2: (1, 1), 3: (3, 1), 5: (5, 1)});
      expect(g.channels, 2040 + 90, reason: 'gaps padded');
      expect(g.universeCount, 5);
      expect(plan.controllers[1].channelStart, 2130);
      expect(plan.controllers[2].universeStart, 6);
      // Frame channels follow the padding: A's node 201 is port 3, pixel 1.
      final a = show.models[0];
      expect(plan.channelOf[a.id]![200], 1020);
      expect(plan.channelOf[a.id]![199], 597);
      final cfg = jsonDecode(buildControllerNetConfigJson(g));
      final ports = (cfg['ports'] as List).cast<Map>();
      expect([for (final p in ports) p['startChannel']].sublist(1, 5), [
        1,
        1021,
        2131,
        2041,
      ]);

      final sheet = buildSetupSheet(g, sequence: 's');
      expect(sheet, contains('Universe per port'));
      expect(sheet, matches(RegExp(r'\n3\s+A\s+3\s+3-4 \(2\)\s+600\n')));
      expect(sheet, matches(RegExp(r'\n5\s+B\s+5\s+5 \(1\)\s+90\n')));
      expect(
        buildSetupSheet(plan.controllers[2], sequence: 's'),
        isNot(contains('Universe per port')),
      );

      // Saved with the project; ignored on an SB Pixel 16 card.
      final back = Show.fromProjectJson(show.toProjectJson());
      expect(back.controllers[0].universePerPort, isTrue);
      final solo = Show(
        controllers: [Controller(universePerPort: true)],
        models: [
          strip(400, 'X')
            ..portCount = 2
            ..pixelsPerPort = 200,
        ],
      );
      final sp = planPorts(solo).controllers.single;
      expect(sp.universePerPort, isFalse);
      expect(sp.slots[1].startChannel, 601);
    });

    test('overlapping universes: warning on unicast, error on multicast', () {
      final show = mixedShow();
      final [g, _, y] = show.controllers;
      y.universeStart = 2; // Garage is 1-3
      var plan = planPorts(show);
      expect(plan.ok, isTrue);
      expect(plan.warnings.join(), contains('share universes'));
      y.ip = ''; // Genius on multicast
      plan = planPorts(show);
      expect(plan.errors.single, contains('share universes'));
      y.universeStart = 4;
      expect(planPorts(show).ok, isTrue);
      g.universeStart = maxE131Universe - 1;
      expect(planPorts(show).errors.single, contains('stops at 63999'));
    });
  });

  group('setup sheet', () {
    test('E1.31 sheet lists universes and each port', () {
      final plan = planPorts(mixedShow());
      final sheet = buildSetupSheet(plan.controllers[2], sequence: 'yard');
      expect(sheet, contains('Yard - Genius Pro 16 Port'));
      expect(sheet, contains('E1.31 (sACN), unicast'));
      expect(sheet, contains('Universes         4 (1 universe)'));
      expect(sheet, contains('Channels/universe 510'));
      expect(
        sheet,
        matches(RegExp(r'\n4\s+D\s+100\s+1\s+4:1\s+RGB\s+30%\s+0\n')),
      );
      expect(sheet, contains('Unused ports: 1-3, 5-16.'));

      final g = buildSetupSheet(plan.controllers[0], sequence: 'yard');
      // Port 5 (B) starts after A's 400 px: channel 1201 = universe 3, ch 181.
      expect(g, matches(RegExp(r'\n5\s+B\s+30\s+1201\s+3:181\s')));
    });

    test('DDP sheet gives the frame start channel', () {
      final plan = planPorts(mixedShow());
      final sheet = buildSetupSheet(plan.controllers[1], sequence: 'yard');
      expect(sheet, contains('Mode              DDP'));
      expect(sheet, contains('Start channel     1291'));
      expect(sheet, isNot(contains('Universe:ch')));
      expect(sheet, matches(RegExp(r'\n2\s+C\s+800\s+3691\s')));
    });
  });

  group('Falcon V4', () {
    test('strings per port, absolute and universe addressing', () {
      final plan = planPorts(mixedShow());
      final r = plan.controllers[1]; // DDP from channel 1291
      final existing = [
        {'p': 0, 'l': 9, 'g': 23},
        {'p': 1, 'l': 9},
      ];
      final strs = falconV4Strings(r, 0, existing);
      expect(strs, hasLength(16));
      expect(strs[0], containsPair('n', 800));
      expect(strs[0], containsPair('sc', 1290));
      expect(strs[1], containsPair('sc', 1290 + 2400));
      expect(strs[0], containsPair('l', 9), reason: 'bank protocol kept');
      expect(strs[0], containsPair('g', 23), reason: 'port gamma kept');
      expect(strs[1], containsPair('g', 10));
      expect(strs[0], containsPair('o', 0)); // RGB
      expect(strs[0], containsPair('b', 30));
      expect(strs[5], containsPair('n', 0), reason: 'unused port');
      expect(strs[5], containsPair('nm', 'Port 6'));

      // E1.31 controller in universe addressing mode.
      final show = mixedShow();
      show.controllers[1].protocol = InputProtocol.e131;
      final e = planPorts(show).controllers[1];
      final u = falconV4Strings(e, 1, const []);
      expect(e.universeStart, 4);
      expect(u[0], containsPair('u', 4));
      expect(u[0], containsPair('sc', 0));
      expect(u[1], containsPair('u', 4 + 2400 ~/ 510)); // ch 2401
      expect(u[1], containsPair('sc', 2400 % 510));
      expect(u[0], containsPair('l', 14), reason: 'WS2811 default');
    });

    test('encodings match xLights', () {
      expect(falconColorOrder('GRB'), 2);
      expect(falconColorOrder('BGR'), 5);
      expect(falconBrightness(100), 100);
      expect(falconBrightness(33), 30);
      expect(falconBrightness(13), 15);
      expect(falconBrightness(1), 5);
    });

    test('configure sends BM, IN and one SP per port', () async {
      final sent = <Map<String, dynamic>>[];
      var status = {'B': 0, 'O': 2, 'ps': 0, 'A': 0};
      final client = MockClient((req) async {
        expect(req.method, 'PUT');
        expect(req.url.path, '/api');
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        sent.add(body);
        final reply = {'R': 200, 'T': body['T'], 'M': body['M'], 'F': 1};
        if (body['M'] == 'ST') reply['P'] = status;
        if (body['M'] == 'BM') {
          final p = body['P'] as Map;
          status = {'B': p['B'], 'O': p['O'], 'ps': p['ps'], 'A': 0};
          reply['RB'] = 0;
        }
        if (body['M'] == 'SP' && body['T'] == 'Q') {
          reply['P'] = {'A': []};
        }
        return http.Response(jsonEncode(reply), 200);
      });
      final show = mixedShow();
      show.controllers[1].protocol = InputProtocol.e131;
      final cp = planPorts(show).controllers[1];
      final log = <String>[];
      await FalconV4Device(
        '10.0.0.2',
        client: client,
      ).configure(cp, log.add, rebootWait: Duration.zero);
      final bm = sent.firstWhere((b) => b['M'] == 'BM');
      expect(bm['P'], {'B': 0, 'O': 0, 'ps': 0});
      final inp = sent.firstWhere((b) => b['M'] == 'IN');
      expect(inp['P'], {
        'A': [
          {'u': 4, 'c': 510, 'uc': cp.universeCount, 'p': 0},
        ],
      });
      final sps = sent.where((b) => b['M'] == 'SP' && b['T'] == 'S').toList();
      expect(sps, hasLength(16));
      expect(sps[3]['B'], 3);
      expect(sps[3]['E'], 16);
      expect((sps[0]['P'] as Map)['B'], 255, reason: 'board mode unchanged');
    });
  });

  group('Genius', () {
    test('config keeps long-range outputs and sets inputs', () {
      final plan = planPorts(mixedShow());
      final y = plan.controllers[2];
      final cfg = geniusConfig(
        {
          'system': {'operating_mode': 'ddp', 'friendly_name': 'x'},
          'outputs': [
            for (var i = 0; i < 18; i++) {'virtual_strings': [], 'k': i},
          ],
        },
        y,
        16,
      );
      expect(cfg['system']['operating_mode'], 'e1.31');
      expect(cfg['inputs'], [
        {
          'start_universe': 4,
          'number_of_universes': 1,
          'channels_per_universe': 510,
          'start_channel': 1,
        },
      ]);
      final outs = cfg['outputs'] as List;
      expect(outs, hasLength(18));
      expect(outs[16], {'virtual_strings': [], 'k': 16}, reason: 'untouched');
      expect(outs[3]['virtual_strings'], [
        {'n': 'D', 'sc': 1, 'ec': 100, 'b': 30, 'st': 'rgb'},
      ]);
      expect(outs[0]['virtual_strings'], [
        {'sc': 0, 'ec': 0},
      ]);

      final show = mixedShow();
      show.controllers[2].protocol = InputProtocol.ddp;
      final d = planPorts(show).controllers[2];
      final dc = geniusConfig({'system': {}}, d, 16);
      expect(dc['system']['operating_mode'], 'ddp');
      expect(dc['system']['start_channel'], d.channelStart + 1);
      expect(dc['outputs'][3]['virtual_strings'][0]['sc'], d.channelStart + 1);
      expect(geniusBrightness(30), 30);
      expect(geniusBrightness(12), 10);
    });

    test('configure refuses a show using more ports than it has', () async {
      final client = MockClient((req) async {
        if (req.url.path == '/api/state') {
          return http.Response(
            jsonEncode({
              'system': {
                'number_of_local_outputs': 2,
                'controller_model_name': 'Genius Pixel 8',
              },
            }),
            200,
          );
        }
        fail('should stop before ${req.method} ${req.url.path}');
      });
      final cp = planPorts(mixedShow()).controllers[2]; // uses port 4
      await expectLater(
        GeniusDevice('10.0.0.3', client: client).configure(cp, (_) {}),
        throwsA(
          isA<UploadException>().having(
            (e) => e.message,
            'message',
            contains('2 local outputs'),
          ),
        ),
      );
    });
  });

  group('SB devices', () {
    test('files go up as multipart to /api/files', () async {
      late http.Request seen;
      final client = MockClient((req) async {
        seen = req;
        return http.Response('{"ok":true}', 200);
      });
      final bytes = Uint8List.fromList(List.generate(20000, (i) => i % 256));
      final progress = <double>[];
      await SbDevice(
        '10.0.0.9',
        client: client,
      ).writeFile('sequences/yard.fseq', bytes, onProgress: progress.add);
      expect(
        seen.url.toString(),
        'http://10.0.0.9/api/files?path=%2Fsequences%2Fyard.fseq',
      );
      expect(seen.headers['content-type'], startsWith('multipart/form-data'));
      final body = seen.bodyBytes;
      final text = latin1.decode(body);
      expect(text, contains('filename="yard.fseq"'));
      final start = text.indexOf('\r\n\r\n') + 4;
      expect(body.sublist(start, start + bytes.length), bytes);
      expect(progress.last, 1.0);
    });

    test('SB Pixel 16 setup: config, SD copy, reboot', () async {
      final calls = <String>[];
      final client = MockClient((req) async {
        calls.add('${req.method} ${req.url.path}');
        if (req.url.path == '/api/files') {
          return http.Response('{"error":"no SD card"}', 503);
        }
        if (req.url.path == '/api/config') {
          expect(jsonDecode(req.body)['protocol'], 0);
        }
        return http.Response('{"ok":true}', 200);
      });
      final cp = planPorts(mixedShow()).controllers[0];
      expect(
        await configureController(cp, (_) {}, client: client),
        isTrue,
        reason: 'no SD card is fine',
      );
      expect(calls, [
        'POST /api/config',
        'POST /api/files',
        'POST /api/reboot',
      ]);
      // Hand-configured types are left to the setup sheet.
      final other = mixedShow()..controllers[2].modelId = 'hinks_pro';
      final hp = planPorts(other).controllers[2];
      expect(await configureController(hp, (_) {}, client: client), isFalse);
    });
  });
}
