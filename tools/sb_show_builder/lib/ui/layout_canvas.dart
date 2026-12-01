import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../app_state.dart';
import '../core/effects.dart';
import '../core/render.dart';
import '../core/show.dart';

/// The stage: every model drawn as its pixels, playing its effect live at the
/// show's frame rate. Drag a model to move it; scroll over the selected one to
/// resize it.
class LayoutCanvas extends StatefulWidget {
  const LayoutCanvas({super.key, required this.state});
  final ShowState state;

  @override
  State<LayoutCanvas> createState() => _LayoutCanvasState();
}

class _LayoutCanvasState extends State<LayoutCanvas>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final _frame = ValueNotifier<int>(0);
  final _renderers = <String, ModelRenderer>{};
  final _pixels = <String, List<int>>{};
  int _lastFrame = -1;
  bool playing = true;
  Duration _offset = Duration.zero,
      _pausedAt = Duration.zero,
      _elapsed = Duration.zero;

  String? _dragId;
  Size _size = Size.zero;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick)..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _frame.dispose();
    super.dispose();
  }

  void _tick(Duration elapsed) {
    _elapsed = elapsed;
    if (!playing) return;
    final st = widget.state.show.settings;
    final frames = st.frames;
    final t = elapsed - _offset;
    final frame = (t.inMilliseconds ~/ st.stepMs) % frames;
    if (frame == _lastFrame) return;
    if (frame < _lastFrame) {
      for (final r in _renderers.values) {
        r.reset();
      }
    }
    final dt = st.stepMs / 1000;
    final ft = FrameTime(frame, frame * dt, frames * dt, dt);
    final models = widget.state.show.models;
    _renderers.removeWhere((id, _) => !models.any((m) => m.id == id));
    for (final m in models) {
      final show = widget.state.show;
      ModelRenderer make() => ModelRenderer(m, mediaOf: (id) => show.media[id]);
      final r = _renderers.putIfAbsent(m.id, make);
      if (r.model != m) _renderers[m.id] = make();
      _pixels[m.id] = _renderers[m.id]!.render(ft);
    }
    _lastFrame = frame;
    _frame.value = frame;
  }

  void togglePlay() {
    setState(() {
      playing = !playing;
      if (playing) {
        _offset += _elapsed - _pausedAt;
      } else {
        _pausedAt = _elapsed;
      }
    });
  }

  // ── geometry ───────────────────────────────────────────────────────────────

  double get _scale =>
      math.min(_size.width / stageWidth, _size.height / stageHeight);
  Offset get _origin => Offset(
    (_size.width - stageWidth * _scale) / 2,
    (_size.height - stageHeight * _scale) / 2,
  );

  Offset _toStage(Offset p) => (p - _origin) / _scale;

  LayoutModel? _hit(Offset screen) {
    final p = _toStage(screen);
    final models = widget.state.show.models;
    for (final m in models.reversed) {
      final r = Rect.fromCenter(
        center: Offset(m.x, m.y),
        width: m.width,
        height: m.height,
      );
      if (r.inflate(8 / _scale).contains(p)) return m;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    return LayoutBuilder(
      builder: (context, c) {
        _size = c.biggest;
        return Stack(
          children: [
            Positioned.fill(
              child: Listener(
                onPointerSignal: (e) {
                  final m = state.selected;
                  if (e is PointerScrollEvent &&
                      m != null &&
                      _hit(e.localPosition) == m) {
                    final f = e.scrollDelta.dy < 0 ? 1.08 : 1 / 1.08;
                    m.width = (m.width * f).clamp(20.0, stageWidth * 2);
                    state.changed();
                  }
                },
                child: GestureDetector(
                  onTapDown: (d) => state.select(_hit(d.localPosition)?.id),
                  onPanStart: (d) {
                    final m = _hit(d.localPosition);
                    _dragId = m?.id;
                    if (m != null) state.select(m.id);
                  },
                  onPanUpdate: (d) {
                    final m = state.selected;
                    if (m == null || m.id != _dragId) return;
                    m.x = (m.x + d.delta.dx / _scale).clamp(0.0, stageWidth);
                    m.y = (m.y + d.delta.dy / _scale).clamp(0.0, stageHeight);
                    state.changed();
                  },
                  onPanEnd: (_) => _dragId = null,
                  child: CustomPaint(
                    painter: _StagePainter(
                      state,
                      _pixels,
                      _frame,
                      _scale,
                      _origin,
                    ),
                    size: Size.infinite,
                  ),
                ),
              ),
            ),
            Positioned(
              left: 8,
              bottom: 8,
              child: Row(
                children: [
                  IconButton.filledTonal(
                    tooltip: playing ? 'Pause preview' : 'Play preview',
                    icon: Icon(playing ? Icons.pause : Icons.play_arrow),
                    onPressed: togglePlay,
                  ),
                  const SizedBox(width: 8),
                  ValueListenableBuilder<int>(
                    valueListenable: _frame,
                    builder: (_, f, _) {
                      final st = state.show.settings;
                      return Text(
                        '${(f * st.stepMs / 1000).toStringAsFixed(1)} / ${st.seconds}s',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
            if (state.show.models.isEmpty)
              const Center(
                child: Text(
                  'Add a model from the vendor catalog or an .xmodel file',
                  style: TextStyle(color: Colors.white38, fontSize: 16),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Cached [_pixelSpacing] per node-position list, with the aspect it was
/// computed for.
final _spacingCache = Expando<(double, double)>();

/// Typical distance between neighboring pixels of [m], in units of the model's
/// height: the median gap between consecutive nodes (wiring order puts
/// neighbors next to each other; the median ignores row-to-row jumps).
double _pixelSpacing(LayoutModel m) {
  final cached = _spacingCache[m.xy];
  if (cached != null && cached.$1 == m.aspect) return cached.$2;
  final n = m.xy.length ~/ 2;
  final gaps = <double>[];
  for (var i = 1; i < n; i++) {
    final dx = (m.xy[i * 2] - m.xy[i * 2 - 2]) * m.aspect;
    final dy = m.xy[i * 2 + 1] - m.xy[i * 2 - 1];
    final d = math.sqrt(dx * dx + dy * dy);
    if (d > 1e-9) gaps.add(d);
  }
  gaps.sort();
  // One pixel (or all on one spot): no neighbor, so let the clamp pick the size.
  final spacing = gaps.isEmpty ? double.infinity : gaps[gaps.length ~/ 2];
  _spacingCache[m.xy] = (m.aspect, spacing);
  return spacing;
}

class _StagePainter extends CustomPainter {
  _StagePainter(
    this.state,
    this.pixels,
    Listenable frame,
    this.scale,
    this.origin,
  ) : super(repaint: Listenable.merge([frame, state]));

  final ShowState state;
  final Map<String, List<int>> pixels;
  final double scale;
  final Offset origin;

  @override
  void paint(Canvas canvas, Size size) {
    final stage = origin & const Size(stageWidth, stageHeight) * scale;
    canvas.drawRect(stage, Paint()..color = const Color(0xFF0B0B0F));
    final grid = Paint()
      ..color = const Color(0xFF17171D)
      ..strokeWidth = 1;
    for (var x = 0.0; x <= stageWidth; x += 100) {
      final sx = origin.dx + x * scale;
      canvas.drawLine(Offset(sx, stage.top), Offset(sx, stage.bottom), grid);
    }
    for (var y = 0.0; y <= stageHeight; y += 100) {
      final sy = origin.dy + y * scale;
      canvas.drawLine(Offset(stage.left, sy), Offset(stage.right, sy), grid);
    }

    final plan = state.plan;
    final dot = Paint();
    final off = Paint()..color = const Color(0xFF2A2A32);
    final unmapped = Paint()
      ..color = const Color(0xFF803030)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;

    for (final m in state.show.models) {
      final r = Rect.fromCenter(
        center: origin + Offset(m.x, m.y) * scale,
        width: m.width * scale,
        height: m.height * scale,
      );
      final n = m.nodeCount;
      // Dots just under half the gap between neighboring pixels, so they
      // never touch (a strip's bounding box is far roomier than its spacing).
      final rad = (0.42 * _pixelSpacing(m) * r.height).clamp(0.75, 7.0);
      final px = pixels[m.id];
      final map = plan.channelOf[m.id];
      for (var i = 0; i < n; i++) {
        final p = Offset(
          r.left + m.xy[i * 2] * r.width,
          r.top + m.xy[i * 2 + 1] * r.height,
        );
        if (map != null && i < map.length && map[i] < 0) {
          canvas.drawCircle(p, rad, unmapped);
          continue;
        }
        if (px == null || px.length < (i + 1) * 3) {
          canvas.drawCircle(p, rad, off);
          continue;
        }
        final cr = px[i * 3], cg = px[i * 3 + 1], cb = px[i * 3 + 2];
        if (cr + cg + cb < 24) {
          canvas.drawCircle(p, rad, off);
        } else {
          dot.color = Color.fromARGB(255, cr, cg, cb);
          canvas.drawCircle(p, rad, dot);
        }
      }

      final sel = m.id == state.selectedId;
      if (sel) {
        canvas.drawRect(
          r.inflate(rad + 3),
          Paint()
            ..color = Colors.amber
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
      }
      final ports =
          '${state.show.controllers.length > 1 ? '${state.show.controllerOf(m).name} ' : ''}'
          '${m.portCount == 1 ? 'Port ${m.startPort}' : 'Ports ${m.startPort}-${m.endPort}'}';
      final tp =
          TextPainter(
            text: TextSpan(
              text: sel
                  ? '${m.name}  ·  $ports  ·  ${effectById(m.effect.effect).name}'
                  : m.name,
              style: TextStyle(
                color: sel ? Colors.amber : Colors.white54,
                fontSize: 11,
              ),
            ),
            textDirection: TextDirection.ltr,
            maxLines: 1,
            ellipsis: '…',
          )..layout(
            maxWidth: sel
                ? math.max(r.width + 160, 240)
                : math.max(r.width + 24, 80),
          );
      tp.paint(canvas, Offset(r.center.dx - tp.width / 2, r.bottom + rad + 6));
    }
  }

  @override
  bool shouldRepaint(covariant _StagePainter old) => true;
}
