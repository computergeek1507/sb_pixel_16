import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../core/effects.dart';
import '../core/show.dart';
import 'color_dialog.dart';
import 'model_actions.dart';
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

    final ctl = state.show.controllerOf(m);
    final ports = ctl.portCount;
    final maxPx = ctl.maxPixelsPerPort;
    final maxPorts = (ports - m.startPort + 1).clamp(1, ports);
    return ListView(
      // A reshape swaps in a new model with the same id: rebuild the fields.
      key: ObjectKey(m),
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
        if (m.shape != null) ...[
          const _Header('Shape'),
          _ShapeSection(shape: m.shape!, onApply: (s) => state.reshape(m, s)),
        ],

        const _Header('Controller ports'),
        if (state.show.controllers.length > 1) ...[
          _Drop<String>(
            label: 'Controller',
            value: state.show.controllerOf(m).id,
            items: {for (final c in state.show.controllers) c.id: c.name},
            onChanged: (id) => edit(() {
              if (id == state.show.controllerOf(m).id) return;
              m.controllerId = id;
              // Move to free ports on the new controller if there are any.
              final c = state.show.controllerOf(m);
              final others = state.show.modelsOn(c).where((o) => o != m);
              final clash = others.any(
                (o) => o.startPort <= m.endPort && m.startPort <= o.endPort,
              );
              final free = state.show.firstFreePort(c);
              if (clash && free != null) m.startPort = free;
              if (m.startPort > c.portCount) m.startPort = 1;
              if (m.endPort > c.portCount ||
                  m.pixelsPerPort > c.maxPixelsPerPort) {
                m.fitTo(c);
              }
            }),
          ),
          const SizedBox(height: 8),
        ],
        Row(
          children: [
            Expanded(
              child: _Drop<int>(
                label: 'Start port',
                value: m.startPort.clamp(1, ports),
                items: {for (var p = 1; p <= ports; p++) p: '$p'},
                onChanged: (v) => edit(() {
                  m.startPort = v;
                  if (m.endPort > ports) m.portCount = ports - v + 1;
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
                  m.autoPixelsPerPort(maxPx);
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
                max: maxPx,
                onChanged: (v) => edit(() => m.pixelsPerPort = v),
              ),
            ),
            TextButton(
              onPressed: () => edit(() => m.autoPixelsPerPort(maxPx)),
              child: const Text('Auto'),
            ),
          ],
        ),
        Text(
          m.capacity >= m.nodeCount
              ? '${m.capacity} pixels on ${m.portCount} port(s) for ${m.nodeCount} nodes'
              : '${m.capacity} pixels on ${m.portCount} port(s): ${m.nodeCount - m.capacity} nodes will not light. '
                    'Use more ports or more pixels per port (max $maxPx).',
          style: TextStyle(
            fontSize: 12,
            color: m.capacity >= m.nodeCount ? null : Colors.orangeAccent,
          ),
        ),
        _AddressInfo(
          cp: state.plan.of(ctl),
          model: m,
          player: state.show.settings.target == ExportTarget.player,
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
                    used: usedColorSlots(e).contains(i),
                    effectName: info.name,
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
              child: Tooltip(
                message:
                    'Ctrl+D. Ctrl+C / Ctrl+V copy and paste, also '
                    'between projects',
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.control_point_duplicate),
                  label: const Text('Duplicate'),
                  onPressed: () => state.duplicate(m),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Tooltip(
                message: 'Delete key',
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.redAccent,
                  ),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Remove'),
                  onPressed: () => removeModelWithUndo(context, state, m),
                ),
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
    this.used = true,
    this.effectName = '',
  });
  final String label;
  final int color;
  final VoidCallback onTap;

  /// False when the effect (with its palette) ignores this color: shown dimmed.
  final bool used;
  final String effectName;

  @override
  Widget build(BuildContext context) => Tooltip(
    message:
        const {
          'Fx': 'Color 1 (effect)',
          'Bg': 'Color 2 (background)',
          'Cs': 'Color 3',
        }[label]! +
        (used ? '' : ' (not used by $effectName with this palette)'),
    child: Opacity(
      opacity: used ? 1 : 0.3,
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

/// Size of a built-in strip or matrix. Changes apply on the button, so the
/// model isn't rebuilt on every keystroke.
class _ShapeSection extends StatefulWidget {
  const _ShapeSection({required this.shape, required this.onApply});
  final ShapeSpec shape;
  final ValueChanged<ShapeSpec> onApply;

  @override
  State<_ShapeSection> createState() => _ShapeSectionState();
}

class _ShapeSectionState extends State<_ShapeSection> {
  late int _count = widget.shape.count;
  late int _cols = widget.shape.cols, _rows = widget.shape.rows;
  late bool _serpentine = widget.shape.serpentine;

  ShapeSpec get _spec => widget.shape.isStrip
      ? ShapeSpec.strip(_count)
      : ShapeSpec.matrix(_cols, _rows, serpentine: _serpentine);

  @override
  Widget build(BuildContext context) {
    final changed = _spec != widget.shape;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.shape.isStrip)
          IntField(
            label: 'Pixels',
            value: _count,
            min: 1,
            max: ShapeSpec.maxStripPixels,
            onChanged: (v) => setState(() => _count = v),
          )
        else ...[
          Row(
            children: [
              Expanded(
                child: IntField(
                  label: 'Columns',
                  value: _cols,
                  min: 1,
                  max: ShapeSpec.maxSide,
                  onChanged: (v) => setState(() => _cols = v),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: IntField(
                  label: 'Rows',
                  value: _rows,
                  min: 1,
                  max: ShapeSpec.maxSide,
                  onChanged: (v) => setState(() => _rows = v),
                ),
              ),
            ],
          ),
          CheckboxListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text('Serpentine (zig-zag) wiring'),
            value: _serpentine,
            onChanged: (v) => setState(() => _serpentine = v ?? true),
          ),
        ],
        const SizedBox(height: 4),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton.tonal(
            onPressed: changed ? () => widget.onApply(_spec) : null,
            child: Text(changed ? 'Apply (${_spec.count} pixels)' : 'Apply'),
          ),
        ),
        Text(
          "Pixels per port are spread evenly over the model's ports.",
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

/// Read-only: where the model's ports sit in the controller's input (E1.31
/// universe:channel or DDP channels), as the setup sheet lists them.
class _AddressInfo extends StatelessWidget {
  const _AddressInfo({
    required this.cp,
    required this.model,
    required this.player,
  });
  final ControllerPlan cp;
  final LayoutModel model;
  final bool player;

  static const _maxLines = 6;

  @override
  Widget build(BuildContext context) {
    final slots = [
      for (final s in cp.slots)
        if (s.model?.id == model.id) s,
    ];
    if (slots.isEmpty) return const SizedBox.shrink();
    final e131 = player && !cp.ddp;
    final c = cp.controller;
    final dest = cp.multicast ? 'multicast' : (c.ip.isEmpty ? 'no IP' : c.ip);
    final head = !player
        ? 'Channels on the card'
        : e131
        ? 'E1.31 to $dest, ${cp.universeSize} ch/universe'
        : 'DDP to $dest';
    String where(PortSlot s) {
      final n = s.pixelCount * 3;
      if (e131) {
        final (u0, c0) = cp.universeOf(s.startChannel);
        final (u1, c1) = cp.universeOf(s.startChannel + n - 1);
        return '$u0:$c0 – $u1:$c1';
      }
      final first = cp.controllerChannel(s);
      return 'ch $first – ${first + n - 1}';
    }

    final shown = slots.length > _maxLines
        ? [...slots.take(_maxLines - 1), slots.last]
        : slots;
    final style = Theme.of(context).textTheme.bodySmall?.copyWith(
      fontSize: 11,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: DefaultTextStyle.merge(
        style: style,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(head),
            for (final (i, s) in shown.indexed) ...[
              if (slots.length > _maxLines && i == shown.length - 1)
                Text('  … ${slots.length - _maxLines} more'),
              Text(
                '  Port ${s.port}  ${where(s)}',
                style: const TextStyle(
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
