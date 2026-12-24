import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../core/home_assistant.dart';

/// Animate only already received geometry; never predict an unobserved position.
class LiveMapOverlay extends StatefulWidget {
  const LiveMapOverlay({
    super.key,
    required this.map,
    required this.matrix,
    required this.moving,
  });

  final DreameMapData map;
  final Matrix4 matrix;
  final bool moving;

  @override
  State<LiveMapOverlay> createState() => _LiveMapOverlayState();
}

class _LiveMapOverlayState extends State<LiveMapOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 650),
    value: 1,
  );
  late LiveMapFrame _frame = LiveMapFrame(widget.map);

  @override
  void didUpdateWidget(covariant LiveMapOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.map, widget.map) &&
        oldWidget.moving == widget.moving) {
      return;
    }
    final next = LiveMapFrame(widget.map);
    if (next.sameGeometry(_frame)) {
      if (!widget.moving) _motion.value = 1;
      return;
    }
    final previous = _frame;
    final visible = previous.positionAt(_motion.value);
    final visibleLength = previous.lengthAt(_motion.value);
    _frame = next;
    if (widget.moving && next.canContinue(previous) && visible != null) {
      next.beginAt(visible, visibleLength);
      _motion.forward(from: 0);
    } else {
      _motion.value = 1;
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final origin = widget.map.point(const [0, 0])!;
    final world = widget.matrix.clone()
      ..translateByDouble(origin.dx, origin.dy, 0, 1)
      ..scaleByDouble(1 / widget.map.grid, 1 / widget.map.grid, 1, 1);
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(
            child: CustomPaint(painter: _CommittedTrailPainter(_frame, world)),
          ),
          RepaintBoundary(
            child: CustomPaint(
              painter: _LiveMapPainter(_frame, world, _motion),
              willChange: _motion.isAnimating,
            ),
          ),
        ],
      ),
    );
  }
}

/// Coordinates remain in device space even if the live grid origin changes.
@visibleForTesting
class LiveMapFrame {
  LiveMapFrame(DreameMapData map)
    : floorId = map.floorId,
      mapId = map.json['map_id'],
      robot = _worldPoint(map.json['robot_position']),
      rows = map.rows('path').map((row) => List<Object?>.of(row)).toList() {
    for (final row in rows) {
      final path = Path();
      Offset? previous;
      for (var i = 1; i + 1 < row.length; i += 2) {
        final point = _worldPoint(row, i);
        if (point == null) continue;
        if (previous == null) {
          path.moveTo(point.dx, point.dy);
        } else {
          path.lineTo(point.dx, point.dy);
        }
        previous = point;
      }
      for (final metric in path.computeMetrics()) {
        metrics.add(metric);
        completedPaths.add(metric.extractPath(0, metric.length));
        length += metric.length;
      }
    }
    _startLength = length;
  }

  final String? floorId;
  final Object? mapId;
  final Offset? robot;
  final List<List<Object?>> rows;
  final metrics = <ui.PathMetric>[];
  final completedPaths = <Path>[];
  double length = 0;
  late double _startLength;
  Offset? _start;

  /// Separate the recorded prefix from the small animated suffix, so the
  /// accumulated path is never tessellated or extracted on every animation tick.
  double get startLength => _startLength;

  late final List<Path> committedPaths = pathsBetween(0, _startLength).toList();

  Iterable<Path> pathsBetween(double start, double end) sync* {
    var offset = 0.0;
    for (var i = 0; i < metrics.length; i++) {
      final metric = metrics[i];
      final from = math.max(0.0, start - offset);
      final to = math.min(metric.length, end - offset);
      if (to > from) {
        yield from == 0 && to == metric.length
            ? completedPaths[i]
            : metric.extractPath(from, to);
      }
      offset += metric.length;
      if (offset >= end) break;
    }
  }

  static Offset? _worldPoint(Object? value, [int index = 0]) {
    if (value is! List || value.length <= index + 1) return null;
    final x = value[index], y = value[index + 1];
    return x is num && y is num ? Offset(x.toDouble(), y.toDouble()) : null;
  }

  bool sameGeometry(LiveMapFrame other) =>
      floorId == other.floorId &&
      mapId == other.mapId &&
      robot == other.robot &&
      rows.length == other.rows.length &&
      List.generate(
        rows.length,
        (i) => i,
      ).every((i) => listEquals(rows[i], other.rows[i]));

  // A reset, changed floor, or revised historical path must snap to the
  // received frame rather than interpolate across unrelated geometry.
  bool canContinue(LiveMapFrame previous) {
    if (floorId != previous.floorId ||
        mapId != previous.mapId ||
        robot == null ||
        previous.robot == null ||
        rows.length < previous.rows.length) {
      return false;
    }
    for (var i = 0; i < previous.rows.length; i++) {
      final old = previous.rows[i], current = rows[i];
      if (current.length < old.length ||
          !listEquals(old, current.take(old.length).toList()) ||
          (i < previous.rows.length - 1 && current.length != old.length)) {
        return false;
      }
    }
    // Reject teleports / localization jumps larger than 2 metres.
    return (robot! - previous.robot!).distance <= 2000;
  }

  void beginAt(Offset position, double pathLength) {
    _start = position;
    _startLength = pathLength.clamp(0.0, length);
  }

  double lengthAt(double progress) =>
      ui.lerpDouble(_startLength, length, progress)!;

  Offset? _pointAtLength(double distance) {
    for (final metric in metrics) {
      if (distance <= metric.length) {
        return metric.getTangentForOffset(distance)?.position;
      }
      distance -= metric.length;
    }
    return null;
  }

  Offset? positionAt(double progress) {
    if (robot == null || _start == null || progress >= 1) return robot;
    if (progress <= 0) return _start;
    // When the recorded path actually connects the two observed positions,
    // follow its corners rather than cutting through furniture or walls.
    if (length > _startLength) {
      final start = _pointAtLength(_startLength);
      final end = _pointAtLength(length);
      if (start != null &&
          end != null &&
          (start - _start!).distance <= 150 &&
          (end - robot!).distance <= 150) {
        return _pointAtLength(lengthAt(progress)) ??
            Offset.lerp(_start, robot, progress);
      }
    }
    return Offset.lerp(_start, robot, progress);
  }
}

Paint _trailPaint(Matrix4 world) {
  final scale =
      (MatrixUtils.transformPoint(world, const Offset(1, 0)) -
              MatrixUtils.transformPoint(world, Offset.zero))
          .distance;
  return Paint()
    ..color = const Color(0xff376c88)
    ..style = PaintingStyle.stroke
    ..strokeWidth = scale > 0 ? 2 / scale : 0
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
}

class _CommittedTrailPainter extends CustomPainter {
  _CommittedTrailPainter(this.frame, this.world);

  final LiveMapFrame frame;
  final Matrix4 world;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.transform(world.storage);
    final paint = _trailPaint(world);
    for (final path in frame.committedPaths) {
      canvas.drawPath(path, paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CommittedTrailPainter oldDelegate) =>
      oldDelegate.frame != frame || oldDelegate.world != world;
}

class _LiveMapPainter extends CustomPainter {
  _LiveMapPainter(this.frame, this.world, this.motion) : super(repaint: motion);

  final LiveMapFrame frame;
  final Matrix4 world;
  final Animation<double> motion;
  late final _paint = _trailPaint(world);

  @override
  void paint(Canvas canvas, Size size) {
    final position = frame.positionAt(motion.value);
    canvas.save();
    canvas.transform(world.storage);
    _paint
      ..style = PaintingStyle.stroke
      ..color = const Color(0xff376c88);
    for (final path in frame.pathsBetween(
      frame.startLength,
      frame.lengthAt(motion.value),
    )) {
      canvas.drawPath(path, _paint);
    }
    canvas.restore();
    if (position == null) return;
    final center = MatrixUtils.transformPoint(world, position);
    _paint
      ..style = PaintingStyle.fill
      ..color = Colors.white;
    canvas.drawCircle(center, 6, _paint);
    _paint.color = const Color(0xff147765);
    canvas.drawCircle(center, 4.5, _paint);
  }

  @override
  bool shouldRepaint(covariant _LiveMapPainter oldDelegate) =>
      oldDelegate.frame != frame || oldDelegate.world != world;
}
