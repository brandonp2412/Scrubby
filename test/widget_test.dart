import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:scrubby/main.dart';
import 'package:scrubby/core/app_state.dart';
import 'package:scrubby/core/home_assistant.dart';
import 'package:scrubby/core/map_edit.dart';
import 'package:scrubby/core/notifications.dart';
import 'package:scrubby/screens/dashboard_shell.dart';
import 'package:scrubby/screens/home_page.dart';
import 'package:scrubby/screens/rooms_page.dart';
import 'package:scrubby/screens/schedules_page.dart';
import 'package:scrubby/screens/settings_page.dart';
import 'package:scrubby/widgets/shared.dart';

class _MapEditorFixture extends AppState {
  int opens = 0;
  Completer<DreameMapData>? pendingEdit;
  MapEdit? lastEdit;
  @override
  Future<DreameMapData> editDreameMap(
    String entityId,
    DreameMapData before,
    MapEdit edit,
  ) {
    lastEdit = edit;
    return (pendingEdit = Completer<DreameMapData>()).future;
  }

  @override
  Future<DreameMapData> prepareDreameMapEdit(
    String entityId,
    String? floorId,
  ) async {
    opens++;
    return vacuum.dreameMap!;
  }
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets('map shows loading until the first frame arrives', (
    tester,
  ) async {
    final state = AppState()..startDemo();
    addTearDown(state.dispose);
    final vacuum = state.vacuum;
    state.vacuums[state.selectedVacuum] = VacuumEntity(
      entityId: vacuum.entityId,
      name: vacuum.name,
      state: vacuum.state,
      battery: vacuum.battery,
      mapLoading: true,
    );
    await tester.binding.setSurfaceSize(const Size(1200, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomePage(state: state, onOpenSettings: () {}),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Loading map…'), findsOneWidget);
    expect(find.text('Map currently unavailable'), findsNothing);
    state.vacuums[state.selectedVacuum] = vacuum;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomePage(key: UniqueKey(), state: state, onOpenSettings: () {}),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Loading map…'), findsNothing);
  });

  testWidgets('draws cached Dreame geometry and labels the tapped room', (
    tester,
  ) async {
    final state = AppState()..startDemo();
    addTearDown(state.dispose);
    final vacuum = state.vacuum;
    state.vacuums[state.selectedVacuum] = VacuumEntity(
      entityId: vacuum.entityId,
      name: vacuum.name,
      state: vacuum.state,
      battery: vacuum.battery,
      mapImage: Uint8List.fromList(
        utf8.encode(
          jsonEncode({
            'size': [100, 200, 100, 200, 4, 4, 50, 90],
            'data': {
              '3': [0, 0, 4, 0, 1, 4, 0, 2, 4, 0, 3, 4],
            },
            'segments': [
              [3, 200, 300],
            ],
            'robot_position': [200, 300, 90],
          }),
        ),
      ),
    );
    await tester.binding.setSurfaceSize(const Size(1200, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomePage(state: state, onOpenSettings: () {}),
        ),
      ),
    );
    expect(find.text('Live position unavailable'), findsOneWidget);
    final preview = find.byKey(const ValueKey('home-map-preview'));
    expect(find.text('Bedroom'), findsOneWidget);
    await tester.ensureVisible(preview);
    await tester.tapAt(tester.getTopLeft(preview) + const Offset(15, 15));
    await tester.pumpAndSettle();
    final map = find.descendant(
      of: find.byType(InteractiveViewer),
      matching: find.byWidgetPredicate(
        (widget) => widget is CustomPaint && widget.isComplex,
      ),
    );
    expect(map, findsOneWidget);
    await tester.tapAt(tester.getCenter(map));
    await tester.pumpAndSettle();
    expect(find.text('Rename room'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'Bedroom',
    );
  });

  testWidgets(
    'map opens editor, labels immediately rename, save is optimistic',
    (tester) async {
      final state = _MapEditorFixture()..startDemo();
      addTearDown(state.dispose);
      final vacuum = state.vacuum;
      state.vacuums[state.selectedVacuum] = VacuumEntity(
        entityId: vacuum.entityId,
        name: vacuum.name,
        state: 'docked',
        battery: 80,
        mapImage: Uint8List.fromList(
          utf8.encode(
            jsonEncode({
              'saved_map_id': 32,
              'size': [0, 0, 0, 0, 12, 12, 50, 0],
              'data': {
                '3': [
                  for (var y = 0; y < 12; y++) ...[0, y, 12],
                ],
              },
              'segments': [
                [3, 300, 300],
              ],
              'detected_carpets': [
                [300, 0, 600, 0, 600, 600, 300, 600],
              ],
            }),
          ),
        ),
      );
      await tester.binding.setSurfaceSize(const Size(1200, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HomePage(state: state, onOpenSettings: () {}),
          ),
        ),
      );
      final preview = find.byKey(const ValueKey('home-map-preview'));
      await tester.ensureVisible(preview);
      expect(find.byIcon(Icons.fullscreen), findsNothing);
      await tester.tap(find.text('Bedroom', findRichText: true));
      await tester.pumpAndSettle();
      expect(find.text('Rename room'), findsOneWidget);
      expect(state.opens, 0);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tester.tapAt(tester.getTopLeft(preview) + const Offset(15, 15));
      await tester.pumpAndSettle();
      expect(find.text('Split by carpet'), findsOneWidget);
      expect(find.text('Edit map'), findsOneWidget);
      expect(state.opens, 0);
      await tester.tap(find.text('Bedroom', findRichText: true));
      await tester.pumpAndSettle();
      expect(find.text('Rename room'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Lounge');
      await tester.tap(find.text('Save name'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Lounge', findRichText: true), findsOneWidget);
      expect(state.lastEdit?.name, 'Lounge');
      expect(find.text('Syncing with Dreame…'), findsOneWidget);
      state.pendingEdit!.completeError(const FormatException('Test failure'));
      await tester.pumpAndSettle();
      expect(find.text('Bedroom', findRichText: true), findsOneWidget);
      expect(find.text('Test failure'), findsOneWidget);
      await tester.tap(find.text('Split by carpet'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Split room'));
      await tester.pumpAndSettle();
      expect(state.lastEdit?.kind, MapEditKind.split);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Syncing with Dreame…'), findsOneWidget);
      final updated = DreameMapData.fromBytes(
        Uint8List.fromList(
          utf8.encode(
            jsonEncode({
              'saved_map_id': 32,
              'size': [0, 0, 0, 0, 12, 12, 50, 0],
              'data': {
                '3': [
                  for (var y = 0; y < 12; y++) ...[0, y, 5],
                ],
                '7': [
                  for (var y = 0; y < 12; y++) ...[5, y, 7],
                ],
              },
              'segments': [
                [3, 125, 300],
                [7, 425, 300],
              ],
            }),
          ),
        ),
      )!;
      state.pendingEdit!.complete(updated);
      await tester.pumpAndSettle();
      expect(find.text('Room 7', findRichText: true), findsOneWidget);
      expect(find.text('Edit map'), findsOneWidget);
    },
  );

  testWidgets('shows Home Assistant connection screen', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const ScrubbyApp());
    await tester.pumpAndSettle();
    expect(find.text('Connect your home'), findsOneWidget);
    expect(find.text('Explore with demo home'), findsOneWidget);
  });

  testWidgets('Home Assistant URL input never auto-capitalizes', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const ScrubbyApp());
    await tester.pumpAndSettle();

    final urlField = tester
        .widgetList<TextField>(find.byType(TextField))
        .firstWhere((field) => field.keyboardType == TextInputType.url);

    expect(urlField.textCapitalization, TextCapitalization.none);
    expect(urlField.autocorrect, isFalse);
    expect(urlField.enableSuggestions, isFalse);
  });

  test('strong and turbo suction options use different icons', () {
    expect(optionIcon('Strong'), Icons.air_rounded);
    expect(optionIcon('Turbo'), Icons.bolt_rounded);
    expect(optionIcon('Strong'), isNot(optionIcon('Turbo')));
  });

  testWidgets('demo home opens the vacuum dashboard', (
    WidgetTester tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const ScrubbyApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Explore with demo home'));
    await tester.pumpAndSettle();

    expect(find.text('Orbit'), findsWidgets);
    expect(find.text('START'), findsOneWidget);
    expect(find.text('Today at a glance'), findsOneWidget);
  });

  testWidgets('tapping a schedule opens it for editing', (
    WidgetTester tester,
  ) async {
    final state = AppState()..startDemo();
    await state.addSchedule(
      const CleaningSchedule(
        id: 'scrubby_morning',
        entityId: '',
        title: 'Morning clean',
        weekdays: [DateTime.monday, DateTime.wednesday],
        time: '09:30',
        vacuumEntityId: 'vacuum.orbit',
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SchedulesPage(state: state)),
      ),
    );

    await tester.tap(find.text('Morning clean'));
    await tester.pumpAndSettle();

    expect(find.text('Edit schedule'), findsOneWidget);
    expect(find.text('Save changes'), findsOneWidget);
    final nameField = find.bySemanticsLabel('Name');
    expect(nameField, findsOneWidget);
    await tester.enterText(nameField, 'Evening clean');
    final saveButton = find.text('Save changes');
    await tester.ensureVisible(saveButton);
    await tester.tap(saveButton);
    await tester.pumpAndSettle();

    expect(state.schedules, hasLength(1));
    expect(state.schedules.single.id, 'scrubby_morning');
    expect(state.schedules.single.title, 'Evening clean');
    expect(state.schedules.single.time, '09:30');
  });

  test('reorders schedules in their displayed order', () {
    final state = AppState()..startDemo();
    state.schedules.addAll([
      const CleaningSchedule(
        id: 'scrubby_first',
        entityId: '',
        title: 'First',
        weekdays: [DateTime.monday],
        time: '09:00',
        vacuumEntityId: 'vacuum.orbit',
      ),
      const CleaningSchedule(
        id: 'scrubby_second',
        entityId: '',
        title: 'Second',
        weekdays: [DateTime.tuesday],
        time: '10:00',
        vacuumEntityId: 'vacuum.orbit',
      ),
      const CleaningSchedule(
        id: 'scrubby_third',
        entityId: '',
        title: 'Third',
        weekdays: [DateTime.wednesday],
        time: '11:00',
        vacuumEntityId: 'vacuum.orbit',
      ),
    ]);

    state.reorderSchedules(0, 2);

    expect(state.schedules.map((schedule) => schedule.id), [
      'scrubby_second',
      'scrubby_third',
      'scrubby_first',
    ]);
  });

  test('reads battery values without inventing zero for missing data', () {
    VacuumEntity entityWith(Map<String, Object?> attributes) =>
        VacuumEntity.fromJson({
          'entity_id': 'vacuum.test',
          'state': 'docked',
          'attributes': attributes,
        });

    expect(entityWith({'battery_percentage': '72%'}).battery, 72);
    expect(entityWith({'battery': 54.6}).battery, 55);
    expect(entityWith({}).battery, isNull);
  });

  test(
    'does not match unrelated battery or map entities through missing names',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var mapFetches = 0;
      final mapClient = MockClient((request) async {
        mapFetches++;
        return http.Response.bytes([1], HttpStatus.ok);
      });
      server.listen((request) async {
        final socket = await WebSocketTransformer.upgrade(request);
        socket.add(jsonEncode({'type': 'auth_required'}));
        socket.listen((rawMessage) {
          final message =
              jsonDecode(rawMessage as String) as Map<String, dynamic>;
          switch (message['type']) {
            case 'auth':
              socket.add(jsonEncode({'type': 'auth_ok'}));
            case 'get_config':
              socket.add(
                jsonEncode({
                  'id': message['id'],
                  'type': 'result',
                  'success': true,
                  'result': {'location_name': 'Test Home'},
                }),
              );
            case 'get_states':
              socket.add(
                jsonEncode({
                  'id': message['id'],
                  'type': 'result',
                  'success': true,
                  'result': [
                    {
                      'entity_id': 'vacuum.unnamed',
                      'state': 'docked',
                      'attributes': <String, Object?>{},
                    },
                    {
                      'entity_id': 'sensor.kitchen_battery',
                      'state': '81',
                      'attributes': {'device_class': 'battery'},
                    },
                    {
                      'entity_id': 'sensor.hall_battery',
                      'state': '42',
                      'attributes': {'device_class': 'battery'},
                    },
                    {
                      'entity_id': 'camera.kitchen_map',
                      'state': 'streaming',
                      'attributes': <String, Object?>{},
                    },
                    {
                      'entity_id': 'camera.hall_map',
                      'state': 'streaming',
                      'attributes': <String, Object?>{},
                    },
                  ],
                }),
              );
            case 'subscribe_events':
              socket.add(
                jsonEncode({
                  'id': message['id'],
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
      );
      addTearDown(client.close);
      await client.connect();

      final vacuum = (await client.fetchVacuums()).single;

      expect(vacuum.battery, isNull);
      expect(vacuum.mapImage, isNull);
      expect(mapFetches, 0);
    },
  );

  test(
    'finishing a fan-speed command updates the vacuum it started on',
    () async {
      final client = _DelayedVacuumClient();
      addTearDown(client.close);
      final state = AppState()
        ..setClientForTesting(client)
        ..vacuums = [
          const VacuumEntity(
            entityId: 'vacuum.first',
            name: 'First',
            state: 'docked',
            battery: 80,
            fanSpeed: 'Balanced',
          ),
          VacuumEntity(
            entityId: 'vacuum.second',
            name: 'Second',
            state: 'docked',
            battery: 70,
            fanSpeed: 'Quiet',
          ),
        ];

      final command = state.setFanSpeed('Turbo');
      await client.serviceStarted.future;
      state.selectedVacuum = 1;
      client.releaseService.complete();
      await command;

      expect(client.serviceEntityId, 'vacuum.first');
      expect(state.vacuums[0].fanSpeed, 'Turbo');
      expect(state.vacuums[1].fanSpeed, 'Quiet');
    },
  );

  test('finishing a room clean updates the vacuum it started on', () async {
    final client = _DelayedVacuumClient();
    addTearDown(client.close);
    final state = AppState()
      ..setClientForTesting(client)
      ..vacuums = [
        const VacuumEntity(
          entityId: 'vacuum.first',
          name: 'First',
          state: 'docked',
          battery: 80,
        ),
        const VacuumEntity(
          entityId: 'vacuum.second',
          name: 'Second',
          state: 'docked',
          battery: 70,
        ),
      ];

    final command = state.cleanRooms(const ['1']);
    await client.roomsStarted.future;
    state.selectedVacuum = 1;
    client.releaseRooms.complete();
    await command;

    expect(client.roomsEntityId, 'vacuum.first');
    expect(state.vacuums[0].state, 'cleaning');
    expect(state.vacuums[1].state, 'docked');
  });

  test(
    'an older settings refresh cannot clear a newer loading state',
    () async {
      final client = _DelayedVacuumClient();
      addTearDown(client.close);
      final state = AppState()
        ..setClientForTesting(client)
        ..vacuums = [
          const VacuumEntity(
            entityId: 'vacuum.first',
            name: 'First',
            state: 'docked',
            battery: 80,
          ),
          const VacuumEntity(
            entityId: 'vacuum.second',
            name: 'Second',
            state: 'docked',
            battery: 70,
          ),
        ];

      final first = state.refreshVacuumSettingsFor('vacuum.first');
      final second = state.refreshVacuumSettingsFor('vacuum.second');
      client.settingFetches['vacuum.first']!.completeError(Exception('stale'));
      await first;

      expect(state.settingsLoading, isTrue);
      expect(state.settingsError, isNull);

      client.settingFetches['vacuum.second']!.complete(const []);
      await second;

      expect(state.settingsLoading, isFalse);
      expect(state.settingsError, isNull);
    },
  );

  test('finishing a setting write updates the vacuum it started on', () async {
    const setting = VacuumSetting(
      entityId: 'select.first_cleaning_route',
      name: 'Cleaning route',
      kind: VacuumSettingKind.select,
      value: 'Standard',
      options: ['Standard', 'Deep'],
    );
    final client = _DelayedVacuumClient();
    addTearDown(client.close);
    final state = AppState()
      ..setClientForTesting(client)
      ..vacuums = [
        const VacuumEntity(
          entityId: 'vacuum.first',
          name: 'First',
          state: 'docked',
          battery: 80,
        ),
        const VacuumEntity(
          entityId: 'vacuum.second',
          name: 'Second',
          state: 'docked',
          battery: 70,
        ),
      ];

    final load = state.refreshVacuumSettingsFor('vacuum.first');
    client.settingFetches['vacuum.first']!.complete([setting]);
    await load;

    final write = state.setVacuumSetting(setting, 'Deep');
    await client.settingWriteStarted.future;
    state.selectedVacuum = 1;
    client.releaseSettingWrite.complete();
    await write;
    state.selectedVacuum = 0;

    expect(state.vacuumSettings.single.value, 'Deep');
  });

  test(
    'a failed schedule toggle reverts the schedule that was toggled',
    () async {
      final client = _DelayedVacuumClient();
      addTearDown(client.close);
      final state = AppState()..setClientForTesting(client);
      state.schedules.addAll(const [
        CleaningSchedule(
          id: 'scrubby_first',
          entityId: 'automation.scrubby_first',
          title: 'First',
          weekdays: [DateTime.monday],
          time: '09:00',
          vacuumEntityId: 'vacuum.first',
        ),
        CleaningSchedule(
          id: 'scrubby_second',
          entityId: 'automation.scrubby_second',
          title: 'Second',
          weekdays: [DateTime.tuesday],
          time: '10:00',
          vacuumEntityId: 'vacuum.first',
        ),
      ]);

      final toggle = state.toggleSchedule(0, false);
      await client.scheduleToggleStarted.future;
      final moved = state.schedules.removeAt(0);
      state.schedules.add(moved);
      client.releaseScheduleToggle.complete();
      await toggle;

      expect(state.schedules.map((schedule) => schedule.id), [
        'scrubby_second',
        'scrubby_first',
      ]);
      expect(state.schedules.last.enabled, isTrue);
    },
  );

  test('can end a paused cleaning run', () async {
    final state = AppState()..startDemo();

    await state.toggleCleaning();
    expect(state.vacuum.state, 'cleaning');
    await state.toggleCleaning();
    expect(state.vacuum.state, 'paused');

    await state.stopCleaning();
    expect(state.vacuum.state, 'idle');
  });

  test('shows only the device portion of a repeated friendly name', () {
    VacuumEntity entityWith(String friendlyName) => VacuumEntity.fromJson({
      'entity_id': 'vacuum.test',
      'state': 'docked',
      'attributes': {'friendly_name': friendlyName},
    });

    expect(entityWith('FloorSlut FloorSlut').name, 'FloorSlut');
    expect(
      entityWith('Living Room Vacuum Living Room Vacuum').name,
      'Living Room Vacuum',
    );
    expect(entityWith('Living Room Vacuum').name, 'Living Room Vacuum');
  });

  test('parses every Dreame Home Assistant notification event family', () {
    DreameNotification parse(String type, Map<String, Object?> data) =>
        DreameNotification.fromHomeAssistantEvent({
          'event_type': 'dreame_vacuum_$type',
          'data': {'entity_id': 'vacuum.dreame', ...data},
        })!;

    expect(
      parse('task_status', {
        'completed': true,
        'cleaned_area': 42,
        'cleaning_time': 55,
      }).category,
      DreameNotificationCategory.cleanup,
    );
    expect(
      parse('consumable', {'consumable': 'main_brush'}).body,
      contains('main brush'),
    );
    expect(
      parse('information', {'information': 'dust_collection'}).body,
      'Auto-empty was not performed during the do-not-disturb period.',
    );
    expect(
      parse('warning', {'warning': 'Clean water tank', 'code': 12}).code,
      12,
    );
    expect(
      parse('error', {'error': 'Wheel blocked', 'code': 3}).category,
      DreameNotificationCategory.error,
    );
  });

  test('ignores Dreame temporary-map clear events', () {
    DreameNotification? parse(String type, String value) =>
        DreameNotification.fromHomeAssistantEvent({
          'event_type': 'dreame_vacuum_$type',
          'data': {'entity_id': 'vacuum.dreame', type: value},
        });

    for (final value in const [
      'replacetemporarymap',
      'replaceTemporaryMap',
      'replace_temporary_map',
    ]) {
      expect(parse('warning', value), isNull);
    }
    expect(parse('information', 'replaceTemporaryMap'), isNull);
  });

  test('maps real Dreame new-map warnings to clear actions', () {
    DreameNotification parse(String value) =>
        DreameNotification.fromHomeAssistantEvent({
          'event_type': 'dreame_vacuum_warning',
          'data': {'entity_id': 'vacuum.dreame', 'warning': value},
        })!;

    final newMap = parse(
      '### A new map has been generated\n'
      'You need to save or discard map before using it.',
    );
    expect(newMap.title, 'New map created');
    expect(
      newMap.body,
      'The robot created a new map. Save it or discard it before cleaning.',
    );

    final full = parse(
      '### A new map has been generated\n'
      'Multi-floor maps that can be saved have reached the upper limit. '
      'You need to replace or discard map before using it.',
    );
    expect(full.title, 'Map storage full');
    expect(
      full.body,
      contains('Replace an existing map or discard the new one.'),
    );
  });

  test(
    'migrates obsolete temporary-map clear notifications from history',
    () async {
      FlutterSecureStorage.setMockInitialValues({
        'notification_history': jsonEncode([
          {
            'category': 'warning',
            'entity_id': 'vacuum.dreame',
            'title': 'Robot warning',
            'body': 'Replacetemporarymap',
            'created_at': '2026-09-13T13:25:08.000',
          },
          {
            'category': 'information',
            'entity_id': 'vacuum.dreame',
            'title': 'Map needs attention',
            'body':
                'A new temporary map is ready. Save it, discard it, or replace an existing saved map.',
            'created_at': '2026-09-13T13:25:09.000',
          },
          {
            'category': 'warning',
            'entity_id': 'vacuum.dreame',
            'title': 'Robot warning',
            'body': 'Clean water tank',
            'created_at': '2026-09-13T13:25:10.000',
          },
        ]),
      });

      final state = AppState();
      await state.initialize();

      expect(state.notificationHistory, hasLength(1));
      expect(state.notificationHistory.single.body, 'Clean water tank');

      const storage = FlutterSecureStorage();
      final migrated =
          jsonDecode((await storage.read(key: 'notification_history'))!)
              as List<dynamic>;
      expect(migrated, hasLength(1));
      expect(
        (migrated.single as Map<String, dynamic>)['body'],
        'Clean water tank',
      );
    },
  );

  test('suppresses repeated consumable reminders for 24 hours', () {
    const notification = DreameNotification(
      category: DreameNotificationCategory.consumable,
      entityId: 'vacuum.dreame',
      title: 'Maintenance needed',
      body: 'Clean the sensors and reset their counter.',
    );
    final now = DateTime(2026, 9, 1, 20);

    expect(
      isDuplicateVacuumNotification(
        notification,
        entityId: notification.entityId,
        category: notification.category,
        title: notification.title,
        body: notification.body,
        createdAt: now.subtract(const Duration(hours: 23)),
        now: now,
      ),
      isTrue,
    );
    expect(
      isDuplicateVacuumNotification(
        notification,
        entityId: notification.entityId,
        category: notification.category,
        title: notification.title,
        body: notification.body,
        createdAt: now.subtract(const Duration(hours: 25)),
        now: now,
      ),
      isFalse,
    );
  });

  test('keeps the short duplicate window for urgent notifications', () {
    const notification = DreameNotification(
      category: DreameNotificationCategory.warning,
      entityId: 'vacuum.dreame',
      title: 'Robot warning',
      body: 'Wheel blocked',
    );
    final now = DateTime(2026, 9, 1, 20);

    expect(
      isDuplicateVacuumNotification(
        notification,
        entityId: notification.entityId,
        category: notification.category,
        title: notification.title,
        body: notification.body,
        createdAt: now.subtract(const Duration(minutes: 1)),
        now: now,
      ),
      isTrue,
    );
    expect(
      isDuplicateVacuumNotification(
        notification,
        entityId: notification.entityId,
        category: notification.category,
        title: notification.title,
        body: notification.body,
        createdAt: now.subtract(const Duration(minutes: 3)),
        now: now,
      ),
      isFalse,
    );
  });

  test('loads only Scrubby-owned Home Assistant schedules', () async {
    final client = HomeAssistantClient(
      'http://homeassistant.local:8123',
      'test-token',
      httpClient: MockClient((request) async {
        expect(
          request.headers[HttpHeaders.authorizationHeader],
          'Bearer test-token',
        );
        if (request.url.path == '/api/states') {
          return http.Response(
            jsonEncode([
              {
                'entity_id': 'automation.scrubby_morning_clean',
                'state': 'on',
                'attributes': {
                  'id': 'scrubby_123',
                  'friendly_name': 'Morning clean',
                },
              },
              {
                'entity_id': 'automation.unrelated',
                'state': 'on',
                'attributes': {
                  'id': 'ordinary_automation',
                  'friendly_name': 'Unrelated',
                },
              },
            ]),
            HttpStatus.ok,
          );
        }
        expect(request.url.path, '/api/config/automation/config/scrubby_123');
        return http.Response(
          jsonEncode({
            'alias': 'Morning clean',
            'trigger': [
              {'platform': 'time', 'at': '09:30:00'},
            ],
            'condition': [
              {
                'condition': 'time',
                'weekday': ['mon', 'wed', 'fri'],
              },
            ],
            'action': [
              {
                'alias': 'Set suction power',
                'service': 'vacuum.set_fan_speed',
                'target': {'entity_id': 'vacuum.test'},
                'data': {'fan_speed': 'Turbo'},
              },
              {
                'alias': 'Set Cleaning route',
                'service': 'select.select_option',
                'target': {'entity_id': 'select.test_cleaning_route'},
                'data': {'option': 'Deep'},
              },
              {
                'service': 'vacuum.start',
                'target': {'entity_id': 'vacuum.test'},
              },
            ],
          }),
          HttpStatus.ok,
        );
      }),
    );
    addTearDown(client.close);

    final schedules = await client.fetchScrubbySchedules();

    expect(schedules, hasLength(1));
    expect(schedules.single.id, 'scrubby_123');
    expect(schedules.single.entityId, 'automation.scrubby_morning_clean');
    expect(schedules.single.title, 'Morning clean');
    expect(schedules.single.time, '09:30');
    expect(schedules.single.weekdays, [1, 3, 5]);
    expect(schedules.single.vacuumEntityId, 'vacuum.test');
    expect(schedules.single.enabled, isTrue);
    expect(schedules.single.fanSpeed, 'Turbo');
    expect(schedules.single.settings.single.name, 'Cleaning route');
    expect(schedules.single.settings.single.value, 'Deep');
  });

  test('401 while loading schedules is an authentication failure', () async {
    final client = HomeAssistantClient(
      'http://homeassistant.local:8123',
      'expired-token',
      httpClient: MockClient(
        (_) async => http.Response('', HttpStatus.unauthorized),
      ),
    );
    addTearDown(client.close);

    await expectLater(
      client.fetchScrubbySchedules(),
      throwsA(isA<HomeAssistantAuthenticationException>()),
    );
  });

  test(
    'expired authentication while refreshing schedules returns to sign in',
    () async {
      FlutterSecureStorage.setMockInitialValues({
        'home_assistant_token': 'expired-token',
      });
      final client = HomeAssistantClient(
        'http://homeassistant.local:8123',
        'expired-token',
        httpClient: MockClient(
          (_) async => http.Response('', HttpStatus.unauthorized),
        ),
      );
      final state = AppState()
        ..savedUrl = 'http://homeassistant.local:8123'
        ..vacuums = const [
          VacuumEntity(
            entityId: 'vacuum.test',
            name: 'Test vacuum',
            state: 'docked',
            battery: 100,
          ),
        ]
        ..setClientForTesting(client);
      addTearDown(state.dispose);

      await state.refreshSchedules();

      expect(state.vacuums, isEmpty);
      expect(state.savedUrl, 'http://homeassistant.local:8123');
      expect(
        state.restoreError,
        'Your Home Assistant session has expired. Enter a new access token to reconnect.',
      );
      expect(state.scheduleError, isNull);
      expect(
        await const FlutterSecureStorage().read(key: 'home_assistant_token'),
        isNull,
      );
    },
  );

  test('creates a Home Assistant automation and reloads automations', () async {
    var reloaded = false;
    final client = HomeAssistantClient(
      'http://homeassistant.local:8123',
      'test-token',
      httpClient: MockClient((request) async {
        if (request.url.path == '/api/config/automation/config/scrubby_456') {
          expect(request.method, 'POST');
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['alias'], 'After lunch');
          expect(body['trigger'], [
            {'platform': 'time', 'at': '13:15:00'},
          ]);
          expect(body['condition'], [
            {
              'condition': 'time',
              'weekday': ['tue', 'thu'],
            },
          ]);
          expect(body['action'], [
            {
              'alias': 'Refresh vacuum state',
              'service': 'homeassistant.update_entity',
              'target': {'entity_id': 'vacuum.downstairs'},
              'continue_on_error': true,
            },
            {'delay': '00:00:03'},
            {
              'service': 'vacuum.start',
              'target': {'entity_id': 'vacuum.downstairs'},
            },
          ]);
          return http.Response('{"result":"ok"}', HttpStatus.ok);
        }
        expect(request.url.path, '/api/services/automation/reload');
        expect(request.method, 'POST');
        reloaded = true;
        return http.Response('[]', HttpStatus.ok);
      }),
    );
    addTearDown(client.close);

    await client.createScrubbySchedule(
      id: 'scrubby_456',
      title: 'After lunch',
      time: '13:15',
      weekdays: [DateTime.tuesday, DateTime.thursday],
      vacuumEntityId: 'vacuum.downstairs',
    );

    expect(reloaded, isTrue);
  });

  test('schedules selected Dreame rooms with supported cycles', () async {
    late List<dynamic> actions;
    final client = HomeAssistantClient(
      'http://homeassistant.local:8123',
      'test-token',
      httpClient: MockClient((request) async {
        if (request.method == 'GET' && request.url.path == '/api/services') {
          return http.Response(
            jsonEncode([
              {
                'domain': 'dreame_vacuum',
                'services': {
                  'vacuum_clean_segment': {
                    'fields': {
                      'segments': {},
                      'repeats': {
                        'selector': {
                          'number': {'min': 1, 'max': 3},
                        },
                      },
                    },
                  },
                },
              },
            ]),
            HttpStatus.ok,
          );
        }
        if (request.url.path == '/api/config/automation/config/scrubby_rooms') {
          actions =
              (jsonDecode(request.body) as Map<String, dynamic>)['action']
                  as List<dynamic>;
          return http.Response('{"result":"ok"}', HttpStatus.ok);
        }
        expect(request.url.path, '/api/services/automation/reload');
        return http.Response('[]', HttpStatus.ok);
      }),
    );
    addTearDown(client.close);

    await client.createScrubbySchedule(
      id: 'scrubby_rooms',
      title: 'Kitchen and hall',
      time: '11:00',
      weekdays: [DateTime.monday],
      vacuumEntityId: 'vacuum.dreame',
      segmentIds: const ['2', '4'],
      cycles: 2,
      fanSpeed: 'Turbo',
      settings: const [
        VacuumSetting(
          entityId: 'select.dreame_cleangenius',
          name: 'CleanGenius',
          kind: VacuumSettingKind.select,
          value: 'Off',
        ),
      ],
    );

    expect(actions.map((action) => action['service']), [
      'homeassistant.update_entity',
      null,
      'select.select_option',
      'vacuum.set_fan_speed',
      'dreame_vacuum.vacuum_clean_segment',
    ]);
    expect(actions[2]['continue_on_error'], isTrue);
    expect(actions[3]['continue_on_error'], isTrue);
    expect(actions.last['data'], {
      'segments': [2, 4],
      'repeats': 2,
    });
  });

  test('adds selected cleaning preferences before a scheduled clean', () async {
    late List<dynamic> actions;
    final client = HomeAssistantClient(
      'http://homeassistant.local:8123',
      'test-token',
      httpClient: MockClient((request) async {
        if (request.url.path == '/api/config/automation/config/scrubby_modes') {
          actions =
              (jsonDecode(request.body) as Map<String, dynamic>)['action']
                  as List<dynamic>;
          return http.Response('{"result":"ok"}', HttpStatus.ok);
        }
        return http.Response('[]', HttpStatus.ok);
      }),
    );
    addTearDown(client.close);

    await client.createScrubbySchedule(
      id: 'scrubby_modes',
      title: 'Deep clean',
      time: '10:00',
      weekdays: [DateTime.saturday],
      vacuumEntityId: 'vacuum.dreame',
      fanSpeed: 'Turbo',
      settings: const [
        VacuumSetting(
          entityId: 'select.dreame_cleaning_mode',
          name: 'Cleaning mode',
          kind: VacuumSettingKind.select,
          value: 'Sweeping and mopping',
        ),
        VacuumSetting(
          entityId: 'select.dreame_cleaning_route',
          name: 'Cleaning route',
          kind: VacuumSettingKind.select,
          value: 'Deep',
        ),
      ],
    );

    expect(actions.map((action) => action['service']), [
      'homeassistant.update_entity',
      null,
      null,
      'vacuum.set_fan_speed',
      'select.select_option',
      'select.select_option',
      'vacuum.start',
    ]);
    expect(
      actions[2]['wait_template'],
      "{{ 'Sweeping and mopping' in (state_attr('select.dreame_cleaning_mode', 'options') or []) }}",
    );
    expect(actions[2]['timeout'], '00:00:30');
    expect(actions[2]['continue_on_timeout'], isFalse);
    expect(actions[3]['data'], {'fan_speed': 'Turbo'});
    expect(actions[4]['data'], {'option': 'Sweeping and mopping'});
    expect(actions[5]['data'], {'option': 'Deep'});
    expect(actions[3]['continue_on_error'], isTrue);
    expect(actions[4]['continue_on_error'], isFalse);
    expect(actions[5]['continue_on_error'], isTrue);
  });

  test(
    'uses native Home Assistant services for discovered robot settings',
    () async {
      final calls = <Map<String, dynamic>>[];
      final client = HomeAssistantClient(
        'http://homeassistant.local:8123',
        'test-token',
        httpClient: MockClient((request) async {
          calls.add({
            'path': request.url.path,
            'body': jsonDecode(request.body),
          });
          return http.Response('[]', HttpStatus.ok);
        }),
      );
      addTearDown(client.close);

      await client.setVacuumSetting(
        const VacuumSetting(
          entityId: 'switch.dreame_clean_carpets_first',
          name: 'Clean carpets first',
          kind: VacuumSettingKind.toggle,
          value: 'off',
        ),
        true,
      );
      await client.setVacuumSetting(
        const VacuumSetting(
          entityId: 'select.dreame_carpet_cleaning_mode',
          name: 'Carpet cleaning mode',
          kind: VacuumSettingKind.select,
          value: 'Avoid',
        ),
        'Intensive',
      );

      expect(calls, [
        {
          'path': '/api/services/switch/turn_on',
          'body': {'entity_id': 'switch.dreame_clean_carpets_first'},
        },
        {
          'path': '/api/services/select/select_option',
          'body': {
            'entity_id': 'select.dreame_carpet_cleaning_mode',
            'option': 'Intensive',
          },
        },
      ]);
    },
  );

  test(
    'discovers HA vacuum segments and runs the Dreame room service',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      Map<String, dynamic>? servicePayload;
      final apiClient = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == '/api/services') {
          return http.Response(
            jsonEncode([
              {
                'domain': 'dreame_vacuum',
                'services': {
                  'vacuum_clean_segment': {
                    'fields': {'segments': {}},
                  },
                },
              },
            ]),
            HttpStatus.ok,
          );
        }
        expect(
          request.url.path,
          '/api/services/dreame_vacuum/vacuum_clean_segment',
        );
        servicePayload = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response('[]', HttpStatus.ok);
      });
      server.listen((request) async {
        final socket = await WebSocketTransformer.upgrade(request);
        socket.add(jsonEncode({'type': 'auth_required'}));
        socket.listen((rawMessage) {
          final message =
              jsonDecode(rawMessage as String) as Map<String, dynamic>;
          switch (message['type']) {
            case 'auth':
              socket.add(jsonEncode({'type': 'auth_ok'}));
            case 'get_config':
              socket.add(
                jsonEncode({
                  'id': message['id'],
                  'type': 'result',
                  'success': true,
                  'result': {'location_name': 'Test Home'},
                }),
              );
            case 'get_states':
              socket.add(
                jsonEncode({
                  'id': message['id'],
                  'type': 'result',
                  'success': true,
                  'result': [
                    {
                      'entity_id': 'vacuum.dreame',
                      'state': 'docked',
                      'attributes': {
                        'friendly_name': 'Dreame',
                        'supported_features': 16384,
                      },
                    },
                  ],
                }),
              );
            case 'subscribe_events':
              socket.add(
                jsonEncode({
                  'id': message['id'],
                  'type': 'result',
                  'success': true,
                  'result': null,
                }),
              );
            case 'vacuum/get_segments':
              socket.add(
                jsonEncode({
                  'id': message['id'],
                  'type': 'result',
                  'success': true,
                  'result': {
                    'segments': [
                      {'id': '1_3', 'name': 'Room 1', 'group': 'Ground floor'},
                      {'id': '1_2', 'name': 'Room 2', 'group': 'Ground floor'},
                    ],
                  },
                }),
              );
          }
        });
      });

      final client = HomeAssistantClient(
        'http://${server.address.address}:${server.port}',
        'test-token',
        httpClient: apiClient,
      );
      addTearDown(client.close);
      await client.connect();

      final vacuum = (await client.fetchVacuums()).single;
      expect(vacuum.supportsAreaCleaning, isTrue);
      final segments = await client.fetchVacuumSegments(vacuum.entityId);
      expect(segments.map((segment) => segment.name), ['Room 1', 'Room 2']);

      await client.cleanVacuumSegments(
        vacuum.entityId,
        segments.map((segment) => segment.id).toList(),
      );

      expect(servicePayload, {
        'entity_id': 'vacuum.dreame',
        'segments': [3, 2],
      });
    },
  );

  test(
    'receives live vacuum state over the Home Assistant WebSocket API',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final sendEvent = Completer<void>();
      final eventSent = Completer<void>();
      var mapFetches = 0;
      final mapClient = MockClient((request) async {
        expect(request.url.path, '/api/camera_proxy/camera.test_map');
        expect(
          request.headers[HttpHeaders.authorizationHeader],
          'Bearer test-token',
        );
        mapFetches++;
        return http.Response.bytes([
          ...base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAPAAAACgEAIAAADtKapxAAADeklEQVR42u3csU7qYBiA4faEC2D3RlxIXIxxdWI3JkwOUobKIAzSBR2cTIw7k6sxLiQuXATrvzh5B3XwDC4YagELfZ7JSFuSj79vmkIahxDCfB4BUDH/jABAoAEQaACBBkCgAeqlscxGp53h6LxrWPyVx/ury7ubMkewhtnGte0KGqCiBBpAoAEoomEErFucxWdx9vM2eZo/5KlZsV3r+Wvd/rzCy6ztFQR6nA3648zHRhlJNIiSP3t3a5hfyqJ+lK1vbbvFAVBRAg0g0AAINIBAAyDQAAINgEADINAAAg2AQAMINAACDYBAAwg0AMV5YD9bYNJ+OX66LXWIZtQyRwQaVu61OWtNgzkg0FA5hx/7bwd7Eo9AQ+W0J0fPJxelAt2ZjaZdk2S7+JIQQKABEGgAgQZAoAEEGgCBBkCgAQQaAIEGEGgABBoAgQYQaAAEGkCgARBoAIEGQKABEGgAgQZAoAEEGgCBBkCgAQQaAIEGEGgABBpAoAEQaAAEGkCgARBoAIEGQKABEGgAgQZAoAEEGgCBBqi9RvlDJOngOkmNku3Vi4bvvYWv5mn+kP9f4XEWn8XZz9tAhQIN2275vAoxm+QWB4BAAyDQADsgDiGE+bzOI5i0X46fbl+bs9Y0HH7svx3stSdHzycXFgfgChoAgQYQaAAEGkCgARBoAJb6md1pZzg67xrWbni8v7q8uym6lzUAmz8fXUEDVJRAAwg0AEV43OhWWvRU4i8eiQmrOpsWnVPL7FX+fFxBoMfZoD/OfMzVkUSDKNnoO1oD7Lgs6kfZ5s9HtzgAKkqgAQQaAIEGEGgABBpAoAEQaAAEGkCgARBoAIEGQKABEGgAgQZAoAEEGgCBBhBoAAQaAIEGEGgABBpAoAEQaAAEGkCgAfithhHUzaT9cvx0W3i3ZtQyOxBo1uq1OWtNgzmAQFM5hx/7bwd7sg4CTeW0J0fPJxeFA92ZjaZd04NN8iUhgEADINAAAg2AQAMINAACDYBAAwg0AAININAACDQAAg0g0AAINIBAAyDQAAINgEADINAAAg2AQAMINAACDYBAAwg0AAININAACDRAjTXKHyJJB9dJapR11ouG770C2+dp/pCncRafxdmiV7/+/r7N9/+DQEOB4K5jL1GmztziABBoAAQaYAfEIYQwnxsEgCtoAAQaQKABEGiAuvgEJoTWvwdNdZkAAAAASUVORK5CYII=',
          ),
          mapFetches,
        ], HttpStatus.ok);
      });
      server.listen((request) async {
        final socket = await WebSocketTransformer.upgrade(request);
        socket.add(jsonEncode({'type': 'auth_required'}));
        socket.listen((rawMessage) async {
          final message =
              jsonDecode(rawMessage as String) as Map<String, dynamic>;
          switch (message['type']) {
            case 'auth':
              expect(message['access_token'], 'test-token');
              socket.add(
                jsonEncode({'type': 'auth_ok', 'ha_version': '2026.8.0'}),
              );
            case 'get_config':
              socket.add(
                jsonEncode({
                  'id': message['id'],
                  'type': 'result',
                  'success': true,
                  'result': {'location_name': 'Test Home'},
                }),
              );
            case 'get_states':
              socket.add(
                jsonEncode({
                  'id': message['id'],
                  'type': 'result',
                  'success': true,
                  'result': [
                    {
                      'entity_id': 'vacuum.test',
                      'state': 'docked',
                      'attributes': {'friendly_name': 'Test Vacuum'},
                    },
                    {
                      'entity_id': 'sensor.test_battery',
                      'state': '81',
                      'attributes': {'device_class': 'battery'},
                    },
                    {
                      'entity_id': 'camera.test_map_1',
                      'state': 'saved',
                      'attributes': {
                        'friendly_name': 'Test Vacuum Saved Map 1',
                      },
                    },
                    {
                      'entity_id': 'camera.test_map',
                      'state': 'streaming',
                      'attributes': {
                        'friendly_name': 'Test Vacuum Current Map',
                      },
                    },
                  ],
                }),
              );
            case 'subscribe_events':
              socket.add(
                jsonEncode({
                  'id': message['id'],
                  'type': 'result',
                  'success': true,
                  'result': null,
                }),
              );
              if (message['event_type'] != 'state_changed' &&
                  message['event_type'] != 'dreame_vacuum_error') {
                return;
              }
              await sendEvent.future;
              if (message['event_type'] == 'dreame_vacuum_error') {
                socket.add(
                  jsonEncode({
                    'id': message['id'],
                    'type': 'event',
                    'event': {
                      'event_type': 'dreame_vacuum_error',
                      'data': {
                        'entity_id': 'vacuum.test',
                        'error': 'Left wheel blocked',
                        'code': 3,
                      },
                    },
                  }),
                );
                eventSent.complete();
                return;
              }
              socket.add(
                jsonEncode({
                  'id': message['id'],
                  'type': 'event',
                  'event': {
                    'event_type': 'state_changed',
                    'data': {
                      'entity_id': 'vacuum.test',
                      'new_state': {
                        'entity_id': 'vacuum.test',
                        'state': 'cleaning',
                        'attributes': {'friendly_name': 'Test Vacuum'},
                      },
                    },
                  },
                }),
              );
              socket.add(
                jsonEncode({
                  'id': message['id'],
                  'type': 'event',
                  'event': {
                    'event_type': 'state_changed',
                    'data': {
                      'entity_id': 'camera.test_map',
                      'new_state': {
                        'entity_id': 'camera.test_map',
                        'state': 'streaming',
                        'attributes': {
                          'friendly_name': 'Test Vacuum Map',
                          'entity_picture':
                              '/api/camera_proxy/camera.test_map?token=new',
                        },
                      },
                    },
                  },
                }),
              );
          }
        });
      });

      final client = HomeAssistantClient(
        'http://${server.address.address}:${server.port}',
        'test-token',
        httpClient: mapClient,
        mapCatchupInterval: const Duration(milliseconds: 600),
        mapCatchupAttempts: 1,
      );
      addTearDown(client.close);
      expect(await client.connect(), 'Test Home');
      final initial = await client.fetchVacuums();
      expect(initial.single.state, 'docked');
      expect(initial.single.battery, 81);
      // Fetching vacuum states must never wait for an HTTP camera render.
      expect(initial.single.mapImage, isNull);
      expect(mapFetches, 0);

      final liveUpdate = client.vacuumUpdates.firstWhere(
        (vacuums) =>
            vacuums.single.state == 'cleaning' &&
            vacuums.single.mapImage?.last == 1,
      );
      final notification = client.notificationUpdates.first;
      sendEvent.complete();
      await eventSent.future;
      final updated = (await liveUpdate).single;
      expect(updated.state, 'cleaning');
      expect(updated.mapImage!.last, 1);
      expect((await notification).body, 'Left wheel blocked');

      // Camera refreshes happen independently of initial state fetch.
      final catchup = client.vacuumUpdates.firstWhere(
        (vacuums) => vacuums.single.mapImage?.last == 3,
      );
      client.refreshMaps();
      expect(
        (await catchup.timeout(
          const Duration(seconds: 3),
        )).single.mapImage!.last,
        3,
      );
      expect(mapFetches, 3);
      // If camera events stop mid-clean, a slower poll still advances the map.
      final fallback = client.vacuumUpdates.firstWhere(
        (vacuums) => vacuums.single.mapImage?.last == 4,
      );
      expect(
        (await fallback.timeout(
          const Duration(seconds: 3),
        )).single.mapImage!.last,
        4,
      );
      expect(mapFetches, 4);
    },
  );

  test(
    'uses the last positive cleaning metrics when Dreame resets completion values',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var completionSent = false;
      server.listen((request) async {
        final socket = await WebSocketTransformer.upgrade(request);
        socket.add(jsonEncode({'type': 'auth_required'}));
        socket.listen((rawMessage) {
          final message =
              jsonDecode(rawMessage as String) as Map<String, dynamic>;
          switch (message['type']) {
            case 'auth':
              socket.add(
                jsonEncode({'type': 'auth_ok', 'ha_version': '2026.9.0'}),
              );
            case 'get_config':
              socket.add(
                jsonEncode({
                  'id': message['id'],
                  'type': 'result',
                  'success': true,
                  'result': {'location_name': 'Test Home'},
                }),
              );
            case 'get_states':
              socket.add(
                jsonEncode({
                  'id': message['id'],
                  'type': 'result',
                  'success': true,
                  'result': [
                    {
                      'entity_id': 'vacuum.floorslut',
                      'state': 'returning',
                      'attributes': {'friendly_name': 'FloorSlut'},
                    },
                    {
                      'entity_id': 'sensor.floorslut_cleaned_area',
                      'state': '61',
                      'attributes': {'unit_of_measurement': 'm²'},
                    },
                    {
                      'entity_id': 'sensor.floorslut_cleaning_time',
                      'state': '98',
                      'attributes': {'unit_of_measurement': 'min'},
                    },
                  ],
                }),
              );
            case 'subscribe_events':
              socket.add(
                jsonEncode({
                  'id': message['id'],
                  'type': 'result',
                  'success': true,
                  'result': null,
                }),
              );
              if (!completionSent &&
                  message['event_type'] == 'dreame_vacuum_task_status') {
                completionSent = true;
                socket.add(
                  jsonEncode({
                    'id': message['id'],
                    'type': 'event',
                    'event': {
                      'event_type': 'dreame_vacuum_task_status',
                      'data': {
                        'entity_id': 'vacuum.floorslut',
                        'status': 'docked',
                        'completed': true,
                        'cleaned_area': 0,
                        'cleaning_time': 0,
                      },
                    },
                  }),
                );
              }
          }
        });
      });

      final client = HomeAssistantClient(
        'http://${server.address.address}:${server.port}',
        'test-token',
      );
      addTearDown(client.close);
      final notification = client.notificationUpdates.first;
      await client.connect();

      expect((await notification).body, '61 m² · 98 min');
    },
  );

  test('reconnects when an open WebSocket stops responding', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var connections = 0;

    server.listen((request) async {
      final connection = ++connections;
      final socket = await WebSocketTransformer.upgrade(request);
      socket.add(jsonEncode({'type': 'auth_required'}));
      socket.listen((rawMessage) {
        final message =
            jsonDecode(rawMessage as String) as Map<String, dynamic>;
        switch (message['type']) {
          case 'auth':
            socket.add(jsonEncode({'type': 'auth_ok'}));
          case 'get_config':
            socket.add(
              jsonEncode({
                'id': message['id'],
                'type': 'result',
                'success': true,
                'result': {'location_name': 'Test Home'},
              }),
            );
          case 'get_states':
            socket.add(
              jsonEncode({
                'id': message['id'],
                'type': 'result',
                'success': true,
                'result': [
                  {
                    'entity_id': 'vacuum.test',
                    'state': connection == 1 ? 'docked' : 'cleaning',
                    'attributes': {'friendly_name': 'Test Vacuum'},
                  },
                ],
              }),
            );
          case 'subscribe_events':
            socket.add(
              jsonEncode({
                'id': message['id'],
                'type': 'result',
                'success': true,
                'result': null,
              }),
            );
          case 'ping':
            // Simulate a half-open first socket: it accepts writes but never
            // answers. The replacement connection responds normally.
            if (connection > 1) {
              socket.add(jsonEncode({'id': message['id'], 'type': 'pong'}));
            }
        }
      });
    });

    final client = HomeAssistantClient(
      'http://${server.address.address}:${server.port}',
      'test-token',
      heartbeatInterval: const Duration(milliseconds: 20),
      heartbeatTimeout: const Duration(milliseconds: 20),
    );
    addTearDown(client.close);
    final reconnecting = client.connectionUpdates.firstWhere(
      (status) => status == HomeAssistantConnectionStatus.reconnecting,
    );
    final cleaning = client.vacuumUpdates.firstWhere(
      (vacuums) => vacuums.single.state == 'cleaning',
    );

    await client.connect();
    expect((await client.fetchVacuums()).single.state, 'docked');
    await reconnecting.timeout(const Duration(seconds: 1));
    expect(
      (await cleaning.timeout(const Duration(seconds: 5))).single.state,
      'cleaning',
    );
    expect(connections, 2);
    expect(client.connectionStatus, HomeAssistantConnectionStatus.connected);
  });

  test(
    'notification-only client subscribes without loading dashboard data',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final commands = <Map<String, dynamic>>[];

      server.listen((request) async {
        final socket = await WebSocketTransformer.upgrade(request);
        socket.add(jsonEncode({'type': 'auth_required'}));
        socket.listen((rawMessage) {
          final message =
              jsonDecode(rawMessage as String) as Map<String, dynamic>;
          commands.add(message);
          switch (message['type']) {
            case 'auth':
              socket.add(jsonEncode({'type': 'auth_ok'}));
            case 'subscribe_events':
              socket.add(
                jsonEncode({
                  'id': message['id'],
                  'type': 'result',
                  'success': true,
                  'result': null,
                }),
              );
            case 'get_states':
              socket.add(
                jsonEncode({
                  'id': message['id'],
                  'type': 'result',
                  'success': true,
                  'result': const [],
                }),
              );
          }
        });
      });

      final client = HomeAssistantClient(
        'http://${server.address.address}:${server.port}',
        'test-token',
        notificationOnly: true,
      );
      addTearDown(client.close);
      await client.connect();

      expect(
        commands.where((item) => item['type'] == 'get_states'),
        hasLength(1),
      );
      expect(commands.where((item) => item['type'] == 'get_config'), isEmpty);
      final eventTypes = commands
          .where((item) => item['type'] == 'subscribe_events')
          .map((item) => item['event_type'])
          .toSet();
      expect(eventTypes, DreameNotification.supportedEventTypes.toSet());
      expect(eventTypes, isNot(contains('state_changed')));
    },
  );

  test(
    'suspending a client closes its socket and resume opens one socket',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var connections = 0;
      var closedConnections = 0;

      server.listen((request) async {
        connections++;
        final socket = await WebSocketTransformer.upgrade(request);
        socket.done.then((_) => closedConnections++);
        socket.add(jsonEncode({'type': 'auth_required'}));
        socket.listen((rawMessage) {
          final message =
              jsonDecode(rawMessage as String) as Map<String, dynamic>;
          switch (message['type']) {
            case 'auth':
              socket.add(jsonEncode({'type': 'auth_ok'}));
            case 'get_config':
              socket.add(
                jsonEncode({
                  'id': message['id'],
                  'type': 'result',
                  'success': true,
                  'result': {'location_name': 'Test Home'},
                }),
              );
            case 'get_states':
              socket.add(
                jsonEncode({
                  'id': message['id'],
                  'type': 'result',
                  'success': true,
                  'result': const [],
                }),
              );
            case 'subscribe_events':
              socket.add(
                jsonEncode({
                  'id': message['id'],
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
      );
      addTearDown(client.close);
      await client.connect();
      await client.suspend();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(closedConnections, 1);

      await client.resume();
      expect(connections, 2);
    },
  );

  test(
    'retries again when a WebSocket reconnect handshake times out',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var requests = 0;

      server.listen((request) async {
        final requestNumber = ++requests;
        if (requestNumber == 2) {
          // Leave this upgrade request hanging, as can happen when a network
          // disappears without immediately rejecting existing connections.
          return;
        }
        final socket = await WebSocketTransformer.upgrade(request);
        socket.add(jsonEncode({'type': 'auth_required'}));
        socket.listen((rawMessage) {
          final message =
              jsonDecode(rawMessage as String) as Map<String, dynamic>;
          switch (message['type']) {
            case 'auth':
              socket.add(jsonEncode({'type': 'auth_ok'}));
            case 'get_config':
              socket.add(
                jsonEncode({
                  'id': message['id'],
                  'type': 'result',
                  'success': true,
                  'result': {'location_name': 'Test Home'},
                }),
              );
            case 'get_states':
              socket.add(
                jsonEncode({
                  'id': message['id'],
                  'type': 'result',
                  'success': true,
                  'result': [
                    {
                      'entity_id': 'vacuum.test',
                      'state': requestNumber == 1 ? 'docked' : 'cleaning',
                      'attributes': {'friendly_name': 'Test Vacuum'},
                    },
                  ],
                }),
              );
            case 'subscribe_events':
              socket.add(
                jsonEncode({
                  'id': message['id'],
                  'type': 'result',
                  'success': true,
                  'result': null,
                }),
              );
            case 'ping':
              if (requestNumber > 1) {
                socket.add(jsonEncode({'id': message['id'], 'type': 'pong'}));
              }
          }
        });
      });

      final client = HomeAssistantClient(
        'http://${server.address.address}:${server.port}',
        'test-token',
        heartbeatInterval: const Duration(milliseconds: 20),
        heartbeatTimeout: const Duration(milliseconds: 20),
        connectionTimeout: const Duration(milliseconds: 50),
        reconnectDelays: const [Duration(milliseconds: 10)],
      );
      addTearDown(client.close);
      final cleaning = client.vacuumUpdates.firstWhere(
        (vacuums) => vacuums.single.state == 'cleaning',
      );

      await client.connect();
      expect(
        (await cleaning.timeout(const Duration(seconds: 2))).single.state,
        'cleaning',
      );
      expect(requests, 3);
      expect(client.connectionStatus, HomeAssistantConnectionStatus.connected);
    },
  );

  testWidgets(
    'transient Home Assistant reconnect does not show an error toast',
    (WidgetTester tester) async {
      final state = AppState()
        ..vacuums = const [
          VacuumEntity(
            entityId: 'vacuum.test',
            name: 'Test Vacuum',
            state: 'docked',
            battery: 90,
          ),
        ];
      addTearDown(state.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: ListenableBuilder(
            listenable: state,
            builder: (context, _) => DashboardShell(state: state),
          ),
        ),
      );

      state.connectionStatus = HomeAssistantConnectionStatus.reconnecting;
      state.notifyListeners();
      await tester.pump();

      expect(find.text('Connection error. Trying to reconnect.'), findsNothing);

      state.connectionStatus = HomeAssistantConnectionStatus.offline;
      state.notifyListeners();
      await tester.pump();
      expect(find.text('Offline'), findsOneWidget);
    },
  );

  testWidgets('mobile dashboard controls open and labels stay on one line', (
    WidgetTester tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const ScrubbyApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Explore with demo home'));
    await tester.pumpAndSettle();
    await tester.binding.setSurfaceSize(const Size(390, 844));
    await tester.pumpAndSettle();

    final greetingFinder = find.byWidgetPredicate(
      (widget) => widget is Text && widget.data?.startsWith('Good ') == true,
    );
    final greeting = tester.widget<Text>(greetingFinder);
    expect(greeting.maxLines, 1);

    await tester.ensureVisible(find.text('Suction'));
    await tester.tap(find.text('Suction'));
    await tester.pumpAndSettle();
    expect(find.text('Suction power'), findsOneWidget);
    expect(find.text('Turbo'), findsOneWidget);
    await tester.tap(find.text('Turbo'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Travelled'));
    await tester.tap(find.text('Travelled'));
    await tester.pumpAndSettle();
    expect(find.text('Cleaning history'), findsOneWidget);
    expect(find.text('Distance by day'), findsOneWidget);
    Navigator.of(tester.element(find.text('Cleaning history'))).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Today at a glance'));
    await tester.pumpAndSettle();
    expect(find.text('Cleaning activity'), findsOneWidget);
    Navigator.of(tester.element(find.text('Cleaning history'))).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Rooms').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Cleaning power'));
    final turbo = tester.widget<Text>(find.text('Turbo'));
    expect(turbo.maxLines, 1);
    expect(turbo.softWrap, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('notification preview shows four items and opens full history', (
    WidgetTester tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final state = AppState(secureStorage: const _FakeSecureStorage())
      ..startDemo();
    addTearDown(state.dispose);
    for (var index = 0; index < 12; index++) {
      state.notificationHistory.add(
        VacuumNotificationRecord(
          category: DreameNotificationCategory.information,
          entityId: 'vacuum.orbit',
          title: 'Notification $index',
          body: 'History item $index',
          createdAt: DateTime(
            2026,
            9,
            1,
            20,
            9,
          ).subtract(Duration(days: index)),
        ),
      );
    }

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomePage(state: state, onOpenSettings: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final preview = find.ancestor(
      of: find.text('Notification history'),
      matching: find.byType(InkWell),
    );
    expect(preview, findsOneWidget);
    for (var index = 0; index < 4; index++) {
      expect(find.text('Notification $index'), findsOneWidget);
    }
    expect(find.text('Notification 4'), findsNothing);
    expect(find.textContaining('2026'), findsWidgets);
    expect(find.textContaining('8:09 PM'), findsWidgets);

    await tester.ensureVisible(preview);
    await tester.tap(preview);
    await tester.pumpAndSettle();

    expect(find.text('Notification history'), findsOneWidget);
    expect(find.text('Notification 0'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Notification 11'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Notification 11'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'shows cleaning mode when Home Assistant reports its state unavailable',
    (WidgetTester tester) async {
      final state = AppState(secureStorage: const _FakeSecureStorage())
        ..startDemo();
      final index = state.vacuumSettings.indexWhere(
        (setting) => setting.entityId.endsWith('_cleaning_mode'),
      );
      state.vacuumSettings[index] = state.vacuumSettings[index].copyWithValue(
        'unavailable',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: RoomsPage(state: state)),
        ),
      );

      expect(find.text('Cleaning mode'), findsOneWidget);
      expect(find.text('Vacuum'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    're-labelling a mapped room replaces its name on manual controls',
    (WidgetTester tester) async {
      final state = AppState(secureStorage: const _FakeSecureStorage())
        ..startDemo();
      final originalCount = state.mapRoomLabels.length;
      final kitchen = state.mapRoomLabels.first;

      await state.addMapRoomLabel('Galley', kitchen.segmentId);

      expect(state.mapRoomLabels, hasLength(originalCount));
      expect(state.mapRoomLabels.first.name, 'Galley');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: RoomsPage(state: state)),
        ),
      );

      expect(find.text('Galley'), findsOneWidget);
      expect(find.text('Kitchen'), findsNothing);
    },
  );

  testWidgets('fallback preview supports local labels', (
    WidgetTester tester,
  ) async {
    final state = AppState()..startDemo();
    addTearDown(state.dispose);
    state.mapRoomLabels.clear();
    final vacuum = state.vacuum;
    state.vacuums = [
      VacuumEntity(
        entityId: vacuum.entityId,
        name: vacuum.name,
        state: vacuum.state,
        battery: vacuum.battery,
        mapImage: Uint8List.fromList(
          utf8.encode(
            jsonEncode({
              'size': [0, 0, 0, 0, 4, 4, 50, 0],
              'data': {
                '1': [0, 0, 4, 0, 1, 4, 0, 2, 4, 0, 3, 4],
              },
              'segments': [
                [1, 100, 100, 0, base64Encode(utf8.encode('Galley'))],
              ],
            }),
          ),
        ),
      ),
    ];
    await tester.binding.setSurfaceSize(const Size(800, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: state,
            builder: (context, _) =>
                HomePage(state: state, onOpenSettings: () {}),
          ),
        ),
      ),
    );
    expect(find.byTooltip('Name a room'), findsNothing);
    final room = find.text('Room 1');
    await tester.ensureVisible(room);
    await tester.tap(room);
    await tester.pumpAndSettle();
    expect(find.byType(DropdownButtonFormField<String>), findsNothing);
    await tester.enterText(find.byType(TextField), 'Kitchen');
    await tester.tap(find.text('Save name'));
    await tester.pumpAndSettle();

    expect(state.mapRoomLabels.single.segmentId, '1');
    expect(find.text('Kitchen'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('asks for confirmation before logging out', (
    WidgetTester tester,
  ) async {
    final state = AppState(secureStorage: const _FakeSecureStorage())
      ..startDemo();
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: DashboardShell(state: state)));

    await tester.tap(find.byTooltip('Disconnect'));
    await tester.pumpAndSettle();

    expect(find.text('Log out?'), findsOneWidget);
    expect(
      find.text(
        'You’ll need to reconnect to Home Assistant to use Scrubby again.',
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Today at a glance'), findsOneWidget);

    await tester.tap(find.byTooltip('Disconnect'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Log out'));
    await tester.pumpAndSettle();
    expect(state.vacuums, isEmpty);
  });

  testWidgets('swiping switches dashboard tabs', (WidgetTester tester) async {
    final state = AppState(secureStorage: const _FakeSecureStorage())
      ..startDemo();
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: DashboardShell(state: state)));
    final content = find.byType(TabBarView);

    await tester.fling(content, const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();
    expect(find.text('Cleaning rhythm'), findsOneWidget);

    await tester.fling(content, const Offset(400, 0), 1000);
    await tester.pumpAndSettle();
    expect(find.text('Today at a glance'), findsOneWidget);

    await tester.fling(content, const Offset(400, 0), 1000);
    await tester.pumpAndSettle();
    expect(find.text('Today at a glance'), findsOneWidget);
  });

  testWidgets('desktop dashboard lays out all tab pages', (
    WidgetTester tester,
  ) async {
    final state = AppState(secureStorage: const _FakeSecureStorage())
      ..startDemo();
    await tester.binding.setSurfaceSize(const Size(1200, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: DashboardShell(state: state)));

    expect(find.text('Today at a glance'), findsOneWidget);
  });

  testWidgets('opens vacuum settings from the home vacuum card', (
    WidgetTester tester,
  ) async {
    final state = AppState(secureStorage: const _FakeSecureStorage())
      ..startDemo();
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: DashboardShell(state: state)));

    expect(find.text('Settings'), findsNothing);
    expect(find.text('Tap for settings'), findsOneWidget);

    await tester.tap(find.text(state.vacuum.name));
    await tester.pumpAndSettle();

    expect(find.text('${state.vacuum.name} settings'), findsOneWidget);
    expect(find.text('Carpet cleaning mode'), findsOneWidget);
  });

  testWidgets('shows human-readable vacuum model names', (
    WidgetTester tester,
  ) async {
    final state = _SettingsTestState(
      const [],
      deviceInfo: const VacuumDeviceInfo(
        manufacturer: 'Dreametech™',
        model: 'dreame.vacuum.r2469a',
      ),
    )..startDemo();
    await tester.binding.setSurfaceSize(const Size(800, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SettingsPage(state: state)),
      ),
    );

    expect(find.text('Dreametech™ L10s Ultra Gen 2'), findsOneWidget);
    expect(find.textContaining('dreame.vacuum.r2469a'), findsNothing);
  });

  testWidgets('shows and updates Dreame carpet settings', (
    WidgetTester tester,
  ) async {
    final state = AppState(secureStorage: const _FakeSecureStorage())
      ..startDemo();
    await tester.binding.setSurfaceSize(const Size(800, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SettingsPage(state: state)),
      ),
    );

    expect(find.text('Carpets'), findsOneWidget);
    expect(find.text('Carpet cleaning mode'), findsOneWidget);
    expect(find.text('Clean carpets first'), findsOneWidget);
    expect(find.text('Carpet boost'), findsOneWidget);

    // Maintenance resets sit above the carpet settings now.
    await tester.ensureVisible(find.text('Intensive'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Intensive'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Adaptation').last);
    await tester.pumpAndSettle();

    final carpetMode = state.vacuumSettings.firstWhere(
      (setting) => setting.name == 'Carpet cleaning mode',
    );
    expect(carpetMode.value, 'Adaptation');

    final cleanFirstRow = find
        .ancestor(
          of: find.text('Clean carpets first'),
          matching: find.byType(Row),
        )
        .first;
    final cleanFirstSwitch = find.descendant(
      of: cleanFirstRow,
      matching: find.byType(Switch),
    );
    await tester.ensureVisible(cleanFirstSwitch);
    await tester.pumpAndSettle();
    await tester.tap(cleanFirstSwitch);
    await tester.pumpAndSettle();
    expect(
      state.vacuumSettings
          .firstWhere((setting) => setting.name == 'Clean carpets first')
          .enabled,
      isFalse,
    );
  });

  testWidgets('hides unavailable settings in a collapsed section', (
    WidgetTester tester,
  ) async {
    final state = _SettingsTestState([
      const VacuumSetting(
        entityId: 'switch.orbit_carpet_boost',
        name: 'Carpet boost',
        kind: VacuumSettingKind.toggle,
        value: 'on',
      ),
      const VacuumSetting(
        entityId: 'switch.orbit_off_peak_charging',
        name: 'Off-peak charging',
        kind: VacuumSettingKind.toggle,
        value: 'unavailable',
        available: false,
      ),
    ])..startDemo();
    await tester.binding.setSurfaceSize(const Size(800, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SettingsPage(state: state)),
      ),
    );

    expect(find.text('Carpet boost'), findsOneWidget);
    expect(find.text('Unavailable settings (1)'), findsOneWidget);
    expect(find.text('Off-peak charging'), findsNothing);

    await tester.tap(find.text('Unavailable settings (1)'));
    await tester.pumpAndSettle();

    expect(find.text('Off-peak charging'), findsOneWidget);
    expect(find.text('Currently unavailable'), findsOneWidget);
  });

  testWidgets('searches settings and clears the query', (
    WidgetTester tester,
  ) async {
    final state = _SettingsTestState([
      const VacuumSetting(
        entityId: 'switch.orbit_carpet_boost',
        name: 'Carpet boost',
        kind: VacuumSettingKind.toggle,
        value: 'on',
      ),
      const VacuumSetting(
        entityId: 'select.orbit_water_volume',
        name: 'Water volume',
        kind: VacuumSettingKind.select,
        value: 'Medium',
        options: ['Low', 'Medium', 'High'],
      ),
    ])..startDemo();
    await tester.binding.setSurfaceSize(const Size(800, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SettingsPage(state: state)),
      ),
    );

    final searchField = find.bySemanticsLabel('Search settings');
    expect(searchField, findsOneWidget);
    await tester.enterText(searchField, 'water');
    await tester.pump();

    expect(find.text('Water volume'), findsOneWidget);
    expect(find.text('Carpet boost'), findsNothing);

    await tester.enterText(searchField, 'missing');
    await tester.pump();
    expect(find.text('No settings found'), findsOneWidget);
    expect(find.text('Nothing matches “missing”.'), findsOneWidget);

    await tester.tap(find.text('Clear search').last);
    await tester.pump();
    expect(find.text('Water volume'), findsOneWidget);
    expect(find.text('Carpet boost'), findsOneWidget);
  });

  testWidgets('puts consumable resets at the top of settings', (
    WidgetTester tester,
  ) async {
    final state = AppState(secureStorage: const _FakeSecureStorage())
      ..startDemo();
    await tester.binding.setSurfaceSize(const Size(800, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: state,
            builder: (context, _) => SettingsPage(state: state),
          ),
        ),
      ),
    );

    expect(find.text('Maintenance'), findsOneWidget);
    expect(find.text('Main brush'), findsOneWidget);
    expect(find.text('Side brush'), findsOneWidget);
    expect(find.text('Filter'), findsOneWidget);
    expect(find.text('Sensor'), findsOneWidget);
    expect(find.text('12% left · 18 h'), findsOneWidget);
    expect(find.text('Reset Filter'), findsNothing);
    expect(find.text('Run'), findsNothing);
    expect(
      tester.getTopLeft(find.text('Maintenance')).dy,
      lessThan(
        tester.getTopLeft(find.byKey(const ValueKey('settings-search'))).dy,
      ),
    );

    const filterButton = ValueKey('reset-button.orbit_reset_filter');
    await tester.tap(find.byKey(filterButton));
    await tester.pumpAndSettle();
    expect(find.text('Reset filter?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('12% left · 18 h'), findsOneWidget);

    await tester.tap(find.byKey(filterButton));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Reset'));
    await tester.pumpAndSettle();

    expect(find.text('100% left'), findsOneWidget);
    expect(find.text('Filter reset'), findsOneWidget);
    expect(
      state.vacuumSettings
          .firstWhere(
            (setting) => setting.entityId == 'button.orbit_reset_filter',
          )
          .lifeLeft,
      100,
    );
  });

  test('names consumable reset buttons by the part they reset', () {
    const brush = VacuumSetting(
      entityId: 'button.floorslut_reset_main_brush',
      name: 'FloorSlut Reset Main Brush',
      kind: VacuumSettingKind.action,
      value: 'unknown',
    );
    const warning = VacuumSetting(
      entityId: 'button.floorslut_clear_warning',
      name: 'Clear Warning',
      kind: VacuumSettingKind.action,
      value: 'unknown',
    );
    const wifi = VacuumSetting(
      entityId: 'button.floorslut_reset_wifi',
      name: 'Reset WiFi',
      kind: VacuumSettingKind.action,
      value: 'unknown',
    );
    expect(brush.isConsumableReset, isTrue);
    expect(brush.consumableName, 'Main brush');
    expect(warning.isConsumableReset, isFalse);
    expect(wifi.isConsumableReset, isFalse);
  });

  test('pairs reset buttons with their life sensors', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    Map<String, Object?> state(String id, String value, [String? unit]) => {
      'entity_id': id,
      'state': value,
      'attributes': {'unit_of_measurement': ?unit},
    };
    final states = [
      {
        'entity_id': 'vacuum.floorslut',
        'state': 'docked',
        'attributes': {'friendly_name': 'FloorSlut'},
      },
      state('button.floorslut_reset_main_brush', 'unknown'),
      state('button.floorslut_reset_sensor', '2026-11-02T09:15:00+00:00'),
      state('button.floorslut_reset_filter', '2026-11-02T09:15:00+00:00'),
      state('sensor.floorslut_main_brush_left', '64', '%'),
      state('sensor.floorslut_main_brush_time_left', '192', 'h'),
      state('sensor.floorslut_sensor_dirty_left', '80', '%'),
      state('sensor.floorslut_sensor_dirty_time_left', '24', 'h'),
      state('sensor.floorslut_secondary_filter_left', '5', '%'),
    ];
    server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.add(jsonEncode({'type': 'auth_required'}));
      socket.listen((rawMessage) {
        final message =
            jsonDecode(rawMessage as String) as Map<String, dynamic>;
        if (message['type'] == 'auth') {
          socket.add(jsonEncode({'type': 'auth_ok'}));
          return;
        }
        socket.add(
          jsonEncode({
            'id': message['id'],
            'type': 'result',
            'success': true,
            'result': switch (message['type']) {
              'get_states' => states,
              'get_config' => {'location_name': 'Test Home'},
              'config/entity_registry/list' => [
                for (final item in states)
                  {'entity_id': item['entity_id'], 'device_id': 'robot'},
              ],
              _ => null,
            },
          }),
        );
      });
    });

    final client = HomeAssistantClient(
      'http://${server.address.address}:${server.port}',
      'test-token',
    );
    addTearDown(client.close);
    await client.connect();
    await client.fetchVacuums();

    final settings = {
      for (final setting in await client.fetchVacuumSettings(
        'vacuum.floorslut',
      ))
        setting.entityId: setting,
    };
    final brush = settings['button.floorslut_reset_main_brush']!;
    expect(brush.isConsumableReset, isTrue);
    expect(brush.available, isTrue, reason: 'a never-pressed button is usable');
    expect(brush.lifeLeft, 64);
    expect(brush.hoursLeft, 192);
    final sensor = settings['button.floorslut_reset_sensor']!;
    expect(sensor.lifeLeft, 80);
    expect(sensor.hoursLeft, 24);
    final filter = settings['button.floorslut_reset_filter']!;
    expect(filter.lifeLeft, isNull);
    expect(filter.hoursLeft, isNull);
  });
}

class _DelayedVacuumClient extends HomeAssistantClient {
  _DelayedVacuumClient()
    : super(
        'http://homeassistant.local:8123',
        'test-token',
        httpClient: MockClient((_) async => http.Response('[]', HttpStatus.ok)),
      );

  final serviceStarted = Completer<void>();
  final releaseService = Completer<void>();
  final roomsStarted = Completer<void>();
  final releaseRooms = Completer<void>();
  final settingWriteStarted = Completer<void>();
  final releaseSettingWrite = Completer<void>();
  final scheduleToggleStarted = Completer<void>();
  final releaseScheduleToggle = Completer<void>();
  final Map<String, Completer<List<VacuumSetting>>> settingFetches = {};
  String? serviceEntityId;
  String? roomsEntityId;

  @override
  Future<void> callVacuumService(
    String service,
    String entityId, {
    Map<String, Object?> data = const {},
  }) async {
    serviceEntityId = entityId;
    if (!serviceStarted.isCompleted) serviceStarted.complete();
    await releaseService.future;
  }

  @override
  Future<void> cleanVacuumSegments(
    String entityId,
    List<String> segmentIds,
  ) async {
    roomsEntityId = entityId;
    if (!roomsStarted.isCompleted) roomsStarted.complete();
    await releaseRooms.future;
  }

  @override
  Future<List<VacuumSetting>> fetchVacuumSettings(String vacuumEntityId) {
    return settingFetches
        .putIfAbsent(vacuumEntityId, Completer<List<VacuumSetting>>.new)
        .future;
  }

  @override
  Future<void> setVacuumSetting(VacuumSetting setting, Object? value) async {
    if (!settingWriteStarted.isCompleted) settingWriteStarted.complete();
    await releaseSettingWrite.future;
  }

  @override
  Future<void> setScrubbyScheduleEnabled(String entityId, bool enabled) async {
    if (!scheduleToggleStarted.isCompleted) scheduleToggleStarted.complete();
    await releaseScheduleToggle.future;
    throw Exception('toggle failed');
  }
}

class _SettingsTestState extends AppState {
  _SettingsTestState(this.settings, {this.deviceInfo})
    : super(secureStorage: const _FakeSecureStorage());

  final List<VacuumSetting> settings;
  final VacuumDeviceInfo? deviceInfo;

  @override
  List<VacuumSetting> get vacuumSettings => settings;

  @override
  VacuumDeviceInfo? deviceInfoForVacuum(String entityId) => deviceInfo;
}

class _FakeSecureStorage extends FlutterSecureStorage {
  const _FakeSecureStorage();

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {}
}
