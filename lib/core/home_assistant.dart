import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

import '../logging.dart';
import 'map_edit.dart';

/// The Dreame integration's compressed floor grid and map coordinates.
class DreameMapData {
  DreameMapData._(
    this.json,
    this.layers,
    this.bounds,
    this.grid,
    this.rotation,
  );

  static final _decoded = Expando<DreameMapData>();
  final Map<String, dynamic> json;
  final Map<int, List<int>> layers;
  late final List<int> carpetRuns = List<int>.from(
    (json['data'] as Map)['512'] as List? ?? const [],
  );
  final ui.Rect bounds;
  final double grid;
  final int rotation;

  String? get floorId => (json['saved_map_id'] ?? json['map_id'])?.toString();

  static DreameMapData? fromBytes(Uint8List? bytes) {
    if (bytes == null || bytes.isEmpty || bytes.first != 123) return null;
    final cached = _decoded[bytes];
    if (cached != null) return cached;
    try {
      final json = jsonDecode(utf8.decode(bytes));
      if (json is! Map<String, dynamic> || json['empty_map'] == true) {
        return null;
      }
      final size = json['size'] as List;
      final width = size[4] as int;
      final height = size[5] as int;
      final grid = (size[6] as num).toDouble();
      if (width <= 0 || height <= 0 || grid <= 0 || width * height > 4000000) {
        return null;
      }
      final layers = <int, List<int>>{};
      var left = width;
      var bottom = height;
      var right = 0;
      var top = 0;
      for (final entry in (json['data'] as Map).entries) {
        final type = int.tryParse(entry.key.toString());
        if (type == null || type <= 0 || type > 255) continue;
        final runs = List<int>.from(entry.value as List);
        if (runs.length % 3 != 0) return null;
        for (var i = 0; i < runs.length; i += 3) {
          final x = runs[i], y = runs[i + 1], end = x + runs[i + 2];
          if (x < 0 || y < 0 || y >= height || end <= x || end > width) {
            return null;
          }
          if (x < left) left = x;
          if (y < bottom) bottom = y;
          if (end > right) right = end;
          if (y + 1 > top) top = y + 1;
        }
        layers[type] = runs;
      }
      if (left >= right || bottom >= top) return null;
      final map = DreameMapData._(
        json,
        layers,
        ui.Rect.fromLTRB(
          left.toDouble(),
          bottom.toDouble(),
          right.toDouble(),
          top.toDouble(),
        ),
        grid,
        (size[7] as num).round(),
      );
      _decoded[bytes] = map;
      return map;
    } catch (_) {
      return null;
    }
  }

  ui.Offset? point(List values, [int index = 0]) {
    if (values.length < index + 2) return null;
    final x = values[index], y = values[index + 1];
    if (x is! num || y is! num) return null;
    final size = json['size'] as List;
    return ui.Offset(
      (x - (size[0] as num)) / grid,
      (y - (size[1] as num)) / grid,
    );
  }

  List<int> devicePoint(ui.Offset point) {
    final size = json['size'] as List;
    return [
      ((size[0] as num) + point.dx * grid).round(),
      ((size[1] as num) + point.dy * grid).round(),
    ];
  }

  bool sameRasterCoordinates(DreameMapData other) =>
      floorId == other.floorId &&
      bounds == other.bounds &&
      grid == other.grid &&
      rotation == other.rotation &&
      point(const [0, 0]) == other.point(const [0, 0]);

  bool sameFloorRaster(DreameMapData other) {
    if (identical(this, other)) return true;
    if (!sameRasterCoordinates(other) || layers.length != other.layers.length) {
      return false;
    }
    final previous = other.layers.entries.iterator;
    for (final entry in layers.entries) {
      previous.moveNext();
      if (entry.key != previous.current.key ||
          !listEquals(entry.value, previous.current.value)) {
        return false;
      }
    }
    return true;
  }

  bool samePaintGeometry(DreameMapData other, {required bool compareLayers}) {
    if (identical(this, other)) return true;
    if (!sameRasterCoordinates(other) ||
        (compareLayers && !sameFloorRaster(other)) ||
        position('charger_position') != other.position('charger_position')) {
      return false;
    }
    for (final key in ['no_go', 'no_mop', 'virtual_walls']) {
      final a = rows(key).iterator;
      final b = other.rows(key).iterator;
      while (a.moveNext()) {
        if (!b.moveNext() || !listEquals(a.current, b.current)) return false;
      }
      if (b.moveNext()) return false;
    }
    return true;
  }

  bool sameRoomGeometry(DreameMapData other) {
    if (floorId != other.floorId ||
        grid != other.grid ||
        !listEquals(
          (json['size'] as List).take(2).toList(),
          (other.json['size'] as List).take(2).toList(),
        ) ||
        roomCenters.length != other.roomCenters.length) {
      return false;
    }
    // Cleaned and uncleaned cells can use different layer codes but share
    // the same underlying segment ID. Normalize both before comparing.
    Set<(int, int)> cells(DreameMapData map, String id) {
      final result = <(int, int)>{};
      for (final entry in map.layers.entries) {
        if (entry.key >= 200 || (entry.key % 100).toString() != id) continue;
        final runs = entry.value;
        for (var i = 0; i < runs.length; i += 3) {
          for (var x = runs[i]; x < runs[i] + runs[i + 2]; x++) {
            result.add((x, runs[i + 1]));
          }
        }
      }
      return result;
    }

    for (final id in roomCenters.keys) {
      if (!other.roomCenters.containsKey(id)) return false;
      final a = cells(this, id), b = cells(other, id);
      if (a.length != b.length || !a.containsAll(b)) return false;
    }
    return true;
  }

  Iterable<List> rows(String key) {
    final value = json[key];
    return value is List ? value.whereType<List>() : const [];
  }

  ui.Offset? position(String key) {
    final value = json[key];
    return value is List ? point(value) : null;
  }

  late final roomCenters = <String, ui.Offset>{
    for (final room in rows('segments'))
      if (room.firstOrNull != null && point(room, 1) != null)
        room.first.toString(): point(room, 1)!,
  };

  /// Match the raster room to Home Assistant's floor-qualified segment ID.
  /// Never choose a room from an ambiguous different floor by suffix alone.
  String segmentIdForRoom(String roomId, Iterable<VacuumSegment> segments) {
    final ids = segments.map((segment) => segment.id).toSet();
    final floor = floorId;
    final qualified = floor == null ? null : '${floor}_$roomId';
    if (qualified != null && ids.contains(qualified)) return qualified;
    if (ids.contains(roomId)) return roomId;
    final composite = ids.where((id) => id.contains('_')).toList();
    final floors = composite
        .map((id) => id.substring(0, id.lastIndexOf('_')))
        .toSet();
    // Some integrations use a floor index rather than Dreame's saved-map ID.
    // This is only safe when there is exactly one advertised floor.
    if (floors.length == 1) {
      final candidate = '${floors.single}_$roomId';
      if (ids.contains(candidate)) return candidate;
    }
    return qualified ?? roomId;
  }

  String? roomName(String id) {
    final room = rows('segments').firstWhere(
      (room) => room.firstOrNull?.toString() == id,
      orElse: () => const [],
    );
    final encoded = room.length > 4 ? room[4] : null;
    if (encoded is! String || encoded.isEmpty) return null;
    try {
      final name = utf8.decode(base64Decode(encoded)).trim();
      return name.isEmpty ? null : name;
    } on FormatException {
      return null;
    }
  }

  String? roomAt(ui.Offset point) {
    for (final entry in layers.entries) {
      final id = entry.key % 100;
      if (entry.key >= 200 || !roomCenters.containsKey('$id')) continue;
      final runs = entry.value;
      for (var i = 0; i < runs.length; i += 3) {
        if (runs[i + 1] == point.dy.floor() &&
            point.dx >= runs[i] &&
            point.dx < runs[i] + runs[i + 2]) {
          return '$id';
        }
      }
    }
    return null;
  }
}

class VacuumEntity {
  const VacuumEntity({
    required this.entityId,
    required this.name,
    required this.state,
    required this.battery,
    this.fanSpeed,
    this.fanSpeeds = const [],
    this.mapImage,
    this.mapPositionFresh = false,
    this.mapLoading = false,
    this.mapIdentity,
    this.supportedFeatures = 0,
    this.manufacturer,
    this.model,
  });

  final String entityId;
  final String name;
  final String state;
  final int? battery;
  final String? fanSpeed;
  final List<String> fanSpeeds;
  final Uint8List? mapImage;
  final bool mapPositionFresh;
  DreameMapData? get dreameMap => DreameMapData.fromBytes(mapImage);
  final bool mapLoading;
  final String? mapIdentity;
  final int supportedFeatures;
  final String? manufacturer;
  final String? model;

  bool get isCleaning => state == 'cleaning';
  bool get isPaused => state == 'paused';
  bool get isDocked => state == 'docked' || state == 'idle';
  bool get supportsAreaCleaning => supportedFeatures & 16384 != 0;

  /// Map frames and refresh bookkeeping do not affect dashboard controls.
  bool sameControls(VacuumEntity other) =>
      entityId == other.entityId &&
      name == other.name &&
      state == other.state &&
      battery == other.battery &&
      fanSpeed == other.fanSpeed &&
      listEquals(fanSpeeds, other.fanSpeeds) &&
      supportedFeatures == other.supportedFeatures &&
      manufacturer == other.manufacturer &&
      model == other.model;

  VacuumEntity copyWith({
    String? name,
    String? state,
    int? battery,
    String? fanSpeed,
  }) {
    return VacuumEntity(
      entityId: entityId,
      name: name ?? this.name,
      state: state ?? this.state,
      battery: battery ?? this.battery,
      fanSpeed: fanSpeed ?? this.fanSpeed,
      fanSpeeds: fanSpeeds,
      mapImage: mapImage,
      mapPositionFresh: mapPositionFresh,
      mapLoading: mapLoading,
      mapIdentity: mapIdentity,
      supportedFeatures: supportedFeatures,
      manufacturer: manufacturer,
      model: model,
    );
  }

  factory VacuumEntity.fromJson(Map<String, dynamic> json) {
    final attributes = json['attributes'] as Map<String, dynamic>? ?? {};
    return VacuumEntity(
      entityId: json['entity_id'] as String,
      name: _displayName(attributes['friendly_name']),
      state: json['state'] as String? ?? 'unknown',
      battery: _readBattery(attributes),
      fanSpeed: attributes['fan_speed']?.toString(),
      fanSpeeds: (attributes['fan_speed_list'] as List<dynamic>? ?? const [])
          .map((value) => value.toString())
          .toList(growable: false),
      supportedFeatures:
          (attributes['supported_features'] as num?)?.toInt() ?? 0,
      manufacturer: attributes['manufacturer']?.toString(),
      model: attributes['model']?.toString(),
    );
  }
}

class VacuumDeviceInfo {
  const VacuumDeviceInfo({this.manufacturer, this.model});

  final String? manufacturer;
  final String? model;
}

class VacuumSegment {
  const VacuumSegment({required this.id, required this.name, this.group});

  final String id;
  final String name;
  final String? group;

  factory VacuumSegment.fromJson(Map<String, dynamic> json) => VacuumSegment(
    id: json['id'].toString(),
    name: json['name']?.toString().trim().isNotEmpty == true
        ? json['name'].toString()
        : 'Room ${json['id']}',
    group: json['group']?.toString(),
  );
}

class SegmentCleaningCapability {
  const SegmentCleaningCapability({
    required this.domain,
    required this.service,
    required this.segmentField,
    this.minimumRepeats = 1,
    this.maximumRepeats = 1,
  });

  final String domain;
  final String service;
  final String segmentField;
  final int minimumRepeats;
  final int maximumRepeats;

  bool get supportsRepeats => maximumRepeats > minimumRepeats;
}

/// The latest messages in one robot's Dreame inbox, oldest first.
class DreameInbox {
  const DreameInbox({required this.entityId, required this.messages});

  static const statePrefix = 'scrubby_messages.';
  static const updatedEventType = 'scrubby_messages_updated';

  final String entityId;
  final List<DreameNotification> messages;

  static DreameInbox? fromData(Object? data) {
    if (data is! Map<String, dynamic>) return null;
    final entityId = data['vacuum_entity_id']?.toString() ?? '';
    final messages = data['messages'];
    if (entityId.isEmpty || messages is! List) return null;
    return DreameInbox(
      entityId: entityId,
      messages: messages.reversed
          .whereType<Map<String, dynamic>>()
          .map((item) => DreameNotification.fromInboxMessage(entityId, item))
          .nonNulls
          .toList(growable: false),
    );
  }
}

enum DreameNotificationCategory {
  cleanup,
  consumable,
  information,
  warning,
  error,
}

/// A notification emitted by Tasshack's Dreame Home Assistant integration.
///
/// The integration fires these event types on the HA event bus. Keeping the
/// parser here makes the WebSocket boundary explicit and lets the native
/// notification layer remain independent from Home Assistant JSON.
class DreameNotification {
  const DreameNotification({
    required this.category,
    required this.entityId,
    required this.title,
    required this.body,
    this.code,
    this.source,
    this.messageId,
    this.sentAt,
  });

  static const supportedEventTypes = <String>{
    'dreame_vacuum_task_status',
    'dreame_vacuum_consumable',
    'dreame_vacuum_information',
    'dreame_vacuum_warning',
    'dreame_vacuum_error',
    'dreame_vacuum_low_water',
    'dreame_vacuum_drainage_status',
  };

  final DreameNotificationCategory category;
  final String entityId;
  final String title;
  final String body;
  final int? code;

  /// The robot condition behind this notification, used to recognise the same
  /// condition arriving both as an integration event and as an inbox message.
  final String? source;

  /// Identifies a message from the Dreame app's inbox. Null for events.
  final String? messageId;
  final DateTime? sentAt;

  static const _consumableServices = <String, String>{
    '9': 'mainbrush',
    '10': 'sidebrush',
    '11': 'filter',
    '16': 'sensor',
    '17': 'tankfilter',
    '18': 'moppad',
    '19': 'silverion',
    '20': 'detergent',
    '24': 'squeegee',
    '25': 'dirtywaterchannel',
    '26': 'onboarddirtywatertank',
    '29': 'deodorizer',
    '30': 'wheel',
    '31': 'scaleinhibitor',
    '32': 'fluffingroller',
    '33': 'rollermopfilter',
    '35': 'wateroutletfilter',
  };

  /// Parses a message published by the scrubby_messages component. Messages of
  /// an unknown kind are still shown, because the Dreame app showed them too.
  static DreameNotification? fromInboxMessage(
    String entityId,
    Map<String, dynamic> message,
  ) {
    final id = message['id']?.toString() ?? '';
    if (id.isEmpty) return null;
    final text = message['text']?.toString().trim() ?? '';
    final value = message['value']?.toString();
    final consumable = _consumableServices[message['siid']?.toString()];
    final origin = [
      message['siid'],
      message['piid'],
      message['eiid'],
    ].join('.');
    final source = switch (origin) {
      '2.2.0' => 'fault:$value',
      '4.41.0' => 'water:$value',
      '4.60.0' => 'drainage:$value',
      '4.0.2' => 'completed',
      _ => consumable == null ? null : 'consumable:$consumable',
    };
    final (category, title) = switch (source?.split(':').first) {
      'completed' => (DreameNotificationCategory.cleanup, 'Cleanup completed'),
      'consumable' => (
        DreameNotificationCategory.consumable,
        'Maintenance needed',
      ),
      'water' => (DreameNotificationCategory.warning, 'Clean water tank'),
      'drainage' => (DreameNotificationCategory.warning, 'Water drainage'),
      _ when _integer(message['type']) == 1 => (
        DreameNotificationCategory.error,
        'Robot error',
      ),
      _ => (DreameNotificationCategory.warning, 'Robot message'),
    };
    return DreameNotification(
      category: category,
      entityId: entityId,
      title: title,
      body: text.isEmpty ? 'Open the Dreame app for details.' : text,
      code: _integer(value),
      source: source,
      messageId: id,
      sentAt: DateTime.tryParse(message['sent_at']?.toString() ?? ''),
    );
  }

  static DreameNotification? fromHomeAssistantEvent(
    Map<String, dynamic> event,
  ) {
    final eventType = event['event_type']?.toString() ?? '';
    if (!supportedEventTypes.contains(eventType)) return null;
    final data = event['data'] as Map<String, dynamic>? ?? const {};
    final entityId = data['entity_id']?.toString() ?? '';
    final suffix = eventType.substring('dreame_vacuum_'.length);
    return switch (suffix) {
      'task_status' => _taskNotification(entityId, data),
      'consumable' => DreameNotification(
        category: DreameNotificationCategory.consumable,
        entityId: entityId,
        title: 'Maintenance needed',
        body: _consumableMessage(data['consumable']?.toString()),
        source: 'consumable:${_eventKey(data['consumable']?.toString())}',
      ),
      'information' => _informationNotification(entityId, data),
      'warning' => _warningNotification(entityId, data),
      'error' => DreameNotification(
        category: DreameNotificationCategory.error,
        entityId: entityId,
        title: 'Robot error',
        body: _eventDescription(
          data['error']?.toString(),
          fallback: 'Robot error',
        ),
        code: _integer(data['code']),
        source: _codeSource('fault', data['code']),
      ),
      'low_water' => DreameNotification(
        category: DreameNotificationCategory.warning,
        entityId: entityId,
        title: 'Clean water tank',
        body: _eventDescription(
          data['low_water']?.toString(),
          fallback: 'Please fill the clean water tank.',
        ),
        code: _integer(data['code']),
        source: _codeSource('water', data['code']),
      ),
      'drainage_status' => DreameNotification(
        category: DreameNotificationCategory.warning,
        entityId: entityId,
        title: 'Water drainage',
        body: data['drainage_status'] == true
            ? 'Draining is complete.'
            : 'Draining failed. Check the base station.',
        // The integration reports success or failure, the inbox a status code.
        source: data['drainage_status'] == true ? 'drainage:2' : 'drainage:3',
      ),
      _ => null,
    };
  }

  static String? _codeSource(String kind, Object? code) =>
      code == null ? null : '$kind:$code';

  static DreameNotification _taskNotification(
    String entityId,
    Map<String, dynamic> data,
  ) {
    final completed = data['completed'] == true;
    final status = _humanize(data['status']?.toString() ?? 'Cleaning');
    if (!completed) {
      return DreameNotification(
        category: DreameNotificationCategory.cleanup,
        entityId: entityId,
        title: 'Cleaning started',
        body: status,
      );
    }
    final details = <String>[];
    final area = data['cleaned_area'];
    final minutes = data['cleaning_time'];
    if (area != null) details.add('$area m²');
    if (minutes != null) details.add('$minutes min');
    return DreameNotification(
      category: DreameNotificationCategory.cleanup,
      entityId: entityId,
      title: 'Cleanup completed',
      body: details.isEmpty ? status : details.join(' · '),
      source: 'completed',
    );
  }

  static DreameNotification? _informationNotification(
    String entityId,
    Map<String, dynamic> data,
  ) {
    final value = data['information']?.toString();
    if (_eventKey(value) == 'replacetemporarymap') return null;
    return DreameNotification(
      category: DreameNotificationCategory.information,
      entityId: entityId,
      title: 'Robot information',
      body: _informationMessage(value),
    );
  }

  static DreameNotification? _warningNotification(
    String entityId,
    Map<String, dynamic> data,
  ) {
    final value = data['warning']?.toString();
    if (_eventKey(value) == 'replacetemporarymap') return null;
    final mapWarning = _mapWarning(value);
    if (mapWarning != null) {
      return DreameNotification(
        category: DreameNotificationCategory.warning,
        entityId: entityId,
        title: mapWarning.$1,
        body: mapWarning.$2,
        code: _integer(data['code']),
      );
    }
    return DreameNotification(
      category: DreameNotificationCategory.warning,
      entityId: entityId,
      title: 'Robot warning',
      body: _eventDescription(value, fallback: 'Attention required'),
      code: _integer(data['code']),
      source: _codeSource('fault', data['code']),
    );
  }

  static (String, String)? _mapWarning(String? value) {
    final normalized = (value ?? '')
        .replaceAll(RegExp(r'[#*_`]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim()
        .toLowerCase();
    if (!normalized.contains('a new map has been generated')) return null;
    if (normalized.contains('upper limit')) {
      return (
        'Map storage full',
        'The robot created a new map, but the saved-map limit is full. Replace an existing map or discard the new one.',
      );
    }
    return (
      'New map created',
      'The robot created a new map. Save it or discard it before cleaning.',
    );
  }

  static String _consumableMessage(String? value) => switch (_eventKey(value)) {
    'mainbrush' => 'Replace the main brush and reset its counter.',
    'sidebrush' => 'Replace the side brush and reset its counter.',
    'filter' ||
    'secondaryfilter' => 'Replace the filter and reset its counter.',
    'sensor' => 'Clean the sensors and reset their counter.',
    'moppad' => 'Replace the mop pad and reset its counter.',
    'silverion' => 'Replace the silver-ion sterilizer and reset its counter.',
    'detergent' => 'Check and replace the floor-cleaning solution.',
    _ => _eventDescription(value, fallback: 'A consumable needs attention'),
  };

  static String _informationMessage(String? value) => switch (_eventKey(
    value,
  )) {
    'dustcollection' =>
      'Auto-empty was not performed during the do-not-disturb period.',
    'cleaningpaused' =>
      'Cleaning is paused because the battery is low and will resume after charging.',
    _ => _eventDescription(value, fallback: 'Robot information'),
  };

  static String _eventDescription(String? value, {required String fallback}) {
    final raw = value?.trim();
    if (raw == null || raw.isEmpty) return fallback;
    return switch (_eventKey(raw)) {
      'dustcollection' =>
        'Auto-empty was not performed during the do-not-disturb period.',
      'cleaningpaused' =>
        'Cleaning is paused because the battery is low and will resume after charging.',
      _ => _humanize(raw),
    };
  }

  static String _eventKey(String? value) =>
      (value ?? '').toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');

  static String _humanize(String value) {
    final withoutMarkdown = value
        .replaceAll(RegExp(r'!\[[^]]*\]\([^)]*\)'), '')
        .replaceAll(RegExp(r'[#*_`]'), '')
        .trim();
    if (withoutMarkdown.isEmpty) return 'Attention required';
    if (withoutMarkdown.contains(' ') || withoutMarkdown.contains('\n')) {
      return withoutMarkdown;
    }
    final words = withoutMarkdown
        .replaceAllMapped(
          RegExp(r'([a-z0-9])([A-Z])'),
          (match) => '${match[1]} ${match[2]}',
        )
        .replaceAll(RegExp(r'[_-]+'), ' ');
    return '${words[0].toUpperCase()}${words.substring(1)}';
  }

  static int? _integer(Object? value) =>
      value is num ? value.toInt() : int.tryParse(value?.toString() ?? '');
}

enum VacuumSettingKind { toggle, select, number, action }

/// A configurable Home Assistant entity belonging to the vacuum's device.
/// Dreame exposes model-specific options (including carpet behaviour) as
/// switch, select, number and button entities, so this stays capability based.
class VacuumSetting {
  const VacuumSetting({
    required this.entityId,
    required this.name,
    required this.kind,
    required this.value,
    this.options = const [],
    this.minimum,
    this.maximum,
    this.step,
    this.unit,
    this.available = true,
    this.lifeLeft,
    this.hoursLeft,
  });

  final String entityId;
  final String name;
  final VacuumSettingKind kind;
  final String value;
  final List<String> options;
  final double? minimum;
  final double? maximum;
  final double? step;
  final String? unit;
  final bool available;

  /// For a consumable reset button, the part's remaining life in percent,
  /// read from its matching Home Assistant sensor.
  final double? lifeLeft;

  /// For a consumable reset button, the part's remaining use in hours.
  final double? hoursLeft;

  bool get enabled => value == 'on';

  /// Whether this is a button that resets a consumable's wear counter, such
  /// as Dreame's "Reset Filter" or "Reset Main Brush".
  bool get isConsumableReset => isConsumableResetButton(entityId, name, kind);

  /// The part a consumable reset button resets, such as "Main brush".
  String get consumableName {
    final match = RegExp(r'\breset\s+', caseSensitive: false).firstMatch(name);
    final label = (match == null ? name : name.substring(match.end))
        .replaceFirst(RegExp(r'\s+counter$', caseSensitive: false), '')
        .trim();
    if (label.isEmpty) return name.trim();
    final words = label.split(RegExp(r'\s+'));
    return [
      for (final (index, word) in words.indexed)
        if (index == 0)
          '${word[0].toUpperCase()}${word.substring(1)}'
        else if (word.length > 1 && word == word.toUpperCase())
          word
        else
          word.toLowerCase(),
    ].join(' ');
  }

  /// This setting as it reads straight after its consumable was reset.
  VacuumSetting afterReset() => VacuumSetting(
    entityId: entityId,
    name: name,
    kind: kind,
    value: value,
    options: options,
    minimum: minimum,
    maximum: maximum,
    step: step,
    unit: unit,
    available: available,
    lifeLeft: lifeLeft == null ? null : 100,
  );

  static bool isConsumableResetButton(
    String entityId,
    String name,
    VacuumSettingKind kind,
  ) {
    if (kind != VacuumSettingKind.action) return false;
    final searchable = '${entityId.split('.').last} $name'.toLowerCase();
    return searchable.contains('reset') &&
        RegExp(
          r'brush|filter|sensor|mop|pad|silver|detergent|tank|wheel|blade|'
          r'dust|bag|scale|squeegee|deodori|consumable',
        ).hasMatch(searchable);
  }

  String get category {
    final searchable = '$entityId $name'.toLowerCase();
    if (searchable.contains('carpet') || searchable.contains('rug')) {
      return 'Carpets';
    }
    if (RegExp(r'mop|water|wash|dry|detergent').hasMatch(searchable)) {
      return 'Mopping';
    }
    if (RegExp(r'dock|empty|base|charging').hasMatch(searchable)) {
      return 'Dock';
    }
    if (RegExp(r'brush|filter|sensor|maintenance|reset').hasMatch(searchable)) {
      return 'Care & maintenance';
    }
    if (RegExp(
      r'clean|suction|route|obstacle|collision|edge|boost',
    ).hasMatch(searchable)) {
      return 'Cleaning';
    }
    return 'Robot preferences';
  }

  VacuumSetting copyWithValue(String newValue) => VacuumSetting(
    entityId: entityId,
    name: name,
    kind: kind,
    value: newValue,
    options: options,
    minimum: minimum,
    maximum: maximum,
    step: step,
    unit: unit,
    available: available,
    lifeLeft: lifeLeft,
    hoursLeft: hoursLeft,
  );
}

class HomeAssistantSchedule {
  const HomeAssistantSchedule({
    required this.id,
    required this.entityId,
    required this.title,
    required this.time,
    required this.weekdays,
    required this.vacuumEntityId,
    required this.enabled,
    this.fanSpeed,
    this.settings = const [],
    this.segmentIds = const [],
    this.cycles = 1,
  });

  final String id;
  final String entityId;
  final String title;
  final String time;
  final List<int> weekdays;
  final String vacuumEntityId;
  final bool enabled;
  final String? fanSpeed;
  final List<VacuumSetting> settings;
  final List<String> segmentIds;
  final int cycles;
}

String _displayName(Object? friendlyName) {
  final name = friendlyName?.toString().trim() ?? '';
  if (name.isEmpty) return 'Robot vacuum';

  final words = name.split(RegExp(r'\s+'));
  if (words.length.isEven) {
    final midpoint = words.length ~/ 2;
    final firstHalf = words.take(midpoint).join(' ');
    final secondHalf = words.skip(midpoint).join(' ');
    if (firstHalf == secondHalf) return firstHalf;
  }

  return name;
}

String _settingDisplayName(String entityId) {
  final slug = entityId.split('.').last.replaceAll('_', ' ');
  return slug.isEmpty
      ? 'Robot setting'
      : '${slug[0].toUpperCase()}${slug.substring(1)}';
}

int? _readBattery(Map<String, dynamic> attributes) {
  for (final key in const [
    'battery_level',
    'battery',
    'battery_percentage',
    'battery_percent',
  ]) {
    final value = _percentage(attributes[key]);
    if (value != null) return value;
  }
  return null;
}

int? _percentage(Object? value) {
  final number = value is num
      ? value.toDouble()
      : double.tryParse(value?.toString().replaceAll('%', '').trim() ?? '');
  if (number == null || !number.isFinite || number < 0 || number > 100) {
    return null;
  }
  return number.round();
}

enum HomeAssistantConnectionStatus { connected, reconnecting, offline }

class HomeAssistantAuthenticationException implements Exception {
  const HomeAssistantAuthenticationException([
    this.message = 'That access token was not accepted.',
  ]);

  final String message;

  @override
  String toString() => message;
}

class HomeAssistantClient {
  HomeAssistantClient(
    String url,
    this.token, {
    http.Client? httpClient,
    this.notificationOnly = false,
    Map<String, Map<String, Uint8List>> cachedMapFrames = const {},
    Map<String, String> cachedMapIdentities = const {},
    this.mapCatchupInterval = const Duration(seconds: 3),
    this.activeMapInterval = const Duration(seconds: 1),
    this.mapCatchupAttempts = 8,
    this.scheduleCheckInterval = const Duration(seconds: 30),
    this.heartbeatInterval = const Duration(minutes: 2),
    this.heartbeatTimeout = const Duration(seconds: 15),
    this.connectionTimeout = const Duration(seconds: 12),
    this.reconnectDelays = const [
      Duration(seconds: 3),
      Duration(seconds: 10),
      Duration(seconds: 30),
      Duration(minutes: 1),
      Duration(minutes: 5),
      Duration(minutes: 15),
    ],
  }) : assert(reconnectDelays.isNotEmpty),
       assert(mapCatchupInterval > Duration.zero),
       assert(activeMapInterval > Duration.zero),
       assert(mapCatchupAttempts >= 0),
       assert(scheduleCheckInterval > Duration.zero),
       baseUrl = url.trim().replaceFirst(RegExp(r'/$'), ''),
       _mapFrames = {
         for (final entry in cachedMapFrames.entries)
           entry.key: Map.of(entry.value),
       },
       _httpClient = httpClient ?? http.Client(),
       _ownsHttpClient = httpClient == null {
    for (final entry in cachedMapIdentities.entries) {
      final image = _mapFrames[entry.key]?[entry.value];
      if (image == null) continue;
      _mapIdentities[entry.key] = entry.value;
      _mapImages[entry.key] = image;
    }
  }

  final String baseUrl;
  final String token;
  final bool notificationOnly;
  final Duration mapCatchupInterval;
  final Duration activeMapInterval;
  final int mapCatchupAttempts;
  final Duration scheduleCheckInterval;
  final DateTime _scheduleMonitoringSince = DateTime.now().toUtc();
  final Set<String> _reportedScheduleRuns = {};
  Timer? _scheduleCheckTimer;
  bool _checkingSchedules = false;
  final http.Client _httpClient;
  final bool _ownsHttpClient;
  final Duration heartbeatInterval;
  final Duration heartbeatTimeout;
  final Duration connectionTimeout;
  final List<Duration> reconnectDelays;
  final _vacuumUpdates = StreamController<List<VacuumEntity>>.broadcast();
  final _notificationUpdates = StreamController<DreameNotification>.broadcast();
  final _inboxUpdates = StreamController<DreameInbox>.broadcast();
  final Map<String, DreameInbox> _inboxes = {};
  final _connectionUpdates =
      StreamController<HomeAssistantConnectionStatus>.broadcast();
  final Map<String, Map<String, dynamic>> _states = {};
  final Map<String, num> _lastPositiveCleanedArea = {};
  final Map<String, num> _lastPositiveCleaningTime = {};
  final Map<String, Uint8List> _mapImages = {};
  final Set<String> _freshMapPositions = {};
  final _mapClock = Stopwatch()..start();
  final Map<String, (Object frame, Duration firstSeen)> _movingMapFrames = {};

  final Map<String, String> _mapIdentities = {};
  final Map<String, int> _mapIdentityEpochs = {};
  final Map<String, Map<String, Uint8List>> _mapFrames;
  Map<String, Map<String, Uint8List>> get cachedMapFrames => _mapFrames;
  final Map<String, String> _mapEntityIds = {};
  final Map<String, Timer> _mapRefreshTimers = {};
  final Set<String> _mapFetchesInFlight = {};
  final Set<String> _mapFetchesAttempted = {};
  final Map<String, int> _mapRefreshVersions = {};
  final Map<String, int> _mapAppliedVersions = {};
  Timer? _mapCatchupTimer;
  final Map<int, Completer<Object?>> _pendingCommands = {};
  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _socketSubscription;
  Timer? _reconnectTimer;
  Timer? _heartbeatTimer;
  Timer? _heartbeatTimeoutTimer;
  int? _heartbeatCommandId;
  bool _closed = false;
  bool _suspended = false;
  bool _isConnecting = false;
  int _connectionGeneration = 0;
  int _reconnectAttempts = 0;
  HomeAssistantConnectionStatus _connectionStatus =
      HomeAssistantConnectionStatus.connected;
  static const _metricSubscriptionId = 20;
  int _nextCommandId = _metricSubscriptionId + 1;
  String _locationName = 'Home';

  Stream<List<VacuumEntity>> get vacuumUpdates => _vacuumUpdates.stream;
  static const notificationEventTypes = <String>{
    ...DreameNotification.supportedEventTypes,
    DreameInbox.updatedEventType,
  };

  Stream<DreameNotification> get notificationUpdates =>
      _notificationUpdates.stream;

  /// Emits each inbox on every connection and whenever it changes, so messages
  /// sent while disconnected are not lost.
  Stream<DreameInbox> get inboxUpdates => _inboxUpdates.stream;

  /// Inboxes received so far, for listeners attached after connecting.
  Iterable<DreameInbox> get inboxes => _inboxes.values;
  Stream<HomeAssistantConnectionStatus> get connectionUpdates =>
      _connectionUpdates.stream;
  HomeAssistantConnectionStatus get connectionStatus => _connectionStatus;

  Map<String, String> get _headers => {
    'Authorization': 'Bearer $token',
    'Content-Type': 'application/json',
  };

  static const _scrubbyAutomationPrefix = 'scrubby_';
  static const _scrubbyAutomationDescription =
      'Managed by Scrubby. Edit this schedule in the Scrubby app.';

  Future<String> connect() async {
    talker.info('Opening Home Assistant WebSocket connection');
    await _openSocket(isInitialConnection: true);
    return _locationName;
  }

  Future<List<VacuumEntity>> fetchVacuums() async {
    final states = _states.values.toList(growable: false);
    final vacuumStates = states.where(
      (item) => (item['entity_id'] as String? ?? '').startsWith('vacuum.'),
    );
    final vacuums = <VacuumEntity>[];
    for (final state in vacuumStates) {
      final vacuum = VacuumEntity.fromJson(state);
      final battery = vacuum.battery ?? _findBattery(state, states);
      final mapEntity = _findMapEntity(state, states);
      _syncMapIdentity(vacuum.entityId, state, mapEntity);
      // Fetch camera images separately, after the dashboard is ready.
      // A slow Dreame render must not hold up WebSocket state on cold start.
      vacuums.add(
        VacuumEntity(
          entityId: vacuum.entityId,
          name: vacuum.name,
          state: vacuum.state,
          battery: battery,
          fanSpeed: vacuum.fanSpeed,
          fanSpeeds: vacuum.fanSpeeds,
          mapImage: _mapImages[vacuum.entityId],
          mapPositionFresh: _freshMapPositions.contains(vacuum.entityId),
          mapIdentity: _mapIdentities[vacuum.entityId],
          mapLoading: _isMapLoading(vacuum.entityId),
          supportedFeatures: vacuum.supportedFeatures,
          manufacturer: vacuum.manufacturer,
          model: vacuum.model,
        ),
      );
    }
    talker.info('Loaded ${vacuums.length} vacuum entities');
    return vacuums;
  }

  Uri get _webSocketUri {
    final uri = Uri.parse(baseUrl);
    return uri.replace(
      scheme: uri.scheme == 'https' ? 'wss' : 'ws',
      path: '${uri.path.replaceFirst(RegExp(r'/$'), '')}/api/websocket',
      query: null,
      fragment: null,
    );
  }

  Future<void> _openSocket({required bool isInitialConnection}) async {
    if (_closed || _suspended || _isConnecting) return;
    _isConnecting = true;
    _reconnectTimer?.cancel();
    final generation = ++_connectionGeneration;
    final ready = Completer<void>();
    var hasConfig = false;
    var hasStates = false;
    var notificationSubscriptions = 0;
    var metricSubscriptionReady = !notificationOnly;

    void completeWhenReady() {
      final dashboardReady = !notificationOnly && hasConfig && hasStates;
      final notificationsReady =
          notificationOnly &&
          hasStates &&
          metricSubscriptionReady &&
          notificationSubscriptions == notificationEventTypes.length;
      if ((dashboardReady || notificationsReady) && !ready.isCompleted) {
        ready.complete();
      }
    }

    try {
      final channel = WebSocketChannel.connect(_webSocketUri);
      _channel = channel;
      await channel.ready.timeout(connectionTimeout);
      _socketSubscription = channel.stream.listen(
        (message) {
          if (_closed || generation != _connectionGeneration) return;
          try {
            final data = jsonDecode(message as String) as Map<String, dynamic>;
            switch (data['type']) {
              case 'auth_required':
                channel.sink.add(
                  jsonEncode({'type': 'auth', 'access_token': token}),
                );
              case 'auth_ok':
                if (!notificationOnly) {
                  channel.sink.add(jsonEncode({'id': 1, 'type': 'get_config'}));
                  channel.sink.add(jsonEncode({'id': 2, 'type': 'get_states'}));
                } else {
                  channel.sink.add(jsonEncode({'id': 1, 'type': 'get_states'}));
                }
                final eventTypes = [
                  if (!notificationOnly) 'state_changed',
                  ...notificationEventTypes,
                ];
                for (var index = 0; index < eventTypes.length; index++) {
                  channel.sink.add(
                    jsonEncode({
                      'id': index + (notificationOnly ? 2 : 3),
                      'type': 'subscribe_events',
                      'event_type': eventTypes[index],
                    }),
                  );
                }
              case 'auth_invalid':
                if (!ready.isCompleted) {
                  ready.completeError(
                    const HomeAssistantAuthenticationException(),
                  );
                }
              case 'result':
                final commandId = data['id'] as int?;
                final pending = commandId == null
                    ? null
                    : _pendingCommands.remove(commandId);
                if (pending != null) {
                  if (data['success'] != true) {
                    final error =
                        data['error'] as Map<String, dynamic>? ?? const {};
                    pending.completeError(
                      Exception(
                        error['message']?.toString() ??
                            'Home Assistant rejected the request.',
                      ),
                    );
                    return;
                  }
                  pending.complete(data['result']);
                  return;
                }
                if (data['success'] != true) {
                  if (ready.isCompleted) return;
                  ready.completeError(
                    Exception('Home Assistant rejected a WebSocket request.'),
                  );
                  return;
                }
                if (notificationOnly) {
                  final commandId = data['id'] as int?;
                  if (commandId == 1) {
                    final states = data['result'] as List<dynamic>? ?? const [];
                    _replaceNotificationStates(states);
                    hasStates = true;
                    final metricIds = _states.keys
                        .where(_isCleaningMetricEntityId)
                        .toList(growable: false);
                    if (metricIds.isEmpty) {
                      metricSubscriptionReady = true;
                    } else {
                      channel.sink.add(
                        jsonEncode({
                          'id': _metricSubscriptionId,
                          'type': 'subscribe_trigger',
                          'trigger': {
                            'platform': 'state',
                            'entity_id': metricIds,
                          },
                        }),
                      );
                    }
                  } else if (commandId == _metricSubscriptionId) {
                    metricSubscriptionReady = true;
                  } else {
                    notificationSubscriptions++;
                  }
                  completeWhenReady();
                  return;
                }
                if (data['id'] == 1) {
                  final result = data['result'] as Map<String, dynamic>? ?? {};
                  _locationName = result['location_name'] as String? ?? 'Home';
                  hasConfig = true;
                  completeWhenReady();
                } else if (data['id'] == 2) {
                  final states = data['result'] as List<dynamic>? ?? const [];
                  _replaceStates(states);
                  hasStates = true;
                  completeWhenReady();
                  if (!isInitialConnection) {
                    _emitVacuumUpdate();
                    _scheduleAllMapRefreshes();
                  }
                }
              case 'event':
                if (notificationOnly && data['id'] == _metricSubscriptionId) {
                  final trigger = data['event'] as Map<String, dynamic>?;
                  final variables =
                      trigger?['variables'] as Map<String, dynamic>?;
                  final details =
                      variables?['trigger'] as Map<String, dynamic>?;
                  final state = details?['to_state'];
                  if (state is Map<String, dynamic>) {
                    _rememberCleaningMetric(state);
                  }
                } else {
                  _handleEvent(data);
                }
              case 'pong':
                if (data['id'] == _heartbeatCommandId) {
                  _heartbeatTimeoutTimer?.cancel();
                  _heartbeatTimeoutTimer = null;
                  _heartbeatCommandId = null;
                }
            }
          } catch (error, stackTrace) {
            if (!ready.isCompleted) ready.completeError(error, stackTrace);
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          if (!ready.isCompleted) ready.completeError(error, stackTrace);
          _handleDisconnect(generation);
        },
        onDone: () {
          if (!ready.isCompleted) {
            ready.completeError(
              Exception('Home Assistant closed the WebSocket connection.'),
            );
          }
          _handleDisconnect(generation);
        },
        cancelOnError: true,
      );
      await ready.future.timeout(connectionTimeout);
      _reconnectAttempts = 0;
      _setConnectionStatus(HomeAssistantConnectionStatus.connected);
      talker.info('Home Assistant WebSocket connected');
      _startHeartbeat(generation);
      _scheduleCheckTimer?.cancel();
      _scheduleCheckTimer = Timer.periodic(scheduleCheckInterval, (_) {
        unawaited(_checkScheduleFailures());
      });
      unawaited(_checkScheduleFailures());
    } catch (error, stackTrace) {
      talker.handle(
        error,
        stackTrace,
        'Home Assistant WebSocket connection failed',
      );
      if (generation == _connectionGeneration) {
        _connectionGeneration++;
        final subscription = _socketSubscription;
        final channel = _channel;
        _socketSubscription = null;
        _channel = null;
        unawaited(subscription?.cancel() ?? Future<void>.value());
        unawaited(channel?.sink.close() ?? Future<void>.value());
      }
      if (isInitialConnection) rethrow;
      _scheduleReconnect();
    } finally {
      _isConnecting = false;
    }
  }

  // Service exceptions abort HA automations without firing a Dreame robot
  // error event. Read traces in both foreground and notification-only clients.
  Future<void> _checkScheduleFailures() async {
    if (_checkingSchedules ||
        _closed ||
        _suspended ||
        _channel == null ||
        !_notificationUpdates.hasListener) {
      return;
    }
    _checkingSchedules = true;
    final generation = _connectionGeneration;
    try {
      final result = await _sendSocketCommand({
        'type': 'trace/list',
        'domain': 'automation',
      });
      if (result is! List || generation != _connectionGeneration) return;
      for (final summary in result.whereType<Map<String, dynamic>>()) {
        final id = summary['item_id']?.toString() ?? '';
        final runId = summary['run_id']?.toString() ?? '';
        final timestamp = summary['timestamp'];
        final start = timestamp is Map
            ? DateTime.tryParse(timestamp['start']?.toString() ?? '')
            : null;
        final runKey = '$id/$runId';
        if (!id.startsWith(_scrubbyAutomationPrefix) ||
            runId.isEmpty ||
            summary['state'] != 'stopped' ||
            start == null ||
            start.isBefore(_scheduleMonitoringSince) ||
            _reportedScheduleRuns.contains(runKey)) {
          continue;
        }
        var error = summary['error']?.toString();
        // wait_template with continue_on_timeout:false stops without an error.
        if ((error == null || error.isEmpty) &&
            summary['script_execution'] == 'aborted') {
          final trace = await _sendSocketCommand({
            'type': 'trace/get',
            'domain': 'automation',
            'item_id': id,
            'run_id': runId,
          });
          if (trace is Map) {
            final steps = trace['trace'];
            final last = steps is Map ? steps[summary['last_step']] : null;
            if (last is List && last.isNotEmpty) {
              final step = last.last;
              final result = step is Map ? step['result'] : null;
              final wait = result is Map ? result['wait'] : null;
              if (wait is Map && wait['completed'] == false) {
                error = 'Timed out waiting for the robot to be ready.';
              }
            }
          }
        }
        if (_closed || _suspended || generation != _connectionGeneration) {
          return;
        }
        _reportedScheduleRuns.add(runKey);
        if (error == null || error.isEmpty) continue;
        final state = _states.values.where((state) {
          final attributes = state['attributes'];
          return attributes is Map && attributes['id'] == id;
        }).firstOrNull;
        final attributes = state?['attributes'];
        final name = attributes is Map
            ? attributes['friendly_name']?.toString() ?? id
            : id;
        _notificationUpdates.add(
          DreameNotification(
            category: DreameNotificationCategory.error,
            entityId: state?['entity_id']?.toString() ?? 'automation.$id',
            title: 'Scheduled cleaning failed',
            body: '$name: $error',
          ),
        );
      }
    } catch (error, stackTrace) {
      // Trace access requires an administrator token. A rejected diagnostic
      // request must not break the connection or robot event notifications.
      talker.handle(
        error,
        stackTrace,
        'Could not check scheduled cleaning failures',
      );
    } finally {
      _checkingSchedules = false;
    }
  }

  void _replaceStates(List<dynamic> states) {
    _states.clear();
    for (final item in states) {
      if (item is Map<String, dynamic>) {
        final entityId = item['entity_id'] as String?;
        if (entityId != null) _states[entityId] = item;
      }
    }
    for (final state in _states.values) {
      _rememberCleaningMetric(state);
      _readInboxState(state);
    }
  }

  void _readInboxState(Map<String, dynamic> state) {
    final entityId = state['entity_id']?.toString() ?? '';
    if (entityId.startsWith(DreameInbox.statePrefix)) {
      _updateInbox(state['attributes']);
    }
  }

  void _updateInbox(Object? data) {
    final inbox = DreameInbox.fromData(data);
    if (inbox == null) return;
    _inboxes[inbox.entityId] = inbox;
    _inboxUpdates.add(inbox);
  }

  void _replaceNotificationStates(List<dynamic> states) {
    _states.clear();
    for (final item in states) {
      if (item is! Map<String, dynamic>) continue;
      _readInboxState(item);
      final entityId = item['entity_id'] as String?;
      if (entityId == null ||
          (!entityId.startsWith('vacuum.') &&
              !entityId.startsWith('automation.') &&
              !_isCleaningMetricEntityId(entityId))) {
        continue;
      }
      _states[entityId] = item;
      _rememberCleaningMetric(item);
    }
  }

  bool _isCleaningMetricEntityId(String entityId) =>
      entityId.startsWith('sensor.') &&
      (entityId.endsWith('_cleaned_area') ||
          entityId.endsWith('_cleaning_time'));

  void _handleEvent(Map<String, dynamic> message) {
    final rawEvent = message['event'] as Map<String, dynamic>?;
    if (rawEvent == null) return;
    if (rawEvent['event_type'] == DreameInbox.updatedEventType) {
      _updateInbox(rawEvent['data']);
      return;
    }
    final event = _repairTaskMetrics(_repairVacuumId(rawEvent));
    final notification = DreameNotification.fromHomeAssistantEvent(event);
    if (notification != null) {
      // The integration repeats these after every Home Assistant restart until
      // the robot clears its flag, even once the tank is full. The inbox has
      // one message per alert, so it replaces them when it is available.
      if (_inboxes.containsKey(notification.entityId) &&
          const {
            'dreame_vacuum_low_water',
            'dreame_vacuum_drainage_status',
          }.contains(event['event_type'])) {
        return;
      }
      talker.debug(
        'Received Home Assistant ${notification.category.name} event',
      );
      _notificationUpdates.add(notification);
      return;
    }
    if (event['event_type'] != 'state_changed') return;
    final data = event['data'] as Map<String, dynamic>?;
    final entityId = data?['entity_id'] as String?;
    if (entityId == null) return;
    final oldState = _states[entityId];
    final newState = data?['new_state'];
    if (oldState != null) _rememberCleaningMetric(oldState);
    if (newState is Map<String, dynamic>) {
      _states[entityId] = newState;
      _rememberCleaningMetric(newState);
    } else {
      _states.remove(entityId);
    }
    if (entityId.startsWith('vacuum.') ||
        _isBatteryState(oldState) ||
        _isBatteryState(newState)) {
      _emitVacuumUpdate();
      if (entityId.startsWith('vacuum.') && !_mapImages.containsKey(entityId)) {
        _scheduleMapRefresh(entityId);
      }
    }
    if (entityId.startsWith('vacuum.') &&
        oldState?['state'] != 'cleaning' &&
        newState is Map &&
        newState['state'] == 'cleaning') {
      refreshMaps();
    }
    if (entityId.startsWith('vacuum.') &&
        oldState?['state'] != (newState is Map ? newState['state'] : null) &&
        (oldState?['state'] == 'cleaning' ||
            oldState?['state'] == 'returning' ||
            oldState?['state'] == 'paused') &&
        (newState is Map &&
            (newState['state'] == 'returning' ||
                newState['state'] == 'docked' ||
                newState['state'] == 'idle'))) {
      refreshMaps();
    }
    if (entityId.startsWith('camera.') || entityId.startsWith('image.')) {
      _scheduleAffectedMapRefreshes(entityId);
      _emitVacuumUpdate();
    }
  }

  /// The integration generates the entity ID in its events afresh. Because the
  /// real one is taken, it usually reports `vacuum.robot_2` for `vacuum.robot`.
  Map<String, dynamic> _repairVacuumId(Map<String, dynamic> event) {
    final data = event['data'];
    if (event['event_type'] == 'state_changed' ||
        data is! Map<String, dynamic>) {
      return event;
    }
    final entityId = data['entity_id']?.toString() ?? '';
    final repaired = entityId.replaceFirst(RegExp(r'_\d+$'), '');
    if (_states.containsKey(entityId) || !_states.containsKey(repaired)) {
      return event;
    }
    return {
      ...event,
      'data': {...data, 'entity_id': repaired},
    };
  }

  Map<String, dynamic> _repairTaskMetrics(Map<String, dynamic> event) {
    if (event['event_type'] != 'dreame_vacuum_task_status') return event;
    final data = event['data'];
    if (data is! Map<String, dynamic>) return event;
    final entityId = data['entity_id']?.toString();
    if (entityId == null || entityId.isEmpty) return event;

    if (data['completed'] != true) {
      _lastPositiveCleanedArea.remove(entityId);
      _lastPositiveCleaningTime.remove(entityId);
      return event;
    }

    final repaired = Map<String, dynamic>.from(data);
    var changed = false;
    if (!_isPositiveMetric(repaired['cleaned_area'])) {
      final area = _lastPositiveCleanedArea[entityId];
      if (area != null) {
        repaired['cleaned_area'] = area;
        changed = true;
      }
    }
    if (!_isPositiveMetric(repaired['cleaning_time'])) {
      final minutes = _lastPositiveCleaningTime[entityId];
      if (minutes != null) {
        repaired['cleaning_time'] = minutes;
        changed = true;
      }
    }
    return changed ? {...event, 'data': repaired} : event;
  }

  void _rememberCleaningMetric(Map<String, dynamic> state) {
    final sensorId = state['entity_id']?.toString();
    if (sensorId == null || !sensorId.startsWith('sensor.')) return;
    final value = _positiveMetric(state['state']);
    if (value == null) return;

    const areaSuffix = '_cleaned_area';
    const timeSuffix = '_cleaning_time';
    if (sensorId.endsWith(areaSuffix)) {
      final vacuumId = _vacuumIdForMetricSensor(sensorId, areaSuffix);
      if (vacuumId != null) _lastPositiveCleanedArea[vacuumId] = value;
    } else if (sensorId.endsWith(timeSuffix)) {
      final vacuumId = _vacuumIdForMetricSensor(sensorId, timeSuffix);
      if (vacuumId != null) _lastPositiveCleaningTime[vacuumId] = value;
    }
  }

  String? _vacuumIdForMetricSensor(String sensorId, String suffix) {
    final objectId = sensorId.substring('sensor.'.length);
    final vacuumObjectId = objectId.substring(
      0,
      objectId.length - suffix.length,
    );
    final exact = 'vacuum.$vacuumObjectId';
    if (_states.containsKey(exact)) return exact;

    final vacuumIds = _states.keys
        .where((entityId) => entityId.startsWith('vacuum.'))
        .toList(growable: false);
    return vacuumIds.length == 1 ? vacuumIds.single : null;
  }

  bool _isPositiveMetric(Object? value) => _positiveMetric(value) != null;

  num? _positiveMetric(Object? value) {
    final number = value is num
        ? value
        : num.tryParse(value?.toString().trim() ?? '');
    if (number == null || number <= 0) return null;
    return number;
  }

  bool _isBatteryState(Object? state) {
    if (state is! Map<String, dynamic>) return false;
    final entityId = state['entity_id']?.toString().toLowerCase() ?? '';
    final attributes = state['attributes'] as Map<String, dynamic>? ?? const {};
    return entityId.startsWith('sensor.') &&
        (attributes['device_class'] == 'battery' ||
            entityId.contains('battery'));
  }

  // A live camera can represent several saved floors.
  void _syncMapIdentity(
    String vacuumId,
    Map<String, dynamic> vacuum,
    Map<String, dynamic>? camera,
  ) {
    if (camera == null) {
      _freshMapPositions.remove(vacuumId);
      _mapEntityIds.remove(vacuumId);
      // A temporarily missing camera must not clear the last confirmed frame.
      // Keep its identity so a different floor still selects its own cache.
      return;
    }
    final cameraId = camera['entity_id'] as String;
    _mapEntityIds[vacuumId] = cameraId;
    // Dreame drops map attributes while its camera is unavailable. This is
    // not a floor change, and its HTTP preview must not replace the cache.
    if (camera['state'] == 'unavailable') {
      _freshMapPositions.remove(vacuumId);
      return;
    }
    Object? floorAttribute(Map<String, dynamic> source, String key) {
      final fields = source['attributes'] as Map?;
      if (source == camera && key == 'map_id') {
        return fields?['saved_map_id'] ?? fields?['map_id'];
      }
      return fields?[key];
    }

    final identity = jsonEncode([
      cameraId,
      for (final source in [vacuum, camera])
        for (final key in [
          'map_id',
          'map_name',
          'selected_map',
          'floor',
          'floor_id',
        ])
          floorAttribute(source, key)?.toString(),
    ]);
    if (_mapIdentities[vacuumId] != identity) {
      _freshMapPositions.remove(vacuumId);
      _movingMapFrames.remove(vacuumId);
      _mapIdentityEpochs[vacuumId] = (_mapIdentityEpochs[vacuumId] ?? 0) + 1;
      final frame = _mapFrames[vacuumId]?[identity];
      if (frame == null) {
        _mapImages.remove(vacuumId);
      } else {
        _mapImages[vacuumId] = frame;
      }
      _mapFetchesAttempted.remove(vacuumId);
    }
    _mapIdentities[vacuumId] = identity;
  }

  bool _isMapLoading(String vacuumId) =>
      _mapRefreshTimers.containsKey(vacuumId) ||
      _mapFetchesInFlight.contains(vacuumId) ||
      (_mapEntityIds.containsKey(vacuumId) &&
          !_mapFetchesAttempted.contains(vacuumId));

  void _emitVacuumUpdate() {
    if (_closed) return;
    final states = _states.values.toList(growable: false);
    final vacuums = states
        .where(
          (item) => (item['entity_id'] as String? ?? '').startsWith('vacuum.'),
        )
        .map((state) {
          final parsed = VacuumEntity.fromJson(state);
          _syncMapIdentity(
            parsed.entityId,
            state,
            _findMapEntity(state, states),
          );
          return VacuumEntity(
            entityId: parsed.entityId,
            name: parsed.name,
            state: parsed.state,
            battery: parsed.battery ?? _findBattery(state, states),
            fanSpeed: parsed.fanSpeed,
            fanSpeeds: parsed.fanSpeeds,
            mapImage: _mapImages[parsed.entityId],
            mapPositionFresh: _freshMapPositions.contains(parsed.entityId),
            mapIdentity: _mapIdentities[parsed.entityId],
            manufacturer: parsed.manufacturer,
            model: parsed.model,
            mapLoading: _isMapLoading(parsed.entityId),
            supportedFeatures: parsed.supportedFeatures,
          );
        })
        .toList(growable: false);
    _vacuumUpdates.add(vacuums);
  }

  /// Recheck after opening: Dreame may initially serve the previous frame.
  void refreshMaps() {
    if (_closed || _suspended || notificationOnly) return;
    _scheduleAllMapRefreshes();
    _mapCatchupTimer?.cancel();
    if (mapCatchupAttempts == 0) return;
    bool moving(Map<String, dynamic> state) =>
        state['state'] == 'cleaning' || state['state'] == 'returning';
    bool supportsGeometry(Map<String, dynamic> state) {
      if (DreameMapData.fromBytes(_mapImages[state['entity_id']]) != null) {
        return true;
      }
      final camera = _findMapEntity(state, _states.values.toList());
      final attributes = camera?['attributes'] as Map?;
      return attributes?.containsKey('calibration_points') == true &&
          attributes?.containsKey('frame_id') == true;
    }

    final fast = _states.values.any(
      (state) =>
          (state['entity_id'] as String? ?? '').startsWith('vacuum.') &&
          moving(state) &&
          supportsGeometry(state),
    );
    final interval = fast ? activeMapInterval : mapCatchupInterval;
    final catchupDuration = mapCatchupInterval * mapCatchupAttempts;
    _mapCatchupTimer = Timer.periodic(interval, (timer) {
      if (_closed || _suspended) {
        timer.cancel();
        return;
      }
      final isMoving = _states.values.any(
        (state) =>
            (state['entity_id'] as String? ?? '').startsWith('vacuum.') &&
            moving(state),
      );
      // WebSocket camera events trigger immediate fetches, but Dreame may not
      // publish every geometry frame as a state change. Poll only as a fallback.
      final withinCatchup = interval * timer.tick <= catchupDuration;
      if (withinCatchup || isMoving) {
        _scheduleAllMapRefreshes();
      }
      if (!withinCatchup && !isMoving) timer.cancel();
    });
  }

  void _scheduleAllMapRefreshes() {
    for (final entityId in _states.keys) {
      if (entityId.startsWith('vacuum.')) _scheduleMapRefresh(entityId);
    }
  }

  void _scheduleAffectedMapRefreshes(String changedMapEntityId) {
    final states = _states.values.toList(growable: false);
    for (final vacuumState in states.where(
      (item) => (item['entity_id'] as String? ?? '').startsWith('vacuum.'),
    )) {
      final vacuumId = vacuumState['entity_id'] as String;
      final currentMap = _findMapEntity(vacuumState, states);
      final currentMapId = currentMap?['entity_id'] as String?;
      if (_mapEntityIds[vacuumId] == changedMapEntityId ||
          currentMapId == changedMapEntityId) {
        _scheduleMapRefresh(vacuumId);
      }
    }
  }

  void _scheduleMapRefresh(String vacuumId) {
    final version = (_mapRefreshVersions[vacuumId] ?? 0) + 1;
    _mapRefreshVersions[vacuumId] = version;
    // Use a leading-edge timer: resetting a debounce on every camera event
    // starves image downloads while the camera updates rapidly.
    if (_mapRefreshTimers[vacuumId]?.isActive == true ||
        _mapFetchesInFlight.contains(vacuumId)) {
      return;
    }
    final delay = _mapImages.containsKey(vacuumId)
        ? const Duration(milliseconds: 100)
        : Duration.zero;
    _mapRefreshTimers[vacuumId] = Timer(delay, () {
      _mapRefreshTimers.remove(vacuumId);
      unawaited(_refreshMap(vacuumId, _mapRefreshVersions[vacuumId]!));
    });
  }

  Future<void> _refreshMap(String vacuumId, int version) async {
    if (_closed || _suspended || !_mapFetchesInFlight.add(vacuumId)) return;
    _emitVacuumUpdate();
    try {
      final states = _states.values.toList(growable: false);
      final vacuumState = _states[vacuumId];
      if (vacuumState == null) return;
      final mapEntity = _findMapEntity(vacuumState, states);
      if (mapEntity == null) return;
      _syncMapIdentity(vacuumId, vacuumState, mapEntity);
      final identity = _mapIdentities[vacuumId];
      final identityEpoch = _mapIdentityEpochs[vacuumId];
      final mapEntityId = mapEntity['entity_id'] as String;
      final attributes = mapEntity['attributes'] as Map?;
      final isDreameMap =
          attributes?.containsKey('calibration_points') == true &&
          attributes?.containsKey('frame_id') == true;
      final elapsed = Stopwatch()..start();
      final current = _mapImages[vacuumId];
      final currentData = DreameMapData.fromBytes(current);
      final available = mapEntity['state'] != 'unavailable';
      final canFetchData = isDreameMap || currentData != null;
      Uint8List? image;
      var positionFresh = false;
      if (canFetchData && available) {
        image = await _fetchMapData(
          mapEntityId,
          floorId: attributes?['saved_map_id'],
        );
        if (_states[mapEntityId]?['state'] == 'unavailable') image = null;
        final data = DreameMapData.fromBytes(image);
        positionFresh =
            data?.position('robot_position') != null &&
            data?.json['saved_map'] != true;
      }
      if (image == null && currentData == null && canFetchData) {
        final saved = _findSelectedSavedMap(vacuumState, mapEntity, states);
        if (saved != null) {
          image = await _fetchMapData(
            saved['entity_id'] as String,
            floorId: (saved['attributes'] as Map?)?['map_id'],
          );
        }
      }
      if (image == null && currentData == null && available) {
        image = await _fetchMap(mapEntity, requireSharpMap: isDreameMap);
        if (_states[mapEntityId]?['state'] == 'unavailable') image = null;
        if (image == null &&
            isDreameMap &&
            (current == null ||
                !await _isUsableMap(current, requireSharpMap: true))) {
          final saved = _findSelectedSavedMap(vacuumState, mapEntity, states);
          if (saved != null) {
            image = await _fetchMap(saved, requireSharpMap: true);
          }
        }
      }
      if (_closed ||
          _suspended ||
          _mapEntityIds[vacuumId] != mapEntityId ||
          _mapIdentities[vacuumId] != identity ||
          _mapIdentityEpochs[vacuumId] != identityEpoch ||
          identity == null ||
          (_mapAppliedVersions[vacuumId] ?? 0) > version) {
        return;
      }
      if (positionFresh &&
          _mapPositionIsCurrent(vacuumId, DreameMapData.fromBytes(image)!)) {
        _freshMapPositions.add(vacuumId);
      } else {
        _freshMapPositions.remove(vacuumId);
      }
      if (image == null) return;
      _mapAppliedVersions[vacuumId] = version;
      if (listEquals(_mapImages[vacuumId], image)) return;
      _mapImages[vacuumId] = image;
      _mapFrames.putIfAbsent(vacuumId, () => {})[identity] = image;
      talker.info(
        'Loaded ${DreameMapData.fromBytes(image) == null ? 'camera image' : 'Dreame map data'} '
        'in ${elapsed.elapsedMilliseconds} ms '
        '(${image.length} bytes)',
      );
      _emitVacuumUpdate();
    } finally {
      _mapFetchesInFlight.remove(vacuumId);
      _mapFetchesAttempted.add(vacuumId);
      if (!_closed && !_suspended) _emitVacuumUpdate();
      // If updates arrived during the download, fetch the newest frame next.
      if (!_closed &&
          !_suspended &&
          (_mapRefreshVersions[vacuumId] ?? 0) > version) {
        _scheduleMapRefresh(vacuumId);
      }
    }
  }

  bool _mapPositionIsCurrent(String vacuumId, DreameMapData data) {
    final state = _states[vacuumId]?['state'];
    final frame = data.json['frame_id'];
    if ((state != 'cleaning' && state != 'returning') || frame == null) {
      _movingMapFrames.remove(vacuumId);
      return true;
    }
    final previous = _movingMapFrames[vacuumId];
    final now = _mapClock.elapsed;
    if (previous == null || previous.$1 != frame) {
      _movingMapFrames[vacuumId] = (frame, now);
      return true;
    }
    return now - previous.$2 < const Duration(seconds: 30);
  }

  void _handleDisconnect(int generation) {
    if (_closed || _suspended || generation != _connectionGeneration) return;
    _connectionGeneration++;
    _stopHeartbeat();
    _scheduleCheckTimer?.cancel();
    final subscription = _socketSubscription;
    final channel = _channel;
    _socketSubscription = null;
    _channel = null;
    unawaited(subscription?.cancel() ?? Future<void>.value());
    unawaited(channel?.sink.close() ?? Future<void>.value());
    _failPendingCommands(
      Exception('The Home Assistant connection was interrupted.'),
    );
    talker.warning('Home Assistant WebSocket disconnected');
    _scheduleReconnect();
  }

  void _startHeartbeat(int generation) {
    _stopHeartbeat();
    _heartbeatTimer = Timer.periodic(heartbeatInterval, (_) {
      if (_closed || generation != _connectionGeneration) return;
      final channel = _channel;
      if (channel == null || _heartbeatTimeoutTimer?.isActive == true) return;
      final id = _nextCommandId++;
      _heartbeatCommandId = id;
      try {
        channel.sink.add(jsonEncode({'id': id, 'type': 'ping'}));
      } catch (_) {
        _handleDisconnect(generation);
        return;
      }
      _heartbeatTimeoutTimer = Timer(
        heartbeatTimeout,
        () => _handleDisconnect(generation),
      );
    });
  }

  void _stopHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _heartbeatTimeoutTimer?.cancel();
    _heartbeatTimeoutTimer = null;
    _heartbeatCommandId = null;
  }

  void _scheduleReconnect() {
    if (_closed || _suspended || _reconnectTimer?.isActive == true) return;
    _reconnectAttempts++;
    _setConnectionStatus(
      _reconnectAttempts >= 3
          ? HomeAssistantConnectionStatus.offline
          : HomeAssistantConnectionStatus.reconnecting,
    );
    final delayIndex = (_reconnectAttempts - 1).clamp(
      0,
      reconnectDelays.length - 1,
    );
    final configuredDelay = reconnectDelays[delayIndex];
    final delay =
        !notificationOnly && configuredDelay > const Duration(seconds: 15)
        ? const Duration(seconds: 15)
        : configuredDelay;
    talker.info('Scheduling Home Assistant reconnect in ${delay.inSeconds}s');
    _reconnectTimer = Timer(
      delay,
      () => _openSocket(isInitialConnection: false),
    );
  }

  void _setConnectionStatus(HomeAssistantConnectionStatus status) {
    if (_connectionStatus == status) return;
    _connectionStatus = status;
    talker.info('Home Assistant connection status: ${status.name}');
    if (!_closed) _connectionUpdates.add(status);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    talker.info('Closing Home Assistant connection');
    _reconnectTimer?.cancel();
    _mapCatchupTimer?.cancel();
    _stopHeartbeat();
    _scheduleCheckTimer?.cancel();
    for (final timer in _mapRefreshTimers.values) {
      timer.cancel();
    }
    _mapRefreshTimers.clear();
    _failPendingCommands(Exception('The Home Assistant connection closed.'));
    await _socketSubscription?.cancel();
    await _channel?.sink.close();
    await _vacuumUpdates.close();
    await _notificationUpdates.close();
    await _inboxUpdates.close();
    await _connectionUpdates.close();
    if (_ownsHttpClient) _httpClient.close();
  }

  /// Temporarily releases the socket while preserving streams and cached UI
  /// state so the same client can reconnect when the app becomes visible.
  Future<void> suspend() async {
    if (_closed || _suspended) return;
    _suspended = true;
    _mapCatchupTimer?.cancel();
    for (final timer in _mapRefreshTimers.values) {
      timer.cancel();
    }
    _mapRefreshTimers.clear();
    _reconnectTimer?.cancel();
    _stopHeartbeat();
    _scheduleCheckTimer?.cancel();
    _connectionGeneration++;
    final subscription = _socketSubscription;
    final channel = _channel;
    _socketSubscription = null;
    _channel = null;
    await subscription?.cancel();
    await channel?.sink.close();
    _failPendingCommands(Exception('The Home Assistant connection suspended.'));
    talker.info('Suspended Home Assistant connection');
  }

  Future<void> resume() async {
    if (_closed || !_suspended) return;
    _suspended = false;
    _reconnectAttempts = 0;
    await _openSocket(isInitialConnection: false);
    talker.info('Resumed Home Assistant connection');
  }

  void _failPendingCommands(Object error) {
    final pending = _pendingCommands.values.toList(growable: false);
    _pendingCommands.clear();
    for (final command in pending) {
      command.completeError(error);
    }
  }

  Future<Object?> _sendSocketCommand(Map<String, Object?> command) async {
    final channel = _channel;
    if (_closed || channel == null) {
      throw Exception('Home Assistant is not connected.');
    }
    final id = _nextCommandId++;
    final completer = Completer<Object?>();
    _pendingCommands[id] = completer;
    try {
      channel.sink.add(jsonEncode({'id': id, ...command}));
      return await completer.future.timeout(const Duration(seconds: 12));
    } finally {
      _pendingCommands.remove(id);
    }
  }

  Future<List<VacuumSegment>> fetchVacuumSegments(String entityId) async {
    final result = await _sendSocketCommand({
      'type': 'vacuum/get_segments',
      'entity_id': entityId,
    });
    final data = result as Map<String, dynamic>? ?? const {};
    final segments = data['segments'] as List<dynamic>? ?? const [];
    return segments
        .whereType<Map<String, dynamic>>()
        .map(VacuumSegment.fromJson)
        .toList(growable: false);
  }

  Future<List<VacuumSetting>> fetchVacuumSettings(String vacuumEntityId) async {
    final registryResult = await _sendSocketCommand({
      'type': 'config/entity_registry/list',
    });
    final registry = (registryResult as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList(growable: false);
    final vacuumEntry = registry.where(
      (entry) => entry['entity_id'] == vacuumEntityId,
    );
    if (vacuumEntry.isEmpty) return const [];
    final deviceId = vacuumEntry.first['device_id']?.toString();
    if (deviceId == null || deviceId.isEmpty) return const [];

    const supportedDomains = {'switch', 'select', 'number', 'button'};
    final sensors = <String, ({double value, String? unit})>{};
    for (final entry in registry) {
      if (entry['device_id']?.toString() != deviceId) continue;
      final entityId = entry['entity_id']?.toString() ?? '';
      if (!entityId.startsWith('sensor.')) continue;
      final state = _states[entityId];
      final value = double.tryParse(state?['state']?.toString() ?? '');
      if (state == null || value == null) continue;
      final attributes =
          state['attributes'] as Map<String, dynamic>? ?? const {};
      sensors[entityId.split('.').last] = (
        value: value,
        unit: attributes['unit_of_measurement']?.toString(),
      );
    }
    final settings = <VacuumSetting>[];
    for (final entry in registry) {
      if (entry['device_id']?.toString() != deviceId ||
          entry['disabled_by'] != null ||
          entry['hidden_by'] != null) {
        continue;
      }
      final entityId = entry['entity_id']?.toString() ?? '';
      final domain = entityId.split('.').first;
      if (!supportedDomains.contains(domain)) continue;
      final state = _states[entityId];
      if (state == null) continue;
      final attributes =
          state['attributes'] as Map<String, dynamic>? ?? const {};
      final rawName = entry['name']?.toString().trim().isNotEmpty == true
          ? entry['name'].toString()
          : attributes['friendly_name']?.toString() ??
                entry['original_name']?.toString() ??
                entityId.split('.').last.replaceAll('_', ' ');
      final name = _settingName(rawName, vacuumEntityId);
      final kind = switch (domain) {
        'switch' => VacuumSettingKind.toggle,
        'select' => VacuumSettingKind.select,
        'number' => VacuumSettingKind.number,
        _ => VacuumSettingKind.action,
      };
      final life = VacuumSetting.isConsumableResetButton(entityId, name, kind)
          ? _consumableLife(entityId, sensors)
          : null;
      settings.add(
        VacuumSetting(
          entityId: entityId,
          name: name,
          kind: kind,
          value: state['state']?.toString() ?? 'unknown',
          lifeLeft: life?.lifeLeft,
          hoursLeft: life?.hoursLeft,
          options: (attributes['options'] as List<dynamic>? ?? const [])
              .map((option) => option.toString())
              .toList(growable: false),
          minimum: (attributes['min'] as num?)?.toDouble(),
          maximum: (attributes['max'] as num?)?.toDouble(),
          step: (attributes['step'] as num?)?.toDouble(),
          unit: attributes['unit_of_measurement']?.toString(),
          // A button's state is when it was last pressed, so a button that
          // has never been pressed reads as unknown but still works.
          available:
              state['state'] != 'unavailable' &&
              (domain == 'button' || state['state'] != 'unknown'),
        ),
      );
    }
    const categoryOrder = [
      'Carpets',
      'Cleaning',
      'Mopping',
      'Dock',
      'Care & maintenance',
      'Robot preferences',
    ];
    settings.sort((a, b) {
      final category = categoryOrder
          .indexOf(a.category)
          .compareTo(categoryOrder.indexOf(b.category));
      return category != 0 ? category : a.name.compareTo(b.name);
    });
    return settings;
  }

  Future<VacuumDeviceInfo?> fetchVacuumDeviceInfo(String vacuumEntityId) async {
    final registryResult = await _sendSocketCommand({
      'type': 'config/entity_registry/list',
    });
    final registry = (registryResult as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>();
    final vacuumEntry = registry.where(
      (entry) => entry['entity_id'] == vacuumEntityId,
    );
    if (vacuumEntry.isEmpty) return null;
    final deviceId = vacuumEntry.first['device_id']?.toString();
    if (deviceId == null || deviceId.isEmpty) return null;

    final devicesResult = await _sendSocketCommand({
      'type': 'config/device_registry/list',
    });
    final devices = (devicesResult as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>();
    final matches = devices.where((device) => device['id'] == deviceId);
    if (matches.isEmpty) return null;
    final device = matches.first;
    return VacuumDeviceInfo(
      manufacturer: device['manufacturer']?.toString(),
      model: device['model']?.toString(),
    );
  }

  Future<SegmentCleaningCapability?> fetchSegmentCleaningCapability() async {
    final response = await _httpClient
        .get(Uri.parse('$baseUrl/api/services'), headers: _headers)
        .timeout(const Duration(seconds: 12));
    _requireSuccess(response, 'discover room-cleaning services');
    final domains = jsonDecode(response.body) as List<dynamic>;
    final candidates = <SegmentCleaningCapability>[];
    for (final domainData in domains.whereType<Map<String, dynamic>>()) {
      final domain = domainData['domain']?.toString() ?? '';
      final services =
          domainData['services'] as Map<String, dynamic>? ?? const {};
      for (final entry in services.entries) {
        if (!entry.key.toLowerCase().contains('clean_segment')) continue;
        final definition = entry.value as Map<String, dynamic>? ?? const {};
        final fields =
            definition['fields'] as Map<String, dynamic>? ?? const {};
        final segmentField = const [
          'segment_ids',
          'segments',
          'segment_id',
        ].where(fields.containsKey).firstOrNull;
        if (segmentField == null) continue;
        final repeatDefinition =
            fields['repeats'] as Map<String, dynamic>? ?? const {};
        final selector =
            repeatDefinition['selector'] as Map<String, dynamic>? ?? const {};
        final number = selector['number'] as Map<String, dynamic>? ?? const {};
        candidates.add(
          SegmentCleaningCapability(
            domain: domain,
            service: entry.key,
            segmentField: segmentField,
            minimumRepeats: (number['min'] as num?)?.toInt() ?? 1,
            maximumRepeats: (number['max'] as num?)?.toInt() ?? 1,
          ),
        );
      }
    }
    candidates.sort((a, b) {
      int score(SegmentCleaningCapability item) {
        if (item.domain == 'dreame_vacuum') return 0;
        if (item.domain == 'vacuum') return 1;
        return 2;
      }

      return score(a).compareTo(score(b));
    });
    return candidates.firstOrNull;
  }

  /// Finds the life sensors that belong to a reset button. Dreame names them
  /// after the button, so `button.robot_reset_main_brush` pairs with
  /// `sensor.robot_main_brush_left` and `sensor.robot_main_brush_time_left`,
  /// and `button.robot_reset_sensor` with `sensor.robot_sensor_dirty_left`.
  static ({double? lifeLeft, double? hoursLeft})? _consumableLife(
    String buttonEntityId,
    Map<String, ({double value, String? unit})> sensors,
  ) {
    final objectId = buttonEntityId.split('.').last;
    final resetAt = objectId.indexOf('reset_');
    if (resetAt < 0) return null;
    final part =
        objectId.substring(0, resetAt) + objectId.substring(resetAt + 6);
    bool isTime(String key) => key.endsWith('_time_left');
    String? find(String exact, bool Function(String key) matches) =>
        sensors.containsKey(exact)
        ? exact
        : sensors.keys
              .where((key) => key.startsWith('${part}_') && matches(key))
              .firstOrNull;
    final life =
        sensors[find(
          '${part}_left',
          (key) => key.endsWith('_left') && !isTime(key),
        )];
    final time = sensors[find('${part}_time_left', isTime)];
    final lifeLeft = life != null && (life.unit == null || life.unit == '%')
        ? life.value.clamp(0, 100).toDouble()
        : null;
    final hoursLeft = switch (time?.unit) {
      'h' => time!.value,
      'min' => time!.value / 60,
      'd' => time!.value * 24,
      _ => null,
    };
    if (lifeLeft == null && hoursLeft == null) return null;
    return (lifeLeft: lifeLeft, hoursLeft: hoursLeft);
  }

  String _settingName(String rawName, String vacuumEntityId) {
    var name = rawName.trim();
    final vacuumName = _states[vacuumEntityId]?['attributes']?['friendly_name']
        ?.toString()
        .trim();
    if (vacuumName != null &&
        name.toLowerCase().startsWith('${vacuumName.toLowerCase()} ')) {
      name = name.substring(vacuumName.length).trim();
    }
    return name.isEmpty ? rawName : name;
  }

  Future<void> setVacuumSetting(VacuumSetting setting, Object? value) async {
    final domain = setting.entityId.split('.').first;
    switch (setting.kind) {
      case VacuumSettingKind.toggle:
        await callService(
          'switch',
          value == true ? 'turn_on' : 'turn_off',
          entityId: setting.entityId,
        );
      case VacuumSettingKind.select:
        await callService(
          'select',
          'select_option',
          entityId: setting.entityId,
          data: {'option': value?.toString()},
        );
      case VacuumSettingKind.number:
        await callService(
          'number',
          'set_value',
          entityId: setting.entityId,
          data: {'value': value},
        );
      case VacuumSettingKind.action:
        await callService(domain, 'press', entityId: setting.entityId);
    }
  }

  int? _findBattery(
    Map<String, dynamic> vacuum,
    List<Map<String, dynamic>> states,
  ) {
    final candidates = states.where((item) {
      final id = item['entity_id']?.toString() ?? '';
      final attributes = item['attributes'] as Map<String, dynamic>? ?? {};
      return id.startsWith('sensor.') &&
          (attributes['device_class'] == 'battery' ||
              id.toLowerCase().contains('battery')) &&
          _percentage(item['state']) != null;
    }).toList();
    candidates.sort(
      (a, b) =>
          _entityMatchScore(b, vacuum).compareTo(_entityMatchScore(a, vacuum)),
    );
    if (candidates.isEmpty) return null;
    final bestScore = _entityMatchScore(candidates.first, vacuum);
    if (bestScore == 0 && candidates.length != 1) return null;
    return _percentage(candidates.first['state']);
  }

  Map<String, dynamic>? _findMapEntity(
    Map<String, dynamic> vacuum,
    List<Map<String, dynamic>> states,
  ) {
    final candidates = states.where((item) {
      final id = item['entity_id']?.toString() ?? '';
      final attributes = item['attributes'] as Map<String, dynamic>? ?? {};
      final searchable = '$id ${attributes['friendly_name'] ?? ''}'
          .toLowerCase();
      return (id.startsWith('camera.') || id.startsWith('image.')) &&
          (searchable.contains('map') || searchable.contains('floor'));
    }).toList();
    final vacuumName = (vacuum['entity_id'] as String? ?? '').split('.').last;
    candidates.sort((a, b) {
      final score = _entityMatchScore(
        b,
        vacuum,
      ).compareTo(_entityMatchScore(a, vacuum));
      if (score != 0) return score;
      // The numbered Dreame camera is a saved snapshot, not the live map.
      final liveMap = 'camera.${vacuumName}_map';
      final aId = a['entity_id'] as String;
      final bId = b['entity_id'] as String;
      if (aId == liveMap) return -1;
      if (bId == liveMap) return 1;
      final aSaved = aId.contains('_map_');
      final bSaved = bId.contains('_map_');
      return (aSaved ? 1 : 0).compareTo(bSaved ? 1 : 0);
    });
    if (candidates.isEmpty) return null;
    if ((candidates.length == 1 &&
            states
                    .where(
                      (s) => (s['entity_id'] as String? ?? '').startsWith(
                        'vacuum.',
                      ),
                    )
                    .length ==
                1) ||
        _entityMatchScore(candidates.first, vacuum) > 0) {
      return candidates.first;
    }
    return null;
  }

  int _entityMatchScore(
    Map<String, dynamic> candidate,
    Map<String, dynamic> vacuum,
  ) {
    String normalized(Object? value) => value == null
        ? ''
        : value
              .toString()
              .toLowerCase()
              .replaceAll(RegExp(r'^(vacuum|sensor|camera|image)\.'), '')
              .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
              .trim();
    final vacuumAttributes =
        vacuum['attributes'] as Map<String, dynamic>? ?? const {};
    final candidateAttributes =
        candidate['attributes'] as Map<String, dynamic>? ?? const {};
    final needles = {
      normalized(vacuum['entity_id']),
      normalized(vacuumAttributes['friendly_name']),
    }.where((value) => value.length >= 3);
    final haystack =
        '${normalized(candidate['entity_id'])} '
        '${normalized(candidateAttributes['friendly_name'])} '
        '${normalized(candidateAttributes['vacuum_entity'])}';
    return needles.fold(
      0,
      (score, value) => score + (haystack.contains(value) ? 1 : 0),
    );
  }

  Map<String, dynamic>? _findSelectedSavedMap(
    Map<String, dynamic> vacuum,
    Map<String, dynamic> liveMap,
    List<Map<String, dynamic>> states,
  ) {
    final savedMapId = (liveMap['attributes'] as Map?)?['saved_map_id'];
    return states.where((state) {
      final id = state['entity_id'] as String;
      final attributes = state['attributes'] as Map?;
      return id != liveMap['entity_id'] &&
          id.startsWith('camera.') &&
          RegExp(r'_map_\d+$').hasMatch(id) &&
          state['state'] != 'unavailable' &&
          _entityMatchScore(state, vacuum) > 0 &&
          attributes?['selected'] == true &&
          (savedMapId == null || attributes?['map_id'] == savedMapId);
    }).singleOrNull;
  }

  // Dreame's disconnected preview applies Gaussian blur to the entire image.
  // A rendered map still has hard edges in its walls, text and icons.
  Future<bool> _hasSharpMapEdges(ui.Image image) async {
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) return false;
    final pixels = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
    final stride = image.width * 4;
    for (var y = 0; y < image.height - 1; y += 2) {
      for (var x = 0; x < stride - 4; x += 8) {
        final offset = y * stride + x;
        for (var channel = 0; channel < 4; channel++) {
          final index = offset + channel;
          if ((pixels[index] - pixels[index + 4]).abs() >= 32 ||
              (pixels[index] - pixels[index + stride]).abs() >= 32) {
            return true;
          }
        }
      }
    }
    return false;
  }

  Future<bool> _isUsableMap(
    Uint8List bytes, {
    required bool requireSharpMap,
  }) async {
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      final frame = await codec.getNextFrame();
      try {
        return !requireSharpMap || await _hasSharpMapEdges(frame.image);
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }

  Future<Uint8List?> _fetchMapData(String entityId, {Object? floorId}) async {
    final uri = Uri.parse('$baseUrl/api/camera_map_data_proxy/$entityId')
        .replace(
          queryParameters: {
            '_': DateTime.now().millisecondsSinceEpoch.toString(),
          },
        );
    try {
      final response = await _httpClient
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 4));
      if (response.statusCode != 200) return null;
      final data = DreameMapData.fromBytes(response.bodyBytes);
      if (data == null ||
          (floorId != null && data.floorId != floorId.toString())) {
        return null;
      }
      return response.bodyBytes;
    } catch (error, stackTrace) {
      talker.handle(error, stackTrace, 'Could not load Dreame map data');
      return null;
    }
  }

  Future<Uint8List?> _fetchMap(
    Map<String, dynamic> entity, {
    required bool requireSharpMap,
  }) async {
    final entityId = entity['entity_id'] as String;
    final domain = entityId.split('.').first;
    final endpoint = domain == 'camera' ? 'camera_proxy' : 'image_proxy';
    final elapsed = Stopwatch()..start();
    try {
      final uri = Uri.parse('$baseUrl/api/$endpoint/$entityId').replace(
        queryParameters: {
          '_': DateTime.now().millisecondsSinceEpoch.toString(),
        },
      );
      final response = await _httpClient
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 12));
      if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
        if (await _isUsableMap(
          response.bodyBytes,
          requireSharpMap: requireSharpMap,
        )) {
          return response.bodyBytes;
        }
        talker.info('Home Assistant returned a blurred map preview');
        return null;
      }
      talker.warning(
        'Home Assistant map request returned HTTP ${response.statusCode} '
        'after ${elapsed.elapsedMilliseconds} ms',
      );
    } catch (error, stackTrace) {
      talker.handle(error, stackTrace, 'Could not load vacuum map image');
      // A missing or temporarily unavailable map should not prevent login.
    }
    return null;
  }

  Future<void> callVacuumService(
    String service,
    String entityId, {
    Map<String, Object?> data = const {},
  }) async {
    await callService('vacuum', service, entityId: entityId, data: data);
  }

  Future<DreameMapData> _readEditableMap(
    String entityId,
    String? floorId, {
    bool preferSaved = false,
  }) async {
    final vacuum = _states[entityId];
    if (vacuum == null || !const ['docked', 'idle'].contains(vacuum['state'])) {
      throw const FormatException('Stop the vacuum before editing the map.');
    }
    final states = _states.values.toList(growable: false);
    final live = _findMapEntity(vacuum, states);
    if (live == null) throw const FormatException('No current Dreame map.');
    final selected = (live['attributes'] as Map?)?['saved_map_id']?.toString();
    if (selected == null || selected != floorId) {
      throw const FormatException(
        'The selected map changed. Reopen the editor.',
      );
    }
    final saved = _findSelectedSavedMap(vacuum, live, states);
    final cameras = [
      if (preferSaved && saved != null) saved,
      live,
      if (!preferSaved && saved != null) saved,
    ];
    for (final camera in cameras) {
      if (camera['state'] == 'unavailable') continue;
      final data = DreameMapData.fromBytes(
        await _fetchMapData(camera['entity_id'] as String, floorId: floorId),
      );
      if (data != null && data.floorId == floorId) return data;
    }
    throw const FormatException('Could not refresh the saved map.');
  }

  Future<DreameMapData> prepareDreameMapEdit(String entityId, String? floorId) {
    if (_closed ||
        _suspended ||
        connectionStatus != HomeAssistantConnectionStatus.connected) {
      throw const FormatException('Connect to Home Assistant to edit the map.');
    }
    return _readEditableMap(entityId, floorId);
  }

  Future<DreameMapData> editDreameMap(
    String entityId,
    DreameMapData before,
    MapEdit edit,
  ) async {
    if (_closed ||
        _suspended ||
        connectionStatus != HomeAssistantConnectionStatus.connected) {
      throw const FormatException('Connect to Home Assistant to edit the map.');
    }
    // Re-read device geometry before submitting. Never edit a stale preview.
    final current = await _readEditableMap(entityId, before.floorId);
    if (!before.sameRoomGeometry(current)) {
      throw const FormatException('The map changed. Reopen the editor.');
    }
    final state = _states[entityId];
    final camera = state == null
        ? null
        : _findMapEntity(state, _states.values.toList());
    if (_closed ||
        _suspended ||
        !const ['docked', 'idle'].contains(state?['state']) ||
        (camera?['attributes'] as Map?)?['saved_map_id']?.toString() !=
            before.floorId) {
      throw const FormatException(
        'The vacuum or selected map changed. Reopen the editor.',
      );
    }
    final payload = edit.payload(current);
    await callService(
      'dreame_vacuum',
      edit.service,
      entityId: entityId,
      data: payload,
    );
    // HA accepting a command does not prove the vacuum applied it. Read the
    // selected saved map again; never optimistically alter the local raster.
    refreshMaps();
    for (var i = 0; i < 12; i++) {
      await Future<void>.delayed(const Duration(seconds: 2));
      try {
        final updated = await _readEditableMap(
          entityId,
          before.floorId,
          preferSaved: true,
        );
        if (edit.confirmed(current, updated)) {
          refreshMaps();
          return updated;
        }
      } catch (_) {
        // The map can be unavailable briefly during device-side updates.
      }
    }
    refreshMaps();
    throw const FormatException(
      'Dreame has not confirmed the edit. Refresh the map before retrying.',
    );
  }

  Future<void> cleanVacuumSegments(
    String entityId,
    List<String> segmentIds,
  ) async {
    if (segmentIds.isEmpty) {
      throw const FormatException('Choose at least one room.');
    }
    final response = await _httpClient
        .get(Uri.parse('$baseUrl/api/services'), headers: _headers)
        .timeout(const Duration(seconds: 12));
    _requireSuccess(response, 'discover room-cleaning services');
    final domains = jsonDecode(response.body) as List<dynamic>;
    final candidates = <({String domain, String service, String field})>[];
    for (final domainData in domains.whereType<Map<String, dynamic>>()) {
      final domain = domainData['domain']?.toString() ?? '';
      final services =
          domainData['services'] as Map<String, dynamic>? ?? const {};
      for (final entry in services.entries) {
        final service = entry.key;
        if (!service.toLowerCase().contains('clean_segment')) continue;
        final definition = entry.value as Map<String, dynamic>? ?? const {};
        final fields =
            definition['fields'] as Map<String, dynamic>? ?? const {};
        final field = const [
          'segment_ids',
          'segments',
          'segment_id',
        ].where(fields.containsKey).firstOrNull;
        if (field != null) {
          candidates.add((domain: domain, service: service, field: field));
        }
      }
    }
    candidates.sort((a, b) {
      int score(({String domain, String service, String field}) item) {
        if (item.domain == 'dreame_vacuum') return 0;
        if (item.domain == 'vacuum') return 1;
        return 2;
      }

      return score(a).compareTo(score(b));
    });

    final rawIds = segmentIds
        .map((id) {
          final raw = id.contains('_') ? id.split('_').last : id;
          return int.tryParse(raw) ?? raw;
        })
        .toList(growable: false);
    Object? lastError;
    for (final candidate in candidates) {
      final ids = candidate.field == 'segment_ids' ? segmentIds : rawIds;
      try {
        await callService(
          candidate.domain,
          candidate.service,
          entityId: entityId,
          data: {candidate.field: ids},
        );
        return;
      } catch (error) {
        lastError = error;
      }
    }
    try {
      final areaIds = await _mappedAreaIds(entityId, segmentIds);
      if (areaIds.isNotEmpty) {
        await callVacuumService(
          'clean_area',
          entityId,
          data: {'cleaning_area_id': areaIds},
        );
        return;
      }
    } catch (error) {
      lastError ??= error;
    }
    if (lastError != null) throw lastError;
    throw Exception(
      'This vacuum reports rooms, but Home Assistant exposes neither a direct segment-cleaning service nor an existing segment-to-area mapping.',
    );
  }

  Future<List<String>> _mappedAreaIds(
    String entityId,
    List<String> segmentIds,
  ) async {
    final result = await _sendSocketCommand({
      'type': 'config/entity_registry/get',
      'entity_id': entityId,
    });
    final entry = result as Map<String, dynamic>? ?? const {};
    final options = entry['options'] as Map<String, dynamic>? ?? const {};
    final vacuumOptions =
        options['vacuum'] as Map<String, dynamic>? ?? const {};
    final mapping =
        vacuumOptions['area_mapping'] as Map<String, dynamic>? ?? const {};
    final requested = segmentIds.toSet();
    final matchedSegments = <String>{};
    final areaIds = <String>[];
    for (final entry in mapping.entries) {
      final mapped = (entry.value as List<dynamic>? ?? const [])
          .map((value) => value.toString())
          .toSet();
      if (mapped.intersection(requested).isEmpty) continue;
      areaIds.add(entry.key);
      matchedSegments.addAll(mapped.intersection(requested));
    }
    return matchedSegments.containsAll(requested) ? areaIds : const [];
  }

  Future<void> callService(
    String domain,
    String service, {
    String? entityId,
    Map<String, Object?> data = const {},
  }) async {
    final response = await _httpClient
        .post(
          Uri.parse('$baseUrl/api/services/$domain/$service'),
          headers: _headers,
          body: jsonEncode({'entity_id': ?entityId, ...data}),
        )
        .timeout(const Duration(seconds: 12));
    _requireSuccess(response, 'run “$domain.$service”');
  }

  Future<List<HomeAssistantSchedule>> fetchScrubbySchedules() async {
    final statesResponse = await _httpClient
        .get(Uri.parse('$baseUrl/api/states'), headers: _headers)
        .timeout(const Duration(seconds: 12));
    _requireSuccess(statesResponse, 'load automations');
    final states = jsonDecode(statesResponse.body) as List<dynamic>;
    final owned = states.whereType<Map<String, dynamic>>().where((state) {
      if (!(state['entity_id']?.toString().startsWith('automation.') ??
          false)) {
        return false;
      }
      final attributes =
          state['attributes'] as Map<String, dynamic>? ?? const {};
      return attributes['id']?.toString().startsWith(
            _scrubbyAutomationPrefix,
          ) ??
          false;
    });

    final schedules = await Future.wait(
      owned.map((state) async {
        final attributes =
            state['attributes'] as Map<String, dynamic>? ?? const {};
        final id = attributes['id'].toString();
        final response = await _httpClient
            .get(
              Uri.parse('$baseUrl/api/config/automation/config/$id'),
              headers: _headers,
            )
            .timeout(const Duration(seconds: 12));
        _requireSuccess(
          response,
          'load schedule “${attributes['friendly_name'] ?? id}”',
        );
        return _parseSchedule(
          id,
          state['entity_id'].toString(),
          state['state'] == 'on',
          jsonDecode(response.body) as Map<String, dynamic>,
        );
      }),
    );
    schedules.sort((a, b) {
      final byTime = a.time.compareTo(b.time);
      return byTime != 0 ? byTime : a.title.compareTo(b.title);
    });
    return schedules;
  }

  Future<void> createScrubbySchedule({
    required String id,
    required String title,
    required String time,
    required List<int> weekdays,
    required String vacuumEntityId,
    String? fanSpeed,
    List<VacuumSetting> settings = const [],
    List<String> segmentIds = const [],
    int cycles = 1,
  }) async {
    final segmentCapability = segmentIds.isEmpty
        ? null
        : await fetchSegmentCleaningCapability();
    if (segmentIds.isNotEmpty && segmentCapability == null) {
      throw Exception(
        'Home Assistant does not expose a segment-cleaning service for this vacuum.',
      );
    }
    final rawSegmentIds = segmentIds
        .map((id) {
          final raw = id.contains('_') ? id.split('_').last : id;
          return int.tryParse(raw) ?? raw;
        })
        .toList(growable: false);
    final supportedCycles = segmentCapability == null
        ? 1
        : cycles.clamp(
            segmentCapability.minimumRepeats,
            segmentCapability.maximumRepeats,
          );
    final cleaningModeSetting = settings
        .where(_isCleaningModeSetting)
        .firstOrNull;
    final response = await _httpClient
        .post(
          Uri.parse('$baseUrl/api/config/automation/config/$id'),
          headers: _headers,
          body: jsonEncode({
            'alias': title,
            'description': _scrubbyAutomationDescription,
            'trigger': [
              {'platform': 'time', 'at': '$time:00'},
            ],
            'condition': [
              {
                'condition': 'time',
                'weekday': weekdays.map(_weekdayCode).toList(),
              },
            ],
            'action': [
              {
                'alias': 'Refresh vacuum state',
                'service': 'homeassistant.update_entity',
                'target': {'entity_id': vacuumEntityId},
                'continue_on_error': true,
              },
              {'delay': '00:00:03'},
              for (final setting in settings.where(_isCleanGeniusSetting))
                _scheduleSettingAction(setting),
              if (cleaningModeSetting != null)
                {
                  'wait_template':
                      "{{ '${cleaningModeSetting.value}' in (state_attr('${cleaningModeSetting.entityId}', 'options') or []) }}",
                  'timeout': '00:00:30',
                  'continue_on_timeout': false,
                },
              if (fanSpeed != null)
                {
                  'alias': 'Set suction power',
                  'service': 'vacuum.set_fan_speed',
                  'target': {'entity_id': vacuumEntityId},
                  'data': {'fan_speed': fanSpeed},
                  'continue_on_error': true,
                },
              for (final setting in settings.where(
                (setting) => !_isCleanGeniusSetting(setting),
              ))
                _scheduleSettingAction(setting),
              if (segmentCapability == null)
                {
                  'service': 'vacuum.start',
                  'target': {'entity_id': vacuumEntityId},
                }
              else
                {
                  'alias': 'Clean selected rooms',
                  'service':
                      '${segmentCapability.domain}.${segmentCapability.service}',
                  'target': {'entity_id': vacuumEntityId},
                  'data': {
                    segmentCapability.segmentField: rawSegmentIds,
                    if (segmentCapability.supportsRepeats)
                      'repeats': supportedCycles,
                  },
                },
            ],
            'mode': 'single',
          }),
        )
        .timeout(const Duration(seconds: 12));
    _requireSuccess(response, 'create the schedule');
    await callService('automation', 'reload');
  }

  Future<void> setScrubbyScheduleEnabled(String entityId, bool enabled) =>
      callService(
        'automation',
        enabled ? 'turn_on' : 'turn_off',
        entityId: entityId,
      );

  Future<void> deleteScrubbySchedule(String id) async {
    final response = await _httpClient
        .delete(
          Uri.parse('$baseUrl/api/config/automation/config/$id'),
          headers: _headers,
        )
        .timeout(const Duration(seconds: 12));
    _requireSuccess(response, 'delete the schedule');
    await callService('automation', 'reload');
  }

  HomeAssistantSchedule _parseSchedule(
    String id,
    String entityId,
    bool enabled,
    Map<String, dynamic> config,
  ) {
    final triggers =
        (config['trigger'] ?? config['triggers']) as List<dynamic>? ?? const [];
    final timeTrigger = triggers.whereType<Map<String, dynamic>>().firstWhere(
      (trigger) =>
          trigger['platform'] == 'time' || trigger['trigger'] == 'time',
      orElse: () => const {},
    );
    final rawTime = timeTrigger['at']?.toString() ?? '00:00';
    final conditions =
        (config['condition'] ?? config['conditions']) as List<dynamic>? ??
        const [];
    final timeCondition = conditions
        .whereType<Map<String, dynamic>>()
        .firstWhere(
          (condition) => condition['condition'] == 'time',
          orElse: () => const {},
        );
    final weekdayValues =
        timeCondition['weekday'] as List<dynamic>? ?? _weekdayCodes;
    final weekdays = weekdayValues
        .map((value) => _weekdayCodes.indexOf(value.toString()) + 1)
        .where((day) => day > 0)
        .toList(growable: false);
    final actions =
        (config['action'] ?? config['actions']) as List<dynamic>? ?? const [];
    final vacuumAction = actions.whereType<Map<String, dynamic>>().firstWhere((
      action,
    ) {
      final service = (action['service'] ?? action['action'])?.toString();
      return service == 'vacuum.start' ||
          (service?.toLowerCase().contains('clean_segment') ?? false);
    }, orElse: () => const {});
    final target = vacuumAction['target'] as Map<String, dynamic>? ?? const {};
    final data = vacuumAction['data'] as Map<String, dynamic>? ?? const {};
    final targetEntity = target['entity_id'] ?? data['entity_id'];
    final segmentValues = const ['segment_ids', 'segments', 'segment_id']
        .map((field) => data[field])
        .firstWhere((value) => value != null, orElse: () => null);
    final segmentIds = switch (segmentValues) {
      List<dynamic> values => values.map((value) => value.toString()).toList(),
      null => const <String>[],
      Object value => <String>[value.toString()],
    };
    final rawRepeats = data['repeats'];
    final cycles = switch (rawRepeats) {
      num value => value.toInt(),
      List<dynamic> values when values.isNotEmpty =>
        int.tryParse(values.first.toString()) ?? 1,
      Object value => int.tryParse(value.toString()) ?? 1,
      _ => 1,
    };

    String? fanSpeed;
    final settings = <VacuumSetting>[];
    for (final action in actions.whereType<Map<String, dynamic>>()) {
      final service = (action['service'] ?? action['action'])?.toString();
      final actionTarget =
          action['target'] as Map<String, dynamic>? ?? const {};
      final actionData = action['data'] as Map<String, dynamic>? ?? const {};
      if (service == 'vacuum.set_fan_speed' &&
          (actionTarget['entity_id'] == targetEntity ||
              actionData['entity_id'] == targetEntity)) {
        fanSpeed = actionData['fan_speed']?.toString();
        continue;
      }
      final setting = _parseScheduleSetting(
        action,
        service,
        actionTarget,
        actionData,
      );
      if (setting != null) settings.add(setting);
    }

    if (timeTrigger.isEmpty || targetEntity == null) {
      throw const FormatException(
        'A Scrubby automation has an invalid configuration.',
      );
    }
    return HomeAssistantSchedule(
      id: id,
      entityId: entityId,
      title: config['alias']?.toString() ?? 'Cleaning',
      time: rawTime.length >= 5 ? rawTime.substring(0, 5) : rawTime,
      weekdays: weekdays.isEmpty
          ? List<int>.generate(7, (index) => index + 1)
          : weekdays,
      vacuumEntityId: targetEntity is List
          ? targetEntity.first.toString()
          : targetEntity.toString(),
      enabled: enabled,
      fanSpeed: fanSpeed,
      settings: settings,
      segmentIds: segmentIds,
      cycles: cycles,
    );
  }

  Map<String, Object?> _scheduleSettingAction(VacuumSetting setting) {
    final target = {'entity_id': setting.entityId};
    return switch (setting.kind) {
      VacuumSettingKind.select => {
        'alias': 'Set ${setting.name}',
        'service': 'select.select_option',
        'target': target,
        'data': {'option': setting.value},
        'continue_on_error': !_isCleaningModeSetting(setting),
      },
      VacuumSettingKind.number => {
        'alias': 'Set ${setting.name}',
        'service': 'number.set_value',
        'target': target,
        'data': {'value': double.tryParse(setting.value) ?? setting.value},
        'continue_on_error': true,
      },
      VacuumSettingKind.toggle => {
        'alias': 'Set ${setting.name}',
        'service': setting.enabled ? 'switch.turn_on' : 'switch.turn_off',
        'target': target,
        'continue_on_error': true,
      },
      VacuumSettingKind.action => throw ArgumentError(
        'Button actions cannot be added to a cleaning schedule.',
      ),
    };
  }

  bool _isCleaningModeSetting(VacuumSetting setting) =>
      setting.kind == VacuumSettingKind.select &&
      setting.entityId.endsWith('_cleaning_mode');

  bool _isCleanGeniusSetting(VacuumSetting setting) {
    final searchable = '${setting.entityId} ${setting.name}'
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ');
    return (searchable.contains('cleangenius') ||
            searchable.contains('clean genius')) &&
        !searchable.contains('cleangenius mode') &&
        !searchable.contains('clean genius mode');
  }

  VacuumSetting? _parseScheduleSetting(
    Map<String, dynamic> action,
    String? service,
    Map<String, dynamic> target,
    Map<String, dynamic> data,
  ) {
    final entityId = (target['entity_id'] ?? data['entity_id'])?.toString();
    if (entityId == null) return null;
    final alias = action['alias']?.toString();
    final name = alias?.startsWith('Set ') == true
        ? alias!.substring(4)
        : _settingDisplayName(entityId);
    if (service == 'select.select_option' && data['option'] != null) {
      return VacuumSetting(
        entityId: entityId,
        name: name,
        kind: VacuumSettingKind.select,
        value: data['option'].toString(),
      );
    }
    if (service == 'number.set_value' && data['value'] != null) {
      return VacuumSetting(
        entityId: entityId,
        name: name,
        kind: VacuumSettingKind.number,
        value: data['value'].toString(),
      );
    }
    if (service == 'switch.turn_on' || service == 'switch.turn_off') {
      return VacuumSetting(
        entityId: entityId,
        name: name,
        kind: VacuumSettingKind.toggle,
        value: service == 'switch.turn_on' ? 'on' : 'off',
      );
    }
    return null;
  }

  void _requireSuccess(http.Response response, String operation) {
    if (response.statusCode >= 200 && response.statusCode < 300) return;
    if (response.statusCode == 401) {
      throw const HomeAssistantAuthenticationException();
    }
    if (response.statusCode == 403) {
      throw Exception(
        'Your Home Assistant token is not allowed to $operation. An administrator token is required.',
      );
    }
    throw Exception(
      'Home Assistant could not $operation (${response.statusCode}).',
    );
  }
}

const _weekdayCodes = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];

String _weekdayCode(int weekday) {
  if (weekday < DateTime.monday || weekday > DateTime.sunday) {
    throw ArgumentError.value(weekday, 'weekday');
  }
  return _weekdayCodes[weekday - 1];
}
