import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show setEquals;

import '../core/app_state.dart';
import '../core/home_assistant.dart';
import '../core/map_edit.dart';
import '../core/map_floor_raster.dart';
import '../core/room_label_geometry.dart';
import '../theme.dart';
import '../widgets/shared.dart';
import '../widgets/live_map_overlay.dart';
import 'history_page.dart';

class HomePage extends StatelessWidget {
  const HomePage({
    super.key,
    required this.state,
    required this.onOpenSettings,
  });
  final AppState state;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final vacuum = state.vacuum;
    return PageFrame(
      child: RepaintBoundary(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SectionHeader(
              title: _greeting(),
              subtitle: vacuum.isCleaning
                  ? '${vacuum.name} is making the floors lovely.'
                  : '${vacuum.name} is ready when you are.',
            ),
            const SizedBox(height: 28),
            LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth > 760;
                final hero = RepaintBoundary(
                  child: _ControlHero(
                    state: state,
                    onOpenSettings: onOpenSettings,
                  ),
                );
                final side = _StatusColumn(state: state);
                return wide
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(flex: 6, child: hero),
                          const SizedBox(width: 18),
                          Expanded(flex: 4, child: side),
                        ],
                      )
                    : Column(
                        children: [hero, const SizedBox(height: 18), side],
                      );
              },
            ),
            const SizedBox(height: 28),
            _NotificationHistory(state: state),
            const SizedBox(height: 28),
            InkWell(
              onTap: () => _openHistory(context),
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Today at a glance',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      'THU, 6 AUG',
                      maxLines: 1,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: .8,
                      ),
                    ),
                    const SizedBox(width: 6),
                    const Icon(Icons.chevron_right_rounded, size: 20),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            LayoutBuilder(
              builder: (context, constraints) {
                final itemWidth = constraints.maxWidth > 640
                    ? (constraints.maxWidth - 24) / 3
                    : constraints.maxWidth;
                return Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    _Metric(
                      width: itemWidth,
                      icon: Icons.route_rounded,
                      value: '1.24 km',
                      label: 'Travelled',
                      onTap: () => _openHistory(
                        context,
                        initialMetric: HistoryMetric.travelled,
                      ),
                    ),
                    _Metric(
                      width: itemWidth,
                      icon: Icons.square_foot_rounded,
                      value: '68 m²',
                      label: 'Cleaned',
                      onTap: () => _openHistory(
                        context,
                        initialMetric: HistoryMetric.cleaned,
                      ),
                    ),
                    _Metric(
                      width: itemWidth,
                      icon: Icons.timer_outlined,
                      value: '42 min',
                      label: 'Run time',
                      onTap: () => _openHistory(
                        context,
                        initialMetric: HistoryMetric.runTime,
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  String _greeting() {
    final hour = DateTime.now().hour;
    return switch (hour < 12) {
      true => 'Good morning.',
      false => hour < 18 ? 'Good afternoon.' : 'Good evening.',
    };
  }

  void _openHistory(
    BuildContext context, {
    HistoryMetric initialMetric = HistoryMetric.overview,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => CleaningHistoryPage(initialMetric: initialMetric),
      ),
    );
  }
}

class _ControlHero extends StatelessWidget {
  const _ControlHero({required this.state, required this.onOpenSettings});
  final AppState state;
  final VoidCallback onOpenSettings;

  Future<void> _action(
    BuildContext context,
    Future<void> Function() action,
  ) async {
    try {
      await action();
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(error.toString().replaceFirst('Exception: ', '')),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final vacuum = state.vacuum;
    return Semantics(
      key: const ValueKey('open-vacuum-settings'),
      button: true,
      label: 'Open ${vacuum.name} settings',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onOpenSettings,
        child: Container(
          height: 400,
          padding: const EdgeInsets.all(28),
          decoration: BoxDecoration(
            color: ink,
            borderRadius: BorderRadius.circular(30),
            boxShadow: const [
              BoxShadow(
                color: Color(0x2217211E),
                blurRadius: 35,
                offset: Offset(0, 16),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          vacuum.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.headlineMedium
                              ?.copyWith(color: Colors.white),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          vacuum.isDocked
                              ? 'On the dock'
                              : prettyState(vacuum.state),
                          style: const TextStyle(color: Colors.white54),
                        ),
                        const SizedBox(height: 7),
                        const Row(
                          children: [
                            Icon(
                              Icons.settings_outlined,
                              size: 15,
                              color: Colors.white70,
                            ),
                            SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                'Tap for settings',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Icon(
                    vacuum.battery == null
                        ? Icons.battery_unknown_rounded
                        : Icons.battery_5_bar_rounded,
                    color: (vacuum.battery ?? 100) < 20 ? coral : mint,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    vacuum.battery == null ? '—' : '${vacuum.battery}%',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Icon(
                    Icons.chevron_right_rounded,
                    color: Colors.white54,
                  ),
                ],
              ),
              const Spacer(),
              Center(
                child: Semantics(
                  button: true,
                  label: switch (vacuum.isCleaning) {
                    true => 'Pause cleaning',
                    false =>
                      vacuum.isPaused ? 'Resume cleaning' : 'Start cleaning',
                  },
                  child: InkWell(
                    onTap: state.isBusy
                        ? null
                        : () => _action(context, state.toggleCleaning),
                    customBorder: const CircleBorder(),
                    child: _Heartbeat(
                      active: vacuum.isCleaning,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 240),
                        width: 174,
                        height: 174,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: vacuum.isCleaning ? coral : mint,
                        ),
                        child: switch (state.isBusy) {
                          true => const Padding(
                            padding: EdgeInsets.all(70),
                            child: CircularProgressIndicator(
                              strokeWidth: 3,
                              color: ink,
                            ),
                          ),
                          false => Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                vacuum.isCleaning
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                size: 55,
                                color: ink,
                              ),
                              Text(
                                switch (vacuum.isCleaning) {
                                  true => 'PAUSE',
                                  false => vacuum.isPaused ? 'RESUME' : 'START',
                                },
                                style: const TextStyle(
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 1.5,
                                  color: ink,
                                ),
                              ),
                            ],
                          ),
                        },
                      ),
                    ),
                  ),
                ),
              ),
              const Spacer(),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Expanded(
                    child: _MiniAction(
                      icon: Icons.home_rounded,
                      label: 'Dock',
                      onTap: () => _action(context, state.dock),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (vacuum.isPaused) ...[
                    Expanded(
                      child: _MiniAction(
                        icon: Icons.stop_rounded,
                        label: 'End clean',
                        onTap: () => _action(context, state.stopCleaning),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: _MiniAction(
                      icon: Icons.volume_up_outlined,
                      label: 'Find',
                      onTap: () => _action(context, state.locate),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Heartbeat extends StatefulWidget {
  const _Heartbeat({required this.active, required this.child});

  final bool active;
  final Widget child;

  @override
  State<_Heartbeat> createState() => _HeartbeatState();
}

class _HeartbeatState extends State<_Heartbeat>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1150),
  );
  late final Animation<double> _pulse = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 1, end: 1.055), weight: 12),
    TweenSequenceItem(tween: Tween(begin: 1.055, end: 1), weight: 12),
    TweenSequenceItem(tween: Tween(begin: 1, end: 1.035), weight: 10),
    TweenSequenceItem(tween: Tween(begin: 1.035, end: 1), weight: 10),
    TweenSequenceItem(tween: ConstantTween(1), weight: 56),
  ]).animate(CurvedAnimation(parent: _controller, curve: Curves.easeInOut));

  @override
  void initState() {
    super.initState();
    if (widget.active) _controller.repeat();
  }

  @override
  void didUpdateWidget(covariant _Heartbeat oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active == oldWidget.active) return;
    widget.active ? _controller.repeat() : _controller.animateBack(0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    clipBehavior: Clip.none,
    children: [
      Positioned.fill(
        child: IgnorePointer(
          child: RepaintBoundary(
            child: CustomPaint(
              painter: _HeartbeatHalo(_pulse, widget.active ? coral : mint),
            ),
          ),
        ),
      ),
      RepaintBoundary(child: widget.child),
    ],
  );
}

/// Only the decorative halo animates, never the control or its semantics.
class _HeartbeatHalo extends CustomPainter {
  _HeartbeatHalo(this.pulse, this.color) : super(repaint: pulse);

  final Animation<double> pulse;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = size.shortestSide / 2;
    canvas.drawCircle(
      size.center(Offset.zero),
      (radius + 14) * pulse.value,
      Paint()..color = color.withValues(alpha: .18),
    );
  }

  @override
  bool shouldRepaint(_HeartbeatHalo oldDelegate) =>
      oldDelegate.color != color || oldDelegate.pulse != pulse;
}

class _MiniAction extends StatelessWidget {
  const _MiniAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 18),
      label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      style: OutlinedButton.styleFrom(
        foregroundColor: Colors.white70,
        side: const BorderSide(color: Colors.white24),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
      ),
    );
  }
}

class _StatusColumn extends StatelessWidget {
  const _StatusColumn({required this.state});
  final AppState state;

  Future<void> _chooseSuction(BuildContext context) async {
    final vacuum = state.vacuum;
    final speeds = vacuum.fanSpeeds.isEmpty
        ? const ['Quiet', 'Balanced', 'Turbo']
        : vacuum.fanSpeeds;
    final selected = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: cream,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(
                  'Suction power',
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
              ),
              const SizedBox(height: 10),
              for (final speed in speeds)
                ListTile(
                  title: OptionLabel(value: speed, field: 'Suction power'),
                  leading: Icon(
                    speed == vacuum.fanSpeed
                        ? Icons.check_circle_rounded
                        : Icons.circle_outlined,
                    color: speed == vacuum.fanSpeed ? fern : Colors.black26,
                  ),
                  onTap: () => Navigator.pop(context, speed),
                ),
            ],
          ),
        ),
      ),
    );
    if (selected == null || !context.mounted) return;
    try {
      await state.setFanSpeed(selected);
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(error.toString().replaceFirst('Exception: ', '')),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        SizedBox(
          height: 320,
          child: RepaintBoundary(child: _HomeMapCard(state: state)),
        ),
        const SizedBox(height: 18),
        SurfaceCard(
          padding: EdgeInsets.zero,
          child: InkWell(
            onTap: state.isBusy ? null : () => _chooseSuction(context),
            borderRadius: BorderRadius.circular(24),
            child: Padding(
              padding: const EdgeInsets.all(22),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: mint,
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: const Icon(Icons.air_rounded, color: fern),
                  ),
                  const SizedBox(width: 14),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Suction',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                      Text(
                        state.vacuum.fanSpeed ?? 'Standard',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ],
                  ),
                  const Spacer(),
                  const Icon(
                    Icons.chevron_right_rounded,
                    color: Colors.black38,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _HomeMapCard extends StatefulWidget {
  const _HomeMapCard({required this.state, this.fullScreen = false});

  final AppState state;
  final bool fullScreen;

  @override
  State<_HomeMapCard> createState() => _HomeMapCardState();
}

class _HomeMapCardState extends State<_HomeMapCard> {
  final _transformation = TransformationController();
  RoomLabelGeometry? _labelGeometry;

  @override
  void initState() {
    super.initState();
    widget.state.mapUpdates.addListener(_onMapUpdate);
  }

  @override
  void didUpdateWidget(covariant _HomeMapCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state != widget.state) {
      oldWidget.state.mapUpdates.removeListener(_onMapUpdate);
      widget.state.mapUpdates.addListener(_onMapUpdate);
    }
  }

  void _onMapUpdate() => setState(() {});

  @override
  void dispose() {
    widget.state.mapUpdates.removeListener(_onMapUpdate);
    _transformation.dispose();
    super.dispose();
  }

  void _zoom(double factor) {
    final current = _transformation.value.getMaxScaleOnAxis();
    final target = (current * factor).clamp(1.0, 5.0);
    _transformation.value = Matrix4.diagonal3Values(target, target, 1);
  }

  bool _preparingEdit = false;

  Future<void> _openMapEditor(DreameMapData map, String entityId) async {
    if (_preparingEdit) return;
    _preparingEdit = true;
    try {
      // The dashboard already has a decoded map. Open it immediately;
      // editDreameMap independently validates fresh geometry before any write.
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              _MapEditor(state: widget.state, map: map, entityId: entityId),
        ),
      );
    } finally {
      _preparingEdit = false;
    }
  }

  void _openFullScreen() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => _FullScreenMap(state: widget.state),
      ),
    );
  }

  Future<void> _editLabel(String roomId, String name) async {
    final vacuumId = widget.state.vacuum.entityId;
    final mapIdentity = widget.state.vacuum.mapIdentity;
    final result = await showDialog<String>(
      context: context,
      builder: (context) => _RoomLabelDialog(name: name),
    );
    if (result == null || !mounted) return;
    try {
      final vacuum = widget.state.vacuum;
      if (vacuum.entityId != vacuumId ||
          vacuum.mapIdentity != mapIdentity ||
          vacuum.dreameMap?.roomCenters.containsKey(roomId) != true) {
        throw const FormatException('The room changed. Tap it again.');
      }
      final segmentId = vacuum.dreameMap!.segmentIdForRoom(
        roomId,
        widget.state.vacuumSegments,
      );
      final data = vacuum.dreameMap!;
      if (data.floorId != null && !widget.state.isDemo) {
        await widget.state.editDreameMap(
          vacuumId,
          data,
          MapEdit.rename(roomId, result),
        );
      } else {
        await widget.state.addMapRoomLabel(result, segmentId);
      }
    } catch (error) {
      if (!mounted) return;
      final message = error.toString().replaceFirst(
        RegExp(r'^(Exception|FormatException):\s*'),
        '',
      );
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save the room label: $message')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final map = widget.state.vacuum.mapImage;
    final vacuum = widget.state.vacuum;
    final loading = vacuum.mapLoading;
    final data = vacuum.dreameMap;
    final positionFresh =
        vacuum.mapPositionFresh &&
        widget.state.connectionStatus ==
            HomeAssistantConnectionStatus.connected;
    final segments = {
      for (final segment in widget.state.vacuumSegments)
        segment.id: segment.name,
    };
    final overrides = {
      for (final label in widget.state.mapRoomLabels)
        label.segmentId: label.name,
    };
    String labelFor(String roomId) {
      final segmentId = data!.segmentIdForRoom(
        roomId,
        widget.state.vacuumSegments,
      );
      return widget.state.pendingRoomName(vacuum.entityId, segmentId) ??
          overrides[segmentId] ??
          segments[segmentId] ??
          data.roomName(roomId) ??
          'Room $roomId';
    }

    final labels = {
      if (data != null)
        for (final id in data.roomCenters.keys) id: labelFor(id),
    };
    final Widget? mapView;
    if (data != null) {
      final geometry = RoomLabelGeometry(data);
      final previous = _labelGeometry;
      if (previous != null) geometry.reuseFrom(previous);
      _labelGeometry = geometry;
      final painter = _DreameMapPainter(data);
      mapView = Stack(
        fit: StackFit.expand,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final size = constraints.biggest;
              final matrix = painter.transform(size);
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: widget.fullScreen
                    ? (event) {
                        final point = MatrixUtils.transformPoint(
                          Matrix4.inverted(matrix),
                          event.localPosition,
                        );
                        final id = data.roomAt(point);
                        if (id != null) _editLabel(id, labels[id]!);
                      }
                    : null,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    RepaintBoundary(
                      child: _RasterMapBackground(
                        key: ValueKey((vacuum.entityId, vacuum.mapIdentity)),
                        map: data,
                        size: size,
                      ),
                    ),
                    if (positionFresh)
                      RepaintBoundary(
                        child: LiveMapOverlay(
                          key: ValueKey((vacuum.entityId, vacuum.mapIdentity)),
                          map: data,
                          matrix: matrix,
                          moving:
                              vacuum.isCleaning || vacuum.state == 'returning',
                        ),
                      ),
                    for (final room in data.roomCenters.entries)
                      _roomLabel(
                        room.key,
                        labels[room.key]!,
                        data,
                        matrix,
                        room.value,
                        size,
                      ),
                  ],
                ),
              );
            },
          ),
          if (!positionFresh)
            const Positioned(
              bottom: 8,
              left: 8,
              child: Text(
                'Live position unavailable',
                style: TextStyle(color: Colors.white70, fontSize: 11),
              ),
            ),
        ],
      );
    } else if (map != null) {
      mapView = Image.memory(
        map,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.high,
        key: ValueKey((vacuum.entityId, vacuum.mapIdentity)),
        gaplessPlayback: true,
      );
    } else {
      mapView = null;
    }
    final card = SurfaceCard(
      padding: EdgeInsets.zero,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: switch (mapView == null) {
          true => Container(
            color: const Color(0xFFE2EADF),
            alignment: Alignment.center,
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (loading) ...[
                  const CircularProgressIndicator(color: fern),
                  const SizedBox(height: 16),
                ],
                Text(
                  loading ? 'Loading map…' : 'Map currently unavailable',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: fern,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          false => ColoredBox(
            color: Colors.black,
            child: widget.fullScreen
                ? Stack(
                    children: [
                      Positioned.fill(
                        child: InteractiveViewer(
                          transformationController: _transformation,
                          minScale: 1,
                          maxScale: 5,
                          child: mapView!,
                        ),
                      ),
                      Positioned(
                        right: 12,
                        top: 12,
                        child: Column(
                          children: [
                            FloatingActionButton.small(
                              heroTag: 'home-map-plus',
                              tooltip: 'Zoom in',
                              backgroundColor: Colors.white,
                              foregroundColor: ink,
                              onPressed: () => _zoom(1.35),
                              child: const Icon(Icons.add),
                            ),
                            const SizedBox(height: 6),
                            FloatingActionButton.small(
                              heroTag: 'home-map-minus',
                              tooltip: 'Zoom out',
                              backgroundColor: Colors.white,
                              foregroundColor: ink,
                              onPressed: () => _zoom(1 / 1.35),
                              child: const Icon(Icons.remove),
                            ),
                          ],
                        ),
                      ),
                    ],
                  )
                : mapView!,
          ),
        },
      ),
    );
    if (widget.fullScreen) return SafeArea(top: false, child: card);
    final editable = data != null && data.floorId != null;
    VoidCallback? open;
    if (!widget.state.isBusy) {
      if (editable) {
        open = () => _openMapEditor(data, vacuum.entityId);
      } else if (mapView != null) {
        open = _openFullScreen;
      }
    }
    return Semantics(
      button: open != null,
      label: editable ? 'Edit map' : 'Open map full screen',
      onTap: open,
      child: GestureDetector(
        key: const ValueKey('home-map-preview'),
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: open,
        child: card,
      ),
    );
  }

  Widget _roomLabel(
    String id,
    String name,
    DreameMapData data,
    Matrix4 matrix,
    Offset reportedCenter,
    Size size,
  ) {
    final geometry = _labelGeometry ?? RoomLabelGeometry(data);
    // The matrix leaves Z unscaled; measure the actual XY scale instead.
    final xyScale =
        (MatrixUtils.transformPoint(matrix, const Offset(1, 0)) -
                MatrixUtils.transformPoint(matrix, Offset.zero))
            .distance;
    final sideways = data.rotation % 180 != 0;
    final textScaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    final maxWidth = size.width * .30;
    TextStyle style(double fontSize) =>
        DefaultTextStyle.of(context).style.merge(
          TextStyle(
            color: ink,
            fontSize: fontSize,
            fontWeight: FontWeight.w700,
            height: 1.2,
          ),
        );
    const horizontalPadding = 5.0;
    Size measure(double fontSize) {
      final painter = TextPainter(
        text: TextSpan(text: name, style: style(fontSize)),
        textDirection: direction,
        textScaler: textScaler,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: math.max(1, maxWidth - horizontalPadding * 2));
      final result = Size(
        painter.width.ceilToDouble() + horizontalPadding * 2,
        painter.height.ceilToDouble() + 4,
      );
      painter.dispose();
      return result;
    }

    Rect? interior(Size label) {
      if (xyScale <= 0) return null;
      final footprint = Size(
        (label.width + 2) / xyScale,
        (label.height + 2) / xyScale,
      );
      return geometry.bestRect(id, sideways ? footprint.flipped : footprint);
    }

    const fontSize = 11.0;
    final labelSize = measure(fontSize);
    final room = interior(labelSize);
    final area = room == null ? null : MatrixUtils.transformRect(matrix, room);
    // For small rooms, keep the whole label legible and let the chip extend
    // outside the room rather than shrinking or clipping it.
    final center =
        area?.center ?? MatrixUtils.transformPoint(matrix, reportedCenter);
    final width = math.min(labelSize.width, size.width);
    final height = math.min(labelSize.height, size.height);
    return Positioned(
      left: (center.dx - width / 2).clamp(0.0, size.width - width),
      top: (center.dy - height / 2).clamp(0.0, size.height - height),
      width: width,
      height: height,
      child: Semantics(
        button: true,
        label: 'Rename $name',
        onTap: widget.state.isBusy ? null : () => _editLabel(id, name),
        child: ExcludeSemantics(
          child: GestureDetector(
            onTap: widget.state.isBusy ? null : () => _editLabel(id, name),
            child: Container(
              alignment: Alignment.center,
              padding: EdgeInsets.symmetric(
                horizontal: horizontalPadding,
                vertical: 2,
              ),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: .92),
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: style(fontSize),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RasterMapBackground extends StatefulWidget {
  const _RasterMapBackground({
    super.key,
    required this.map,
    required this.size,
  });

  final DreameMapData map;
  final Size size;

  @override
  State<_RasterMapBackground> createState() => _RasterMapBackgroundState();
}

class _RasterMapBackgroundState extends State<_RasterMapBackground> {
  ui.Image? _image;
  DreameMapData? _imageMap;
  DreameMapData? _requestedMap;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _requestRaster();
  }

  @override
  void didUpdateWidget(covariant _RasterMapBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.map.sameFloorRaster(oldWidget.map)) _requestRaster();
  }

  void _requestRaster() {
    _requestedMap = widget.map;
    if (!_loading) _loadRaster();
  }

  Future<void> _loadRaster() async {
    final map = _requestedMap!;
    _loading = true;
    try {
      final image = await MapFloorRaster.fromMap(map).decode();
      if (!mounted) {
        image.dispose();
        return;
      }
      final old = _image;
      setState(() {
        _image = image;
        _imageMap = map;
      });
      if (old != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
      }
    } catch (_) {
      // The original vector painter is still available if decoding fails.
    } finally {
      _loading = false;
      if (mounted && !_requestedMap!.sameFloorRaster(map)) {
        _loadRaster();
      }
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final map = widget.map;
    // Only reuse a raster in the same coordinate system. A new floor or
    // changed origin is drawn immediately by the vector fallback.
    final compatible = _imageMap?.sameRasterCoordinates(map) ?? false;
    return CustomPaint(
      painter: _DreameMapPainter(map, raster: compatible ? _image : null),
      size: widget.size,
      isComplex: !compatible,
    );
  }
}

class _DreameMapPainter extends CustomPainter {
  const _DreameMapPainter(this.map, {this.raster});

  final DreameMapData map;
  final ui.Image? raster;

  Matrix4 transform(Size size) {
    final bounds = map.bounds;
    final sideways = map.rotation % 180 != 0;
    final scale =
        math.min(
          size.width / (sideways ? bounds.height : bounds.width),
          size.height / (sideways ? bounds.width : bounds.height),
        ) *
        .94;
    return Matrix4.identity()
      ..translateByDouble(size.width / 2, size.height / 2, 0, 1)
      ..rotateZ(-map.rotation * math.pi / 180)
      ..scaleByDouble(scale, -scale, 1, 1)
      ..translateByDouble(-bounds.center.dx, -bounds.center.dy, 0, 1);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final matrix = transform(size);
    final paint = Paint();
    canvas.save();
    canvas.transform(matrix.storage);
    if (raster != null) {
      canvas.drawImage(
        raster!,
        map.bounds.topLeft,
        Paint()..filterQuality = FilterQuality.none,
      );
    } else {
      for (final entry in map.layers.entries) {
        paint.color = mapLayerColor(entry.key);
        final runs = entry.value;
        final layer = Path();
        for (var i = 0; i < runs.length; i += 3) {
          layer.addRect(
            Rect.fromLTWH(
              runs[i].toDouble(),
              runs[i + 1].toDouble(),
              runs[i + 2].toDouble(),
              1,
            ),
          );
        }
        paint.isAntiAlias = false;
        canvas.drawPath(layer, paint);
      }
    }
    canvas.restore();

    Offset? project(List values, [int index = 0]) {
      final point = map.point(values, index);
      return point == null ? null : MatrixUtils.transformPoint(matrix, point);
    }

    Path polyline(List values, int start, int end) {
      final path = Path();
      var moved = false;
      for (var i = start; i + 1 < end; i += 2) {
        final point = project(values, i);
        if (point == null) continue;
        if (moved) {
          path.lineTo(point.dx, point.dy);
        } else {
          path.moveTo(point.dx, point.dy);
          moved = true;
        }
      }
      return path;
    }

    paint.isAntiAlias = true;
    for (final (key, color) in [
      ('no_go', const Color(0xffd95d54)),
      ('no_mop', const Color(0xff527eb8)),
    ]) {
      for (final zone in map.rows(key).where((zone) => zone.length >= 8)) {
        final outline = polyline(zone, 0, 8)..close();
        paint
          ..style = PaintingStyle.fill
          ..color = color.withValues(alpha: .25);
        canvas.drawPath(outline, paint);
        paint
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = color;
        canvas.drawPath(outline, paint);
      }
    }
    paint
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    paint.color = const Color(0xffa24239);
    for (final wall
        in map.rows('virtual_walls').where((wall) => wall.length >= 4)) {
      canvas.drawPath(polyline(wall, 0, 4), paint);
    }

    void drawPosition(String key, Color color, double radius) {
      final point = map.position(key);
      if (point == null) return;
      final center = MatrixUtils.transformPoint(matrix, point);
      paint
        ..style = PaintingStyle.fill
        ..color = Colors.white;
      canvas.drawCircle(center, radius + 1.5, paint);
      paint.color = color;
      canvas.drawCircle(center, radius, paint);
    }

    drawPosition('charger_position', const Color(0xff254a61), 3.5);
  }

  @override
  bool shouldRepaint(_DreameMapPainter oldDelegate) =>
      oldDelegate.raster != raster ||
      !map.samePaintGeometry(oldDelegate.map, compareLayers: raster == null);
}

class _FullScreenMap extends StatelessWidget {
  const _FullScreenMap({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('${state.vacuum.name} map')),
      body: ListenableBuilder(
        listenable: state,
        builder: (context, _) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: _HomeMapCard(state: state, fullScreen: true),
        ),
      ),
    );
  }
}

class _MapEditor extends StatefulWidget {
  const _MapEditor({
    required this.state,
    required this.map,
    required this.entityId,
  });
  final AppState state;
  final DreameMapData map;
  final String entityId;

  @override
  State<_MapEditor> createState() => _MapEditorState();
}

class _MapEditorState extends State<_MapEditor> {
  late DreameMapData _map = widget.map;
  MapEdit? _pendingEdit;
  MapEditKind mode = MapEditKind.split;
  String? first, second;
  Offset? start, end;
  MapEdit? _settledSplit;
  SplitDrag? _drag;
  Offset? _pendingDown;
  String? _validation;
  bool get dragging => _drag != null;

  void _settleSplit() {
    final a = start, b = end, room = first;
    _settledSplit = room == null || a == null || b == null
        ? null
        : MapEdit.drawSplit(_map, room, a, b);
    _validation = _settledSplit?.validate(_map);
    if (_settledSplit != null) {
      start = _settledSplit!.start;
      end = _settledSplit!.end;
    }
  }

  bool saving = false;
  String? failure;
  late var names = {for (final id in _map.roomCenters.keys) id: _roomName(id)};
  late var geometry = RoomLabelGeometry(_map);

  String _roomName(String id) {
    final segment = _map.segmentIdForRoom(id, widget.state.vacuumSegments);
    return widget.state.mapRoomLabels
            .where((label) => label.segmentId == segment)
            .firstOrNull
            ?.name ??
        widget.state.vacuumSegments
            .where((room) => room.id == segment)
            .firstOrNull
            ?.name ??
        _map.roomName(id) ??
        'Room $id';
  }

  MapEdit? get edit => switch (mode) {
    MapEditKind.split => dragging ? null : _settledSplit,
    MapEditKind.merge =>
      first != null && second != null ? MapEdit.merge(first!, second!) : null,
    MapEditKind.rename => null,
  };

  void reset() => setState(() {
    first = null;
    second = null;
    start = null;
    end = null;
    failure = null;
    _settledSplit = null;
    _validation = null;
    _drag = null;
    _pendingDown = null;
  });

  void _splitByCarpet() {
    final candidates = first != null
        ? [MapEdit.byCarpet(_map, first!)]
        : [for (final id in _map.roomCenters.keys) MapEdit.byCarpet(_map, id)];
    final valid = candidates.whereType<MapEdit>().toList();
    final candidate = valid.length == 1 ? valid.single : null;
    setState(() {
      if (candidate == null) {
        failure = valid.length > 1
            ? 'Tap a room to split.'
            : 'No safe straight carpet split found.';
        return;
      }
      first = candidate.room;
      _settledSplit = candidate;
      start = candidate.start;
      end = candidate.end;
      _validation = null;
      failure = null;
    });
  }

  Future<void> rename(String id) async {
    if (saving) return;
    final original = names[id]!;
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _RoomLabelDialog(name: original),
    );
    if (name != null && name != original && mounted) {
      await apply(MapEdit.rename(id, name));
    }
  }

  Future<void> apply(MapEdit operation) async {
    if (saving) return;
    final error = operation.validate(_map);
    if (error != null) {
      setState(() => failure = error);
      return;
    }
    final previousName = names[operation.room];
    setState(() {
      saving = true;
      failure = null;
      _pendingEdit = operation;
      if (operation.kind == MapEditKind.rename) {
        names[operation.room] = operation.name!.trim();
      }
    });
    try {
      final updated = await widget.state.editDreameMap(
        widget.entityId,
        _map,
        operation,
      );
      if (!mounted) return;
      setState(() {
        _map = updated;
        geometry = RoomLabelGeometry(updated);
        names = {for (final id in updated.roomCenters.keys) id: _roomName(id)};
        if (operation.kind == MapEditKind.rename) {
          names[operation.room] = operation.name!.trim();
        }
        first = null;
        second = null;
        start = null;
        end = null;
        _settledSplit = null;
        _validation = null;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          if (previousName != null) names[operation.room] = previousName;
          failure = error.toString().replaceFirst('FormatException: ', '');
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          saving = false;
          _pendingEdit = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final operation = edit;
    final invalid = mode == MapEditKind.split
        ? _validation
        : operation?.validate(_map);
    final instruction = switch (mode) {
      MapEditKind.split =>
        first == null
            ? 'Tap a room to split'
            : 'Draw a line or drag its handles',
      MapEditKind.merge =>
        first == null ? 'Tap the first room' : 'Tap an adjoining room',
      MapEditKind.rename => 'Tap a room to rename',
    };
    final painter = _DreameMapPainter(_map);
    return PopScope(
      canPop: !saving,
      child: Scaffold(
        appBar: AppBar(title: const Text('Edit map')),
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(24),
                    child: ColoredBox(
                      color: Colors.black,
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final size = constraints.biggest;
                          final matrix = painter.transform(size);
                          final inverse = Matrix4.inverted(matrix);
                          Offset point(Offset local) =>
                              MatrixUtils.transformPoint(inverse, local);
                          void tap(Offset local) {
                            final p = point(local);
                            final id = _map.roomAt(p);
                            setState(() {
                              failure = null;
                              if (first == null || mode == MapEditKind.rename) {
                                first = id;
                                return;
                              }
                              if (mode == MapEditKind.merge) {
                                if (id != null && id != first) second = id;
                                return;
                              }
                              if (start == null || end != null) {
                                start = p;
                                end = null;
                                _settledSplit = null;
                                _validation = null;
                              } else {
                                end = p;
                                _settleSplit();
                              }
                            });
                          }

                          final canDraw =
                              !saving &&
                              first != null &&
                              mode == MapEditKind.split;
                          return GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTapUp: saving
                                ? null
                                : (event) => tap(event.localPosition),
                            onPanDown: canDraw
                                ? (event) => _pendingDown = event.localPosition
                                : null,
                            onPanStart: canDraw
                                ? (event) {
                                    final origin =
                                        _pendingDown ?? event.localPosition;
                                    Offset? a;
                                    Offset? b;
                                    if (start case final startPoint?) {
                                      a = MatrixUtils.transformPoint(
                                        matrix,
                                        startPoint,
                                      );
                                    }
                                    if (end case final endPoint?) {
                                      b = MatrixUtils.transformPoint(
                                        matrix,
                                        endPoint,
                                      );
                                    }
                                    final drag = SplitDrag.begin(origin, a, b);
                                    setState(() {
                                      _drag = drag;
                                      _validation = null;
                                      failure = null;
                                      final (x, y) = drag.at(
                                        event.localPosition,
                                      );
                                      start = point(x);
                                      end = point(y);
                                    });
                                  }
                                : null,
                            onPanUpdate: canDraw
                                ? (event) {
                                    final drag = _drag;
                                    if (drag == null) return;
                                    final (x, y) = drag.at(event.localPosition);
                                    setState(() {
                                      start = point(x);
                                      end = point(y);
                                    });
                                  }
                                : null,
                            onPanEnd: canDraw
                                ? (_) => setState(() {
                                    _drag = null;
                                    _pendingDown = null;
                                    _settleSplit();
                                  })
                                : null,
                            onPanCancel: canDraw
                                ? () => setState(() {
                                    _drag = null;
                                    _pendingDown = null;
                                    start = _settledSplit?.start;
                                    end = _settledSplit?.end;
                                    _validation = _settledSplit?.validate(_map);
                                  })
                                : null,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                RepaintBoundary(
                                  child: CustomPaint(painter: painter),
                                ),
                                RepaintBoundary(
                                  child: CustomPaint(
                                    painter: _MapEditPreview(
                                      map: _map,
                                      matrix: matrix,
                                      selected: {?first, ?second},
                                      pending: _pendingEdit,
                                    ),
                                  ),
                                ),
                                for (final room in _map.roomCenters.entries)
                                  _editorLabel(
                                    room.key,
                                    room.value,
                                    matrix,
                                    size,
                                  ),
                                IgnorePointer(
                                  child: CustomPaint(
                                    painter: _SplitLinePainter(
                                      matrix: matrix,
                                      start: start,
                                      end: end,
                                      valid: invalid == null,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SegmentedButton<MapEditKind>(
                      segments: const [
                        ButtonSegment(
                          value: MapEditKind.split,
                          icon: Icon(Icons.call_split),
                          label: Text('Split'),
                        ),
                        ButtonSegment(
                          value: MapEditKind.merge,
                          icon: Icon(Icons.merge_type),
                          label: Text('Merge'),
                        ),
                      ],
                      selected: {mode},
                      onSelectionChanged: saving
                          ? null
                          : (value) {
                              reset();
                              setState(() => mode = value.single);
                            },
                    ),
                    if (mode == MapEditKind.split) ...[
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        key: const ValueKey('split-by-carpet'),
                        onPressed: saving || dragging ? null : _splitByCarpet,
                        icon: const Icon(Icons.layers_outlined),
                        label: const Text('Split by carpet'),
                      ),
                    ],
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 44,
                      child: Center(
                        child: Text(
                          failure ??
                              (saving
                                  ? 'Syncing with Dreame…'
                                  : invalid ?? instruction),
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: failure != null || invalid != null
                                ? Theme.of(context).colorScheme.error
                                : null,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        OutlinedButton(
                          onPressed: saving ? null : reset,
                          child: const Text('Reset'),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: FilledButton(
                            key: const ValueKey('apply-map-edit'),
                            onPressed:
                                saving || operation == null || invalid != null
                                ? null
                                : () => apply(operation),
                            child: Text(
                              saving
                                  ? 'Saving…'
                                  : switch (mode) {
                                      MapEditKind.split => 'Split room',
                                      MapEditKind.merge => 'Merge rooms',
                                      MapEditKind.rename => 'Rename room',
                                    },
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _editorLabel(String id, Offset original, Matrix4 matrix, Size size) {
    final text = names[id]!;
    final style = Theme.of(context).textTheme.bodyMedium!.copyWith(
      inherit: false,
      color: ink,
      fontSize: 11,
      fontWeight: FontWeight.w700,
      height: 1.2,
      decoration: TextDecoration.none,
    );
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    final span = TextSpan(text: text, style: style);
    final measure = TextPainter(
      text: span,
      textDirection: direction,
      textScaler: scaler,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: math.max(1, size.width - 16));
    final width = measure.width.ceilToDouble() + 12;
    final height = measure.height.ceilToDouble() + 4;
    measure.dispose();
    final scale =
        (MatrixUtils.transformPoint(matrix, const Offset(1, 0)) -
                MatrixUtils.transformPoint(matrix, Offset.zero))
            .distance;
    final footprint = Size(width / scale, height / scale);
    final area = geometry.bestRect(
      id,
      _map.rotation % 180 == 0 ? footprint : footprint.flipped,
    );
    final center = MatrixUtils.transformPoint(matrix, area?.center ?? original);
    return Positioned(
      left: (center.dx - width / 2).clamp(0.0, math.max(0, size.width - width)),
      top: (center.dy - height / 2).clamp(
        0.0,
        math.max(0, size.height - height),
      ),
      width: width,
      height: height,
      child: Semantics(
        button: true,
        label: 'Rename $text',
        child: GestureDetector(
          onTap: saving ? null : () => rename(id),
          child: Container(
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(5),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
            child: RichText(
              text: span,
              textDirection: direction,
              textScaler: scaler,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ),
    );
  }
}

class _MapEditPreview extends CustomPainter {
  const _MapEditPreview({
    required this.map,
    required this.matrix,
    required this.selected,
    this.pending,
  });
  final DreameMapData map;
  final Matrix4 matrix;
  final Set<String> selected;
  final MapEdit? pending;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.transform(matrix.storage);
    final fill = Paint()
      ..color = const Color(0xff137e75).withValues(alpha: .42);
    for (final entry in map.layers.entries) {
      if (entry.key >= 200 ||
          !selected.contains((entry.key % 100).toString())) {
        continue;
      }
      final runs = entry.value;
      final path = Path();
      for (var i = 0; i < runs.length; i += 3) {
        path.addRect(
          Rect.fromLTWH(
            runs[i].toDouble(),
            runs[i + 1].toDouble(),
            runs[i + 2].toDouble(),
            1,
          ),
        );
      }
      canvas.drawPath(path, fill);
      final edit = pending;
      if (edit?.kind == MapEditKind.split &&
          edit!.room == (entry.key % 100).toString()) {
        final a = edit.start!, d = edit.end! - a;
        final side = Path();
        for (var i = 0; i < runs.length; i += 3) {
          for (var x = runs[i]; x < runs[i] + runs[i + 2]; x++) {
            final y = runs[i + 1];
            if (d.dx * (y + .5 - a.dy) - d.dy * (x + .5 - a.dx) > 0) {
              side.addRect(Rect.fromLTWH(x.toDouble(), y.toDouble(), 1, 1));
            }
          }
        }
        canvas.drawPath(
          side,
          Paint()..color = const Color(0xffe1ad76).withValues(alpha: .8),
        );
      }
    }
    // Show Dreame's own detected carpet cells, not a guessed boundary.
    final carpet = Paint()
      ..color = const Color(0xfff9a825).withValues(alpha: .65);
    final runs = map.carpetRuns;
    for (var i = 0; i + 2 < runs.length; i += 3) {
      if (runs[i + 2] <= 0) continue;
      canvas.drawRect(
        Rect.fromLTWH(
          runs[i].toDouble(),
          runs[i + 1].toDouble(),
          runs[i + 2].toDouble(),
          1,
        ),
        carpet,
      );
    }
    // Some devices provide carpet regions instead of pixel detections.
    final outline = Paint()
      ..color = const Color(0xffffb300)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final detected = map.rows('detected_carpets').toList();
    // Show sensor detections preferentially, rather than duplicate manually
    // configured carpet zones that need not match the physical floor.
    final regions = detected.isNotEmpty || map.carpetRuns.isNotEmpty
        ? detected
        : map.rows('carpets');
    {
      for (final row in regions) {
        if (row.length < 8 || (row.length > 13 && row[13] == true)) continue;
        final points = [for (var i = 0; i < 8; i += 2) map.point(row, i)];
        if (points.any((p) => p == null)) continue;
        final path = Path()..moveTo(points.first!.dx, points.first!.dy);
        for (final point in points.skip(1)) {
          path.lineTo(point!.dx, point.dy);
        }
        path.close();
        canvas.drawPath(path, outline);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MapEditPreview oldDelegate) =>
      oldDelegate.map != map ||
      oldDelegate.matrix != matrix ||
      !setEquals(oldDelegate.selected, selected) ||
      oldDelegate.pending != pending;
}

class _SplitLinePainter extends CustomPainter {
  const _SplitLinePainter({
    required this.matrix,
    required this.start,
    required this.end,
    required this.valid,
  });
  final Matrix4 matrix;
  final Offset? start, end;
  final bool valid;
  @override
  void paint(Canvas canvas, Size size) {
    if (start == null) return;
    final a = MatrixUtils.transformPoint(matrix, start!);
    final b = MatrixUtils.transformPoint(matrix, end ?? start!);
    final paint = Paint()
      ..color = Colors.white
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(a, b, paint);
    paint
      ..color = valid ? const Color(0xff137e75) : Colors.redAccent
      ..strokeWidth = 3;
    canvas.drawLine(a, b, paint);
    for (final p in [a, b]) {
      canvas.drawCircle(p, 6, Paint()..color = Colors.white);
      canvas.drawCircle(p, 4, paint);
    }
  }

  @override
  bool shouldRepaint(_SplitLinePainter oldDelegate) =>
      oldDelegate.matrix != matrix ||
      oldDelegate.start != start ||
      oldDelegate.end != end ||
      oldDelegate.valid != valid;
}

class _NotificationHistory extends StatelessWidget {
  const _NotificationHistory({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final records = state.notificationHistory.take(4).toList(growable: false);
    return Semantics(
      button: true,
      label: 'Open notification history',
      child: InkWell(
        key: const ValueKey('notification-history-preview'),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (context) => _NotificationHistoryPage(state: state),
          ),
        ),
        borderRadius: BorderRadius.circular(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Notification history',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  const Icon(
                    Icons.chevron_right_rounded,
                    color: Colors.black38,
                    size: 22,
                  ),
                ],
              ),
            ),
            SurfaceCard(
              padding: EdgeInsets.zero,
              child: records.isEmpty
                  ? const ListTile(
                      contentPadding: EdgeInsets.symmetric(horizontal: 18),
                      leading: Icon(Icons.notifications_none_rounded),
                      title: Text('No notifications yet'),
                      subtitle: Text('Robot alerts will appear here.'),
                    )
                  : Column(
                      key: const ValueKey('notification-history-preview-list'),
                      children: [
                        for (
                          var index = 0;
                          index < records.length;
                          index++
                        ) ...[
                          _NotificationRow(
                            record: records[index],
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 18,
                            ),
                          ),
                          if (index != records.length - 1)
                            const Divider(height: 1),
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NotificationHistoryPage extends StatelessWidget {
  const _NotificationHistoryPage({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Notification history')),
      body: ListenableBuilder(
        listenable: state,
        builder: (context, _) {
          final records = state.notificationHistory;
          if (records.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('No notifications yet.'),
              ),
            );
          }
          return ListView.separated(
            key: const ValueKey('notification-history-full-list'),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            itemCount: records.length,
            itemBuilder: (context, index) => _NotificationRow(
              record: records[index],
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            ),
            separatorBuilder: (_, _) => const Divider(height: 1),
          );
        },
      ),
    );
  }
}

class _NotificationRow extends StatelessWidget {
  const _NotificationRow({
    required this.record,
    this.contentPadding = EdgeInsets.zero,
  });

  final VacuumNotificationRecord record;
  final EdgeInsetsGeometry contentPadding;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: contentPadding,
    leading: Icon(
      switch (record.category) {
        DreameNotificationCategory.error => Icons.error_outline_rounded,
        DreameNotificationCategory.warning => Icons.warning_amber_rounded,
        DreameNotificationCategory.consumable => Icons.build_outlined,
        DreameNotificationCategory.cleanup => Icons.auto_mode_rounded,
        DreameNotificationCategory.information => Icons.info_outline_rounded,
      },
      color: record.category == DreameNotificationCategory.error ? coral : fern,
    ),
    title: Text(record.title, maxLines: 1, overflow: TextOverflow.ellipsis),
    subtitle: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(record.body, maxLines: 2, overflow: TextOverflow.ellipsis),
        const SizedBox(height: 2),
        Text(
          _formatNotificationDateTime(context, record.createdAt),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    ),
  );

  String _formatNotificationDateTime(BuildContext context, DateTime dateTime) {
    final local = dateTime.toLocal();
    final localizations = MaterialLocalizations.of(context);
    final date = localizations.formatShortDate(local);
    final time = localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(local),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    return '$date, $time';
  }
}

class _RoomLabelDialog extends StatefulWidget {
  const _RoomLabelDialog({required this.name});

  final String name;

  @override
  State<_RoomLabelDialog> createState() => _RoomLabelDialogState();
}

class _RoomLabelDialogState extends State<_RoomLabelDialog> {
  late final _controller = TextEditingController(
    text: widget.name,
  )..selection = TextSelection(baseOffset: 0, extentOffset: widget.name.length);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _controller.text.trim();
    if (name.isNotEmpty) Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Rename room'),
    content: TextField(
      controller: _controller,
      autofocus: true,
      textCapitalization: TextCapitalization.words,
      decoration: const InputDecoration(labelText: 'Display name'),
      onSubmitted: (_) => _submit(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Save name')),
    ],
  );
}

class _Metric extends StatelessWidget {
  const _Metric({
    required this.width,
    required this.icon,
    required this.value,
    required this.label,
    required this.onTap,
  });
  final double width;
  final IconData icon;
  final String value;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: SurfaceCard(
        padding: EdgeInsets.zero,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(24),
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Row(
              children: [
                Icon(icon, color: fern),
                const SizedBox(width: 14),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      value,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(label, style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
                const Spacer(),
                const Icon(
                  Icons.chevron_right_rounded,
                  color: Colors.black26,
                  size: 20,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
