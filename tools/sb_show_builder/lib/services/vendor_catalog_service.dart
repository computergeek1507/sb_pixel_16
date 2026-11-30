import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import '../io/platform.dart' as io;
import '../models/vendor.dart';
import '../models/vendor_model.dart';
import 'web_cors_proxy.dart';

const _vendorsUrl =
    'https://raw.githubusercontent.com/xLightsSequencer/xLights/master/download/xlights_vendors.xml';
const _fetchTimeout = Duration(seconds: 10);

/// Result of fetching one vendor's model inventory: either [models] (which
/// may still be a partial list if some `<model>` entries were malformed) or
/// a human-readable [error] — never both, and fetching one vendor never
/// throws in a way that could break the vendor list screen.
class VendorModelsResult {
  final List<VendorModel> models;
  final String? error;
  const VendorModelsResult({this.models = const [], this.error});
  bool get hasError => error != null;
}

/// Fetches and caches xLights' vendor catalog and each vendor's model
/// inventory. Network failures fall back to the last cached copy so the app
/// stays usable offline; a vendor whose own fetch fails does not affect any
/// other vendor. On web, per-vendor fetches go through [maybeProxied] since
/// vendor sites don't send CORS headers — GitHub's raw content does, so the
/// top-level vendor list is fetched directly even on web.
class VendorCatalogService {
  static const _vendorsCacheKey = 'cache.vendors.xml';

  Future<List<Vendor>> fetchVendors({bool forceRefresh = false}) async {
    String? xml;

    if (!forceRefresh) {
      xml = await io.storeGet(_vendorsCacheKey);
    }
    if (xml == null || forceRefresh) {
      try {
        final response = await http
            .get(Uri.parse(_vendorsUrl))
            .timeout(_fetchTimeout);
        if (response.statusCode == 200) {
          xml = response.body;
          await io.storeSet(_vendorsCacheKey, xml);
        }
      } catch (_) {
        // Fall through to the cached copy, if any.
      }
      xml ??= await io.storeGet(_vendorsCacheKey);
    }

    if (xml == null) {
      throw Exception(
        'Could not reach the xLights vendor catalog and no offline copy is cached.',
      );
    }

    return _parseVendors(xml);
  }

  List<Vendor> _parseVendors(String xml) {
    try {
      final doc = XmlDocument.parse(xml);
      final vendors = <Vendor>[];
      for (final e in doc.findAllElements('vendor')) {
        final v = Vendor.fromXml(e);
        if (v != null && !isDmxVendor(v.name)) vendors.add(v);
      }
      return vendors;
    } on XmlException {
      return const [];
    }
  }

  Future<VendorModelsResult> fetchVendorModels(
    Vendor vendor, {
    bool forceRefresh = false,
  }) async {
    final cacheKey = 'cache.models.${vendor.inventoryUrl}';
    String? xml;

    if (!forceRefresh) {
      xml = await io.storeGet(cacheKey);
    }
    if (xml == null || forceRefresh) {
      try {
        final response = await http
            .get(maybeProxied(vendor.inventoryUrl))
            .timeout(_fetchTimeout);
        if (response.statusCode == 200) {
          xml = response.body;
          await io.storeSet(cacheKey, xml);
        } else {
          xml ??= await io.storeGet(cacheKey);
          if (xml == null) {
            return VendorModelsResult(
              error: 'Vendor returned HTTP ${response.statusCode}.',
            );
          }
        }
      } catch (e) {
        xml ??= await io.storeGet(cacheKey);
        if (xml == null) {
          return VendorModelsResult(error: 'Could not reach this vendor: $e');
        }
      }
    }

    try {
      final doc = XmlDocument.parse(xml);
      final models = <VendorModel>[];
      for (final e in doc.findAllElements('model')) {
        final m = VendorModel.fromXml(e);
        if (m != null) models.add(m);
      }
      return VendorModelsResult(models: models);
    } on XmlException catch (e) {
      return VendorModelsResult(
        error: 'This vendor\'s catalog isn\'t valid XML: ${e.message}',
      );
    }
  }
}
