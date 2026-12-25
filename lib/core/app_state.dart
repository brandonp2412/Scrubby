import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'home_assistant.dart';
import 'map_edit.dart';
import 'notifications.dart';
import '../logging.dart';

class CleaningSchedule {
  const CleaningSchedule({
    required this.id,
    required this.entityId,
    required this.title,
    required this.weekdays,
    required this.time,
    required this.vacuumEntityId,
    this.enabled = true,
    this.fanSpeed,
    this.settings = const [],
    this.segmentIds = const [],
    this.cycles = 1,
  });

  final String id;
  final String entityId;
  final String title;
  final List<int> weekdays;
  final String time;
  final String vacuumEntityId;
  final bool enabled;
  final String? fanSpeed;
  final List<VacuumSetting> settings;
  final List<String> segmentIds;
  final int cycles;

  String get days {
    if (weekdays.length == 7) return 'EVERY DAY';
    const names = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];
    return weekdays.map((day) => names[day - 1]).join(' · ');
  }

  CleaningSchedule copyWith({bool? enabled, String? entityId}) =>
      CleaningSchedule(
        id: id,
        entityId: entityId ?? this.entityId,
        title: title,
        weekdays: weekdays,
        time: time,
        vacuumEntityId: vacuumEntityId,
        enabled: enabled ?? this.enabled,
        fanSpeed: fanSpeed,
        settings: settings,
        segmentIds: segmentIds,
        cycles: cycles,
      );

  factory CleaningSchedule.fromHomeAssistant(HomeAssistantSchedule schedule) =>
      CleaningSchedule(
        id: schedule.id,
        entityId: schedule.entityId,
        title: schedule.title,
        weekdays: schedule.weekdays,
        time: schedule.time,
        vacuumEntityId: schedule.vacuumEntityId,
        enabled: schedule.enabled,
        fanSpeed: schedule.fanSpeed,
        settings: schedule.settings,
        segmentIds: schedule.segmentIds,
        cycles: schedule.cycles,
      );
}

class MapRoomLabel {
  const MapRoomLabel({
    required this.id,
    required this.name,
    required this.segmentId,
  });

  final String id;
  final String name;
  final String segmentId;

  MapRoomLabel copyWith({String? name, String? segmentId}) => MapRoomLabel(
    id: id,
    name: name ?? this.name,
    segmentId: segmentId ?? this.segmentId,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'segment_id': segmentId,
  };

  factory MapRoomLabel.fromJson(Map<String, dynamic> json) => MapRoomLabel(
    id: json['id'] as String,
    name: json['name'] as String,
    segmentId: json['segment_id'].toString(),
  );
}

class VacuumNotificationRecord {
  const VacuumNotificationRecord({
    required this.category,
    required this.entityId,
    required this.title,
    required this.body,
    required this.createdAt,
    this.source,
    this.messageId,
  });

  final DreameNotificationCategory category;
  final String entityId;
  final String title;
  final String body;
  final DateTime createdAt;
  final String? source;
  final String? messageId;

  VacuumNotificationRecord withMessageId(String messageId) =>
      VacuumNotificationRecord(
        category: category,
        entityId: entityId,
        title: title,
        body: body,
        createdAt: createdAt,
        source: source,
        messageId: messageId,
      );

  /// Home Assistant's persistent notification UI stores notifications in a
  /// map keyed by notification ID. Dreame's non-cleanup events represent those
  /// persistent conditions, so an identical condition should occupy one row.
  String? get persistentIdentity =>
      category == DreameNotificationCategory.cleanup
      ? null
      : [category.name, entityId, title, body].join('\u0000');

  bool get isObsoleteTemporaryMapClear {
    final normalizedBody = body.toLowerCase().replaceAll(
      RegExp(r'[^a-z0-9]+'),
      '',
    );
    if (normalizedBody == 'replacetemporarymap') return true;
    return title.toLowerCase() == 'map needs attention' &&
        normalizedBody.contains('anewtemporarymapisready') &&
        normalizedBody.contains('saveitdiscarditorreplace');
  }

  Map<String, Object> toJson() => {
    'category': category.name,
    'entity_id': entityId,
    'title': title,
    'body': body,
    'created_at': createdAt.toIso8601String(),
    'source': ?source,
    'message_id': ?messageId,
  };

  factory VacuumNotificationRecord.fromJson(Map<String, dynamic> json) {
    final category = DreameNotificationCategory.values.firstWhere(
      (value) => value.name == json['category'],
      orElse: () => DreameNotificationCategory.information,
    );
    return VacuumNotificationRecord(
      category: category,
      entityId: json['entity_id']?.toString() ?? '',
      title: json['title']?.toString() ?? 'Robot information',
      body: json['body']?.toString() ?? '',
      createdAt:
          DateTime.tryParse(json['created_at']?.toString() ?? '') ??
          DateTime.now(),
      source: json['source']?.toString(),
      messageId: json['message_id']?.toString(),
    );
  }
}

class AppState extends ChangeNotifier {
  AppState({
    FlutterSecureStorage? secureStorage,
    VacuumNotificationPresenter? notificationPresenter,
  }) : _secureStorage = secureStorage ?? const FlutterSecureStorage(),
       _notificationPresenter =
           notificationPresenter ?? LocalVacuumNotificationPresenter.instance;

  static const _urlKey = 'home_assistant_url';
  static const _tokenKey = 'home_assistant_token';
  static const _roomLabelsKey = 'map_room_labels';
  static const _vacuumNamesKey = 'vacuum_display_names';
  static const _notificationVacuumNamesKey = 'notification_vacuum_names';
  static const _scheduleOrderKey = 'schedule_order';
  static const _notificationHistoryKey = 'notification_history';
  static const _mapCacheKey = 'vacuum_map_cache';
  Future<void> _mapCacheWrite = Future<void>.value();
  String? _lastMapCache;
  final _mapRevision = ValueNotifier<int>(0);
  Listenable get mapUpdates => _mapRevision;
  final _encodedMapFrames = Expando<String>();
  Map<String, Map<String, Uint8List>>? _lastCacheFrames;
  List<(String, String, String?)>? _lastCacheRobots;
  String? _lastCacheHome;
  String? _lastCacheUrl;
  Timer? _restoreRetry;
  int _restoreGeneration = 0;
  bool _disposed = false;
  final FlutterSecureStorage _secureStorage;
  final VacuumNotificationPresenter _notificationPresenter;
  HomeAssistantClient? _client;

  @visibleForTesting
  void setClientForTesting(HomeAssistantClient client) => _client = client;

  StreamSubscription<List<VacuumEntity>>? _vacuumSubscription;
  StreamSubscription<DreameNotification>? _notificationSubscription;
  StreamSubscription<DreameInbox>? _inboxSubscription;
  Future<void> _inboxQueue = Future<void>.value();
  StreamSubscription<HomeAssistantConnectionStatus>? _connectionSubscription;
  Future<void> _lifecycleTransition = Future<void>.value();
  List<VacuumEntity> vacuums = [];
  int selectedVacuum = 0;
  String homeName = 'Home';
  bool isDemo = false;
  HomeAssistantConnectionStatus connectionStatus =
      HomeAssistantConnectionStatus.connected;
  bool get isOffline =>
      !isDemo && connectionStatus == HomeAssistantConnectionStatus.offline;
  bool isBusy = false;
  bool isInitialized = false;
  String? savedUrl;
  String? restoreError;
  final Map<String, List<MapRoomLabel>> _mapRoomLabels = {};
  final Map<String, String> _vacuumNames = {};
  final Map<String, List<VacuumSegment>> _vacuumSegments = {};
  final Map<String, List<VacuumSetting>> _vacuumSettings = {};
  final Map<String, VacuumDeviceInfo> _vacuumDeviceInfo = {};
  final Map<String, SegmentCleaningCapability> _segmentCleaningCapabilities =
      {};
  String? roomCapabilityError;
  bool settingsLoading = false;
  String? settingsError;
  int _settingsRefreshGeneration = 0;
  final Set<String> busySettingIds = {};
  final List<VacuumNotificationRecord> notificationHistory = [];

  final List<CleaningSchedule> schedules = [];
  bool schedulesLoading = false;
  String? scheduleError;
  final Set<String> busyScheduleIds = {};

  VacuumEntity get vacuum => vacuums[selectedVacuum];
  List<MapRoomLabel> get mapRoomLabels =>
      _mapRoomLabels.putIfAbsent(vacuum.entityId, () => []);
  List<VacuumSegment> get vacuumSegments =>
      _vacuumSegments[vacuum.entityId] ?? const [];
  List<VacuumSetting> get vacuumSettings =>
      _vacuumSettings[vacuum.entityId] ?? const [];
  List<VacuumSetting> settingsForVacuum(String entityId) =>
      _vacuumSettings[entityId] ?? const [];
  VacuumDeviceInfo? deviceInfoForVacuum(String entityId) =>
      _vacuumDeviceInfo[entityId];
  SegmentCleaningCapability? segmentCleaningCapabilityFor(String entityId) =>
      _segmentCleaningCapabilities[entityId];
  List<VacuumSegment> segmentsForVacuum(String entityId) =>
      _vacuumSegments[entityId] ?? const [];
  String segmentNameFor(String entityId, VacuumSegment segment) {
    final pending = pendingRoomName(entityId, segment.id);
    if (pending != null) return pending;
    final labels = _mapRoomLabels[entityId] ?? const [];
    final match = labels.where((label) => label.segmentId == segment.id);
    return match.isEmpty ? segment.name : match.first.name;
  }

  String scheduleRooms(CleaningSchedule schedule) {
    if (schedule.segmentIds.isEmpty) return 'Whole home';
    final labelsBySegment = {
      for (final label in _mapRoomLabels[schedule.vacuumEntityId] ?? const [])
        if (label.segmentId != null) label.segmentId!: label.name,
    };
    final segmentsById = {
      for (final segment
          in _vacuumSegments[schedule.vacuumEntityId] ?? const [])
        segment.id: segment.name,
    };
    final names = schedule.segmentIds
        .map((id) => labelsBySegment[id] ?? segmentsById[id] ?? 'Room $id')
        .toList(growable: false);
    if (names.length <= 2) return names.join(', ');
    return '${names.take(2).join(', ')} +${names.length - 2}';
  }

  Future<void> initialize() async {
    talker.info('Restoring saved Scrubby session');
    try {
      final credentials = await _secureStorage.readAll();
      savedUrl = credentials[_urlKey];
      final token = credentials[_tokenKey];
      _restoreRoomLabels(credentials[_roomLabelsKey]);
      _restoreVacuumNames(credentials[_vacuumNamesKey]);
      await _restoreNotificationHistory(credentials[_notificationHistoryKey]);
      if (savedUrl != null && token != null) {
        final cached = _decodeMapCache(credentials[_mapCacheKey], savedUrl!);
        if (cached.isNotEmpty) {
          talker.info('Restored vacuum dashboard from the map cache');
          vacuums = cached.map(_withDisplayName).toList();
          homeName = _cachedHomeName(credentials[_mapCacheKey]);
          connectionStatus = HomeAssistantConnectionStatus.offline;
          isInitialized = true;
          notifyListeners();
          unawaited(
            _restoreCachedSession(savedUrl!, token, ++_restoreGeneration),
          );
        } else {
          await login(savedUrl!, token, persist: false);
        }
      }
    } catch (error, stackTrace) {
      if (error is HomeAssistantAuthenticationException) {
        talker.warning(
          'Saved Home Assistant session expired; sign-in required',
        );
        await _secureStorage.delete(key: _tokenKey);
        restoreError =
            'Your Home Assistant session has expired. Enter a new access token to reconnect.';
      } else {
        talker.handle(
          error,
          stackTrace,
          'Could not restore saved Scrubby session',
        );
        restoreError =
            'Could not restore the saved connection. Please reconnect.';
      }
    } finally {
      isInitialized = true;
      notifyListeners();
    }
  }

  Future<void> login(String url, String token, {bool persist = true}) async {
    if (persist) {
      ++_restoreGeneration;
      _restoreRetry?.cancel();
    }
    final generation = _restoreGeneration;
    talker.info('Connecting to Home Assistant');
    final normalizedUrl = url.trim().replaceFirst(RegExp(r'/$'), '');
    await _mapCacheWrite;
    final sameAccount =
        !persist ||
        (await _secureStorage.read(key: _urlKey) == normalizedUrl &&
            await _secureStorage.read(key: _tokenKey) == token.trim());
    final cache = sameAccount
        ? await _secureStorage.read(key: _mapCacheKey)
        : null;
    final cachedFrames = _decodeMapFrames(cache, normalizedUrl);
    final cachedVacuums = _decodeMapCache(
      cache,
      normalizedUrl,
      frames: cachedFrames,
    );
    final client = HomeAssistantClient(
      url,
      token.trim(),
      cachedMapFrames: cachedFrames,
      cachedMapIdentities: {
        for (final vacuum in cachedVacuums)
          if (vacuum.mapIdentity != null) vacuum.entityId: vacuum.mapIdentity!,
      },
    );
    try {
      final location = await client.connect();
      var entities = await client.fetchVacuums();
      if (_disposed || generation != _restoreGeneration) {
        await client.close();
        return;
      }
      if (entities.isEmpty) {
        throw Exception('Connected, but no vacuum entities were found.');
      }
      // Download the map while credentials and notification state are saved.
      client.refreshMaps();
      if (persist) {
        if (!sameAccount) {
          await _mapCacheWrite;
          await _secureStorage.delete(key: _mapCacheKey);
          _lastMapCache = null;
        }
        await _secureStorage.write(key: _urlKey, value: client.baseUrl);
        await _secureStorage.write(key: _tokenKey, value: token.trim());
      }
      await _secureStorage.write(
        key: _notificationVacuumNamesKey,
        value: jsonEncode({
          for (final entity in entities)
            entity.entityId: _vacuumNames[entity.entityId] ?? entity.name,
        }),
      );
      await _vacuumSubscription?.cancel();
      await _stopListeningForNotifications();
      await _connectionSubscription?.cancel();
      await _client?.close();
      if (_disposed || generation != _restoreGeneration) {
        await client.close();
        return;
      }
      _client = client;
      _vacuumSubscription = client.vacuumUpdates.listen(_applyVacuumUpdate);
      _listenForNotifications(client);
      _connectionSubscription = client.connectionUpdates.listen(
        _updateConnectionStatus,
      );
      // Include any frame that completed before the subscription was attached.
      entities = await client.fetchVacuums();
      connectionStatus = client.connectionStatus;
      homeName = location;
      final previousId = !persist && vacuums.isNotEmpty
          ? vacuum.entityId
          : null;
      vacuums = entities.map(_withDisplayName).toList(growable: false);
      _saveMapCache(client.baseUrl, vacuums);
      final index = vacuums.indexWhere((v) => v.entityId == previousId);
      selectedVacuum = index < 0 ? 0 : index;
      isDemo = false;
      savedUrl = client.baseUrl;
      restoreError = null;
      // Show the vacuum state as soon as the WebSocket is ready.
      // Maps, rooms, settings and schedules are optional for the first frame.
      notifyListeners();
      unawaited(_loadOptionalVacuumData(client));
      unawaited(_notificationPresenter.requestPermissions());
      if (!identical(_client, client)) return;
      talker.info(
        'Connected to Home Assistant with ${entities.length} vacuums',
      );
    } catch (error, stackTrace) {
      talker.handle(error, stackTrace, 'Home Assistant login failed');
      await client.close();
      rethrow;
    }
  }

  Future<void> _loadOptionalVacuumData(HomeAssistantClient client) async {
    try {
      await _loadVacuumSegments();
      if (!identical(_client, client)) return;
      notifyListeners();
      await refreshVacuumSettings();
      if (!identical(_client, client)) return;
      await refreshSchedules();
    } catch (error, stackTrace) {
      if (identical(_client, client)) {
        talker.handle(
          error,
          stackTrace,
          'Could not finish optional vacuum setup',
        );
      }
    }
  }

  void _applyVacuumUpdate(List<VacuumEntity> updated) {
    if (updated.isEmpty) return;
    final previous = vacuums;
    final selectedId = previous.isEmpty ? null : vacuum.entityId;
    final next = updated.map(_withDisplayName).toList(growable: false);
    final controlsChanged =
        previous.length != next.length ||
        !List.generate(
          next.length,
          (i) => i,
        ).every((i) => previous[i].sameControls(next[i]));
    final matchingIndex = selectedId == null
        ? -1
        : next.indexWhere((item) => item.entityId == selectedId);
    selectedVacuum = matchingIndex >= 0 ? matchingIndex : 0;
    vacuums = next;
    final client = _client;
    if (client != null) _saveMapCache(client.baseUrl, vacuums);
    if (controlsChanged) {
      notifyListeners();
    } else {
      final old = previous[selectedVacuum];
      final current = next[selectedVacuum];
      if (!identical(old.mapImage, current.mapImage) ||
          old.mapIdentity != current.mapIdentity ||
          old.mapPositionFresh != current.mapPositionFresh ||
          (current.mapImage == null && old.mapLoading != current.mapLoading)) {
        _mapRevision.value++;
      }
    }
  }

  String _cachedHomeName(String? raw) {
    try {
      return (jsonDecode(raw!) as Map)['home'] as String? ?? 'Home';
    } catch (_) {
      return 'Home';
    }
  }

  Map<String, Map<String, Uint8List>> _decodeMapFrames(
    String? raw,
    String url,
  ) {
    if (raw == null) return {};
    try {
      final data = jsonDecode(raw) as Map;
      if (data['url'] != url) return {};
      final frames = <String, Map<String, Uint8List>>{};
      if (data['version'] == 3) {
        for (final robot in (data['frames'] as Map).entries) {
          frames[robot.key as String] = {
            for (final frame in (robot.value as Map).entries)
              frame.key as String: base64Decode(frame.value as String),
          };
        }
      } else if (data['version'] == 2) {
        for (final item in (data['robots'] as List).whereType<Map>()) {
          if (item['image'] is String && item['identity'] is String) {
            frames[item['id'] as String] = {
              item['identity'] as String: base64Decode(item['image'] as String),
            };
          }
        }
      }
      return frames;
    } catch (error, stackTrace) {
      talker.handle(error, stackTrace, 'Could not restore cached map frames');
      return {};
    }
  }

  List<VacuumEntity> _decodeMapCache(
    String? raw,
    String url, {
    Map<String, Map<String, Uint8List>>? frames,
  }) {
    if (raw == null) return [];
    try {
      final data = jsonDecode(raw) as Map;
      if (data['url'] != url || ![2, 3].contains(data['version'])) return [];
      frames ??= _decodeMapFrames(raw, url);
      if (frames.isEmpty) return [];
      return [
        for (final item in (data['robots'] as List).whereType<Map>())
          VacuumEntity(
            entityId: item['id'] as String,
            name: item['name'] as String,
            state: 'unknown',
            battery: null,
            mapIdentity: item['identity'] as String?,
            mapImage: frames[item['id']]?[item['identity']],
          ),
      ];
    } catch (error, stackTrace) {
      talker.handle(error, stackTrace, 'Could not restore cached maps');
      return [];
    }
  }

  Future<void> _restoreCachedSession(
    String url,
    String token,
    int generation,
  ) async {
    try {
      await login(url, token, persist: false);
    } catch (error) {
      if (_disposed || generation != _restoreGeneration) return;
      if (error is HomeAssistantAuthenticationException) {
        await _secureStorage.delete(key: _tokenKey);
        await _secureStorage.delete(key: _mapCacheKey);
        vacuums = [];
        restoreError =
            'Your Home Assistant session has expired. Enter a new access token to reconnect.';
        notifyListeners();
        return;
      }
      _restoreRetry = Timer(const Duration(seconds: 5), () {
        if (!_disposed && generation == _restoreGeneration) {
          unawaited(_restoreCachedSession(url, token, generation));
        }
      });
    }
  }

  void _saveMapCache(String url, List<VacuumEntity> entities) {
    final frames = _client?.cachedMapFrames;
    if (frames == null || frames.isEmpty) return;
    final robots = [
      for (final entity in entities)
        (entity.entityId, entity.name, entity.mapIdentity),
    ];
    final oldFrames = _lastCacheFrames;
    if (_lastMapCache != null &&
        _lastCacheUrl == url &&
        _lastCacheHome == homeName &&
        listEquals(_lastCacheRobots, robots) &&
        oldFrames != null &&
        oldFrames.length == frames.length &&
        frames.entries.every((robot) {
          final old = oldFrames[robot.key];
          return old != null &&
              old.length == robot.value.length &&
              robot.value.entries.every(
                (frame) => identical(old[frame.key], frame.value),
              );
        })) {
      return;
    }
    _lastCacheFrames = {
      for (final robot in frames.entries) robot.key: Map.of(robot.value),
    };
    _lastCacheRobots = robots;
    _lastCacheHome = homeName;
    _lastCacheUrl = url;
    final encoded = jsonEncode({
      'version': 3,
      'url': url,
      'home': homeName,
      'robots': [
        for (final entity in entities)
          {
            'id': entity.entityId,
            'name': entity.name,
            'identity': entity.mapIdentity,
          },
      ],
      'frames': {
        for (final robot in frames.entries)
          robot.key: {
            for (final frame in robot.value.entries)
              frame.key: _encodedMapFrames[frame.value] ??= base64Encode(
                frame.value,
              ),
          },
      },
    });
    if (encoded == _lastMapCache) return;
    _lastMapCache = encoded;
    // Serialize complete snapshots so older frames cannot overwrite newer ones.
    _mapCacheWrite = _mapCacheWrite.then((_) async {
      try {
        await _secureStorage.write(key: _mapCacheKey, value: encoded);
      } catch (error, stackTrace) {
        _lastMapCache = null;
        talker.handle(error, stackTrace, 'Could not cache vacuum maps');
      }
    });
  }

  void _listenForNotifications(HomeAssistantClient client) {
    _notificationSubscription = client.notificationUpdates.listen(
      _showNotification,
    );
    _inboxSubscription = client.inboxUpdates.listen(_queueInbox);
    // The inbox usually arrives while connecting, before this subscription.
    client.inboxes.toList().forEach(_queueInbox);
  }

  void _queueInbox(DreameInbox inbox) {
    _inboxQueue = _inboxQueue.then(
      (_) => deliverInboxMessages(
        _secureStorage,
        inbox,
        (message) async => _showNotification(message),
      ),
    );
  }

  Future<void> _stopListeningForNotifications() async {
    final notifications = _notificationSubscription;
    final inboxes = _inboxSubscription;
    _notificationSubscription = null;
    _inboxSubscription = null;
    await notifications?.cancel();
    await inboxes?.cancel();
    await _inboxQueue;
  }

  void _showNotification(DreameNotification notification) {
    final now = DateTime.now();
    final match = notificationHistory.indexWhere(
      (item) => isRecordedVacuumNotification(
        notification,
        source: item.source,
        recordMessageId: item.messageId,
        entityId: item.entityId,
        category: item.category,
        title: item.title,
        body: item.body,
        createdAt: item.createdAt,
        now: now,
      ),
    );
    final messageId = notification.messageId;
    if (match >= 0) {
      final item = notificationHistory[match];
      if (messageId != null && item.messageId == null) {
        notificationHistory[match] = item.withMessageId(messageId);
        unawaited(_persistNotificationHistory());
      }
      return;
    }
    talker.info('Received ${notification.category.name} vacuum notification');
    final record = VacuumNotificationRecord(
      category: notification.category,
      entityId: notification.entityId,
      title: notification.title,
      body: notification.body,
      createdAt: notification.sentAt?.toLocal() ?? now,
      source: notification.source,
      messageId: messageId,
    );
    final persistentIdentity = record.persistentIdentity;
    if (persistentIdentity != null) {
      notificationHistory.removeWhere(
        (item) => item.persistentIdentity == persistentIdentity,
      );
    }
    notificationHistory.insert(0, record);
    if (notificationHistory.length > 30) notificationHistory.removeLast();
    unawaited(_persistNotificationHistory());
    final matches = vacuums.where(
      (vacuum) => vacuum.entityId == notification.entityId,
    );
    unawaited(
      _notificationPresenter.show(
        notification,
        vacuumName: matches.isEmpty ? null : matches.first.name,
      ),
    );
    notifyListeners();
  }

  Future<void> _restoreNotificationHistory(String? encoded) async {
    if (encoded == null || encoded.isEmpty) return;
    try {
      final saved = jsonDecode(encoded) as List<dynamic>;
      final restored = <VacuumNotificationRecord>[];
      var removedObsoleteMapClear = false;
      for (final record in saved.whereType<Map<String, dynamic>>().map(
        VacuumNotificationRecord.fromJson,
      )) {
        if (record.isObsoleteTemporaryMapClear) {
          removedObsoleteMapClear = true;
          continue;
        }
        final notification = DreameNotification(
          category: record.category,
          entityId: record.entityId,
          title: record.title,
          body: record.body,
        );
        final duplicate = restored.any(
          (item) => isDuplicateVacuumNotification(
            notification,
            entityId: item.entityId,
            category: item.category,
            title: item.title,
            body: item.body,
            createdAt: item.createdAt,
            now: record.createdAt,
          ),
        );
        if (!duplicate) restored.add(record);
        if (restored.length == 30) break;
      }
      notificationHistory
        ..clear()
        ..addAll(restored);
      if (removedObsoleteMapClear) {
        try {
          await _persistNotificationHistory();
        } catch (error, stackTrace) {
          talker.handle(
            error,
            stackTrace,
            'Could not persist migrated notification history',
          );
        }
      }
    } catch (error, stackTrace) {
      talker.handle(
        error,
        stackTrace,
        'Could not restore notification history',
      );
      // A malformed local history must not block connection restoration.
    }
  }

  Future<void> _persistNotificationHistory() => _secureStorage.write(
    key: _notificationHistoryKey,
    value: jsonEncode(
      notificationHistory.map((item) => item.toJson()).toList(),
    ),
  );

  Future<void> _reloadNotificationHistory() async {
    await _restoreNotificationHistory(
      await _secureStorage.read(key: _notificationHistoryKey),
    );
    notifyListeners();
  }

  void _updateConnectionStatus(HomeAssistantConnectionStatus status) {
    final wasDisconnected =
        connectionStatus != HomeAssistantConnectionStatus.connected;
    connectionStatus = status;
    talker.info('Home Assistant connection is ${status.name}');
    notifyListeners();
    if (wasDisconnected &&
        status == HomeAssistantConnectionStatus.connected &&
        !isDemo) {
      unawaited(refreshSchedules());
    }
  }

  /// Move event delivery to the Android foreground-service isolate while the
  /// Flutter UI is suspended. Only one Home Assistant socket remains active.
  Future<void> enterBackground() => _queueLifecycleTransition(_enterBackground);

  Future<void> _queueLifecycleTransition(Future<void> Function() action) {
    return _lifecycleTransition = _lifecycleTransition.then(
      (_) => action(),
      onError: (_, _) => action(),
    );
  }

  Future<void> _enterBackground() async {
    if (isDemo || _client == null) return;
    await _stopListeningForNotifications();
    await _client!.suspend();
    final started = await startBackgroundNotificationService();
    if (!started) {
      _listenForNotifications(_client!);
      await _client!.resume();
      talker.warning(
        'Background service unavailable; restored foreground connection',
      );
      return;
    }
    talker.info('Moved notification monitoring to background service');
  }

  Future<void> enterForeground() => _queueLifecycleTransition(_enterForeground);

  Future<void> _enterForeground() async {
    await stopBackgroundNotificationService();
    await _reloadNotificationHistory();
    if (_client != null && _notificationSubscription == null) {
      _listenForNotifications(_client!);
      await _client!.resume();
    }
    _client?.refreshMaps();
    talker.info('Resumed foreground notification monitoring');
  }

  void startDemo() {
    ++_restoreGeneration;
    _restoreRetry?.cancel();
    talker.info('Started demo mode');
    _vacuumSubscription?.cancel();
    _vacuumSubscription = null;
    unawaited(_stopListeningForNotifications());
    _connectionSubscription?.cancel();
    _connectionSubscription = null;
    _client?.close();
    _client = null;
    homeName = 'Kōwhai House';
    isDemo = true;
    connectionStatus = HomeAssistantConnectionStatus.connected;
    vacuums = [
      VacuumEntity(
        entityId: 'vacuum.orbit',
        name: 'Orbit',
        state: 'docked',
        battery: 86,
        fanSpeed: 'Balanced',
        fanSpeeds: ['Quiet', 'Balanced', 'Turbo'],
      ),
      VacuumEntity(
        entityId: 'vacuum.mini',
        name: 'Mini',
        state: 'cleaning',
        battery: 64,
        fanSpeed: 'Quiet',
        fanSpeeds: ['Quiet', 'Balanced', 'Turbo'],
      ),
    ];
    schedules.clear();
    scheduleError = null;
    _mapRoomLabels.clear();
    _vacuumSegments.clear();
    _vacuumSettings.clear();
    _segmentCleaningCapabilities.clear();
    _mapRoomLabels[vacuum.entityId] = [
      MapRoomLabel(id: 'demo-kitchen', name: 'Kitchen', segmentId: '1'),
      MapRoomLabel(id: 'demo-living-room', name: 'Living room', segmentId: '2'),
      MapRoomLabel(id: 'demo-bedroom', name: 'Bedroom', segmentId: '3'),
      MapRoomLabel(id: 'demo-hallway', name: 'Hallway', segmentId: '4'),
    ];
    _vacuumSegments[vacuum.entityId] = const [
      VacuumSegment(id: '1', name: 'Room 1'),
      VacuumSegment(id: '2', name: 'Room 2'),
      VacuumSegment(id: '3', name: 'Room 3'),
      VacuumSegment(id: '4', name: 'Room 4'),
    ];
    _segmentCleaningCapabilities[vacuum.entityId] =
        const SegmentCleaningCapability(
          domain: 'dreame_vacuum',
          service: 'vacuum_clean_segment',
          segmentField: 'segments',
          maximumRepeats: 3,
        );
    _vacuumSettings[vacuum.entityId] = [
      const VacuumSetting(
        entityId: 'select.orbit_cleangenius',
        name: 'CleanGenius',
        kind: VacuumSettingKind.select,
        value: 'Off',
        options: ['Off', 'Routine cleaning', 'Deep cleaning'],
      ),
      const VacuumSetting(
        entityId: 'select.orbit_cleaning_mode',
        name: 'Cleaning mode',
        kind: VacuumSettingKind.select,
        value: 'Vacuum and mop',
        options: ['Vacuum', 'Mop', 'Vacuum and mop', 'Mop after vacuum'],
      ),
      const VacuumSetting(
        entityId: 'select.orbit_carpet_cleaning_mode',
        name: 'Carpet cleaning mode',
        kind: VacuumSettingKind.select,
        value: 'Intensive',
        options: ['Avoid', 'Adaptation', 'Intensive'],
      ),
      const VacuumSetting(
        entityId: 'switch.orbit_clean_carpets_first',
        name: 'Clean carpets first',
        kind: VacuumSettingKind.toggle,
        value: 'on',
      ),
      const VacuumSetting(
        entityId: 'switch.orbit_carpet_boost',
        name: 'Carpet boost',
        kind: VacuumSettingKind.toggle,
        value: 'on',
      ),
      const VacuumSetting(
        entityId: 'select.orbit_cleaning_route',
        name: 'Cleaning route',
        kind: VacuumSettingKind.select,
        value: 'Standard',
        options: ['Quick', 'Standard', 'Deep'],
      ),
      const VacuumSetting(
        entityId: 'select.orbit_mop_wash_frequency',
        name: 'Mop wash frequency',
        kind: VacuumSettingKind.select,
        value: 'By area',
        options: ['By area', 'By room', 'By time'],
      ),
      const VacuumSetting(
        entityId: 'switch.orbit_auto_empty',
        name: 'Auto-empty after cleaning',
        kind: VacuumSettingKind.toggle,
        value: 'on',
      ),
      const VacuumSetting(
        entityId: 'button.orbit_reset_main_brush',
        name: 'Reset Main Brush',
        kind: VacuumSettingKind.action,
        value: '2026-11-02T09:15:00+00:00',
        lifeLeft: 64,
        hoursLeft: 192,
      ),
      const VacuumSetting(
        entityId: 'button.orbit_reset_side_brush',
        name: 'Reset Side Brush',
        kind: VacuumSettingKind.action,
        value: '2026-11-02T09:15:00+00:00',
        lifeLeft: 38,
        hoursLeft: 76,
      ),
      const VacuumSetting(
        entityId: 'button.orbit_reset_filter',
        name: 'Reset Filter',
        kind: VacuumSettingKind.action,
        value: '2026-11-02T09:15:00+00:00',
        lifeLeft: 12,
        hoursLeft: 18,
      ),
      const VacuumSetting(
        entityId: 'button.orbit_reset_sensor',
        name: 'Reset Sensor',
        kind: VacuumSettingKind.action,
        value: '2026-11-02T09:15:00+00:00',
        lifeLeft: 80,
        hoursLeft: 24,
      ),
      const VacuumSetting(
        entityId: 'number.orbit_drying_time',
        name: 'Mop drying time',
        kind: VacuumSettingKind.number,
        value: '3',
        minimum: 2,
        maximum: 4,
        step: 1,
        unit: 'h',
      ),
    ];
    _vacuumDeviceInfo[vacuum.entityId] = const VacuumDeviceInfo(
      manufacturer: 'Dreame',
      model: 'L20 Ultra',
    );
    notifyListeners();
  }

  void selectVacuum(int index) {
    selectedVacuum = index;
    notifyListeners();
    unawaited(refreshVacuumSettings());
  }

  Future<void> refreshVacuumSettings() async {
    if (vacuums.isEmpty) return;
    await refreshVacuumSettingsFor(vacuum.entityId);
  }

  Future<void> refreshVacuumSettingsFor(String entityId) async {
    if (isDemo || _client == null) return;
    final generation = ++_settingsRefreshGeneration;
    settingsLoading = true;
    settingsError = null;
    notifyListeners();
    try {
      _vacuumSettings[entityId] = await _client!.fetchVacuumSettings(entityId);
      final cleaningModes = _vacuumSettings[entityId]!.where((setting) {
        final searchable = '${setting.entityId} ${setting.name}'
            .toLowerCase()
            .replaceAll(RegExp(r'[^a-z0-9]+'), ' ');
        return searchable.contains('cleaning mode') &&
            !searchable.contains('carpet cleaning mode');
      });
      if (cleaningModes.isEmpty) {
        talker.warning(
          'No cleaning mode entity discovered for $entityId; '
          '${_vacuumSettings[entityId]!.length} supported settings loaded',
        );
      } else {
        for (final setting in cleaningModes) {
          talker.info(
            'Cleaning mode discovery: entity=${setting.entityId}, '
            'name=${setting.name}, state=${setting.value}, '
            'available=${setting.available}, options=${setting.options}',
          );
        }
      }
      try {
        final info = await _client!.fetchVacuumDeviceInfo(entityId);
        if (info != null) _vacuumDeviceInfo[entityId] = info;
      } catch (error, stackTrace) {
        talker.handle(error, stackTrace, 'Could not load vacuum device info');
      }
    } catch (error, stackTrace) {
      talker.handle(error, stackTrace, 'Could not load vacuum settings');
      if (generation == _settingsRefreshGeneration) {
        settingsError = _message(error);
      }
    } finally {
      if (generation == _settingsRefreshGeneration) settingsLoading = false;
      notifyListeners();
    }
  }

  Future<void> setVacuumSetting(VacuumSetting setting, Object? value) async {
    if (busySettingIds.contains(setting.entityId)) return;
    final targetVacuumId = vacuum.entityId;
    busySettingIds.add(setting.entityId);
    notifyListeners();
    try {
      talker.info('Updating vacuum setting ${setting.entityId}');
      if (!isDemo) await _client!.setVacuumSetting(setting, value);
      if (setting.kind != VacuumSettingKind.action) {
        final settings = _vacuumSettings[targetVacuumId];
        final index =
            settings?.indexWhere((item) => item.entityId == setting.entityId) ??
            -1;
        if (settings != null && index >= 0) {
          settings[index] = setting.copyWithValue(switch (setting.kind ==
              VacuumSettingKind.toggle) {
            true => (value == true ? 'on' : 'off'),
            false => value.toString(),
          });
        }
      }
    } finally {
      busySettingIds.remove(setting.entityId);
      notifyListeners();
    }
  }

  /// Presses a consumable's reset button, then shows its life as full.
  Future<void> resetConsumable(VacuumSetting setting) async {
    if (busySettingIds.contains(setting.entityId)) return;
    final targetVacuumId = vacuum.entityId;
    await setVacuumSetting(setting, null);
    final settings = _vacuumSettings[targetVacuumId];
    final index =
        settings?.indexWhere((item) => item.entityId == setting.entityId) ?? -1;
    if (settings == null || index < 0) return;
    settings[index] = settings[index].afterReset();
    notifyListeners();
  }

  Future<void> toggleCleaning() async {
    final current = vacuum;
    final service = current.isCleaning ? 'pause' : 'start';
    await _runService(service, current.isCleaning ? 'paused' : 'cleaning');
  }

  /// Ends the current task without sending the vacuum back to its dock.
  Future<void> stopCleaning() => _runService('stop', 'idle');

  Future<void> dock() => _runService('return_to_base', 'returning');
  Future<void> locate() => _runService('locate', vacuum.state);

  Future<void> setFanSpeed(String speed) async {
    if (isBusy || speed == vacuum.fanSpeed) return;
    final targetVacuumId = vacuum.entityId;
    isBusy = true;
    notifyListeners();
    try {
      talker.info('Setting vacuum fan speed');
      if (!isDemo) {
        if (_client == null) throw StateError('Home Assistant is offline');
        await _client!.callVacuumService(
          'set_fan_speed',
          targetVacuumId,
          data: {'fan_speed': speed},
        );
      }
      _updateVacuum(
        targetVacuumId,
        (current) => current.copyWith(fanSpeed: speed),
      );
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<void> addMapRoomLabel(String name, String segmentId) async {
    final normalizedName = name.trim();
    if (normalizedName.isEmpty) {
      throw const FormatException('A room name is required.');
    }
    final nearbyIndex = mapRoomLabels.indexWhere(
      (label) => label.segmentId == segmentId,
    );
    if (nearbyIndex >= 0) {
      mapRoomLabels[nearbyIndex] = mapRoomLabels[nearbyIndex].copyWith(
        name: normalizedName,
        segmentId: segmentId,
      );
    } else {
      mapRoomLabels.add(
        MapRoomLabel(
          id: DateTime.now().microsecondsSinceEpoch.toString(),
          name: normalizedName,
          segmentId: segmentId,
        ),
      );
    }
    await _persistRoomLabels();
    notifyListeners();
  }

  Future<void> renameMapRoomLabel(MapRoomLabel label, String name) async {
    final normalizedName = name.trim();
    if (normalizedName.isEmpty) {
      throw const FormatException('A room name is required.');
    }
    final index = mapRoomLabels.indexWhere((item) => item.id == label.id);
    if (index < 0) return;
    mapRoomLabels[index] = mapRoomLabels[index].copyWith(name: normalizedName);
    await _persistRoomLabels();
    notifyListeners();
  }

  Future<void> renameVacuum(String name) async {
    final normalizedName = name.trim();
    if (normalizedName.isEmpty) {
      throw const FormatException('A vacuum name is required.');
    }
    _vacuumNames[vacuum.entityId] = normalizedName;
    vacuums[selectedVacuum] = vacuum.copyWith(name: normalizedName);
    if (!isDemo) {
      await _secureStorage.write(
        key: _vacuumNamesKey,
        value: jsonEncode(_vacuumNames),
      );
    }
    notifyListeners();
  }

  VacuumEntity _withDisplayName(VacuumEntity item) {
    final name = _vacuumNames[item.entityId];
    return name == null ? item : item.copyWith(name: name);
  }

  void _restoreVacuumNames(String? encoded) {
    if (encoded == null || encoded.isEmpty) return;
    try {
      final stored = jsonDecode(encoded) as Map<String, dynamic>;
      _vacuumNames.addAll(
        stored.map((key, value) => MapEntry(key, value.toString())),
      );
    } on Object {
      // Corrupt local preferences should not block startup.
    }
  }

  Future<void> removeMapRoomLabel(MapRoomLabel label) async {
    mapRoomLabels.removeWhere((item) => item.id == label.id);
    await _persistRoomLabels();
    notifyListeners();
  }

  void _restoreRoomLabels(String? encoded) {
    if (encoded == null || encoded.isEmpty) return;
    try {
      final stored = jsonDecode(encoded) as Map<String, dynamic>;
      for (final entry in stored.entries) {
        final labels = entry.value as List<dynamic>;
        _mapRoomLabels[entry.key] = labels
            .whereType<Map<String, dynamic>>()
            .where((label) => label['segment_id'] != null)
            .map(MapRoomLabel.fromJson)
            .toList();
      }
    } on Object {
      // Corrupt labels should not prevent the map from being relabelled.
    }
  }

  Future<void> _persistRoomLabels() async {
    if (isDemo) return;
    final encoded = jsonEncode(
      _mapRoomLabels.map(
        (vacuumId, labels) => MapEntry(
          vacuumId,
          labels.map((label) => label.toJson()).toList(growable: false),
        ),
      ),
    );
    await _secureStorage.write(key: _roomLabelsKey, value: encoded);
  }

  Future<DreameMapData> prepareDreameMapEdit(
    String entityId,
    String? floorId,
  ) async {
    final client = _client;
    if (isDemo || client == null || isBusy || vacuum.entityId != entityId) {
      throw const FormatException('The vacuum is not ready to edit.');
    }
    final map = await client.prepareDreameMapEdit(entityId, floorId);
    if (!identical(_client, client) || vacuum.entityId != entityId) {
      throw const FormatException('The selected vacuum changed.');
    }
    return map;
  }

  final _pendingRoomNames = <(String, String), String>{};
  String? pendingRoomName(String entityId, String segmentId) =>
      _pendingRoomNames[(entityId, segmentId)];

  Future<DreameMapData> editDreameMap(
    String entityId,
    DreameMapData before,
    MapEdit edit,
  ) async {
    final client = _client;
    if (isDemo || client == null || isBusy || vacuum.entityId != entityId) {
      throw const FormatException('The vacuum is not ready to edit.');
    }
    final segment = before.segmentIdForRoom(edit.room, vacuumSegments);
    if (edit.kind == MapEditKind.rename) {
      _pendingRoomNames[(entityId, segment)] = edit.name!.trim();
    }
    isBusy = true;
    notifyListeners();
    try {
      final updated = await client.editDreameMap(entityId, before, edit);
      if (identical(_client, client)) {
        // Retire overrides for edited segments so native room names win.
        final labels = _mapRoomLabels[entityId];
        if (labels != null) {
          final edited = {
            before.segmentIdForRoom(edit.room, vacuumSegments),
            if (edit.other != null)
              before.segmentIdForRoom(edit.other!, vacuumSegments),
          };
          labels.removeWhere((label) => edited.contains(label.segmentId));
          await _persistRoomLabels();
        }
        if (edit.kind == MapEditKind.rename) {
          final rooms = _vacuumSegments[entityId];
          if (rooms != null) {
            _vacuumSegments[entityId] = [
              for (final room in rooms)
                if (room.id == segment)
                  VacuumSegment(id: room.id, name: edit.name!.trim())
                else
                  room,
            ];
          }
        }
        await refreshRooms();
      }
      return updated;
    } finally {
      _pendingRoomNames.remove((entityId, segment));
      isBusy = false;
      notifyListeners();
    }
  }

  Future<void> refreshRooms() async {
    await _loadVacuumSegments();
    notifyListeners();
  }

  Future<void> _loadVacuumSegments() async {
    roomCapabilityError = null;
    _vacuumSegments.clear();
    _segmentCleaningCapabilities.clear();
    final client = _client;
    if (client == null) return;
    SegmentCleaningCapability? capability;
    try {
      capability = await client.fetchSegmentCleaningCapability();
    } catch (error, stackTrace) {
      talker.handle(
        error,
        stackTrace,
        'Could not discover room-cleaning capability',
      );
      roomCapabilityError = _message(error);
    }
    for (final item in vacuums.where((item) => item.supportsAreaCleaning)) {
      try {
        _vacuumSegments[item.entityId] = await client.fetchVacuumSegments(
          item.entityId,
        );
        if (capability != null) {
          _segmentCleaningCapabilities[item.entityId] = capability;
        }
      } catch (error, stackTrace) {
        talker.handle(error, stackTrace, 'Could not load vacuum rooms');
        roomCapabilityError = _message(error);
      }
    }
  }

  Future<void> cleanRooms(List<String> segmentIds) async {
    if (isBusy) return;
    if (segmentIds.isEmpty) {
      throw const FormatException('Choose at least one cleanable room.');
    }
    final targetVacuumId = vacuum.entityId;
    isBusy = true;
    notifyListeners();
    try {
      talker.info('Starting room cleaning for ${segmentIds.length} rooms');
      if (!isDemo) {
        await _client!.cleanVacuumSegments(targetVacuumId, segmentIds);
      }
      _updateVacuum(
        targetVacuumId,
        (current) => current.copyWith(state: 'cleaning'),
      );
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<void> _runService(String service, String newState) async {
    if (isBusy) return;
    final targetVacuumId = vacuum.entityId;
    isBusy = true;
    notifyListeners();
    try {
      talker.info('Running vacuum service: $service');
      if (!isDemo) {
        if (_client == null) throw StateError('Home Assistant is offline');
        await _client!.callVacuumService(service, targetVacuumId);
      }
      _updateVacuum(
        targetVacuumId,
        (current) => current.copyWith(state: newState),
      );
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  void _updateVacuum(
    String entityId,
    VacuumEntity Function(VacuumEntity current) update,
  ) {
    final index = vacuums.indexWhere((item) => item.entityId == entityId);
    if (index >= 0) vacuums[index] = update(vacuums[index]);
  }

  String vacuumName(String entityId) {
    final match = vacuums.where((vacuum) => vacuum.entityId == entityId);
    return match.isEmpty ? entityId : match.first.name;
  }

  Future<void> refreshSchedules() async {
    if (isDemo || _client == null) return;
    final client = _client!;
    schedulesLoading = true;
    scheduleError = null;
    notifyListeners();
    try {
      final loaded = await client.fetchScrubbySchedules();
      final savedOrder = await _loadScheduleOrder();
      final loadedSchedules = loaded
          .map(CleaningSchedule.fromHomeAssistant)
          .toList(growable: false);
      schedules
        ..clear()
        ..addAll(_applyScheduleOrder(loadedSchedules, savedOrder));
      await _saveScheduleOrder();
    } catch (error, stackTrace) {
      if (error is HomeAssistantAuthenticationException) {
        await _expireAuthentication(client);
      } else {
        talker.handle(error, stackTrace, 'Could not load cleaning schedules');
        scheduleError = _message(error);
      }
    } finally {
      schedulesLoading = false;
      notifyListeners();
    }
  }

  Future<bool> addSchedule(CleaningSchedule schedule) async {
    if (isDemo) {
      schedules.add(schedule);
      notifyListeners();
      return true;
    }
    busyScheduleIds.add(schedule.id);
    scheduleError = null;
    notifyListeners();
    try {
      talker.info('Creating cleaning schedule');
      await _client!.createScrubbySchedule(
        id: schedule.id,
        title: schedule.title,
        time: schedule.time,
        weekdays: schedule.weekdays,
        vacuumEntityId: schedule.vacuumEntityId,
        fanSpeed: schedule.fanSpeed,
        settings: schedule.settings,
        segmentIds: schedule.segmentIds,
        cycles: schedule.cycles,
      );
      await refreshSchedules();
      return true;
    } catch (error, stackTrace) {
      talker.handle(error, stackTrace, 'Could not create cleaning schedule');
      scheduleError = _message(error);
      return false;
    } finally {
      busyScheduleIds.remove(schedule.id);
      notifyListeners();
    }
  }

  Future<bool> updateSchedule(CleaningSchedule schedule) async {
    final index = schedules.indexWhere((item) => item.id == schedule.id);
    if (index < 0) return false;
    if (isDemo) {
      schedules[index] = schedule;
      notifyListeners();
      return true;
    }
    busyScheduleIds.add(schedule.id);
    scheduleError = null;
    notifyListeners();
    try {
      talker.info('Updating cleaning schedule');
      await _client!.createScrubbySchedule(
        id: schedule.id,
        title: schedule.title,
        time: schedule.time,
        weekdays: schedule.weekdays,
        vacuumEntityId: schedule.vacuumEntityId,
        fanSpeed: schedule.fanSpeed,
        settings: schedule.settings,
        segmentIds: schedule.segmentIds,
        cycles: schedule.cycles,
      );
      await refreshSchedules();
      return true;
    } catch (error, stackTrace) {
      talker.handle(error, stackTrace, 'Could not update cleaning schedule');
      scheduleError = _message(error);
      return false;
    } finally {
      busyScheduleIds.remove(schedule.id);
      notifyListeners();
    }
  }

  Future<void> toggleSchedule(int index, bool value) async {
    final schedule = schedules[index];
    if (isDemo) {
      schedules[index] = schedule.copyWith(enabled: value);
      notifyListeners();
      return;
    }
    busyScheduleIds.add(schedule.id);
    scheduleError = null;
    schedules[index] = schedule.copyWith(enabled: value);
    notifyListeners();
    try {
      await _client!.setScrubbyScheduleEnabled(schedule.entityId, value);
    } catch (error, stackTrace) {
      talker.handle(
        error,
        stackTrace,
        'Could not update cleaning schedule state',
      );
      final currentIndex = schedules.indexWhere(
        (item) => item.id == schedule.id,
      );
      if (currentIndex >= 0) schedules[currentIndex] = schedule;
      scheduleError = _message(error);
    } finally {
      busyScheduleIds.remove(schedule.id);
      notifyListeners();
    }
  }

  Future<void> deleteSchedule(int index) async {
    final schedule = schedules[index];
    busyScheduleIds.add(schedule.id);
    scheduleError = null;
    notifyListeners();
    try {
      talker.info('Deleting cleaning schedule');
      if (!isDemo) await _client!.deleteScrubbySchedule(schedule.id);
      schedules.removeWhere((item) => item.id == schedule.id);
      await _saveScheduleOrder();
    } catch (error, stackTrace) {
      talker.handle(error, stackTrace, 'Could not delete cleaning schedule');
      scheduleError = _message(error);
    } finally {
      busyScheduleIds.remove(schedule.id);
      notifyListeners();
    }
  }

  Future<void> _expireAuthentication(HomeAssistantClient client) async {
    if (!identical(_client, client)) return;

    talker.warning('Home Assistant session expired; returning to sign in');
    _client = null;
    final vacuumSubscription = _vacuumSubscription;
    final connectionSubscription = _connectionSubscription;
    _vacuumSubscription = null;
    _connectionSubscription = null;

    await stopBackgroundNotificationService();
    await _secureStorage.delete(key: _tokenKey);
    await vacuumSubscription?.cancel();
    await _stopListeningForNotifications();
    await connectionSubscription?.cancel();
    await client.close();

    vacuums = [];
    selectedVacuum = 0;
    isDemo = false;
    connectionStatus = HomeAssistantConnectionStatus.connected;
    _vacuumSegments.clear();
    _vacuumSettings.clear();
    _vacuumDeviceInfo.clear();
    _segmentCleaningCapabilities.clear();
    busySettingIds.clear();
    schedules.clear();
    busyScheduleIds.clear();
    roomCapabilityError = null;
    settingsError = null;
    scheduleError = null;
    restoreError =
        'Your Home Assistant session has expired. Enter a new access token to reconnect.';
    notifyListeners();
  }

  Future<void> logout() async {
    ++_restoreGeneration;
    _restoreRetry?.cancel();
    await stopBackgroundNotificationService();
    // Stop first so a late message cannot write history back after deletion.
    await _stopListeningForNotifications();
    await _secureStorage.delete(key: _urlKey);
    await _secureStorage.delete(key: _tokenKey);
    await _secureStorage.delete(key: _roomLabelsKey);
    await _secureStorage.delete(key: _vacuumNamesKey);
    await _secureStorage.delete(key: _notificationVacuumNamesKey);
    await _secureStorage.delete(key: _scheduleOrderKey);
    await _secureStorage.delete(key: _notificationHistoryKey);
    await _secureStorage.delete(key: seenInboxMessagesKey);
    await _vacuumSubscription?.cancel();
    _vacuumSubscription = null;
    await _connectionSubscription?.cancel();
    _connectionSubscription = null;
    await _client?.close();
    _client = null;
    await _mapCacheWrite;
    await _secureStorage.delete(key: _mapCacheKey);
    _lastMapCache = null;
    _lastCacheFrames = null;
    _lastCacheRobots = null;
    _lastCacheHome = null;
    _lastCacheUrl = null;
    vacuums = [];
    selectedVacuum = 0;
    _mapRoomLabels.clear();
    _vacuumNames.clear();
    _vacuumSegments.clear();
    _vacuumSettings.clear();
    _vacuumDeviceInfo.clear();
    _segmentCleaningCapabilities.clear();
    notificationHistory.clear();
    busySettingIds.clear();
    schedules.clear();
    busyScheduleIds.clear();
    roomCapabilityError = null;
    settingsError = null;
    scheduleError = null;
    savedUrl = null;
    notifyListeners();
  }

  /// Moves a schedule in the displayed order and retains that preference
  /// between schedule refreshes.
  void reorderSchedules(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= schedules.length) return;
    if (newIndex < 0 || newIndex >= schedules.length || oldIndex == newIndex) {
      return;
    }
    final schedule = schedules.removeAt(oldIndex);
    schedules.insert(newIndex, schedule);
    unawaited(_saveScheduleOrder());
    notifyListeners();
  }

  Future<List<String>> _loadScheduleOrder() async {
    final value = await _secureStorage.read(key: _scheduleOrderKey);
    if (value == null) return const [];
    try {
      return (jsonDecode(value) as List<dynamic>).whereType<String>().toList(
        growable: false,
      );
    } catch (_) {
      return const [];
    }
  }

  List<CleaningSchedule> _applyScheduleOrder(
    List<CleaningSchedule> loaded,
    List<String> savedOrder,
  ) {
    if (savedOrder.isEmpty) return loaded;
    final positions = {
      for (var index = 0; index < savedOrder.length; index++)
        savedOrder[index]: index,
    };
    final originalPositions = {
      for (var index = 0; index < loaded.length; index++)
        loaded[index].id: index,
    };
    return [...loaded]..sort((a, b) {
      final aPosition =
          positions[a.id] ?? (savedOrder.length + originalPositions[a.id]!);
      final bPosition =
          positions[b.id] ?? (savedOrder.length + originalPositions[b.id]!);
      return aPosition.compareTo(bPosition);
    });
  }

  Future<void> _saveScheduleOrder() async {
    if (isDemo) return;
    try {
      await _secureStorage.write(
        key: _scheduleOrderKey,
        value: jsonEncode(schedules.map((schedule) => schedule.id).toList()),
      );
    } catch (_) {
      // Schedule ordering is a local preference, so a storage failure should
      // not make an otherwise successful schedule action appear to fail.
    }
  }

  String _message(Object error) {
    if (!isDemo &&
        connectionStatus != HomeAssistantConnectionStatus.connected) {
      return connectionStatus == HomeAssistantConnectionStatus.offline
          ? 'You’re offline. We’ll keep trying to reconnect.'
          : 'Connection error. Trying to reconnect.';
    }
    return error.toString().replaceFirst(
      RegExp(r'^(Exception|FormatException):\s*'),
      '',
    );
  }

  @override
  void dispose() {
    _disposed = true;
    ++_restoreGeneration;
    _restoreRetry?.cancel();
    _vacuumSubscription?.cancel();
    _notificationSubscription?.cancel();
    _inboxSubscription?.cancel();
    _connectionSubscription?.cancel();
    _client?.close();
    _mapRevision.dispose();
    super.dispose();
  }
}
