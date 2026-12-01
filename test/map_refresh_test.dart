import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:scrubby/core/home_assistant.dart';

void main() {
  test('live map changes do not invalidate unrelated vacuum controls', () {
    const first = VacuumEntity(
      entityId: 'vacuum.test',
      name: 'Test',
      state: 'cleaning',
      battery: 80,
      fanSpeed: 'Turbo',
      fanSpeeds: ['Turbo'],
    );
    final mapFrame = VacuumEntity(
      entityId: first.entityId,
      name: first.name,
      state: first.state,
      battery: first.battery,
      fanSpeed: first.fanSpeed,
      fanSpeeds: ['Turbo'],
      mapImage: Uint8List.fromList([1, 2, 3]),
      mapIdentity: 'floor',
      mapPositionFresh: true,
      mapLoading: true,
    );
    expect(first.sameControls(mapFrame), isTrue);
    expect(first.sameControls(mapFrame.copyWith(battery: 79)), isFalse);
    expect(first.sameControls(mapFrame.copyWith(state: 'paused')), isFalse);
  });

  test(
    'rapid camera events cannot defer the first map or overlap downloads',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      late WebSocket socket;
      var fetches = 0;
      var inFlight = 0;
      var maxInFlight = 0;
      var servePreview = false;
      var serveMapData = false;
      var vectorFetches = 0;
      var savedMapFetches = 0;
      final preview = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAGUlEQVR4nGNMqehhIAUwkaR6VMOohiGlAQB/1AGIvakWDQAAAABJRU5ErkJggg==',
      );
      final mapClient = MockClient((request) async {
        if (request.url.path.startsWith('/api/camera_map_data_proxy/')) {
          if (!serveMapData) return http.Response('missing', 404);
          vectorFetches++;
          return http.Response(
            jsonEncode({
              'saved_map_id': 32,
              'size': [100, 200, 100, 200, 12, 10, 50, 0],
              'data': {
                '3': [2, 1, 7, 2, 2, 7],
                '255': [2, 3, 7],
              },
              'segments': [
                [3, 300, 275],
              ],
              'robot_position': [300, 275, 90],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        final saved = request.url.path == '/api/camera_proxy/camera.test_map_1';
        if (saved) {
          savedMapFetches++;
        } else {
          expect(request.url.path, '/api/camera_proxy/camera.test_map');
        }
        fetches++;
        final frame = fetches;
        inFlight++;
        if (inFlight > maxInFlight) maxInFlight = inFlight;
        try {
          await Future<void>.delayed(const Duration(milliseconds: 550));
          if (servePreview && !saved) {
            return http.Response.bytes(preview, HttpStatus.ok);
          }
          return http.Response.bytes([
            ...base64Decode(
              'iVBORw0KGgoAAAANSUhEUgAAAPAAAACgEAIAAADtKapxAAADeklEQVR42u3csU7qYBiA4faEC2D3RlxIXIxxdWI3JkwOUobKIAzSBR2cTIw7k6sxLiQuXATrvzh5B3XwDC4YagELfZ7JSFuSj79vmkIahxDCfB4BUDH/jABAoAEQaACBBkCgAeqlscxGp53h6LxrWPyVx/ury7ubMkewhtnGte0KGqCiBBpAoAEoomEErFucxWdx9vM2eZo/5KlZsV3r+Wvd/rzCy6ztFQR6nA3648zHRhlJNIiSP3t3a5hfyqJ+lK1vbbvFAVBRAg0g0AAINIBAAyDQAAINgEADINAAAg2AQAMINAACDYBAAwg0AMV5YD9bYNJ+OX66LXWIZtQyRwQaVu61OWtNgzkg0FA5hx/7bwd7Eo9AQ+W0J0fPJxelAt2ZjaZdk2S7+JIQQKABEGgAgQZAoAEEGgCBBkCgAQQaAIEGEGgABBoAgQYQaAAEGkCgARBoAIEGQKABEGgAgQZAoAEEGgCBBkCgAQQaAIEGEGgABBpAoAEQaAAEGkCgARBoAIEGQKABEGgAgQZAoAEEGgCBBqi9RvlDJOngOkmNku3Vi4bvvYWv5mn+kP9f4XEWn8XZz9tAhQIN2275vAoxm+QWB4BAAyDQADsgDiGE+bzOI5i0X46fbl+bs9Y0HH7svx3stSdHzycXFgfgChoAgQYQaAAEGkCgARBoAJb6md1pZzg67xrWbni8v7q8uym6lzUAmz8fXUEDVJRAAwg0AEV43OhWWvRU4i8eiQmrOpsWnVPL7FX+fFxBoMfZoD/OfMzVkUSDKNnoO1oD7Lgs6kfZ5s9HtzgAKkqgAQQaAIEGEGgABBpAoAEQaAAEGkCgARBoAIEGQKABEGgAgQZAoAEEGgCBBhBoAAQaAIEGEGgABBpAoAEQaAAEGkCgAfithhHUzaT9cvx0W3i3ZtQyOxBo1uq1OWtNgzmAQFM5hx/7bwd7sg4CTeW0J0fPJxeFA92ZjaZd04NN8iUhgEADINAAAg2AQAMINAACDYBAAwg0AAININAACDQAAg0g0AAINIBAAyDQAAINgEADINAAAg2AQAMINAACDYBAAwg0AAININAACDRAjTXKHyJJB9dJapR11ouG770C2+dp/pCncRafxdmiV7/+/r7N9/+DQEOB4K5jL1GmztziABBoAAQaYAfEIYQwnxsEgCtoAAQaQKABEGiAuvgEJoTWvwdNdZkAAAAASUVORK5CYII=',
            ),
            frame,
          ], HttpStatus.ok);
        } finally {
          inFlight--;
        }
      });

      server.listen((request) async {
        socket = await WebSocketTransformer.upgrade(request);
        socket.add(jsonEncode({'type': 'auth_required'}));
        socket.listen((rawMessage) {
          final command =
              jsonDecode(rawMessage as String) as Map<String, dynamic>;
          final type = command['type'];
          if (type == 'auth') {
            socket.add(jsonEncode({'type': 'auth_ok'}));
          } else if (type == 'get_config') {
            socket.add(
              jsonEncode({
                'id': command['id'],
                'type': 'result',
                'success': true,
                'result': {'location_name': 'Test'},
              }),
            );
          } else if (type == 'get_states') {
            socket.add(
              jsonEncode({
                'id': command['id'],
                'type': 'result',
                'success': true,
                'result': [
                  {
                    'entity_id': 'vacuum.test',
                    'state': 'cleaning',
                    'attributes': {'friendly_name': 'Test Vacuum'},
                  },
                  {
                    'entity_id': 'camera.test_map',
                    'state': 'streaming',
                    'attributes': {'friendly_name': 'Test Vacuum Map'},
                  },
                ],
              }),
            );
          } else if (type == 'subscribe_events') {
            socket.add(
              jsonEncode({
                'id': command['id'],
                'type': 'result',
                'success': true,
                'result': null,
              }),
            );
          }
        });
      });

      final client = HomeAssistantClient(
        'http://${server.address.address}:${server.port}',
        'test-token',
        httpClient: mapClient,
        mapCatchupAttempts: 0,
      );
      addTearDown(client.close);
      await client.connect();
      expect((await client.fetchVacuums()).single.mapImage, isNull);
      client.refreshMaps();
      final loading = client.vacuumUpdates.firstWhere(
        (vacuums) => vacuums.single.mapLoading,
      );
      final loaded = client.vacuumUpdates.firstWhere(
        (vacuums) =>
            vacuums.single.mapImage != null && !vacuums.single.mapLoading,
      );
      expect((await loading).single.mapImage, isNull);

      // Faster than the old 350ms debounce: this previously starved the map.
      for (var i = 0; i < 10; i++) {
        socket.add(
          jsonEncode({
            'type': 'event',
            'event': {
              'event_type': 'state_changed',
              'data': {
                'entity_id': 'camera.test_map',
                'new_state': {
                  'entity_id': 'camera.test_map',
                  'state': 'streaming',
                  'attributes': {'friendly_name': 'Test Vacuum Map'},
                },
              },
            },
          }),
        );
        await Future<void>.delayed(const Duration(milliseconds: 80));
        if (i == 5) {
          expect(
            fetches,
            1,
            reason: 'camera events must not postpone first frame',
          );
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      expect((await loaded).single.mapLoading, isFalse);
      expect(fetches, greaterThanOrEqualTo(2));
      final previousFrame = (await client.fetchVacuums()).single.mapImage;
      expect(previousFrame, isNotNull);
      // Dreame can serve a valid, blurred PNG when its camera marks itself
      // unavailable and drops its floor attributes.
      socket.add(
        jsonEncode({
          'type': 'event',
          'event': {
            'event_type': 'state_changed',
            'data': {
              'entity_id': 'camera.test_map',
              'new_state': {
                'entity_id': 'camera.test_map',
                'state': 'unavailable',
                'attributes': {'friendly_name': 'Test Vacuum Map'},
              },
            },
          },
        }),
      );
      final afterPreview = await client.vacuumUpdates
          .skipWhile((vacuums) => !vacuums.single.mapLoading)
          .firstWhere((vacuums) => !vacuums.single.mapLoading)
          .timeout(const Duration(seconds: 3));
      expect(afterPreview.single.mapImage, same(previousFrame));
      expect(
        client.cachedMapFrames.values.single.values.single,
        same(previousFrame),
      );

      final changed = client.vacuumUpdates.firstWhere(
        (vacuums) => vacuums.single.mapImage == null,
      );
      socket.add(
        jsonEncode({
          'type': 'event',
          'event': {
            'event_type': 'state_changed',
            'data': {
              'entity_id': 'camera.test_map',
              'new_state': {
                'entity_id': 'camera.test_map',
                'state': 'streaming',
                'attributes': {'friendly_name': 'Test Vacuum Map', 'map_id': 2},
              },
            },
          },
        }),
      );
      expect(
        (await changed.timeout(const Duration(seconds: 3))).single.mapImage,
        isNull,
      );
      final switchedBack = client.vacuumUpdates.firstWhere(
        (vacuums) => identical(vacuums.single.mapImage, previousFrame),
      );
      socket.add(
        jsonEncode({
          'type': 'event',
          'event': {
            'event_type': 'state_changed',
            'data': {
              'entity_id': 'camera.test_map',
              'new_state': {
                'entity_id': 'camera.test_map',
                'state': 'streaming',
                'attributes': {'friendly_name': 'Test Vacuum Map'},
              },
            },
          },
        }),
      );
      expect(
        (await switchedBack.timeout(
          const Duration(seconds: 3),
        )).single.mapImage,
        previousFrame,
      );
      // The integration can keep reporting a timestamp while serving the
      // disconnected preview. The selected saved floor can seed an empty cache.
      void sendCamera(String id, Map<String, dynamic> attributes) {
        socket.add(
          jsonEncode({
            'type': 'event',
            'event': {
              'event_type': 'state_changed',
              'data': {
                'entity_id': id,
                'new_state': {
                  'entity_id': id,
                  'state': 'streaming',
                  'attributes': attributes,
                },
              },
            },
          }),
        );
      }

      servePreview = true;
      final savedFloor = client.vacuumUpdates.firstWhere(
        (vacuums) =>
            savedMapFetches > 0 &&
            vacuums.single.mapImage != null &&
            !vacuums.single.mapLoading,
      );
      sendCamera('camera.test_map_1', {'map_id': 32, 'selected': true});
      sendCamera('camera.test_map', {
        'map_id': 1,
        'saved_map_id': 32,
        'frame_id': 4,
        'calibration_points': [],
      });
      final savedFrame = (await savedFloor.timeout(
        const Duration(seconds: 5),
      )).single.mapImage!;
      expect(savedFrame.length, greaterThan(preview.length));

      final preserved = client.vacuumUpdates
          .skipWhile((vacuums) => !vacuums.single.mapLoading)
          .firstWhere((vacuums) => !vacuums.single.mapLoading);
      client.refreshMaps();
      expect(
        (await preserved.timeout(const Duration(seconds: 3))).single.mapImage,
        same(savedFrame),
      );
      expect(savedMapFetches, 1);

      servePreview = false;
      final liveRestored = client.vacuumUpdates.firstWhere(
        (vacuums) =>
            vacuums.single.mapImage != null &&
            !identical(vacuums.single.mapImage, savedFrame) &&
            !vacuums.single.mapLoading,
      );
      client.refreshMaps();
      final liveFrame = (await liveRestored.timeout(
        const Duration(seconds: 3),
      )).single.mapImage;
      expect(client.cachedMapFrames.values.single.values, contains(liveFrame));
      expect(savedMapFetches, 1);
      serveMapData = true;
      final rendered = client.vacuumUpdates.firstWhere(
        (vacuums) =>
            vacuums.single.dreameMap != null &&
            vacuums.single.mapPositionFresh &&
            !vacuums.single.mapLoading,
      );
      client.refreshMaps();
      final vector = (await rendered.timeout(
        const Duration(seconds: 3),
      )).single;
      final data = vector.dreameMap!;
      expect(data.roomAt(data.position('robot_position')!), '3');
      expect(data.floorId, '32');
      expect(
        client.cachedMapFrames.values.single.values,
        contains(vector.mapImage),
      );
      expect(vectorFetches, 1);

      serveMapData = false;
      final stale = client.vacuumUpdates.firstWhere(
        (vacuums) =>
            !vacuums.single.mapPositionFresh && !vacuums.single.mapLoading,
      );
      client.refreshMaps();
      expect(
        (await stale.timeout(const Duration(seconds: 3))).single.dreameMap,
        same(data),
      );
      expect(maxInFlight, 1, reason: 'map HTTP requests must not pile up');
    },
  );
}
