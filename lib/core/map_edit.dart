import 'dart:math' as math;
import 'dart:ui';

import 'home_assistant.dart';

/// A finger drag uses one fixed screen-coordinate snapshot. No snapping or
/// map projection happens until release, so the line cannot fight the finger.
class SplitDrag {
  const SplitDrag._(this.origin, this.a, this.b, this.mode);
  final Offset origin, a, b;
  final int mode;

  static SplitDrag begin(Offset origin, Offset? a, Offset? b) {
    const hitRadius = 24.0;
    if (a != null && b != null) {
      final da = (origin - a).distance;
      final db = (origin - b).distance;
      if (math.min(da, db) <= hitRadius) {
        return SplitDrag._(origin, a, b, da <= db ? 1 : 2);
      }
      final d = b - a;
      if (d.distanceSquared > 0) {
        final fraction =
            (((origin - a).dx * d.dx + (origin - a).dy * d.dy) /
                    d.distanceSquared)
                .clamp(0.0, 1.0);
        if ((origin - (a + d * fraction)).distance <= hitRadius) {
          return SplitDrag._(origin, a, b, 3);
        }
      }
    }
    return SplitDrag._(origin, origin, origin, 0);
  }

  (Offset, Offset) at(Offset finger) {
    final delta = finger - origin;
    return switch (mode) {
      1 => (a + delta, b),
      2 => (a, b + delta),
      3 => (a + delta, b + delta),
      _ => (a, finger),
    };
  }
}

enum MapEditKind { split, merge, rename }

/// A native Dreame edit in unrotated map-grid coordinates.
class MapEdit {
  const MapEdit.split(this.room, this.start, this.end)
    : kind = MapEditKind.split,
      other = null,
      name = null;
  const MapEdit.merge(this.room, String second)
    : kind = MapEditKind.merge,
      other = second,
      start = null,
      end = null,
      name = null;
  const MapEdit.rename(this.room, String newName)
    : kind = MapEditKind.rename,
      name = newName,
      other = null,
      start = null,
      end = null;

  /// Snap a drawn cut to the selected room, extending an inside endpoint
  /// along the same line until it reaches the wall.
  static MapEdit drawSplit(DreameMapData map, String room, Offset a, Offset b) {
    final d = b - a;
    if (d.distance < 2) return MapEdit.split(room, a, b);
    final step = d / d.distance * .25;
    final limit = ((map.bounds.width + map.bounds.height) * 4).ceil();
    for (var i = 0; i < limit && map.roomAt(a) == room; i++) {
      a -= step;
    }
    for (var i = 0; i < limit && map.roomAt(b) == room; i++) {
      b += step;
    }
    final line = b - a;
    final n = (line.distance * 4).ceil();
    int? first, last;
    for (var i = 0; i <= n; i++) {
      if (map.roomAt(a + line * (i / n)) == room) {
        first ??= i;
        last = i;
      }
    }
    if (first == null || last == null) return MapEdit.split(room, a, b);
    return MapEdit.split(
      room,
      a + line * (math.max(0, first - 1) / n),
      a + line * (math.min(n, last + 1) / n),
    );
  }

  /// Find a straight cut that places every reported carpet cell on one side.
  /// Conservatively include the full reported carpet rectangles and leave
  /// at least one grid cell of tile on the carpet side.
  static MapEdit? byCarpet(DreameMapData map, String room) {
    final floor = _cells(map, room).toSet();
    if (floor.isEmpty) return null;
    final neighbours = <String, Set<Offset>>{
      for (final id in map.roomCenters.keys)
        if (id != room) id: _cells(map, id).toSet(),
    };
    final carpet = <Offset>{};
    final runs = map.carpetRuns;
    for (var i = 0; i + 2 < runs.length; i += 3) {
      for (var x = runs[i]; x < runs[i] + runs[i + 2]; x++) {
        final cell = Offset(x + .5, runs[i + 1] + .5);
        if (floor.contains(cell)) carpet.add(cell);
      }
    }
    final normals = <Offset>[const Offset(1, 0), const Offset(0, 1)];
    for (final key in ['detected_carpets', 'carpets']) {
      if (key == 'carpets' && carpet.isNotEmpty) break;
      for (final row in map.rows(key)) {
        if (row.length < 8 || (row.length > 13 && row[13] == true)) continue;
        // Match the integration's segment-aware carpet rasterization.
        final polygon = row.length > 17 && row[17] is List
            ? row[17] as List
            : const [];
        final segments = row.length > 16 && row[16] is List
            ? row[16] as List
            : const [];
        if (polygon.isEmpty &&
            segments.isNotEmpty &&
            !segments.any((id) => id.toString() == room)) {
          continue;
        }
        final points = [for (var i = 0; i < 8; i += 2) map.point(row, i)];
        if (points.any((p) => p == null)) continue;
        final corners = points.cast<Offset>();
        final left = corners.map((p) => p.dx).reduce(math.min);
        final right = corners.map((p) => p.dx).reduce(math.max);
        final top = corners.map((p) => p.dy).reduce(math.min);
        final bottom = corners.map((p) => p.dy).reduce(math.max);
        final bounds = Rect.fromLTRB(
          left.ceilToDouble(),
          top.ceilToDouble(),
          right.ceilToDouble(),
          bottom.ceilToDouble(),
        );
        Path? shape;
        if (polygon.length >= 6 &&
            polygon.length <= 100 &&
            polygon.length.isEven) {
          final vertices = [
            for (var i = 0; i < polygon.length; i += 2) map.point(polygon, i),
          ];
          if (vertices.every((p) => p != null)) {
            shape = Path()..moveTo(vertices.first!.dx, vertices.first!.dy);
            for (final vertex in vertices.skip(1)) {
              shape.lineTo(vertex!.dx, vertex.dy);
            }
            shape.close();
          }
        }
        final hits = floor.where((cell) {
          if (!bounds.contains(cell)) return false;
          if (shape == null) return true;
          final origin = cell - const Offset(.5, .5);
          return shape.contains(origin) ||
              shape.contains(cell) ||
              shape.contains(origin + const Offset(1, 0)) ||
              shape.contains(origin + const Offset(0, 1)) ||
              shape.contains(origin + const Offset(1, 1));
        }).toList();
        // Rectangular reports from an adjacent room can overlap one
        // raster row at a shared wall. Do not treat that quantization fringe
        // as a second carpet inside this room. Never discard explicit
        // segment membership, polygons, or separately detected pixels.
        if (polygon.isEmpty && segments.isEmpty && hits.isNotEmpty) {
          final overlapWidth =
              hits.map((p) => p.dx).reduce(math.max) -
              hits.map((p) => p.dx).reduce(math.min) +
              1;
          final overlapHeight =
              hits.map((p) => p.dy).reduce(math.max) -
              hits.map((p) => p.dy).reduce(math.min) +
              1;
          final dominantNeighbour = neighbours.values.any(
            (cells) => cells.where(bounds.contains).length >= hits.length * 4,
          );
          if (math.min(overlapWidth, overlapHeight) <= 2 && dominantNeighbour) {
            continue;
          }
        }
        if (hits.isEmpty) continue;
        carpet.addAll(hits);
        for (var i = 0; i < corners.length; i++) {
          final d = corners[(i + 1) % corners.length] - corners[i];
          if (d.distance < 1) continue;
          final n = Offset(-d.dy, d.dx) / d.distance;
          if (!normals.any((v) => (v.dx * n.dx + v.dy * n.dy).abs() > .9999)) {
            normals.add(n);
          }
        }
      }
    }
    if (carpet.isEmpty || carpet.length == floor.length) return null;
    MapEdit? best;
    var bestTile = 0;
    final extent = map.bounds.width + map.bounds.height + 8;
    double dot(Offset a, Offset b) => a.dx * b.dx + a.dy * b.dy;
    for (final axis in normals) {
      for (final n in [axis, -axis]) {
        final edge = carpet.map((p) => dot(p, n)).reduce(math.min);
        // Include the full cell and a further grid-cell safety margin.
        final boundary = edge - (n.dx.abs() + n.dy.abs()) * .5 - 1;
        final tile = floor.where((p) => dot(p, n) < boundary).length;
        if (tile <= bestTile || tile < 4) continue;
        final tangent = Offset(-n.dy, n.dx);
        final middle = map.bounds.center;
        final center = middle + n * (boundary - dot(middle, n));
        final candidate = drawSplit(
          map,
          room,
          center - tangent * extent,
          center + tangent * extent,
        );
        if (candidate.validate(map) != null) continue;
        best = candidate;
        bestTile = tile;
      }
    }
    return best;
  }

  final MapEditKind kind;
  final String room;
  final String? other, name;
  final Offset? start, end;

  String get service => switch (kind) {
    MapEditKind.split => 'vacuum_split_segments',
    MapEditKind.merge => 'vacuum_merge_segments',
    MapEditKind.rename => 'vacuum_rename_segment',
  };

  Map<String, Object> payload(DreameMapData map) {
    final error = validate(map);
    if (error != null) throw FormatException(error);
    final id = int.parse(room);
    final floor = int.parse(map.floorId!);
    return switch (kind) {
      MapEditKind.split => {
        'map_id': floor,
        'segment': id,
        'line': [...map.devicePoint(start!), ...map.devicePoint(end!)],
      },
      MapEditKind.merge => {
        'map_id': floor,
        'segments': [id, int.parse(other!)],
      },
      MapEditKind.rename => {'segment_id': id, 'segment_name': name!.trim()},
    };
  }

  String? validate(DreameMapData map) {
    if ((int.tryParse(map.floorId ?? '') ?? 0) <= 0) {
      return 'A saved map is required.';
    }
    if ((int.tryParse(room) ?? 0) <= 0 || !map.roomCenters.containsKey(room)) {
      return 'Select a room.';
    }
    if (kind == MapEditKind.rename) {
      if (name == null || name!.trim().isEmpty || name!.trim().length > 40) {
        return 'Enter a name of 1–40 characters.';
      }
      return null;
    }
    if (kind == MapEditKind.merge) {
      if (other == room ||
          !map.roomCenters.containsKey(other) ||
          (int.tryParse(other ?? '') ?? 0) <= 0) {
        return 'Select a second room.';
      }
      if (!_adjacent(map, room, other!)) return 'Select two adjoining rooms.';
      return null;
    }
    final a = start, b = end;
    if (a == null ||
        b == null ||
        !a.isFinite ||
        !b.isFinite ||
        (b - a).distance < 2) {
      return 'Draw a line across the room.';
    }
    // Allow boundary endpoints but never submit an arbitrary line outside the map.
    if (!map.bounds.inflate(3).contains(a) ||
        !map.bounds.inflate(3).contains(b)) {
      return 'Keep both ends close to the map.';
    }
    if (map.roomAt(a) == room || map.roomAt(b) == room) {
      return 'Extend both ends beyond the room boundary.';
    }
    final d = b - a;
    final steps = math.max(1, (d.distance * 4).ceil());
    var touchesRoom = false;
    for (var i = 0; i <= steps; i++) {
      final hit = map.roomAt(a + d * (i / steps));
      if (hit != null && hit != room) {
        // The endpoint may touch the adjacent room, but the cut itself must
        // never pass through a different segment.
        if (i > 2 && i < steps - 2) {
          return 'Keep the line within the selected room.';
        }
      }
      if (hit == room) touchesRoom = true;
    }
    // Obstacles and unmapped gaps inside a single room do not invalidate
    // a straight cut. Crossing another room still does.
    if (!touchesRoom) return 'Draw a cut through the selected room.';
    var positive = 0, negative = 0;
    for (final cell in _cells(map, room)) {
      final side = d.dx * (cell.dy - a.dy) - d.dy * (cell.dx - a.dx);
      if (side > 0) positive++;
      if (side < 0) negative++;
    }
    if (math.min(positive, negative) < 4) {
      return 'Leave usable floor on both sides.';
    }
    return null;
  }

  bool confirmed(DreameMapData before, DreameMapData after) {
    if (before.floorId != after.floorId) return false;
    final oldIds = before.roomCenters.keys.toSet();
    final newIds = after.roomCenters.keys.toSet();
    return switch (kind) {
      MapEditKind.split =>
        newIds.length == oldIds.length + 1 &&
            newIds.containsAll(oldIds) &&
            _changedRoom(before, after, room),
      MapEditKind.merge =>
        newIds.length == oldIds.length - 1 &&
            (newIds.contains(room) != newIds.contains(other)) &&
            newIds.containsAll(oldIds.difference({room, other})),
      MapEditKind.rename => after.roomName(room) == name!.trim(),
    };
  }

  static bool _changedRoom(DreameMapData a, DreameMapData b, String id) {
    final x = _cells(a, id).toSet();
    final y = _cells(b, id).toSet();
    return x.length != y.length || !x.containsAll(y);
  }

  static Iterable<Offset> _cells(DreameMapData map, String id) sync* {
    for (final entry in map.layers.entries) {
      if (entry.key >= 200 || (entry.key % 100).toString() != id) continue;
      final runs = entry.value;
      for (var i = 0; i < runs.length; i += 3) {
        for (var x = runs[i]; x < runs[i] + runs[i + 2]; x++) {
          yield Offset(x + .5, runs[i + 1] + .5);
        }
      }
    }
  }

  static bool _adjacent(DreameMapData map, String first, String second) {
    final cells = _cells(map, second).toSet();
    for (final p in _cells(map, first)) {
      // The raster can have a one-cell wall/gap at a doorway.
      for (final d in const [
        Offset(1, 0),
        Offset(-1, 0),
        Offset(0, 1),
        Offset(0, -1),
      ]) {
        if (cells.contains(p + d) || cells.contains(p + d * 2)) return true;
      }
    }
    return false;
  }
}
