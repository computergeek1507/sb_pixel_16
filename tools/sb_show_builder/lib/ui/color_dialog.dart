import 'package:flutter/material.dart';

import '../core/effects.dart' show hsv;

const _swatches = [
  0xFF0000, 0xFF4000, 0xFF8000, 0xFFC000, 0xFFFF00, 0x80FF00, //
  0x00FF00, 0x00FF80, 0x00FFFF, 0x0080FF, 0x0000FF, 0x8000FF, //
  0xFF00FF, 0xFF0080, 0xFFFFFF, 0xFFE0B0, 0xFFB060, 0x000000,
];

/// Returns 0xRRGGBB, or null if cancelled.
Future<int?> pickColor(BuildContext context, int initial) => showDialog<int>(
  context: context,
  builder: (_) => _ColorDialog(initial: initial),
);

class _ColorDialog extends StatefulWidget {
  const _ColorDialog({required this.initial});
  final int initial;

  @override
  State<_ColorDialog> createState() => _ColorDialogState();
}

class _ColorDialogState extends State<_ColorDialog> {
  late int _c = widget.initial;
  late final _hex = TextEditingController(text: _fmt(widget.initial));
  double _hue = 0;

  static String _fmt(int c) =>
      c.toRadixString(16).padLeft(6, '0').toUpperCase();

  void _set(int c, {bool updateText = true}) {
    setState(() => _c = c & 0xFFFFFF);
    if (updateText) _hex.text = _fmt(_c);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Colour'),
    content: SizedBox(
      width: 300,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final s in _swatches)
                InkWell(
                  onTap: () => _set(s),
                  child: Container(
                    width: 40,
                    height: 32,
                    decoration: BoxDecoration(
                      color: Color(0xFF000000 | s),
                      border: Border.all(
                        color: s == _c ? Colors.amber : Colors.white24,
                        width: s == _c ? 3 : 1,
                      ),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Text('Hue'),
              Expanded(
                child: Slider(
                  value: _hue,
                  onChanged: (v) {
                    _hue = v;
                    _set(hsv(v));
                  },
                ),
              ),
            ],
          ),
          Row(
            children: [
              Container(
                width: 48,
                height: 36,
                decoration: BoxDecoration(
                  color: Color(0xFF000000 | _c),
                  border: Border.all(color: Colors.white38),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _hex,
                  decoration: const InputDecoration(
                    prefixText: '#',
                    labelText: 'Hex',
                    isDense: true,
                  ),
                  maxLength: 6,
                  onChanged: (t) {
                    final v = int.tryParse(t, radix: 16);
                    if (t.length == 6 && v != null) _set(v, updateText: false);
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _c),
        child: const Text('OK'),
      ),
    ],
  );
}
