import 'package:flutter_test/flutter_test.dart';
import 'package:sb_show_builder/app_state.dart';
import 'package:sb_show_builder/core/show.dart';
import 'package:sb_show_builder/models/wired_model.dart';

LayoutModel strip(int n) => LayoutModel.fromWired(
  WiredModel.fromNodes(
    name: 'strip',
    displayAs: 'Single Line',
    nodes: [
      for (var i = 0; i < n; i++) WiredNode(node: i + 1, x: i.toDouble(), y: 0),
    ],
  ),
  source: 'test',
);

void main() {
  // dispose() cancels the autosave timer, so the real autosave is untouched.
  test('duplicate keeps the port count and pixels per port', () {
    final state = ShowState();
    addTearDown(state.dispose);
    state.add(strip(600));
    final m = state.show.models.single
      ..portCount = 3
      ..pixelsPerPort = 200;
    state.duplicate(m);
    final copy = state.show.models.last;
    expect(copy.portCount, 3);
    expect(copy.pixelsPerPort, 200);
    expect(copy.startPort, 4, reason: 'first free port');
  });

  test('duplicate shrinks only when it does not fit', () {
    final state = ShowState();
    addTearDown(state.dispose);
    state.add(strip(600));
    final m = state.show.models.single
      ..startPort = 1
      ..portCount = 14
      ..pixelsPerPort = 50;
    state.duplicate(m);
    final copy = state.show.models.last;
    expect(copy.startPort, 15);
    expect(copy.portCount, 2, reason: 'only ports 15-16 are left');
    expect(copy.pixelsPerPort, 300);
  });

  test('a new model gets 100 pixels per port, on as many ports as needed', () {
    final state = ShowState();
    addTearDown(state.dispose);
    state.add(strip(600));
    expect(state.show.models.single.portCount, 6);
    expect(state.show.models.single.pixelsPerPort, 100);
    state.add(strip(30));
    expect(state.show.models.last.portCount, 1);
    expect(
      state.show.models.last.pixelsPerPort,
      30,
      reason: 'never more than the model has',
    );
    expect(state.show.models.last.startPort, 7);
    // Too big for the ports left: it gets the rest, and the plan warns.
    state.add(strip(2000));
    expect(state.show.models.last.startPort, 8);
    expect(state.show.models.last.portCount, 9);
  });

  group('built-in shapes', shapeTests);
  group('delete, copy and paste', clipboardTests);
}

void clipboardTests() {
  test('remove can be undone, back in its place', () {
    final state = ShowState();
    addTearDown(state.dispose);
    state.add(strip(10));
    state.add(strip(20));
    state.add(strip(30));
    final mid = state.show.models[1];
    state.selectedId = mid.id;
    final undo = state.remove(mid.id)!;
    expect(state.show.models, hasLength(2));
    expect(state.selected, isNull);
    undo();
    expect(state.show.models[1], same(mid));
    expect(state.selected, same(mid));
    undo(); // a second Undo does nothing
    expect(state.show.models, hasLength(3));
    expect(state.remove('nope'), isNull);
  });

  test('undo after opening another project does nothing', () {
    final state = ShowState();
    addTearDown(state.dispose);
    state.add(strip(10));
    final undo = state.remove(state.show.models.single.id)!;
    state.load(Show(), 'other');
    undo();
    expect(state.show.models, isEmpty);
  });

  test('copy and paste make a new model on free ports, offset each time', () {
    final state = ShowState();
    addTearDown(state.dispose);
    expect(state.canPaste, isFalse);
    expect(state.paste(), isNull);
    state.add(strip(150));
    final m = state.show.models.single
      ..name = 'Roof'
      ..portCount = 2
      ..pixelsPerPort = 75
      ..x = 300;
    state.copy(m);
    final a = state.paste()!;
    final b = state.paste()!;
    expect(state.show.models, hasLength(3));
    expect({m.id, a.id, b.id}, hasLength(3), reason: 'new ids');
    expect(a.name, 'Roof copy');
    expect([a.portCount, a.pixelsPerPort], [2, 75], reason: 'wiring kept');
    expect([a.startPort, b.startPort], [3, 5], reason: 'next free ports');
    expect([a.x, b.x], [340, 380]);
    expect(state.selected, same(b));
  });

  test('cut removes it, paste brings it back, also into another project', () {
    final state = ShowState();
    addTearDown(state.dispose);
    state.add(strip(40));
    final m = state.show.models.single..name = 'Arch';
    final undo = state.cut(m)!;
    expect(state.show.models, isEmpty);
    expect(state.canPaste, isTrue);
    state.load(Show(), 'other');
    final p = state.paste()!;
    expect(p.name, 'Arch', reason: 'no clash, so no "copy"');
    expect(p.controllerId, state.show.controllers.first.id);
    expect(undo, isNotNull);
  });
}

void shapeTests() {
  test('a matrix is rebuilt in place at a new size', () {
    final state = ShowState();
    addTearDown(state.dispose);
    state.add(LayoutModel.fromShape(const ShapeSpec.matrix(16, 16)));
    final m = state.show.models.single
      ..x = 123
      ..width = 250
      ..brightness = 55
      ..effect.speed = 37;
    state.add(LayoutModel.fromShape(const ShapeSpec.strip(50)));
    state.selectedId = m.id;
    state.reshape(m, const ShapeSpec.matrix(32, 8, serpentine: false));
    final r = state.show.models.first;
    expect(r.id, m.id);
    expect(state.selected, same(r));
    expect(r.nodeCount, 256);
    expect(r.name, 'Matrix 32x8', reason: 'default name follows the size');
    expect(r.source, 'Built-in matrix');
    expect(r.aspect, closeTo(31 / 7, 1e-9));
    expect([r.x, r.width, r.brightness], [123, 250, 55]);
    expect(r.effect.speed, 37);
    expect(r.startPort, 1);
    expect(r.portCount, 3, reason: 'ports kept');
    expect(r.pixelsPerPort, 86, reason: '256 pixels over 3 ports');
    // Row 2 is not reversed any more.
    expect(r.xy[32 * 2], 0);

    r.name = 'Garage panel';
    state.reshape(r, const ShapeSpec.matrix(8, 8));
    final g = state.show.models.first;
    expect(g.name, 'Garage panel', reason: 'kept');
    expect([g.portCount, g.pixelsPerPort], [3, 22]); // 64 over 3

    // Over the SB Pixel 16's 340 per port: more ports are added.
    state.reshape(g, const ShapeSpec.matrix(40, 40));
    final big = state.show.models.first;
    expect(big.portCount, 5); // 1600 / 340
    expect(big.pixelsPerPort, 320);
  });

  test('shape survives a save, and older projects get it back', () {
    final m = LayoutModel.fromShape(const ShapeSpec.matrix(10, 4));
    expect(LayoutModel.fromJson(m.toJson()).shape, m.shape);
    final old = m.toJson()..remove('shape');
    expect(LayoutModel.fromJson(old).shape, const ShapeSpec.matrix(10, 4));
    final row = LayoutModel.fromShape(
      const ShapeSpec.matrix(12, 1, serpentine: false),
    ).toJson()..remove('shape');
    expect(
      LayoutModel.fromJson(row).shape,
      const ShapeSpec.matrix(12, 1, serpentine: false),
    );
    final strip = LayoutModel.fromShape(const ShapeSpec.strip(75)).toJson()
      ..remove('shape');
    expect(LayoutModel.fromJson(strip).shape, const ShapeSpec.strip(75));
    // Imported props have none.
    expect(
      LayoutModel.fromJson({...old, 'source': 'Vendor / Tree'}).shape,
      isNull,
    );
  });
}
