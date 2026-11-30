import 'package:flutter/material.dart';

import '../core/show.dart';
import '../models/wired_model.dart';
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

  LayoutModel _build() {
    final nodes = <WiredNode>[];
    if (_kind == 'strip') {
      for (var i = 0; i < _count; i++) {
        nodes.add(WiredNode(node: i + 1, x: i.toDouble(), y: 0));
      }
      return LayoutModel.fromWired(
        WiredModel.fromNodes(
          name: 'Strip $_count',
          displayAs: 'Single Line',
          nodes: nodes,
        ),
        source: 'Built-in strip',
      );
    }
    // Rows from the top, first pixel top-left; serpentine reverses every other row.
    for (var r = 0; r < _rows; r++) {
      for (var c = 0; c < _cols; c++) {
        final col = _serpentine && r.isOdd ? _cols - 1 - c : c;
        nodes.add(
          WiredNode(
            node: r * _cols + c + 1,
            x: col.toDouble(),
            y: r.toDouble(),
          ),
        );
      }
    }
    return LayoutModel.fromWired(
      WiredModel.fromNodes(
        name: 'Matrix ${_cols}x$_rows',
        displayAs: 'Matrix',
        nodes: nodes,
      ),
      source: 'Built-in matrix${_serpentine ? ', serpentine' : ''}',
    );
  }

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
              max: 5440,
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
                    max: 200,
                    onChanged: (v) => _cols = v,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: IntField(
                    label: 'Rows',
                    value: _rows,
                    min: 1,
                    max: 200,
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
