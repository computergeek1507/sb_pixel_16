import 'package:flutter/material.dart';

import '../core/show.dart';
import 'model_panel.dart' show IntField;

/// A plain strip or matrix, for props that have no vendor .xmodel.
Future<LayoutModel?> addShapeDialog(BuildContext context) =>
    showDialog<LayoutModel>(
      context: context,
      builder: (_) => const _ShapeDialog(),
    );

class _ShapeDialog extends StatefulWidget {
  const _ShapeDialog();
  @override
  State<_ShapeDialog> createState() => _ShapeDialogState();
}

class _ShapeDialogState extends State<_ShapeDialog> {
  String _kind = 'strip';
  int _count = 50, _cols = 16, _rows = 16;
  bool _serpentine = true;

  LayoutModel _build() => LayoutModel.fromShape(
    _kind == 'strip'
        ? ShapeSpec.strip(_count)
        : ShapeSpec.matrix(_cols, _rows, serpentine: _serpentine),
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Add a strip or matrix'),
    content: SizedBox(
      width: 320,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(
                value: 'strip',
                label: Text('Strip'),
                icon: Icon(Icons.linear_scale),
              ),
              ButtonSegment(
                value: 'matrix',
                label: Text('Matrix'),
                icon: Icon(Icons.grid_on),
              ),
            ],
            selected: {_kind},
            onSelectionChanged: (s) => setState(() => _kind = s.first),
          ),
          const SizedBox(height: 12),
          if (_kind == 'strip')
            IntField(
              label: 'Pixels',
              value: _count,
              min: 1,
              max: ShapeSpec.maxStripPixels,
              onChanged: (v) => _count = v,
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
                    onChanged: (v) => _cols = v,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: IntField(
                    label: 'Rows',
                    value: _rows,
                    min: 1,
                    max: ShapeSpec.maxSide,
                    onChanged: (v) => _rows = v,
                  ),
                ),
              ],
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Serpentine (zig-zag) wiring'),
              value: _serpentine,
              onChanged: (v) => setState(() => _serpentine = v ?? true),
            ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _build()),
        child: const Text('Add'),
      ),
    ],
  );
}
