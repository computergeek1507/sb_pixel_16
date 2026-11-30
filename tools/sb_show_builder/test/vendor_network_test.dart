// Live check against the real xLights vendor catalog. Needs the network, so it
// only runs with SB_NETWORK=1:  SB_NETWORK=1 flutter test test/vendor_network_test.dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:sb_show_builder/core/show.dart';
import 'package:sb_show_builder/models/vendor_model.dart';
import 'package:sb_show_builder/services/xmodel_importer.dart';
import 'package:xml/xml.dart';

void main() {
  final skip = Platform.environment['SB_NETWORK'] == '1'
      ? false
      : 'set SB_NETWORK=1 to run';

  test(
    'imports real custom models from a vendor catalog',
    () async {
      final vendors = XmlDocument.parse(
        (await http.get(
          Uri.parse(
            'https://raw.githubusercontent.com/xLightsSequencer/xLights/master/download/xlights_vendors.xml',
          ),
        )).body,
      );
      final link = vendors
          .findAllElements('vendor')
          .firstWhere(
            (v) => v.getElement('name')!.innerText.contains('Gilbert'),
          )
          .getElement('link')!
          .innerText
          .trim();
      final inv = XmlDocument.parse((await http.get(Uri.parse(link))).body);
      final models = [
        for (final e in inv.findAllElements('model'))
          if (VendorModel.fromXml(e) case final m? when m.wirings.isNotEmpty) m,
      ];
      expect(models, isNotEmpty);

      var custom = 0, tried = 0;
      for (final m in models.take(12)) {
        tried++;
        final xml = (await http.get(Uri.parse(m.wirings.first.url))).body;
        try {
          final wired = importXModel(xml);
          final lm = LayoutModel.fromWired(wired, source: m.name);
          if (wired.displayAs == 'Custom') custom++;
          // ignore: avoid_print
          print(
            '${m.name}: ${wired.displayAs}, ${lm.nodeCount} nodes, '
            '${lm.portCount} port(s) x ${lm.pixelsPerPort}, catalog says ${m.pixelCount}',
          );
          expect(lm.nodeCount, greaterThan(0));
          expect(lm.capacity, greaterThanOrEqualTo(lm.nodeCount));
        } on XModelImportException catch (e) {
          // ignore: avoid_print
          print('${m.name}: skipped ($e)');
        }
      }
      expect(
        custom,
        greaterThan(0),
        reason: 'no custom models among $tried tried',
      );
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
