import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:scrubby/core/home_assistant.dart';
import 'package:scrubby/core/map_edit.dart';

Map<String, Object> fixture(
  List<String> rows, {
  int floor = 32,
  int rotation = 90,
}) {
  final layers = <String, List<int>>{};
  for (var y = 0; y < rows.length; y++) {
    for (var x = 0; x < rows[y].length; x++) {
      final id = rows[y][x];
      if (id == '.') continue;
      layers.putIfAbsent(id, () => []).addAll([x, y, 1]);
    }
  }
  return {
    'saved_map_id': floor,
    'size': [100, -200, 0, 0, rows.first.length, rows.length, 50, rotation],
    'data': layers,
    'segments': [
      for (final id in layers.keys) [int.parse(id), 250, -50],
    ],
  };
}

DreameMapData decode(Map<String, Object> json) =>
    DreameMapData.fromBytes(Uint8List.fromList(utf8.encode(jsonEncode(json))))!;

const original = ['111122', '111122', '111122', '111122'];
const split = ['133322', '133322', '133322', '133322'];
const cut = MapEdit.split('1', Offset(1, -.25), Offset(1, 4.25));

void main() {
  test(
    'detected carpet takes priority over duplicate configured rectangles',
    () {
      final json = fixture(List.filled(12, '111111111111'));
      json['detected_carpets'] = [
        [
          400,
          -200,
          700,
          -200,
          700,
          400,
          400,
          400,
          5,
          null,
          -1,
          -1,
          null,
          false,
          null,
          [],
          [1],
          null,
        ],
      ];
      json['carpets'] = [
        [200, -200, 700, -200, 700, 400, 200, 400],
        [200, -200, 700, -200, 700, 400, 200, 400],
      ];
      final candidate = MapEdit.byCarpet(decode(json), '1')!;
      expect(candidate.start!.dx, closeTo(5, 1e-8));
      json['detected_carpets'] = [];
      expect(MapEdit.byCarpet(decode(json), '1')!.start!.dx, closeTo(1, 1e-8));
    },
  );

  test('adjacent room rectangle fringe does not move the carpet cut', () {
    final json = fixture([
      ...List.filled(4, '222222222222'),
      ...List.filled(12, '111111111111'),
    ]);
    json['detected_carpets'] = [
      [400, 0, 700, 0, 700, 600, 400, 600],
      [100, -200, 400, -200, 400, 50, 100, 50],
    ];
    final candidate = MapEdit.byCarpet(decode(json), '1')!;
    expect(candidate.start!.dx, closeTo(5, 1e-8));
  });

  test('carpet from adjoining segment does not displace proposed cut', () {
    final json = fixture(List.filled(12, '11111111111122'));
    json['detected_carpets'] = [
      [400, -200, 700, -200, 700, 400, 400, 400],
      [
        150,
        -200,
        250,
        -200,
        250,
        400,
        150,
        400,
        2,
        false,
        null,
        null,
        null,
        false,
        null,
        null,
        [2],
        null,
      ],
    ];
    final candidate = MapEdit.byCarpet(decode(json), '1')!;
    expect(candidate.start!.dx, closeTo(5, 1e-8));
  });

  test(
    'carpet split leaves safety margin on tile side despite interior obstruction',
    () {
      final json = fixture(
        List.generate(12, (y) => y == 5 ? '111.11111111' : '111111111111'),
      );
      json['detected_carpets'] = [
        [400, -200, 700, -200, 700, 400, 400, 400],
      ];
      final map = decode(json);
      final candidate = MapEdit.byCarpet(map, '1')!;
      expect(candidate.validate(map), isNull);
      expect(candidate.start!.dx, closeTo(5, 1e-8));
      expect(candidate.end!.dx, closeTo(5, 1e-8));
      expect(candidate.start!.dx, lessThan(6));
      expect(candidate.start!.dy, lessThan(0));
      expect(candidate.end!.dy, greaterThanOrEqualTo(12));
    },
  );

  test(
    'automatic cut supports carpet pixel data and refuses absent or full coverage',
    () {
      final json = fixture(List.filled(12, '111111111111'));
      final layers = json['data'] as Map<String, List<int>>;
      final map = decode(json);
      expect(MapEdit.byCarpet(map, '1'), isNull);
      layers['512'] = [
        for (var y = 0; y < 12; y++) ...[7, y, 5],
      ];
      final candidate = MapEdit.byCarpet(decode(json), '1')!;
      expect(candidate.start!.dx, closeTo(6, 1e-8));
      layers['512'] = [
        for (var y = 0; y < 12; y++) ...[0, y, 12],
      ];
      expect(MapEdit.byCarpet(decode(json), '1'), isNull);
    },
  );

  test('straight split may cross an obstacle inside the selected room', () {
    final map = decode(
      fixture(['111111', '111111', '11..11', '111111', '111111']),
    );
    final candidate = MapEdit.drawSplit(
      map,
      '1',
      const Offset(3, -1),
      const Offset(3, 6),
    );
    expect(candidate.validate(map), isNull);
  });

  test('new cut starts at original touch and tracks finger exactly', () {
    final drag = SplitDrag.begin(const Offset(20, 30), null, null);
    expect(drag.at(const Offset(100, 140)), (
      const Offset(20, 30),
      const Offset(100, 140),
    ));
  });
  test('endpoint drag preserves grab offset and the opposite endpoint', () {
    final drag = SplitDrag.begin(
      const Offset(105, 105),
      const Offset(100, 100),
      const Offset(100, 300),
    );
    expect(drag.at(const Offset(115, 135)), (
      const Offset(110, 130),
      const Offset(100, 300),
    ));
  });
  test('dragging line translates both endpoints without changing angle', () {
    final drag = SplitDrag.begin(
      const Offset(110, 200),
      const Offset(100, 100),
      const Offset(100, 300),
    );
    expect(drag.at(const Offset(150, 215)), (
      const Offset(140, 115),
      const Offset(140, 315),
    ));
  });
  test('drag away from existing cut starts a new line', () {
    final drag = SplitDrag.begin(
      const Offset(200, 150),
      const Offset(100, 100),
      const Offset(100, 300),
    );
    expect(drag.at(const Offset(210, 250)), (
      const Offset(200, 150),
      const Offset(210, 250),
    ));
  });

  test('split uses absolute device coordinates and saved map ID', () {
    final map = decode(fixture(original));
    expect(cut.validate(map), isNull);
    expect(cut.service, 'vacuum_split_segments');
    expect(cut.payload(map), {
      'map_id': 32,
      'segment': 1,
      'line': [150, -213, 150, 13],
    });
    final snapped = MapEdit.drawSplit(
      map,
      '1',
      const Offset(1, 1),
      const Offset(1, 3),
    );
    expect(snapped.validate(map), isNull);
    expect(snapped.start!.dy, lessThan(0));
    expect(snapped.end!.dy, greaterThanOrEqualTo(4));
  });

  test('rejects a cut into other rooms and invalid merges', () {
    final map = decode(fixture(original));
    expect(
      const MapEdit.split('1', Offset(-.25, 2), Offset(6.25, 2)).validate(map),
      isNotNull,
    );
    expect(
      const MapEdit.split('1', Offset(1, 1), Offset(1, 2)).validate(map),
      isNotNull,
    );
    expect(const MapEdit.merge('1', '1').validate(map), isNotNull);
    expect(const MapEdit.merge('1', '2').payload(map), {
      'map_id': 32,
      'segments': [1, 2],
    });
    expect(const MapEdit.rename('1', 'Dining').payload(map), {
      'segment_id': 1,
      'segment_name': 'Dining',
    });
    final separated = decode(fixture(['11...22', '11...22']));
    expect(const MapEdit.merge('1', '2').validate(separated), isNotNull);
  });

  test('confirmation requires changed native topology on the same floor', () {
    final before = decode(fixture(original));
    expect(cut.confirmed(before, before), isFalse);
    expect(cut.confirmed(before, decode(fixture(split, floor: 33))), isFalse);
    expect(cut.confirmed(before, decode(fixture(split))), isTrue);
    expect(
      const MapEdit.merge('1', '2').confirmed(
        before,
        decode(fixture(['111111', '111111', '111111', '111111'])),
      ),
      isTrue,
    );
    expect(before.sameRoomGeometry(decode(fixture(original))), isTrue);
    expect(before.sameRoomGeometry(decode(fixture(split))), isFalse);
  });

  test(
    'native HTTP service is called once and saved-map change is confirmed',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var changed = false;
      var posts = 0;
      final api = MockClient((request) async {
        if (request.method == 'POST') {
          expect(
            request.url.path,
            '/api/services/dreame_vacuum/vacuum_split_segments',
          );
          expect(jsonDecode(request.body), {
            'entity_id': 'vacuum.test',
            ...cut.payload(decode(fixture(original))),
          });
          posts++;
          changed = true;
          return http.Response('[]', 200);
        }
        if (request.url.path.startsWith('/api/camera_map_data_proxy/')) {
          return http.Response(
            jsonEncode(fixture(changed ? split : original)),
            200,
          );
        }
        return http.Response('not found', 404);
      });
      server.listen((request) async {
        final socket = await WebSocketTransformer.upgrade(request);
        socket.add(jsonEncode({'type': 'auth_required'}));
        socket.listen((raw) {
          final command = jsonDecode(raw as String) as Map<String, dynamic>;
          if (command['type'] == 'auth') {
            socket.add(jsonEncode({'type': 'auth_ok'}));
            return;
          }
          final result = switch (command['type']) {
            'get_config' => {'location_name': 'Test'},
            'get_states' => [
              {
                'entity_id': 'vacuum.test',
                'state': 'docked',
                'attributes': {'friendly_name': 'Test Vacuum'},
              },
              {
                'entity_id': 'camera.test_map',
                'state': 'streaming',
                'attributes': {
                  'friendly_name': 'Test Vacuum Map',
                  'saved_map_id': 32,
                  'map_id': 1,
                  'frame_id': 1,
                  'calibration_points': [],
                },
              },
              {
                'entity_id': 'camera.test_map_1',
                'state': 'streaming',
                'attributes': {
                  'friendly_name': 'Test Vacuum Saved Map',
                  'map_id': 32,
                  'selected': true,
                },
              },
            ],
            _ => null,
          };
          socket.add(
            jsonEncode({
              'id': command['id'],
              'type': 'result',
              'success': true,
              'result': result,
            }),
          );
        });
      });
      final client = HomeAssistantClient(
        'http://127.0.0.1:${server.port}',
        'test-token',
        httpClient: api,
        mapCatchupAttempts: 0,
      );
      addTearDown(client.close);
      await client.connect();
      await expectLater(
        client.editDreameMap(
          'vacuum.test',
          decode(fixture(original, floor: 33)),
          cut,
        ),
        throwsFormatException,
      );
      expect(posts, 0);
      await client.editDreameMap('vacuum.test', decode(fixture(original)), cut);
      expect(posts, 1);
      await expectLater(
        client.editDreameMap('vacuum.test', decode(fixture(original)), cut),
        throwsFormatException,
      );
      expect(posts, 1);
    },
  );
}
