import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:scrubby/core/home_assistant.dart';

void main() {
  for (final notificationOnly in [false, true]) {
    test(
      'reports schedule service errors and timeouts, background=$notificationOnly',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final sockets = <WebSocket>[];
        var polls = 0;
        final secondPoll = Completer<void>();
        final now = DateTime.now()
            .toUtc()
            .add(const Duration(seconds: 1))
            .toIso8601String();
        Map<String, Object?> summary(
          String id,
          String run, {
          String? error,
          String? execution,
          String? start,
        }) => {
          'item_id': id,
          'run_id': run,
          'state': 'stopped',
          'timestamp': {'start': start ?? now},
          'script_execution': execution ?? 'error',
          'last_step': 'action/2',
          'error': ?error,
        };
        server.listen((request) async {
          final socket = await WebSocketTransformer.upgrade(request);
          sockets.add(socket);
          socket.add(jsonEncode({'type': 'auth_required'}));
          socket.listen((raw) {
            final message = jsonDecode(raw as String) as Map<String, dynamic>;
            void reply(Object? result) => socket.add(
              jsonEncode({
                'id': message['id'],
                'type': 'result',
                'success': true,
                'result': result,
              }),
            );
            switch (message['type']) {
              case 'auth':
                socket.add(jsonEncode({'type': 'auth_ok'}));
              case 'get_config':
                reply({'location_name': 'Home'});
              case 'get_states':
                reply([
                  {
                    'entity_id': 'automation.morning_clean',
                    'state': 'on',
                    'attributes': {
                      'id': 'scrubby_morning',
                      'friendly_name': 'Morning clean',
                    },
                  },
                ]);
              case 'subscribe_events':
                reply(null);
              case 'trace/list':
                polls++;
                if (polls == 1) {
                  socket.add(
                    jsonEncode({
                      'id': message['id'],
                      'type': 'result',
                      'success': false,
                      'error': {
                        'code': 'unauthorized',
                        'message': 'Unauthorized',
                      },
                    }),
                  );
                  return;
                }
                reply([
                  summary(
                    'scrubby_morning',
                    'missing-mop',
                    error: 'Mop is not attached',
                  ),
                  summary('scrubby_morning', 'timeout', execution: 'aborted'),
                  summary('scrubby_morning', 'success', execution: 'finished'),
                  summary(
                    'scrubby_morning',
                    'manual-stop',
                    execution: 'aborted',
                  ),
                  summary('unrelated', 'other', error: 'Ignore this'),
                  summary(
                    'scrubby_morning',
                    'old',
                    error: 'Old failure',
                    start: '2020-01-01T00:00:00Z',
                  ),
                  {
                    ...summary(
                      'scrubby_morning',
                      'running',
                      error: 'Not final',
                    ),
                    'state': 'running',
                  },
                ]);
                if (polls == 3) secondPoll.complete();
              case 'trace/get':
                reply({
                  'trace': {
                    'action/2': [
                      {
                        'result': {
                          'wait': {'completed': message['run_id'] != 'timeout'},
                        },
                      },
                    ],
                  },
                });
            }
          });
        });
        final client = HomeAssistantClient(
          'http://${server.address.address}:${server.port}',
          'test',
          notificationOnly: notificationOnly,
          scheduleCheckInterval: const Duration(milliseconds: 40),
        );
        addTearDown(() async {
          await client.close();
          for (final socket in sockets) {
            await socket.close();
          }
          await server.close(force: true);
        });
        final notifications = <DreameNotification>[];
        final received = Completer<void>();
        final subscription = client.notificationUpdates.listen((event) {
          notifications.add(event);
          if (notifications.length == 2) received.complete();
        });
        addTearDown(subscription.cancel);
        await client.connect();
        await received.future.timeout(const Duration(seconds: 3));
        await secondPoll.future.timeout(const Duration(seconds: 3));
        // Allow the response to be processed before checking duplicate suppression.
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(
          client.connectionStatus,
          HomeAssistantConnectionStatus.connected,
        );
        expect(notifications, hasLength(2));
        expect(notifications.first.category, DreameNotificationCategory.error);
        expect(notifications.first.title, 'Scheduled cleaning failed');
        expect(notifications.first.body, 'Morning clean: Mop is not attached');
        expect(notifications.first.entityId, 'automation.morning_clean');
        expect(notifications.last.body, contains('Timed out'));
      },
    );
  }
}
