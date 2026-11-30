import 'package:flutter/material.dart';

import '../core/show.dart';
import '../models/vendor.dart';
import '../models/vendor_model.dart';
import '../services/vendor_catalog_service.dart';
import '../services/web_cors_proxy.dart';
import '../services/xmodel_download_service.dart';
import '../services/xmodel_importer.dart';

/// Browse xLights' vendor catalog (xlights_vendors.xml), pick a model and a
/// wiring variant, and get back a [LayoutModel] ready to place.
class VendorBrowserPage extends StatefulWidget {
  const VendorBrowserPage({super.key});

  @override
  State<VendorBrowserPage> createState() => _VendorBrowserPageState();
}

class _VendorBrowserPageState extends State<VendorBrowserPage> {
  final _service = VendorCatalogService();
  late Future<List<Vendor>> _future = _service.fetchVendors();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('xLights vendor catalog'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: () => setState(
              () => _future = _service.fetchVendors(forceRefresh: true),
            ),
          ),
        ],
      ),
      body: FutureBuilder<List<Vendor>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError || (snap.data?.isEmpty ?? true)) {
            return _Message(
              text: snap.hasError ? '${snap.error}' : 'No vendors found.',
              onRetry: () => setState(
                () => _future = _service.fetchVendors(forceRefresh: true),
              ),
            );
          }
          final vendors = snap.data!;
          return ListView.separated(
            itemCount: vendors.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, i) {
              final v = vendors[i];
              return ListTile(
                leading: const Icon(Icons.storefront),
                title: Text(v.name),
                subtitle: Text(
                  v.inventoryUrl,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  final result = await Navigator.of(context).push<LayoutModel>(
                    MaterialPageRoute(
                      builder: (_) =>
                          _VendorModelsPage(vendor: v, service: _service),
                    ),
                  );
                  if (result != null && context.mounted) {
                    Navigator.of(context).pop(result);
                  }
                },
              );
            },
          );
        },
      ),
    );
  }
}

class _VendorModelsPage extends StatefulWidget {
  const _VendorModelsPage({required this.vendor, required this.service});
  final Vendor vendor;
  final VendorCatalogService service;

  @override
  State<_VendorModelsPage> createState() => _VendorModelsPageState();
}

class _VendorModelsPageState extends State<_VendorModelsPage> {
  late Future<VendorModelsResult> _future = widget.service.fetchVendorModels(
    widget.vendor,
  );
  String _query = '';
  bool _busy = false;

  Future<void> _pick(VendorModel m) async {
    if (m.wirings.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${m.name} has no downloadable .xmodel.')),
      );
      return;
    }
    var wiring = m.wirings.first;
    if (m.wirings.length > 1) {
      final chosen = await showDialog<ModelWiring>(
        context: context,
        builder: (context) => SimpleDialog(
          title: Text('${m.name}: which wiring?'),
          children: [
            for (final (i, w) in m.wirings.indexed)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, w),
                child: Text(w.name ?? 'Option ${i + 1}'),
              ),
          ],
        ),
      );
      if (chosen == null) return;
      wiring = chosen;
    }

    setState(() => _busy = true);
    try {
      final xml = await XmodelDownloadService().downloadXmodel(wiring.url);
      final wired = importXModel(xml);
      final label = wiring.name == null ? m.name : '${m.name} (${wiring.name})';
      final lm = LayoutModel.fromWired(
        wired,
        source: '${widget.vendor.name} / $label',
      )..name = m.name;
      if (mounted) Navigator.of(context).pop(lm);
    } catch (e) {
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Could not add ${m.name}'),
          content: Text('$e'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.vendor.name)),
      body: Stack(
        children: [
          FutureBuilder<VendorModelsResult>(
            future: _future,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              final r = snap.data;
              if (r == null || r.hasError || r.models.isEmpty) {
                return _Message(
                  text:
                      r?.error ??
                      (snap.hasError
                          ? '${snap.error}'
                          : 'This vendor lists no models.'),
                  onRetry: () => setState(
                    () => _future = widget.service.fetchVendorModels(
                      widget.vendor,
                      forceRefresh: true,
                    ),
                  ),
                );
              }
              final q = _query.trim().toLowerCase();
              final models = q.isEmpty
                  ? r.models
                  : r.models
                        .where(
                          (m) =>
                              m.name.toLowerCase().contains(q) ||
                              (m.type ?? '').toLowerCase().contains(q),
                        )
                        .toList();
              return Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: TextField(
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        hintText: 'Search models',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      onChanged: (v) => setState(() => _query = v),
                    ),
                  ),
                  Expanded(
                    child: ListView.separated(
                      itemCount: models.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, i) {
                        final m = models[i];
                        final details = [
                          if (m.type != null) m.type!,
                          if (m.pixelCount != null) '${m.pixelCount} px',
                          if (m.width != null && m.height != null)
                            '${m.width} x ${m.height}',
                          if (m.wirings.isEmpty) 'no .xmodel',
                        ].join(' · ');
                        return ListTile(
                          enabled: m.wirings.isNotEmpty && !_busy,
                          leading: SizedBox(
                            width: 56,
                            height: 56,
                            child: _Thumb(url: m.imageFile),
                          ),
                          title: Text(m.name),
                          subtitle: Text(details),
                          trailing: const Icon(Icons.add_circle_outline),
                          onTap: () => _pick(m),
                        );
                      },
                    ),
                  ),
                ],
              );
            },
          ),
          if (_busy)
            const ColoredBox(
              color: Colors.black45,
              child: Center(child: CircularProgressIndicator()),
            ),
        ],
      ),
    );
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({required this.url});
  final String? url;

  @override
  Widget build(BuildContext context) {
    const placeholder = Icon(Icons.lightbulb_outline, color: Colors.white24);
    final u = url;
    if (u == null || !u.startsWith('http')) return placeholder;
    return Image.network(
      maybeProxied(u).toString(),
      fit: BoxFit.contain,
      errorBuilder: (_, _, _) => placeholder,
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.text, required this.onRetry});
  final String text;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(text, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh),
            label: const Text('Retry'),
          ),
        ],
      ),
    ),
  );
}
