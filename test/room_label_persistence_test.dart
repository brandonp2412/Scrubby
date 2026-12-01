import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scrubby/core/app_state.dart';
import 'package:scrubby/core/home_assistant.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('room labels persist by segment and robot IDs across restart', () async {
    FlutterSecureStorage.setMockInitialValues({});
    const robots = [
      VacuumEntity(
        entityId: 'vacuum.a',
        name: 'A',
        state: 'docked',
        battery: 80,
      ),
      VacuumEntity(
        entityId: 'vacuum.b',
        name: 'B',
        state: 'docked',
        battery: 80,
      ),
    ];
    final first = AppState()..vacuums = robots.toList();
    await first.initialize();
    await first.addMapRoomLabel('Kitchen', '1');
    await first.addMapRoomLabel('Bedroom', '4');
    await first.addMapRoomLabel('Guest bedroom', '4');
    first.selectedVacuum = 1;
    await first.addMapRoomLabel('Hall', '4');
    first.dispose();

    final raw = await const FlutterSecureStorage().read(key: 'map_room_labels');
    final stored = jsonDecode(raw!) as Map<String, dynamic>;
    expect(stored['vacuum.a'], hasLength(2));
    final second = AppState()..vacuums = robots.toList();
    addTearDown(second.dispose);
    await second.initialize();
    expect(second.mapRoomLabels.map((label) => label.segmentId), ['1', '4']);
    expect(second.mapRoomLabels.map((label) => label.name), [
      'Kitchen',
      'Guest bedroom',
    ]);
    second.selectedVacuum = 1;
    expect(second.mapRoomLabels.single.name, 'Hall');
  });
}
