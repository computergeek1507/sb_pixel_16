import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sb_show_builder/core/build_info.dart';
import 'package:sb_show_builder/core/effects.dart';
import 'package:sb_show_builder/core/render.dart';
import 'package:sb_show_builder/core/show.dart';
import 'package:sb_show_builder/models/wired_model.dart';
import 'package:sb_show_builder/services/xmodel_importer.dart';

LayoutModel strip(int n, {String name = 'strip'}) => LayoutModel.fromWired(
  WiredModel.fromNodes(
    name: name,
    displayAs: 'Single Line',
    nodes: [
      for (var i = 0; i < n; i++) WiredNode(node: i + 1, x: i.toDouble(), y: 0),
    ],
  ),
  source: 'test',
);

/// Mirrors FseqPlayer::openFile() in firmware/SBPixel16/fseq_player.h.
({int dataStart, int channels, int frames, int stepMs}) firmwareOpen(
  Uint8List h,
) {
  int rd16(int o) => h[o] | h[o + 1] << 8;
  int rd32(int o) => h[o] | h[o + 1] << 8 | h[o + 2] << 16 | h[o + 3] << 24;
  expect(String.fromCharCodes(h, 0, 4), 'PSEQ');
  expect(h[7], 2, reason: 'major version');
  expect(h[20] & 0x0F, 0, reason: 'firmware skips compressed files');
  expect(h[22], 0, reason: 'no sparse ranges');
  final channels = rd32(10), frames = rd32(14);
  expect(channels, greaterThan(0));
  expect(channels, lessThanOrEqualTo(262144), reason: 'FSEQ_MAX_FRAME');
  return (
    dataStart: rd16(4),
    channels: channels,
    frames: frames,
    stepMs: h[18],
  );
}

void main() {
  group('custom xmodel import', () {
    test('compressed custom model keeps node order and grid shape', () {
      // 3x2 grid: nodes 1..3 left-to-right on row 0, 4..6 right-to-left on row 1.
      const xml =
          '<custommodel name="Test Prop" CustomWidth="3" CustomHeight="2" '
          'CustomModelCompressed="1,0,0;2,0,1;3,0,2;4,1,2;5,1,1;6,1,0" />';
      final m = LayoutModel.fromWired(importXModel(xml), source: 'test');
      expect(m.name, 'Test Prop');
      expect(m.nodeCount, 6);
      expect(m.aspect, closeTo(2.0, 1e-9)); // 2 col gaps wide, 1 row gap tall
      // node 1 top-left, node 4 bottom-right, node 6 bottom-left
      expect([m.xy[0], m.xy[1]], [0.0, 0.0]);
      expect([m.xy[6], m.xy[7]], [1.0, 1.0]);
      expect([m.xy[10], m.xy[11]], [0.0, 1.0]);
      expect(m.portCount, 1);
      expect(m.pixelsPerPort, 6);
    });

    test('legacy CustomModel grid and xLights export wrapper', () {
      const xml =
          '<models type="exported"><model name="Legacy" DisplayAs="Custom" '
          'CustomModel="1,,2;,3,;4,,5" /></models>';
      final m = LayoutModel.fromWired(importXModel(xml), source: 'test');
      expect(m.nodeCount, 5);
      expect([m.xy[4], m.xy[5]], [0.5, 0.5]); // node 3 in the middle
    });

    test('gaps in node numbering keep their channel slot', () {
      const xml =
          '<custommodel name="Gappy" CustomModelCompressed="1,0,0;4,0,3" />';
      final m = LayoutModel.fromWired(importXModel(xml), source: 'test');
      expect(m.nodeCount, 4);
    });

    test('big custom model spreads over enough ports', () {
      final cells = [
        for (var i = 0; i < 1000; i++) '${i + 1},${i ~/ 40},${i % 40}',
      ].join(';');
      final m = LayoutModel.fromWired(
        importXModel(
          '<custommodel name="Big" CustomModelCompressed="$cells" />',
        ),
        source: 'test',
      );
      expect(m.portCount, 3); // 1000 / 340 -> 3 ports
      expect(m.pixelsPerPort, 334);
      expect(m.capacity, greaterThanOrEqualTo(1000));
    });
  });

  group('port plan and config.json', () {
    test('ports are packed in port order and unused ports are dark', () {
      final a = strip(100, name: 'A')
        ..startPort = 3
        ..portCount = 2
        ..pixelsPerPort = 50
        ..colorOrder = 0
        ..brightness = 60;
      final b = strip(30, name: 'B')..startPort = 1;
      final show = Show(models: [a, b]);
      final plan = planPorts(show);
      expect(plan.errors, isEmpty);
      expect(plan.channels, (30 + 50 + 50) * 3);

      final cfg = jsonDecode(buildConfigJson(plan)) as Map<String, dynamic>;
      expect(cfg['protocol'], 2);
      expect(cfg.containsKey('network'), isFalse);
      final ports = (cfg['ports'] as List).cast<Map<String, dynamic>>();
      expect(ports, hasLength(16));
      expect(ports[0], containsPair('startChannel', 1));
      expect(ports[0], containsPair('pixelCount', 30));
      expect(ports[2], containsPair('startChannel', 91));
      expect(ports[3], containsPair('startChannel', 241));
      expect(ports[2], containsPair('colorOrder', 0));
      expect(ports[2], containsPair('brightness', 60));
      // unused: 1 pixel, brightness 0, past the end of the frame
      expect(ports[1], containsPair('brightness', 0));
      expect(ports[1]['startChannel'], greaterThan(plan.channels));
      for (final p in ports) {
        expect(p['pixelCount'], inInclusiveRange(1, maxPixelsPerPort));
        expect(p['grouping'], 1);
      }

      // node 50 of A (0-based 50) is the first pixel of port 4
      expect(plan.channelOf[a.id]![50], 240);
      expect(plan.channelOf[a.id]![49], 90 + 49 * 3);
    });

    test('overlapping ports and over-limit pixels are errors', () {
      final a = strip(10)
        ..startPort = 1
        ..portCount = 2;
      final b = strip(10)..startPort = 2;
      final c = strip(10)
        ..startPort = 5
        ..pixelsPerPort = 400;
      final plan = planPorts(Show(models: [a, b, c]));
      expect(plan.errors.any((e) => e.contains('Port 2')), isTrue);
      expect(plan.errors.any((e) => e.contains('340')), isTrue);
    });

    test('nodes that do not fit are a warning and unmapped', () {
      final a = strip(100)..pixelsPerPort = 60;
      final plan = planPorts(Show(models: [a]));
      expect(plan.ok, isTrue);
      expect(plan.warnings, hasLength(1));
      expect(plan.channelOf[a.id]![59], 177);
      expect(plan.channelOf[a.id]![60], -1);
    });
  });

  group('SB Player card', () {
    /// Two controllers: A (400 nodes, ports 2-3) and B (30 nodes, port 5) on
    /// the first; C (600 nodes, ports 1-2) on the second.
    Show playerShow(String ip1, [String ip2 = '192.168.1.202']) {
      final c1 = Controller(name: 'Garage', ip: ip1);
      final c2 = Controller(name: 'Roof', ip: ip2);
      return Show(
        controllers: [c1, c2],
        models: [
          strip(400, name: 'A')
            ..controllerId = c1.id
            ..startPort = 2
            ..portCount = 2
            ..pixelsPerPort = 200,
          strip(30, name: 'B')
            ..controllerId = c1.id
            ..startPort = 5,
          strip(600, name: 'C')
            ..controllerId = c2.id
            ..startPort = 1
            ..portCount = 2
            ..pixelsPerPort = 300,
        ],
        settings: ShowSettings(target: ExportTarget.player),
      );
    }

    test('needs a valid, distinct IP for every used controller', () {
      expect(planPorts(playerShow('')).ok, isFalse);
      expect(planPorts(playerShow('192.168.1.256')).ok, isFalse);
      expect(planPorts(playerShow('10.0.0')).ok, isFalse);
      expect(planPorts(playerShow('10.0.0.5', '10.0.0.5')).ok, isFalse);
      expect(planPorts(playerShow('192.168.1.200')).ok, isTrue);

      // An empty controller needs no IP, and is only a warning.
      final show = playerShow('192.168.1.200');
      show.models.removeWhere((m) => m.name == 'C');
      show.controllers[1].ip = '';
      final plan = planPorts(show);
      expect(plan.ok, isTrue);
      expect(plan.warnings.single, contains('Roof has no models'));
      expect(jsonDecode(buildPlayerOutputsJson(plan))['e131'], hasLength(1));
    });

    test('an SB Pixel 16 card refuses models on two controllers', () {
      final show = playerShow('192.168.1.200')
        ..settings.target = ExportTarget.pixel16;
      expect(planPorts(show).errors.single, contains('Garage, Roof'));
      show.models.removeWhere((m) => m.name != 'C');
      final plan = planPorts(show);
      expect(plan.ok, isTrue);
      expect(plan.channels, 1800);
      final cfg = jsonDecode(buildConfigJson(plan));
      expect(cfg['ports'][0], containsPair('startChannel', 1));
      expect(cfg['ports'][0], containsPair('pixelCount', 300));
    });

    test('controllers sit end to end with their own universes', () {
      final plan = planPorts(playerShow('192.168.1.200'));
      final [g, r] = plan.controllers;
      expect(g.channelStart, 0);
      expect(g.channels, (200 + 200 + 30) * 3);
      expect(g.universeStart, 1);
      expect(g.universeEnd, 3); // 1290 channels / 510
      expect(r.channelStart, 1290);
      expect(r.channels, 1800);
      expect(r.universeStart, 4);
      expect(plan.channels, 1290 + 1800);
      // Port start channels count from each controller's first channel.
      expect(r.slots[0].startChannel, 1);
      expect(r.slots[1].startChannel, 901);
      // channelOf is the absolute FSEQ channel.
      final show = playerShow('192.168.1.200');
      final c = show.models.last;
      final map = planPorts(show).channelOf[c.id]!;
      expect(map[0], 1290);
      expect(map[300], 1290 + 900, reason: 'first pixel of its 2nd port');
    });

    test('outputs, playlist, schedule and config paths', () {
      final plan = planPorts(playerShow('192.168.1.200'));
      final out = jsonDecode(buildPlayerOutputsJson(plan));
      final e = (out['e131'] as List).cast<Map<String, dynamic>>();
      expect(e, hasLength(2));
      expect(e[0], {
        'enabled': true,
        'universe_start': 1,
        'universe_size': 510,
        'channel_start': 0,
        'channel_count': 1290,
        'multicast': false,
        'unicast_ip': '192.168.1.200',
      });
      expect(e[1], containsPair('universe_start', 4));
      expect(e[1], containsPair('channel_start', 1290));
      expect(e[1], containsPair('channel_count', 1800));
      expect(e[1], containsPair('unicast_ip', '192.168.1.202'));
      expect(out['ddp'], isEmpty);

      final paths = controllerConfigPaths(plan).values.toList();
      expect(paths, [
        'sb_pixel_16/Garage/config.json',
        'sb_pixel_16/Roof/config.json',
      ]);
      final same = playerShow('192.168.1.200');
      same.controllers[1].name = 'garage';
      expect(
        controllerConfigPaths(planPorts(same)).values.last,
        'sb_pixel_16/garage_2/config.json',
      );

      final pl = jsonDecode(buildPlayerPlaylistJson('yard'));
      expect(pl, {
        'repeat': true,
        'shuffle': false,
        'entries': ['yard.fseq'],
      });
      final sch = jsonDecode(buildPlayerScheduleJson('yard'));
      expect(sch['boot_playlist'], 'yard.json');
      expect(sch['entries'], isEmpty);
    });

    test('every FSEQ channel lands on the right controller pixel', () {
      final show = playerShow('192.168.1.200');
      final plan = planPorts(show);
      final out = jsonDecode(buildPlayerOutputsJson(plan));
      final outputs = (out['e131'] as List).cast<Map<String, dynamic>>();

      // A frame where every channel holds its own index (mod 251).
      final frame = [for (var c = 0; c < plan.channels; c++) c % 251];
      final received = <List<List<int>>>[];
      for (final (k, cp) in plan.used.indexed) {
        final e = outputs[k];
        final cfg = jsonDecode(buildControllerNetConfigJson(cp));
        expect(cfg['protocol'], 0, reason: 'PROTO_E131');
        expect(cfg.containsKey('network'), isFalse);
        final ports = (cfg['ports'] as List).cast<Map<String, dynamic>>();
        final rawBuf = [
          for (final p in ports) List.filled((p['pixelCount'] as int) * 3, -1),
        ];
        // E131Sender::sendFrame (sb_player_esp e131.h) ...
        final start = e['channel_start'] as int;
        final count = e['channel_count'] as int;
        final size = e['universe_size'] as int;
        var u = e['universe_start'] as int;
        for (var ch = 0; ch < count; ch += size, u++) {
          final data = frame.sublist(
            start + ch,
            start + (ch + size).clamp(0, count),
          );
          // ... received by parseE131() (SBPixel16.ino) on that controller.
          for (var port = 0; port < 16; port++) {
            final p0 = (ports[port]['startChannel'] as int) - 1;
            final p1 = p0 + (ports[port]['pixelCount'] as int) * 3 - 1;
            if (u < (cfg['universeStart'] as int)) continue;
            final u0 =
                (u - (cfg['universeStart'] as int)) *
                (cfg['universeSize'] as int);
            final u1 = u0 + data.length - 1;
            for (var a = p0 > u0 ? p0 : u0; a <= (p1 < u1 ? p1 : u1); a++) {
              rawBuf[port][a - p0] = data[a - u0];
            }
          }
        }
        received.add(rawBuf);
      }

      // Each model's nodes arrive on its own ports, in order, as rendered.
      for (final m in show.models) {
        final cp = plan.of(show.controllerOf(m));
        final buf = received[plan.used.toList().indexOf(cp)];
        final map = plan.channelOf[m.id]!;
        for (var i = 0; i < m.nodeCount; i++) {
          final port = m.startPort - 1 + i ~/ m.pixelsPerPort;
          final off = (i % m.pixelsPerPort) * 3;
          for (var b = 0; b < 3; b++) {
            expect(
              buf[port][off + b],
              frame[map[i] + b],
              reason: '${m.name} node $i',
            );
          }
        }
      }
      // Unused ports get nothing.
      for (final unused in [0, 3, 5, 15]) {
        expect(received[0][unused].every((v) => v == -1), isTrue);
      }
      expect(received[1][2].every((v) => v == -1), isTrue);
    });

    test('controllers and assignments are saved in the project', () {
      final show = playerShow('10.1.2.3');
      final back = Show.fromProjectJson(show.toProjectJson());
      expect(back.settings.target, ExportTarget.player);
      expect(back.controllers.map((c) => (c.name, c.ip)).toList(), [
        ('Garage', '10.1.2.3'),
        ('Roof', '192.168.1.202'),
      ]);
      expect(back.controllerOf(back.models.last).name, 'Roof');

      // Older files: no controllers list, IP in the settings.
      final old = Show.fromProjectJson(
        '{"format":"sb_show_builder","settings":{"controllerIp":"10.9.9.9"},'
        '"models":[]}',
      );
      expect(old.controllers.single.ip, '10.9.9.9');
      expect(old.settings.target, ExportTarget.pixel16);
    });

    test('removing a controller moves its models to the first', () {
      final show = playerShow('10.1.2.3');
      show.removeController(show.controllers[1]);
      expect(show.controllers, hasLength(1));
      expect(show.modelsOn(show.controllers.first), hasLength(3));
      show.removeController(show.controllers.first);
      expect(show.controllers, hasLength(1), reason: 'never empty');
      for (var i = 0; i < 2 * maxControllers; i++) {
        show.addController();
      }
      expect(show.controllers, hasLength(maxControllers));
    });
  });

  group('FSEQ export', () {
    test('file is what the SB Pixel 16 firmware expects', () async {
      final a = strip(20)
        ..effect = EffectSettings(effect: 'solid', colors: [0x123456, 0, 0]);
      final show = Show(
        models: [a],
        settings: ShowSettings(seconds: 30, stepMs: 25),
      );
      final plan = planPorts(show);
      final bytes = await renderFseq(show, plan);
      final h = firmwareOpen(bytes);
      expect(h.frames, 1200);
      expect(h.stepMs, 25);
      expect(h.channels, 60);
      expect(h.dataStart % 4, 0);
      expect(bytes.length, h.dataStart + h.channels * h.frames);
      // last frame, first pixel
      final last = h.dataStart + (h.frames - 1) * h.channels;
      expect(bytes.sublist(last, last + 3), [0x12, 0x34, 0x56]);
    });

    test('a full 16 x 340 controller fits the firmware frame buffer', () async {
      final models = [for (var p = 1; p <= 16; p++) strip(340)..startPort = p];
      final show = Show(models: models, settings: ShowSettings(seconds: 1));
      final plan = planPorts(show);
      expect(plan.channels, 16 * 340 * 3);
      firmwareOpen(fseqHeader(channels: plan.channels, frames: 40, stepMs: 25));
    });
  });

  group('effects', () {
    test('every effect renders every mapping', () {
      final xy = Float64List.fromList([
        for (var i = 0; i < 64; i++) ...[(i % 8) / 7, (i ~/ 8) / 7],
      ]);
      for (final e in effects) {
        for (final map in mappings.keys) {
          final m =
              LayoutModel(
                  id: 'x',
                  name: 'm',
                  source: '',
                  displayAs: '',
                  xy: xy,
                  aspect: 1,
                )
                ..effect = EffectSettings(
                  effect: e.id,
                  mapping: map,
                  speed: 200,
                  intensity: 200,
                );
          final r = ModelRenderer(m);
          for (var f = 0; f < 80; f++) {
            r.render(FrameTime(f, f * 0.025, 30, 0.025));
          }
          expect(r.out.length, 64 * 3, reason: e.id);
        }
      }
    });

    test('periodic effects line up at the loop point', () {
      final xy = Float64List.fromList([
        for (var i = 0; i < 30; i++) ...[i / 29, 0.5],
      ]);
      const stateful = {'fire', 'meteor'};
      for (final e in effects.where((e) => !stateful.contains(e.id))) {
        for (final speed in [1, 77, 128, 255]) {
          final m = LayoutModel(
            id: 'x',
            name: 'm',
            source: '',
            displayAs: '',
            xy: xy,
            aspect: 30,
          )..effect = EffectSettings(effect: e.id, speed: speed);
          final r = ModelRenderer(m);
          final first = Uint8List.fromList(
            r.render(const FrameTime(0, 0, 30, 0.025)),
          );
          final wrap = r.render(const FrameTime(1200, 30, 30, 0.025));
          expect(wrap, first, reason: '${e.id} at speed $speed');
        }
      }
    });
  });

  test('sequence names fit the firmware path buffer', () {
    final name = safeFileName('My Really Long Christmas Show!');
    expect(name.length, maxSequenceName);
    // "/sequences/<name>.fseq" + NUL must fit g_fseqName[32]
    expect('/sequences/$name.fseq'.length + 1, lessThanOrEqualTo(32));
    expect(safeFileName('a/b:c'), 'a_b_c');
    expect(safeFileName('   '), 'show');
  });

  test('exports are stamped with the build', () {
    final h = fseqHeader(channels: 3, frames: 1, stepMs: 25);
    expect(
      ascii.decode(h.sublist(32), allowInvalid: false),
      contains(generatorTag),
    );
    expect(jsonDecode(Show().toProjectJson())['generator'], generatorTag);
  });

  test('project file round-trips', () {
    final a = strip(12, name: 'Arch')
      ..startPort = 4
      ..x = 321
      ..effect = EffectSettings(
        effect: 'twinkle',
        colors: [0xABCDEF, 0x010203, 0x0F0F0F],
        palette: 'ocean',
      );
    final show = Show(
      models: [a],
      settings: ShowSettings(seconds: 45, fileName: 'yard'),
    );
    final back = Show.fromProjectJson(show.toProjectJson());
    expect(back.settings.seconds, 45);
    expect(back.settings.fileName, 'yard');
    final b = back.models.single;
    expect(b.name, 'Arch');
    expect(b.startPort, 4);
    expect(b.x, 321);
    expect(b.nodeCount, 12);
    expect(b.effect.toJson(), a.effect.toJson());
    expect(
      () => Show.fromProjectJson('{"format":"other"}'),
      throwsFormatException,
    );
  });
}
