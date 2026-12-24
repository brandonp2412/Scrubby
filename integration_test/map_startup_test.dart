import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:scrubby/core/app_state.dart';
import 'package:scrubby/core/notifications.dart';
import 'package:scrubby/core/home_assistant.dart';
import 'package:scrubby/screens/dashboard_shell.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('cold start displays the previous map during a slow download', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final sockets = <WebSocket>[];
    var release = Completer<void>();
    var slow = false;
    var failMap = false;
    var blockSocket = false;
    final allowSocket = Completer<void>();
    var requests = 0;
    var floor = 1;
    var secondDisposed = false;
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAPAAAACgEAIAAADtKapxAAADeklEQVR42u3csU7qYBiA4faEC2D3RlxIXIxxdWI3JkwOUobKIAzSBR2cTIw7k6sxLiQuXATrvzh5B3XwDC4YagELfZ7JSFuSj79vmkIahxDCfB4BUDH/jABAoAEQaACBBkCgAeqlscxGp53h6LxrWPyVx/ury7ubMkewhtnGte0KGqCiBBpAoAEoomEErFucxWdx9vM2eZo/5KlZsV3r+Wvd/rzCy6ztFQR6nA3648zHRhlJNIiSP3t3a5hfyqJ+lK1vbbvFAVBRAg0g0AAINIBAAyDQAAINgEADINAAAg2AQAMINAACDYBAAwg0AMV5YD9bYNJ+OX66LXWIZtQyRwQaVu61OWtNgzkg0FA5hx/7bwd7Eo9AQ+W0J0fPJxelAt2ZjaZdk2S7+JIQQKABEGgAgQZAoAEEGgCBBkCgAQQaAIEGEGgABBoAgQYQaAAEGkCgARBoAIEGQKABEGgAgQZAoAEEGgCBBkCgAQQaAIEGEGgABBpAoAEQaAAEGkCgARBoAIEGQKABEGgAgQZAoAEEGgCBBqi9RvlDJOngOkmNku3Vi4bvvYWv5mn+kP9f4XEWn8XZz9tAhQIN2275vAoxm+QWB4BAAyDQADsgDiGE+bzOI5i0X46fbl+bs9Y0HH7svx3stSdHzycXFgfgChoAgQYQaAAEGkCgARBoAJb6md1pZzg67xrWbni8v7q8uym6lzUAmz8fXUEDVJRAAwg0AEV43OhWWvRU4i8eiQmrOpsWnVPL7FX+fFxBoMfZoD/OfMzVkUSDKNnoO1oD7Lgs6kfZ5s9HtzgAKkqgAQQaAIEGEGgABBpAoAEQaAAEGkCgARBoAIEGQKABEGgAgQZAoAEEGgCBBhBoAAQaAIEGEGgABBpAoAEQaAAEGkCgAfithhHUzaT9cvx0W3i3ZtQyOxBo1uq1OWtNgzmAQFM5hx/7bwd7sg4CTeW0J0fPJxeFA92ZjaZd04NN8iUhgEADINAAAg2AQAMINAACDYBAAwg0AAININAACDQAAg0g0AAINIBAAyDQAAINgEADINAAAg2AQAMINAACDYBAAwg0AAININAACDRAjTXKHyJJB9dJapR11ouG770C2+dp/pCncRafxdmiV7/+/r7N9/+DQEOB4K5jL1GmztziABBoAAQaYAfEIYQwnxsEgCtoAAQaQKABEGiAuvgEJoTWvwdNdZkAAAAASUVORK5CYII=',
    );
    server.listen((request) async {
      if (request.uri.path == '/api/websocket') {
        if (blockSocket) await allowSocket.future;
        final socket = await WebSocketTransformer.upgrade(request);
        sockets.add(socket);
        socket.add(jsonEncode({'type': 'auth_required'}));
        socket.listen((raw) {
          final command = jsonDecode(raw as String) as Map<String, dynamic>;
          if (command['type'] == 'auth') {
            socket.add(jsonEncode({'type': 'auth_ok'}));
            return;
          }
          final result = switch (command['type']) {
            'get_config' => {'location_name': 'Mock home'},
            'get_states' => [
              {
                'entity_id': 'vacuum.test',
                'state': 'docked',
                'attributes': {'friendly_name': 'Test vacuum'},
              },
              {
                'entity_id': 'camera.test_map',
                'state': 'idle',
                'attributes': {
                  'friendly_name': 'Test vacuum map',
                  'map_id': floor,
                },
              },
            ],
            _ => <dynamic>[],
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
      } else if (request.uri.path.contains('camera_proxy')) {
        requests++;
        if (slow) await release.future;
        if (failMap) {
          request.response.statusCode = 503;
          await request.response.close();
          return;
        }
        request.response.headers.contentType = ContentType('image', 'png');
        // A distinct valid frame (PNG decoders allow trailing bytes) proves
        // the fresh response replaces the cached bytes after the wait.
        if (floor == 2) {
          request.response.add([...png, 0, 2]);
        } else if (slow) {
          request.response.add([...png, 0]);
        } else {
          request.response.add(png);
        }
        await request.response.close();
      } else {
        request.response.write('[]');
        await request.response.close();
      }
    });
    addTearDown(() async {
      if (!release.isCompleted) release.complete();
      if (!allowSocket.isCompleted) allowSocket.complete();
      for (final socket in sockets) {
        await socket.close();
      }
      await server.close(force: true);
    });
    final url = 'http://127.0.0.1:${server.port}';
    final first = AppState(notificationPresenter: _SilentNotifications());
    await tester.runAsync(() async {
      await first.login(url, 'mock-token');
      for (var i = 0; i < 100 && first.vacuum.mapImage == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(first.vacuum.mapImage, isNotNull);
      // Let persistence finish before creating a fresh state and client.
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    first.dispose();
    slow = true;
    blockSocket = true;
    final second = AppState(notificationPresenter: _SilentNotifications());
    addTearDown(() {
      if (!secondDisposed) second.dispose();
    });
    await tester.runAsync(second.initialize);
    expect(second.isInitialized, isTrue);
    expect(second.isOffline, isTrue);
    expect(second.vacuum.mapImage, png);
    // Socket handshake is deliberately blocked: the dashboard must not wait.

    final screenshotKey = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: RepaintBoundary(
          key: screenshotKey,
          child: ListenableBuilder(
            listenable: second,
            builder: (context, _) => DashboardShell(state: second),
          ),
        ),
      ),
    );
    Future<void> capture(String name) async {
      if (!Platform.isLinux) return;
      await tester.runAsync(() async {
        final boundary =
            screenshotKey.currentContext!.findRenderObject()
                as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1);
        try {
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          final output = File('artifacts/map-startup/$name.png');
          await output.parent.create(recursive: true);
          await output.writeAsBytes(png!.buffer.asUint8List());
        } finally {
          image.dispose();
        }
      });
    }

    await tester.pump();
    expect(find.text('Loading map…'), findsNothing);
    expect(find.byType(Image), findsWidgets);
    await tester.pump(const Duration(milliseconds: 500));
    await capture('cache-offline-startup');
    debugPrint('MAP_STARTUP offline cached frame visible before socket');
    allowSocket.complete();
    blockSocket = false;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 3)),
    );
    await tester.pump();
    debugPrint(
      'MAP_STARTUP delayedRequests=$requests placeholder=${second.vacuum.mapImage == null}',
    );
    expect(
      second.vacuum.mapImage,
      isNotNull,
      reason:
          'A previously loaded map must survive a new client while HA is slow',
    );
    expect(find.text('Loading map…'), findsNothing);
    expect(find.bySemanticsLabel('Updating map'), findsNothing);
    expect(requests, greaterThanOrEqualTo(2));
    await capture('cache-slow-refresh');
    // Leave and return to the map while its network request is still blocked.
    await tester.tap(find.byKey(const ValueKey('dashboard-tab-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('dashboard-tab-0')));
    await tester.pumpAndSettle();
    expect(find.text('Loading map…'), findsNothing);
    expect(second.vacuum.mapImage, png);
    release.complete();
    await tester.runAsync(() async {
      for (var i = 0; i < 100 && second.vacuum.mapLoading; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pump();
    expect(second.vacuum.mapLoading, isFalse);
    expect(second.vacuum.mapImage!.length, png.length + 1);
    expect(find.bySemanticsLabel('Updating map'), findsNothing);
    await capture('cache-refreshed');
    debugPrint('MAP_STARTUP refreshed=true placeholder=false');
    // A failed refresh cannot erase the last valid frame.
    failMap = true;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 4)),
    );
    await tester.pump();
    expect(second.vacuum.mapImage!.length, png.length + 1);
    expect(find.text('Loading map…'), findsNothing);
    failMap = false;
    // The same robot/camera can switch floors. Save a different frame and
    // verify both identities survive construction of a fresh client.
    floor = 2;
    sockets.last.add(
      jsonEncode({
        'type': 'event',
        'event': {
          'event_type': 'state_changed',
          'data': {
            'entity_id': 'camera.test_map',
            'new_state': {
              'entity_id': 'camera.test_map',
              'state': 'idle',
              'attributes': {
                'friendly_name': 'Test vacuum map',
                'map_id': floor,
              },
            },
          },
        },
      }),
    );
    await tester.runAsync(() async {
      for (
        var i = 0;
        i < 100 && second.vacuum.mapImage?.length != png.length + 2;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(second.vacuum.mapImage!.length, png.length + 2);
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpWidget(const SizedBox.shrink());
    second.dispose();
    secondDisposed = true;
    floor = 1;
    release = Completer<void>();
    final restored = AppState(notificationPresenter: _SilentNotifications());
    await tester.runAsync(restored.initialize);
    expect(restored.vacuum.mapImage!.length, png.length + 2);
    await tester.runAsync(() async {
      for (
        var i = 0;
        i < 100 && restored.vacuum.mapImage?.length != png.length + 1;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(restored.vacuum.mapImage!.length, png.length + 1);
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    restored.dispose();
    release.complete();
    debugPrint('MAP_STARTUP distinct floor frames persisted=true');
    // The same vacuum ID on a different server must not inherit this map.
    release = Completer<void>();
    final other = AppState(notificationPresenter: _SilentNotifications());
    addTearDown(other.dispose);
    await tester.runAsync(
      () => other.login('http://localhost:${server.port}', 'mock-token'),
    );
    expect(other.vacuum.mapImage, isNull);
    release.complete();
    await tester.runAsync(() async {
      for (var i = 0; i < 100 && other.vacuum.mapImage == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    expect(other.vacuum.mapImage, isNotNull);
    await tester.runAsync(other.logout);
    expect(
      await const FlutterSecureStorage().read(key: 'vacuum_map_cache'),
      isNull,
    );
    debugPrint('MAP_STARTUP isolated=true logoutCleared=true');
  });
}

class _SilentNotifications implements VacuumNotificationPresenter {
  @override
  Future<void> initialize() async {}
  @override
  Future<bool> requestPermissions() async => true;
  @override
  Future<void> show(
    DreameNotification notification, {
    String? vacuumName,
  }) async {}
}
