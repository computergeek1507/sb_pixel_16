/// Built-in strips and matrices: props with no vendor .xmodel. The spec is
/// kept with the model so its size can be changed after it was added.
library;

import '../models/wired_model.dart';

enum ShapeKind { strip, matrix }

class ShapeSpec {
  const ShapeSpec.strip(this.count)
    : kind = ShapeKind.strip,
      cols = count,
      rows = 1,
      serpentine = false;
  const ShapeSpec.matrix(this.cols, this.rows, {this.serpentine = true})
    : kind = ShapeKind.matrix,
      count = cols * rows;

  final ShapeKind kind;
  final int count; // pixels
  final int cols, rows;
  final bool serpentine;

  static const maxStripPixels = 5440;
  static const maxSide = 200;

  bool get isStrip => kind == ShapeKind.strip;

  /// Name a new model of this shape gets.
  String get defaultName => isStrip ? 'Strip $count' : 'Matrix ${cols}x$rows';

  String get source => isStrip
      ? 'Built-in strip'
      : 'Built-in matrix${serpentine ? ', serpentine' : ''}';

  String get displayAs => isStrip ? 'Single Line' : 'Matrix';

  /// Nodes in wiring order. A matrix starts top-left and runs along rows from
  /// the top; serpentine reverses every other row.
  WiredModel toWired({String? name}) {
    final nodes = <WiredNode>[];
    if (isStrip) {
      for (var i = 0; i < count; i++) {
        nodes.add(WiredNode(node: i + 1, x: i.toDouble(), y: 0));
      }
    } else {
      for (var r = 0; r < rows; r++) {
        for (var c = 0; c < cols; c++) {
          final col = serpentine && r.isOdd ? cols - 1 - c : c;
          nodes.add(
            WiredNode(
              node: r * cols + c + 1,
              x: col.toDouble(),
              y: r.toDouble(),
            ),
          );
        }
      }
    }
    return WiredModel.fromNodes(
      name: name ?? defaultName,
      displayAs: displayAs,
      nodes: nodes,
    );
  }

  Map<String, dynamic> toJson() => isStrip
      ? {'kind': 'strip', 'count': count}
      : {
          'kind': 'matrix',
          'cols': cols,
          'rows': rows,
          'serpentine': serpentine,
        };

  static ShapeSpec? fromJson(Object? j) {
    if (j is! Map) return null;
    int n(String k, int d) => (j[k] as num? ?? d).toInt();
    return switch (j['kind']) {
      'strip' => ShapeSpec.strip(n('count', 50).clamp(1, maxStripPixels)),
      'matrix' => ShapeSpec.matrix(
        n('cols', 16).clamp(1, maxSide),
        n('rows', 16).clamp(1, maxSide),
        serpentine: j['serpentine'] as bool? ?? true,
      ),
      _ => null,
    };
  }

  /// Works out the spec of a built-in shape saved before specs were stored,
  /// from its source text and node layout. Null if it isn't one.
  static ShapeSpec? infer(String source, int nodeCount, List<double> xy) {
    if (source == 'Built-in strip') return ShapeSpec.strip(nodeCount);
    if (!source.startsWith('Built-in matrix') || nodeCount == 0) return null;
    // Rows run along x, so the first row is the nodes before y changes.
    var cols = 1;
    while (cols < nodeCount && (xy[cols * 2 + 1] - xy[1]).abs() < 1e-9) {
      cols++;
    }
    if (nodeCount % cols != 0) return null;
    return ShapeSpec.matrix(
      cols,
      nodeCount ~/ cols,
      serpentine: source.contains('serpentine'),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ShapeSpec &&
      other.kind == kind &&
      other.count == count &&
      other.cols == cols &&
      other.rows == rows &&
      other.serpentine == serpentine;

  @override
  int get hashCode => Object.hash(kind, count, cols, rows, serpentine);
}
