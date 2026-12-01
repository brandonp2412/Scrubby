import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/foundation.dart' show listEquals;

import 'home_assistant.dart';

/// Finds an interior rectangle using the actual room raster, not the
/// integration's reported centre (which can lie on or outside a wall).
class RoomLabelGeometry {
  factory RoomLabelGeometry(DreameMapData map) =>
      _cache[map] ??= RoomLabelGeometry._(map);
  RoomLabelGeometry._(this.map);
  static final _cache = Expando<RoomLabelGeometry>();

  final DreameMapData map;
  final _rooms = <String, List<Rect>>{};
  final _roomRuns = <String, List<int>>{};
  final _placements = <String, Map<Size, Rect?>>{};

  List<int> _runs(String id) => _roomRuns.putIfAbsent(
    id,
    () => [
      for (final entry in map.layers.entries)
        if (entry.key < 200 && (entry.key % 100).toString() == id)
          ...entry.value,
    ],
  );

  /// A changing robot/path does not invalidate unchanged room rasters.
  void reuseFrom(RoomLabelGeometry previous) {
    if (identical(this, previous) || map.floorId != previous.map.floorId) {
      return;
    }
    for (final entry in previous._rooms.entries) {
      final id = entry.key;
      if (!listEquals(_runs(id), previous._runs(id))) continue;
      _rooms[id] = entry.value;
      final centroid = previous._centroids[id];
      if (centroid != null) _centroids[id] = centroid;
      final placements = previous._placements[id];
      if (placements != null) _placements[id] = placements;
    }
  }

  /// The rectangle that accommodates the largest copy of [footprint], with
  /// ties resolved by interior area, then towards the occupied-cell centroid. Coordinates are in
  /// map cells; callers swap the footprint axes for quarter-turn rotations.
  Rect? bestRect(String id, Size footprint) {
    if (footprint.isEmpty) return null;
    final placements = _placements.putIfAbsent(id, () => {});
    if (placements.containsKey(footprint)) return placements[footprint];
    final rectangles = _rooms.putIfAbsent(id, () => _rectangles(id));
    Rect? best;
    var bestScale = -1.0;
    var bestDistance = double.infinity;
    var bestArea = 0.0;
    final center = _centroids[id];
    for (final rect in rectangles) {
      final scale = math.min(
        rect.width / footprint.width,
        rect.height / footprint.height,
      );
      final distance = (rect.center - center!).distanceSquared;
      final area = rect.width * rect.height;
      if (scale > bestScale + 1e-9 ||
          ((scale - bestScale).abs() <= 1e-9 &&
              (area > bestArea ||
                  (area == bestArea && distance < bestDistance)))) {
        best = rect;
        bestScale = scale;
        bestDistance = distance;
        bestArea = area;
      }
    }
    if (placements.length >= 8) placements.clear();
    placements[footprint] = best;
    return best;
  }

  final _centroids = <String, Offset>{};

  List<Rect> _rectangles(String id) {
    final runs = _runs(id);
    if (runs.isEmpty) return [];
    var left = runs[0], right = left + runs[2];
    var bottom = runs[1], top = bottom + 1;
    for (var i = 0; i < runs.length; i += 3) {
      left = math.min(left, runs[i]);
      right = math.max(right, runs[i] + runs[i + 2]);
      bottom = math.min(bottom, runs[i + 1]);
      top = math.max(top, runs[i + 1] + 1);
    }
    final width = right - left, height = top - bottom;
    final cells = Uint8List(width * height);
    for (var i = 0; i < runs.length; i += 3) {
      final start = (runs[i + 1] - bottom) * width + runs[i] - left;
      cells.fillRange(start, start + runs[i + 2], 1);
    }

    // Monotonic histogram stack enumerates maximal all-room rectangles in
    // linear time. Holes, disconnected fragments and concavities stay empty.
    final heights = Int32List(width);
    final stackStarts = Int32List(width);
    final stackHeights = Int32List(width);
    final result = <Rect>[];
    var count = 0, sumX = 0.0, sumY = 0.0;
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        if (cells[y * width + x] == 1) {
          heights[x]++;
          count++;
          sumX += left + x + .5;
          sumY += bottom + y + .5;
        } else {
          heights[x] = 0;
        }
      }
      // Collapse equal-height plateaus. The old stack emitted a
      // rectangle for every cell in a flat row, including dominated ones.
      var depth = 0;
      for (var x = 0; x <= width; x++) {
        final h = x == width ? 0 : heights[x];
        var start = x;
        while (depth > 0 && stackHeights[depth - 1] > h) {
          depth--;
          final tall = stackHeights[depth];
          start = stackStarts[depth];
          result.add(
            Rect.fromLTRB(
              (left + start).toDouble(),
              (bottom + y + 1 - tall).toDouble(),
              (left + x).toDouble(),
              (bottom + y + 1).toDouble(),
            ),
          );
        }
        if (h > 0 && (depth == 0 || stackHeights[depth - 1] < h)) {
          stackStarts[depth] = start;
          stackHeights[depth] = h;
          depth++;
        }
      }
    }
    _centroids[id] = Offset(sumX / count, sumY / count);
    return result;
  }
}
