import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:scrubby/core/home_assistant.dart';
import 'package:scrubby/core/room_label_geometry.dart';

DreameMapData mapOf(List<String> rows, {int rotation = 0}) {
  final layers = <String, List<int>>{};
  for (var y = 0; y < rows.length; y++) {
    for (var x = 0; x < rows[y].length; x++) {
      final id = rows[y][x];
      if (id == '.') continue;
      layers.putIfAbsent(id, () => []).addAll([x, y, 1]);
    }
  }
  return DreameMapData.fromBytes(
    Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'size': [0, 0, 0, 0, rows.first.length, rows.length, 1, rotation],
          'data': layers,
          'segments': [
            [1, 0, 0],
            [2, 0, 0],
          ],
        }),
      ),
    ),
  )!;
}

void assertInterior(DreameMapData map, String id, Rect rect) {
  for (var y = rect.top.toInt(); y < rect.bottom; y++) {
    for (var x = rect.left.toInt(); x < rect.right; x++) {
      expect(map.roomAt(Offset(x + .5, y + .5)), id);
    }
  }
}

void main() {
  test('dashboard and editor reuse decoded-map geometry', () {
    final map = mapOf(List.filled(50, '11111111111111111111'));
    final first = RoomLabelGeometry(map);
    expect(
      first.bestRect('1', const Size(5, 2)),
      const Rect.fromLTWH(0, 0, 20, 50),
    );
    expect(identical(first, RoomLabelGeometry(map)), isTrue);
    final other = mapOf(['1111']);
    expect(identical(first, RoomLabelGeometry(other)), isFalse);
  });

  test(
    'live frames reuse unchanged room placements but invalidate edited rooms',
    () {
      const footprint = Size(2, 1);
      final first = RoomLabelGeometry(mapOf(['111222', '111222']));
      final old = first.bestRect('1', footprint);
      final unchanged = RoomLabelGeometry(mapOf(['111222', '111222']));
      unchanged.reuseFrom(first);
      expect(identical(unchanged.bestRect('1', footprint), old), isTrue);
      final edited = RoomLabelGeometry(mapOf(['112222', '112222']));
      edited.reuseFrom(unchanged);
      expect(edited.bestRect('1', footprint), const Rect.fromLTWH(0, 0, 2, 2));
      expect(edited.bestRect('1', footprint), isNot(old));
    },
  );

  test('concave room avoids reported centre and adjacent room', () {
    final map = mapOf(['222211', '222211', '111111', '111111', '111111']);
    final rect = RoomLabelGeometry(map).bestRect('1', const Size(5, 2))!;
    expect(rect, const Rect.fromLTRB(0, 2, 6, 5));
    assertInterior(map, '1', rect);
    expect(rect.contains(map.roomCenters['1']!), isFalse);
  });

  test('hole and disconnected fragment cannot be crossed', () {
    final map = mapOf(['111111.11', '11..11.11', '11..11...', '111111...']);
    final geometry = RoomLabelGeometry(map);
    final rect = geometry.bestRect('1', const Size(5, 1))!;
    expect(rect.width, 6);
    expect(rect.height, 1);
    assertInterior(map, '1', rect);
  });

  test('label aspect changes the preferred rectangle', () {
    final map = mapOf([
      '111111',
      '111111',
      '11....',
      '11....',
      '11....',
      '11....',
    ], rotation: 90);
    final geometry = RoomLabelGeometry(map);
    final horizontal = geometry.bestRect('1', const Size(5, 2))!;
    final vertical = geometry.bestRect('1', const Size(2, 5))!;
    expect(horizontal, const Rect.fromLTRB(0, 0, 6, 2));
    expect(vertical, const Rect.fromLTRB(0, 0, 2, 6));
    assertInterior(map, '1', horizontal);
    assertInterior(map, '1', vertical);
    expect(geometry.bestRect('2', const Size(2, 1)), isNull);
  });

  test('map segment IDs are resolved without crossing floors', () {
    final map = mapOf(['1']);
    const oneFloor = [
      VacuumSegment(id: '32_1', name: 'Kitchen'),
      VacuumSegment(id: '32_2', name: 'Bedroom'),
    ];
    expect(map.segmentIdForRoom('1', oneFloor), '32_1');
    expect(
      map.segmentIdForRoom('1', [
        ...oneFloor,
        const VacuumSegment(id: '12_1', name: 'Office'),
      ]),
      '1',
    );
    map.json['saved_map_id'] = 12;
    expect(
      map.segmentIdForRoom('1', [
        ...oneFloor,
        const VacuumSegment(id: '12_1', name: 'Office'),
      ]),
      '12_1',
    );
    expect(
      map.segmentIdForRoom('2', [
        ...oneFloor,
        const VacuumSegment(id: '12_1', name: 'Office'),
      ]),
      '12_2',
    );
    expect(
      map.segmentIdForRoom('1', [
        const VacuumSegment(id: '1', name: 'Kitchen'),
      ]),
      '1',
    );
  });

  test('single cell has a valid fallback', () {
    final map = mapOf(['1']);
    expect(
      RoomLabelGeometry(map).bestRect('1', const Size(5, 2)),
      const Rect.fromLTWH(0, 0, 1, 1),
    );
  });
}
