import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scrubby/core/home_assistant.dart';
import 'package:scrubby/core/notifications.dart';

Map<String, Object?> message(
  String id, {
  required DateTime sentAt,
  String text = 'Mop pad has been cleaned. Please fill the clean water tank.',
  String siid = '4',
  String piid = '41',
  String eiid = '0',
  String value = '2',
  int type = 0,
}) => {
  'id': id,
  'text': text,
  'type': type,
  'sent_at': sentAt.toUtc().toIso8601String(),
  'siid': siid,
  'piid': piid,
  'eiid': eiid,
  'value': value,
};

Map<String, dynamic> inboxData(List<Map<String, Object?>> messages) =>
    jsonDecode(
          jsonEncode({
            'vacuum_entity_id': 'vacuum.floorslut',
            'messages': messages,
          }),
        )
        as Map<String, dynamic>;

DreameInbox inbox(List<Map<String, Object?>> messages) =>
    DreameInbox.fromData(inboxData(messages))!;

DreameNotification event(String type, Map<String, Object?> data) =>
    DreameNotification.fromHomeAssistantEvent({
      'event_type': 'dreame_vacuum_$type',
      'data': {'entity_id': 'vacuum.floorslut', ...data},
    })!;

void main() {
  const storage = FlutterSecureStorage();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  Future<List<DreameNotification>> process(
    List<Map<String, Object?>> messages,
  ) async {
    final shown = <DreameNotification>[];
    await deliverInboxMessages(storage, inbox(messages), (item) async {
      if (await recordBackgroundNotification(storage, item)) shown.add(item);
    });
    return shown;
  }

  test('parses clean water and drainage events', () {
    final water = event('low_water', {
      'low_water': 'Please fill the clean water tank.',
      'code': 2,
    });
    expect(water.category, DreameNotificationCategory.warning);
    expect(water.body, 'Please fill the clean water tank.');
    expect(
      event('drainage_status', {'drainage_status': false}).body,
      contains('failed'),
    );
    expect(
      event('drainage_status', {'drainage_status': true}).body,
      contains('complete'),
    );
  });

  test('unknown inbox messages are shown as warnings', () {
    final parsed = inbox([
      message(
        'a',
        sentAt: DateTime.now(),
        siid: '99',
        piid: '1',
        text: 'Something new',
      ),
    ]).messages.single;
    expect(parsed.category, DreameNotificationCategory.warning);
    expect(parsed.body, 'Something new');
    expect(parsed.source, isNull);
  });

  test('delivers missed messages once, oldest first, without replay', () async {
    final now = DateTime.now();
    final old = message('old', sentAt: now.subtract(const Duration(days: 1)));
    expect(await process([old]), isEmpty);

    final first = message(
      'first',
      sentAt: now.subtract(const Duration(hours: 3)),
    );
    final second = message(
      'second',
      sentAt: now.subtract(const Duration(hours: 2)),
      siid: '2',
      piid: '2',
      value: '1',
      type: 1,
      text: 'Wheels are suspended',
    );
    final shown = await process([second, first, old]);
    expect(shown.map((item) => item.messageId), ['first', 'second']);
    expect(shown.last.category, DreameNotificationCategory.error);
    expect(await process([second, first, old]), isEmpty);
  });

  test('an empty first inbox still sets the starting point', () async {
    expect(await process([]), isEmpty);
    expect(
      await process([message('new', sentAt: DateTime.now())]),
      hasLength(1),
    );
  });

  test('one event covers one message, and a second is still shown', () async {
    await process([]);
    final now = DateTime.now();
    final water = event('low_water', {'low_water': 'Fill it', 'code': 2});
    expect(await recordBackgroundNotification(storage, water), isTrue);
    final covered = message('one', sentAt: now);
    expect(await process([covered]), isEmpty);
    final repeat = message('two', sentAt: now.add(const Duration(minutes: 1)));
    expect((await process([repeat, covered])).single.messageId, 'two');
  });

  test('an event arriving after its message is not shown again', () async {
    await process([]);
    expect(
      await process([message('one', sentAt: DateTime.now())]),
      hasLength(1),
    );
    final water = event('low_water', {'low_water': 'Fill it', 'code': 2});
    expect(await recordBackgroundNotification(storage, water), isFalse);
  });

  for (final notificationOnly in [false, true]) {
    test(
      'client reads the inbox on connect and update, background=$notificationOnly',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final sent = DateTime.utc(2026, 12, 25, 1, 59, 17);
        final usedIds = <int>[];
        late WebSocket socket;
        final ids = <String, int>{};
        server.listen((request) async {
          socket = await WebSocketTransformer.upgrade(request);
          socket.add(jsonEncode({'type': 'auth_required'}));
          socket.listen((raw) {
            final command = jsonDecode(raw as String) as Map<String, dynamic>;
            if (command['type'] == 'auth') {
              socket.add(jsonEncode({'type': 'auth_ok'}));
              return;
            }
            usedIds.add(command['id'] as int);
            if (command['type'] == 'subscribe_events') {
              ids[command['event_type'] as String] = command['id'] as int;
            }
            final result = switch (command['type']) {
              'get_config' => {'location_name': 'Home'},
              'get_states' => [
                {
                  'entity_id': 'vacuum.floorslut',
                  'state': 'docked',
                  'attributes': <String, Object?>{},
                },
                {
                  'entity_id': 'sensor.floorslut_cleaned_area',
                  'state': '60',
                  'attributes': <String, Object?>{},
                },
                {
                  'entity_id': 'scrubby_messages.floorslut',
                  'state': 'one',
                  'attributes': inboxData([message('one', sentAt: sent)]),
                },
              ],
              'trace/list' => <Object?>[],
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
          'http://${server.address.address}:${server.port}',
          'test',
          notificationOnly: notificationOnly,
        );
        addTearDown(() async {
          await client.close();
          await server.close(force: true);
        });
        await client.connect();
        expect(client.inboxes.single.messages.single.messageId, 'one');
        expect(client.inboxes.single.messages.single.sentAt, sent);

        final updated = client.inboxUpdates.first;
        final notified = client.notificationUpdates.first;
        void send(String type, Object? data) => socket.add(
          jsonEncode({
            'id': ids[type],
            'type': 'event',
            'event': {'event_type': type, 'data': data},
          }),
        );
        send('scrubby_messages_updated', inboxData([]));
        // Repeated by the integration on restart, so the inbox replaces it.
        send('dreame_vacuum_low_water', {
          'entity_id': 'vacuum.floorslut',
          'low_water': 'Please fill the clean water tank.',
          'code': 2,
        });
        send('dreame_vacuum_error', {
          'entity_id': 'vacuum.floorslut_2',
          'error': 'Wheels are suspended',
          'code': 1,
        });
        const wait = Duration(seconds: 3);
        expect((await updated.timeout(wait)).messages, isEmpty);
        final notification = await notified.timeout(wait);
        expect(notification.entityId, 'vacuum.floorslut');
        expect(notification.source, 'fault:1');
        // Home Assistant rejects command IDs that do not increase.
        expect(usedIds, [...usedIds.toSet()]..sort());
      },
    );
  }
}
