import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:scrubby/core/app_state.dart';
import 'package:scrubby/core/home_assistant.dart';
import 'package:scrubby/screens/dashboard_shell.dart';
import 'package:scrubby/screens/login_screen.dart';
import 'package:scrubby/screens/history_page.dart';
import 'package:scrubby/theme.dart';

// Synthetic floor plan, never a real customer's map.
Uint8List _demoMap({bool editable = true}) => Uint8List.fromList(
  utf8.encode(
    jsonEncode({
      if (editable) 'saved_map_id': 32,
      'size': [0, 0, 0, 0, 32, 24, 50, 0],
      'data': {
        '1': [
          for (var y = 0; y < 12; y++) ...[0, y, 14],
        ],
        '2': [
          for (var y = 0; y < 16; y++) ...[14, y, 18],
        ],
        '3': [
          for (var y = 12; y < 24; y++) ...[0, y, 14],
        ],
        '4': [
          for (var y = 16; y < 24; y++) ...[14, y, 18],
        ],
      },
      'segments': [
        [1, 350, 300],
        [2, 1150, 400],
        [3, 350, 900],
        [4, 1150, 1000],
      ],
      'detected_carpets': [
        [1100, 0, 1600, 0, 1600, 800, 1100, 800],
      ],
    }),
  ),
);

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

AppState _buildState() {
  final state = AppState(secureStorage: const _FakeSecureStorage())
    ..startDemo();
  state.vacuums[0] = VacuumEntity(
    entityId: state.vacuums[0].entityId,
    name: 'FloorSlut',
    state: state.vacuums[0].state,
    battery: state.vacuums[0].battery,
    mapImage: _demoMap(),
    fanSpeed: 'Balanced',
    fanSpeeds: ['Quiet', 'Balanced', 'Turbo'],
  );

  state.schedules.addAll([
    const CleaningSchedule(
      id: 'demo-weekday',
      entityId: 'automation.scrubby_demo_weekday',
      title: 'Weekday morning',
      weekdays: [1, 2, 3, 4, 5],
      time: '09:00',
      vacuumEntityId: 'vacuum.orbit',
      enabled: true,
      fanSpeed: 'Balanced',
      segmentIds: ['1', '2', '3', '4'],
    ),
    const CleaningSchedule(
      id: 'demo-weekend',
      entityId: 'automation.scrubby_demo_weekend',
      title: 'Deep clean',
      weekdays: [6, 7],
      time: '13:00',
      vacuumEntityId: 'vacuum.orbit',
      enabled: true,
      fanSpeed: 'Turbo',
      segmentIds: [],
      cycles: 2,
    ),
  ]);

  for (final (title, body, category) in [
    (
      'Cleaning completed',
      'Whole home · 68 m² in 42 min',
      DreameNotificationCategory.cleanup,
    ),
    (
      'Mop pads washed',
      'Ready for the next clean',
      DreameNotificationCategory.information,
    ),
    (
      'Filter maintenance',
      'Check the dust filter',
      DreameNotificationCategory.consumable,
    ),
  ]) {
    state.notificationHistory.add(
      VacuumNotificationRecord(
        category: category,
        entityId: 'vacuum.orbit',
        title: title,
        body: body,
        createdAt: DateTime(2026, 8, 6, 9, 12),
      ),
    );
  }
  return state;
}

Future<void> _takeScreenshot({
  required IntegrationTestWidgetsFlutterBinding binding,
  required WidgetTester tester,
  required String screenshotName,
}) async {
  await tester.pumpAndSettle();
  final supportsScreenshot =
      kIsWeb || defaultTargetPlatform == TargetPlatform.android;
  if (!supportsScreenshot) return;
  if (!kIsWeb) await binding.convertFlutterSurfaceToImage();
  await tester.pumpAndSettle();
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pumpAndSettle();
  await binding.takeScreenshot(screenshotName);
}

Future<void> _tapDashboardTab(WidgetTester tester, int tab) async {
  final labels = switch (tab) {
    0 => const ['Home', 'Overview'],
    1 => const ['Schedule', 'Schedules'],
    2 => const ['Rooms'],
    _ => throw ArgumentError.value(tab, 'tab'),
  };
  final label = labels.firstWhere(
    (candidate) => find.text(candidate).evaluate().isNotEmpty,
  );
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

Future<void> _pumpDashboard(
  WidgetTester tester,
  AppState state, {
  int tab = 0,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(),
      home: TickerMode(
        enabled: !state.vacuum.isCleaning,
        child: DashboardShell(state: state),
      ),
    ),
  );
  await tester.pumpAndSettle();
  if (tab != 0) await _tapDashboardTab(tester, tab);
}

const _only = String.fromEnvironment('SCREENSHOT_ONLY');

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => FlutterSecureStorage.setMockInitialValues({}));
  final full = kIsWeb && Uri.base.queryParameters['gallery'] == 'full';

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> settings(WidgetTester tester, AppState state) async {
    await tap(tester, find.text(state.vacuum.name).last);
  }

  Future<void> map(WidgetTester tester) async {
    final preview = find.byKey(const ValueKey('home-map-preview'));
    await tester.ensureVisible(preview);
    // Tap the edge rather than a room label, which opens its rename dialog.
    final rect = tester.getRect(preview);
    await tester.tapAt(rect.topLeft + const Offset(18, 18));
    await tester.pumpAndSettle();
    expect(find.text('Edit map'), findsOneWidget);
  }

  void scene(
    String name,
    Future<void> Function(WidgetTester, AppState) open, {
    int? store,
    int tab = 0,
    void Function(AppState)? configure,
  }) {
    if (!full && store == null) return;
    testWidgets(name, (tester) async {
      final state = _buildState();
      configure?.call(state);
      addTearDown(state.dispose);
      await _pumpDashboard(tester, state, tab: tab);
      await open(tester, state);
      await _takeScreenshot(
        binding: binding,
        tester: tester,
        screenshotName: full ? 'full-$name' : '${store}_en-US',
      );
      await tester.pumpWidget(const SizedBox.shrink());
    }, skip: _only.isNotEmpty && _only != name);
  }

  scene('home', (tester, state) async {}, store: 1);
  scene('schedules', (tester, state) async {}, tab: 1, store: 2);
  scene('rooms', (tester, state) async {}, tab: 2, store: 3);
  scene('settings', settings, store: 4);
  scene('map-editor', (tester, state) => map(tester), store: 5);
  scene(
    'history',
    (tester, state) => tap(tester, find.text('Today at a glance')),
    store: 6,
  );
  scene(
    'schedule-create',
    (tester, state) => tap(tester, find.text('New schedule')),
    tab: 1,
    store: 7,
  );
  scene(
    'notifications',
    (tester, state) => tap(tester, find.text('Notification history')),
    store: 8,
  );
  scene(
    'schedule-edit',
    (tester, state) => tap(tester, find.text('Weekday morning')),
    tab: 1,
  );
  scene(
    'schedule-delete',
    (tester, state) => tap(tester, find.byTooltip('Delete schedule').first),
    tab: 1,
  );
  scene('room-selection', (tester, state) async {
    await tap(tester, find.text('Kitchen'));
    await tap(tester, find.text('Living room'));
    await tester.ensureVisible(find.text('Kitchen'));
    await tester.pumpAndSettle();
  }, tab: 2);
  scene('suction-picker', (tester, state) => tap(tester, find.text('Suction')));
  scene('map-rename', (tester, state) async {
    await map(tester);
    await tap(tester, find.text('Bedroom', findRichText: true));
  });
  scene('map-split', (tester, state) async {
    await map(tester);
    await tap(tester, find.text('Split by carpet'));
  });
  scene('map-merge', (tester, state) async {
    await map(tester);
    await tap(tester, find.text('Merge'));
  });
  scene('vacuum-rename', (tester, state) async {
    await settings(tester, state);
    await tap(tester, find.byKey(const ValueKey('edit-vacuum-name')));
  });
  Future<void> searchSettings(WidgetTester tester, String query) async {
    final field = tester.widget<TextField>(find.byType(TextField).first);
    field.controller!.text = query;
    field.onChanged!(query);
    await tester.pumpAndSettle();
  }

  scene('settings-search', (tester, state) async {
    await settings(tester, state);
    await searchSettings(tester, 'carpet');
    expect(find.text('Carpet cleaning mode'), findsOneWidget);
    expect(find.text('Cleaning mode'), findsNothing);
  });
  scene('settings-search-empty', (tester, state) async {
    await settings(tester, state);
    await searchSettings(tester, 'no matching setting');
    expect(find.text('No settings found'), findsOneWidget);
  });
  scene('settings-carpet-picker', (tester, state) async {
    await settings(tester, state);
    await tap(tester, find.text('Intensive'));
  });
  scene('logout-confirmation', (tester, state) async {
    final mobile = find.byTooltip('Disconnect');
    await tap(
      tester,
      mobile.evaluate().isNotEmpty
          ? mobile.first
          : find.text('Disconnect').first,
    );
  });
  for (final metric in HistoryMetric.values.where(
    (m) => m != HistoryMetric.overview,
  )) {
    scene('history-${metric.name}', (tester, state) async {
      await tap(tester, find.text('Today at a glance'));
      await tap(
        tester,
        find.text(switch (metric) {
          HistoryMetric.travelled => 'Travelled',
          HistoryMetric.cleaned => 'Cleaned',
          HistoryMetric.runTime => 'Run time',
          _ => 'Overview',
        }),
      );
    });
  }

  scene(
    'vacuum-picker',
    (tester, state) => tap(tester, find.byTooltip('Select vacuum')),
  );
  scene(
    'home-cleaning',
    (tester, state) async {},
    configure: (state) =>
        state.vacuums[0] = state.vacuum.copyWith(state: 'cleaning'),
  );
  scene(
    'home-paused',
    (tester, state) async {},
    configure: (state) =>
        state.vacuums[0] = state.vacuum.copyWith(state: 'paused'),
  );
  scene(
    'home-offline',
    (tester, state) async {},
    configure: (state) {
      state.isDemo = false;
      state.connectionStatus = HomeAssistantConnectionStatus.offline;
    },
  );
  scene(
    'map-read-only',
    (tester, state) async {
      final preview = find.byKey(const ValueKey('home-map-preview'));
      await tester.ensureVisible(preview);
      await tester.tapAt(
        tester.getRect(preview).topLeft + const Offset(18, 18),
      );
      await tester.pumpAndSettle();
      expect(find.text('${state.vacuum.name} map'), findsOneWidget);
    },
    configure: (state) {
      state.vacuums[0] = VacuumEntity(
        entityId: state.vacuum.entityId,
        name: state.vacuum.name,
        state: 'docked',
        battery: 86,
        fanSpeed: 'Balanced',
        mapImage: _demoMap(editable: false),
      );
    },
  );
  scene(
    'notifications-empty',
    (tester, state) => tap(tester, find.text('Notification history')),
    configure: (state) => state.notificationHistory.clear(),
  );
  scene('schedule-time-picker', (tester, state) async {
    await tap(tester, find.text('New schedule'));
    await tap(tester, find.text('Start time'));
  }, tab: 1);
  scene(
    'schedules-empty',
    (tester, state) async {},
    tab: 1,
    configure: (state) => state.schedules.clear(),
  );
  scene('rooms-cleaning-mode', (tester, state) async {
    await tap(tester, find.byKey(const ValueKey('manual-cleaning-mode')));
  }, tab: 2);
  scene('rooms-selected-controls', (tester, state) async {
    await tap(tester, find.text('Kitchen'));
    await tap(tester, find.text('Living room'));
    await tester.ensureVisible(find.text('Clean 2 rooms'));
  }, tab: 2);
  scene(
    'settings-empty',
    (tester, state) => settings(tester, state),
    configure: (state) {
      state.vacuums[1] = state.vacuums[1].copyWith(state: 'docked');
      state.selectedVacuum = 1;
    },
  );

  if (full) {
    testWidgets('login', (tester) async {
      final state = AppState(secureStorage: const _FakeSecureStorage());
      addTearDown(state.dispose);
      state.isInitialized = true;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(),
          home: LoginScreen(key: const ValueKey('login'), state: state),
        ),
      );
      await _takeScreenshot(
        binding: binding,
        tester: tester,
        screenshotName: 'full-login',
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
