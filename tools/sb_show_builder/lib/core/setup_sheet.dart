/// Plain-text setup sheet for one controller: everything needed to type its
/// input and port settings into its own web page. Written for every controller
/// on an SB Player card, and the only setup path for controllers the app can't
/// configure over the network (HinksPix, Falcon V3, other E1.31/DDP boards).
library;

import 'build_info.dart';
import 'controllers.dart';
import 'show.dart';

String buildSetupSheet(ControllerPlan cp, {required String sequence}) {
  final c = cp.controller;
  final b = StringBuffer();
  void line([String s = '']) => b.writeln(s);

  final title = '${c.name} - ${c.model.label}';
  line(title);
  line('=' * title.length);
  line('Made by $generatorTag for sequence "$sequence".');
  line();
  line(
    'IP address        ${c.ip.isEmpty ? (cp.multicast ? '(not needed: multicast)' : '(not set)') : c.ip}',
  );
  line(
    'Ports             ${c.portCount} '
    '(up to ${c.maxPixelsPerPort} pixels each)',
  );
  line('Channels          ${cp.channels} (${cp.channels ~/ 3} RGB pixels)');
  line();
  line('Input');
  line('-----');
  if (cp.ddp) {
    line('Mode              DDP');
    line('Start channel     ${cp.channelStart + 1}');
    line(
      '                  The SB Player sends DDP offsets counted from the start '
      'of the sequence,',
    );
    line(
      '                  so the controller must number its channels from here '
      '(xLights calls',
    );
    line('                  this "keep channel numbers").');
  } else {
    line(
      cp.multicast
          ? 'Mode              E1.31 (sACN), multicast from the SB Player'
          : 'Mode              E1.31 (sACN), unicast from the SB Player',
    );
    final last = cp.universeCount > 1 ? '-${cp.universeEnd}' : '';
    line(
      'Universes         ${cp.universeStart}$last '
      '(${cp.universeCount} universe${cp.universeCount == 1 ? '' : 's'})',
    );
    line('Channels/universe ${cp.universeSize}');
    line(
      'Start channel     1 (the first channel of universe ${cp.universeStart})',
    );
  }
  line();
  line('Pixel ports');
  line('-----------');

  final rows = <List<String>>[
    [
      'Port',
      'Model',
      'Pixels',
      'Start ch',
      if (!cp.ddp) 'Universe:ch',
      'Order',
      'Bright',
      'Nulls',
    ],
  ];
  final unused = <int>[];
  for (final s in cp.slots) {
    final m = s.model;
    if (m == null) {
      unused.add(s.port);
      continue;
    }
    final ch = cp.controllerChannel(s);
    final (u, uc) = cp.universeOf(s.startChannel);
    rows.add([
      '${s.port}',
      m.name,
      '${s.pixelCount}',
      '$ch',
      if (!cp.ddp) '$u:$uc',
      colorOrders[s.colorOrder],
      '${s.brightness}%',
      '${s.nullPixels}',
    ]);
  }
  _table(rows, line);
  line();
  if (cp.universePerPort) {
    line('Universe per port');
    line('-----------------');
    line('Each port starts on its own universe, at channel 1. On a controller');
    line('that takes a universe per port, enter these:');
    line();
    final u = <List<String>>[
      ['Port', 'Model', 'Start universe', 'Universes', 'Channels'],
    ];
    for (final s in cp.slots) {
      if (s.model == null) continue;
      final n = s.pixelCount * 3;
      final (first, _) = cp.universeOf(s.startChannel);
      final (last, _) = cp.universeOf(s.startChannel + n - 1);
      u.add([
        '${s.port}',
        s.model!.name,
        '$first',
        last > first ? '$first-$last (${last - first + 1})' : '$first (1)',
        '$n',
      ]);
    }
    _table(u, line);
    line();
  }
  if (unused.isNotEmpty) {
    line(
      'Unused ports: ${_ranges(unused)}. Set them to 0 pixels or leave them off.',
    );
    line();
  }
  line('Notes');
  line('-----');
  line(
    '- Start ch is the channel of the port\'s first pixel, counted the way the',
  );
  line(
    '  controller counts its input${cp.ddp ? '' : ' (1 = universe ${cp.universeStart}, channel 1)'}.',
  );
  line('- Use RGB pixels, 3 channels each, no grouping, forward direction.');
  line('- Brightness is what the show was designed with; lower it on the');
  line('  controller if needed.');
  switch (c.model.autoConfig) {
    case AutoConfig.none:
      line(
        '- SB Show Builder can\'t configure this controller over the network;',
      );
      line('  enter these settings in its web page.');
    case AutoConfig.sbPixel16:
      line('- Upload to device sets this up automatically, or copy');
      line('  sb_pixel_16/<name>/config.json to the controller\'s SD card.');
    case AutoConfig.falconV4:
    case AutoConfig.genius:
      line('- Upload to device sets this up automatically.');
  }
  return b.toString();
}

/// "1-3, 5, 8-16"
String _ranges(List<int> ports) {
  final out = <String>[];
  var i = 0;
  while (i < ports.length) {
    var j = i;
    while (j + 1 < ports.length && ports[j + 1] == ports[j] + 1) {
      j++;
    }
    out.add(i == j ? '${ports[i]}' : '${ports[i]}-${ports[j]}');
    i = j + 1;
  }
  return out.join(', ');
}

/// Writes [rows] as a text table; the first row is the header.
void _table(List<List<String>> rows, void Function([String]) line) {
  final widths = [
    for (var i = 0; i < rows.first.length; i++)
      rows.map((r) => r[i].length).reduce((a, b) => a > b ? a : b),
  ];
  for (final (n, r) in rows.indexed) {
    line(
      [
        for (final (i, v) in r.indexed)
          i == r.length - 1 ? v : v.padRight(widths[i] + 2),
      ].join().trimRight(),
    );
    if (n == 0) line([for (final w in widths) '-' * w].join('  '));
  }
}
