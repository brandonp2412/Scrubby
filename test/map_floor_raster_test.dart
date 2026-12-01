import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:scrubby/core/home_assistant.dart';
import 'package:scrubby/core/map_floor_raster.dart';

DreameMapData map({int robot = 0, int layer = 1, int floor = 1}) =>
    DreameMapData.fromBytes(
      Uint8List.fromList(
        utf8.encode(
          jsonEncode({
            'saved_map_id': floor,
            'size': [0, 0, 0, 0, 5, 5, 1, 0],
            'data': {
              '$layer': [1, 2, 3, 1, 3, 2],
              '255': [3, 3, 1],
            },
            'robot_position': [robot, 0],
          }),
        ),
      ),
    )!;

void main() {
  test('raster preserves all occupied cells and layer colors', () {
    final raster = MapFloorRaster.fromMap(map());
    expect((raster.width, raster.height), (3, 2));
    final pixels = raster.pixels;
    expect(pixels.sublist(0, 4), [169, 211, 188, 255]);
    expect(pixels.sublist(20, 24), [52, 69, 87, 255]);
  });

  test('robot movement does not invalidate the static floor', () {
    final old = map();
    expect(old.sameFloorRaster(map(robot: 2)), isTrue);
    expect(old.samePaintGeometry(map(robot: 2), compareLayers: true), isTrue);
    expect(old.sameFloorRaster(map(layer: 2)), isFalse);
    expect(old.sameFloorRaster(map(floor: 2)), isFalse);
  });
}
