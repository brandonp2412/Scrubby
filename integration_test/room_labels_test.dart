import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:scrubby/core/app_state.dart';
import 'package:scrubby/core/home_assistant.dart';
import 'package:scrubby/screens/home_page.dart';

class _Fixture extends AppState {
  List<VacuumSegment> rooms = const [
    VacuumSegment(id: '1', name: 'Room 1'),
    VacuumSegment(id: '2', name: 'Room 2'),
    VacuumSegment(id: '4', name: 'Room 4'),
  ];
  @override
  List<VacuumSegment> get vacuumSegments => rooms;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('room identity survives rename, reorder and map refresh', (
    tester,
  ) async {
    final state = _Fixture()..startDemo();
    addTearDown(state.dispose);
    state.mapRoomLabels.removeWhere((label) => label.segmentId != '1');
    final map = utf8.encode(
      jsonEncode({
        'size': [0, 0, 0, 0, 6, 3, 50, 0],
        'data': {
          '1': [0, 0, 2, 0, 1, 2, 0, 2, 2],
          '2': [2, 0, 2, 2, 1, 2, 2, 2, 2],
          '4': [4, 0, 2, 4, 1, 2, 4, 2, 2],
        },
        'segments': [
          [1, 50, 75],
          [2, 150, 75],
          [4, 250, 75],
        ],
      }),
    );
    state.vacuums = [
      VacuumEntity(
        entityId: state.vacuum.entityId,
        name: 'Fixture',
        state: 'docked',
        battery: 80,
        mapImage: Uint8List.fromList(map),
      ),
    ];
    final boundary = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          home: Scaffold(
            body: HomePage(state: state, onOpenSettings: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final openMap = find.byKey(const ValueKey('home-map-preview'));
    await tester.ensureVisible(openMap);
    await tester.tap(openMap);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Name a room'), findsNothing);

    Future<void> rename(String from, String to) async {
      await tester.tap(find.text(from));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        from,
      );
      await tester.enterText(find.byType(TextField), to);
      await tester.tap(find.text('Save name'));
      await tester.pumpAndSettle();
    }

    await rename('Room 4', 'Bedroom');
    Future<void> capture(String name) async {
      final output = Platform.environment['ROOM_LABEL_EVIDENCE'];
      if (output == null) return;
      await tester.runAsync(() async {
        final image =
            await (boundary.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary)
                .toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File(
          '$output/$name.png',
        ).writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }

    await capture('saved');
    await rename('Bedroom', 'Guest bedroom');
    state.rooms = state.rooms.reversed.toList();
    state.vacuums[0] = VacuumEntity(
      entityId: state.vacuum.entityId,
      name: 'Fixture',
      state: 'docked',
      battery: 80,
      mapImage: Uint8List.fromList(map),
    );
    state.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('Guest bedroom'), findsOneWidget);
    expect(find.text('Kitchen'), findsOneWidget);
    await capture('reordered');
    await rename('Room 2', 'Hall');
    await rename('Guest bedroom', 'Bedroom');
    expect(state.mapRoomLabels, hasLength(3));
    expect(
      state.mapRoomLabels.singleWhere((label) => label.segmentId == '4').name,
      'Bedroom',
    );
  });
}
