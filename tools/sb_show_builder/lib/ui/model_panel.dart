import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../core/effects.dart';
import '../core/show.dart';
import 'color_dialog.dart';
import 'media_section.dart';

/// Properties of the selected model: wiring to the controller and its effect.
class ModelPanel extends StatelessWidget {
  const ModelPanel({super.key, required this.state, required this.model});
  final ShowState state;
  final LayoutModel model;

  @override
  Widget build(BuildContext context) {
    final m = model;
    final e = m.effect;
    final info = effectById(e.effect);
    final isMedia = info.id == 'media';
    void edit(VoidCallback f) {
      f();
      state.changed();
    }

    final maxPorts = numPorts - m.startPort + 1;
    return ListView(
      key: ValueKey(m.id),
      padding: const EdgeInsets.all(12),
      children: [
        TextFormField(
          initialValue: m.name,
          decoration: const InputDecoration(labelText: 'Name', isDense: true),
          onChanged: (v) => edit(() => m.name = v),
        ),
        const SizedBox(height: 6),
        Text(
          '${m.displayAs.isEmpty ? 'Model' : m.displayAs} · ${m.nodeCount} nodes\n${m.source}',
          style: Theme.of(context).textTheme.bodySmall,
        ),

        const _Header('Controller ports'),
        Row(
          children: [
            Expanded(
              child: _Drop<int>(
                label: 'Start port',
                value: m.startPort,
                items: {for (var p = 1; p <= numPorts; p++) p: '$p'},
                onChanged: (v) => edit(() {
                  m.startPort = v;
                  if (m.endPort > numPorts) m.portCount = numPorts - v + 1;
                }),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _Drop<int>(
                label: 'Ports',
                value: m.portCount.clamp(1, maxPorts),
                items: {for (var n = 1; n <= maxPorts; n++) n: '$n'},
                onChanged: (v) => edit(() {
                  m.portCount = v;
                  m.autoPixelsPerPort();
                }),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: IntField(
                key: ValueKey('ppp${m.id}'),
                label: 'Pixels per port',
                value: m.pixelsPerPort,
                min: 1,
                max: maxPixelsPerPort,
                onChanged: (v) => edit(() => m.pixelsPerPort = v),
              ),
            ),
            TextButton(
              onPressed: () => edit(m.autoPixelsPerPort),
              child: const Text('Auto'),
            ),
          ],
        ),
        Text(
          m.capacity >= m.nodeCount
              ? '${m.capacity} pixels on ${m.portCount} port(s) for ${m.nodeCount} nodes'
              : '${m.capacity} pixels on ${m.portCount} port(s): ${m.nodeCount - m.capacity} nodes will not light. '
                    'Use more ports or more pixels per port (max $maxPixelsPerPort).',
          style: TextStyle(
            fontSize: 12,
            color: m.capacity >= m.nodeCount ? null : Colors.orangeAccent,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _Drop<int>(
                label: 'Color order',
                value: m.colorOrder,
                items: {for (final (i, n) in colorOrders.indexed) i: n},
                onChanged: (v) => edit(() => m.colorOrder = v),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: IntField(
                key: ValueKey('null${m.id}'),
                label: 'Null pixels',
                value: m.nullPixels,
                min: 0,
                max: maxNullPixels,
                onChanged: (v) => edit(() => m.nullPixels = v),
              ),
            ),
          ],
        ),
        _Slider(
          label: 'Brightness',
          value: m.brightness,
          max: 100,
          suffix: '%',
          onChanged: (v) => edit(() => m.brightness = v),
        ),
        _Slider(
          label: 'Size on layout',
          value: m.width.round().clamp(20, 1600),
          min: 20,
          max: 1600,
          onChanged: (v) => edit(() => m.width = v.toDouble()),
        ),

        const _Header('Effect'),
        _Drop<String>(
          label: 'Effect',
          value: info.id,
          items: {for (final x in effects) x.id: x.name},
          onChanged: (v) => edit(() => e.effect = v),
        ),
        _Slider(
          label: isMedia ? 'Play speed' : 'Speed',
          value: e.speed,
          max: 255,
          onChanged: (v) => edit(() => e.speed = v),
        ),
        if (info.intensityLabel != '—')
          _Slider(
            label: info.intensityLabel,
            value: e.intensity,
            max: 255,
            onChanged: (v) => edit(() => e.intensity = v),
          ),
        if (isMedia) ...[
          MediaSection(state: state, effect: e, onChanged: state.changed),
        ] else ...[
          const SizedBox(height: 4),
          Row(
            children: [
              for (var i = 0; i < 3; i++)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: _Swatch(
                    label: const ['Fx', 'Bg', 'Cs'][i],
                    color: e.colors[i],
                    onTap: () async {
                      final c = await pickColor(context, e.colors[i]);
                      if (c != null) edit(() => e.colors[i] = c);
                    },
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          _Drop<String>(
            label: 'Palette',
            value: e.palette,
            items: {
              for (final MapEntry(:key, :value) in palettes.entries)
                key: key == 'default'
                    ? 'Default (${palettes[info.defaultPalette]!.$1})'
                    : value.$1,
            },
            onChanged: (v) => edit(() => e.palette = v),
          ),
          const SizedBox(height: 8),
          _Drop<String>(
            label: 'Direction',
            value: e.mapping,
            items: mappings,
            onChanged: (v) => edit(() => e.mapping = v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text('Reverse'),
            value: e.reverse,
            onChanged: (v) => edit(() => e.reverse = v),
          ),
        ],
        const SizedBox(height: 4),
        OutlinedButton.icon(
          icon: const Icon(Icons.copy_all),
          label: const Text('Apply this effect to all models'),
          onPressed: state.show.models.length < 2
              ? null
              : () {
                  for (final o in state.show.models) {
                    if (o != m) o.effect = e.copy();
                  }
                  state.changed();
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        '${info.name} applied to ${state.show.models.length} models',
                      ),
                    ),
                  );
                },
        ),

        const Divider(height: 32),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.control_point_duplicate),
                label: const Text('Duplicate'),
                onPressed: () => state.duplicate(m),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.redAccent,
                ),
                icon: const Icon(Icons.delete_outline),
                label: const Text('Remove'),
                onPressed: () => state.remove(m.id),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 8),
    child: Text(
      text,
      style: Theme.of(context).textTheme.titleSmall
          ?.copyWith(color: Colors.amber),
    ),
  );
}

class _Drop<T> extends StatelessWidget {
  const _Drop({
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
  });
  final String label;
  final T value;
  final Map<T, String> items;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => DropdownButtonFormField<T>(
    key: ValueKey('$label/$value'),
    initialValue: items.containsKey(value) ? value : items.keys.first,
    isExpanded: true,
    decoration: InputDecoration(labelText: label, isDense: true),
    items: [
      for (final MapEntry(:key, :value) in items.entries)
        DropdownMenuItem(
          value: key,
          child: Text(value, overflow: TextOverflow.ellipsis),
        ),
    ],
    onChanged: (v) {
      if (v != null) onChanged(v);
    },
  );
}

class _Slider extends StatelessWidget {
  const _Slider({
    required this.label,
    required this.value,
    required this.max,
    required this.onChanged,
    this.min = 0,
    this.suffix = '',
  });
  final String label, suffix;
  final int value, min, max;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      SizedBox(
        width: 96,
        child: Text(label, style: const TextStyle(fontSize: 13)),
      ),
      Expanded(
        child: Slider(
          value: value.clamp(min, max).toDouble(),
          min: min.toDouble(),
          max: max.toDouble(),
          onChanged: (v) => onChanged(v.round()),
        ),
      ),
      SizedBox(
        width: 44,
        child: Text('$value$suffix', textAlign: TextAlign.right),
      ),
    ],
  );
}

class _Swatch extends StatelessWidget {
  const _Swatch({
    required this.label,
    required this.color,
    required this.onTap,
  });
  final String label;
  final int color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: const {
      'Fx': 'Colour 1 (effect)',
      'Bg': 'Colour 2 (background)',
      'Cs': 'Colour 3',
    }[label]!,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Column(
        children: [
          Container(
            width: 40,
            height: 28,
            decoration: BoxDecoration(
              color: Color(0xFF000000 | color),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: Colors.white38),
            ),
          ),
          Text(label, style: const TextStyle(fontSize: 11)),
        ],
      ),
    ),
  );
}

/// Integer text field that commits on every valid edit, clamped to [min, max].
/// Picks up outside changes (e.g. "Auto") when it isn't being edited.
class IntField extends StatefulWidget {
  const IntField({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });
  final String label;
  final int value, min, max;
  final ValueChanged<int> onChanged;

  @override
  State<IntField> createState() => _IntFieldState();
}

class _IntFieldState extends State<IntField> {
  late final _ctl = TextEditingController(text: '${widget.value}');
  final _focus = FocusNode();

  @override
  void didUpdateWidget(IntField old) {
    super.didUpdateWidget(old);
    if (!_focus.hasFocus && _ctl.text != '${widget.value}') {
      _ctl.text = '${widget.value}';
    }
  }

  @override
  void dispose() {
    _ctl.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _ctl,
    focusNode: _focus,
    keyboardType: TextInputType.number,
    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
    decoration: InputDecoration(
      labelText: widget.label,
      helperText: '${widget.min}-${widget.max}',
      isDense: true,
    ),
    onChanged: (t) {
      final v = int.tryParse(t);
      if (v != null && v >= widget.min && v <= widget.max) widget.onChanged(v);
    },
  );
}
