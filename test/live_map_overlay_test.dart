import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scrubby/core/home_assistant.dart';
import 'package:scrubby/widgets/live_map_overlay.dart';

DreameMapData map(List<int> robot, List<List<int>> path, {int id = 1}) =>
    DreameMapData.fromBytes(
      Uint8List.fromList(
        utf8.encode(
          jsonEncode({
            'map_id': id,
            'saved_map_id': id,
            'size': [0, 0, 0, 0, 100, 100, 50, 0],
            'data': {
              '1': [0, 0, 100],
            },
            'robot_position': robot,
            'path': path,
          }),
        ),
      ),
    )!;

void main() {
  test('interpolates only received path and preserves corners', () {
    final old = LiveMapFrame(
      map(
        [100, 0],
        [
          [1, 0, 0, 100, 0],
        ],
      ),
    );
    final next = LiveMapFrame(
      map(
        [200, 100],
        [
          [1, 0, 0, 100, 0, 100, 100, 200, 100],
        ],
      ),
    );
    expect(next.canContinue(old), isTrue);
    next.beginAt(old.robot!, old.length);
    expect(next.positionAt(0), const Offset(100, 0));
    expect(next.positionAt(.5), const Offset(100, 100));
    expect(next.lengthAt(.5), closeTo(200, .01));
    expect(next.committedPaths.single.computeMetrics().single.length, 100);
    final suffix = next
        .pathsBetween(next.startLength, next.lengthAt(.5))
        .single;
    final metric = suffix.computeMetrics().single;
    expect(metric.length, 100);
    expect(metric.getTangentForOffset(0)!.position, const Offset(100, 0));
    expect(metric.getTangentForOffset(100)!.position, const Offset(100, 100));

    expect(next.positionAt(1), const Offset(200, 100));
  });

  test('rejects resets, revised trails, teleports and different floors', () {
    final old = LiveMapFrame(
      map(
        [100, 0],
        [
          [1, 0, 0, 100, 0],
        ],
      ),
    );
    expect(LiveMapFrame(map([0, 0], [])).canContinue(old), isFalse);
    expect(
      LiveMapFrame(
        map(
          [100, 100],
          [
            [1, 5, 5, 100, 100],
          ],
        ),
      ).canContinue(old),
      isFalse,
    );
    expect(
      LiveMapFrame(
        map(
          [3000, 0],
          [
            [1, 0, 0, 100, 0, 3000, 0],
          ],
        ),
      ).canContinue(old),
      isFalse,
    );
    expect(
      LiveMapFrame(
        map(
          [100, 0],
          [
            [1, 0, 0, 100, 0],
          ],
          id: 2,
        ),
      ).canContinue(old),
      isFalse,
    );
    expect(
      LiveMapFrame(
        map(
          [100, 0],
          [
            [1, 0, 0, 100, 0],
          ],
        ),
      ).sameGeometry(old),
      isTrue,
    );
  });

  testWidgets('animation ends and never restarts on identical telemetry', (
    tester,
  ) async {
    Widget view(DreameMapData data) => MaterialApp(
      home: SizedBox(
        width: 300,
        height: 300,
        child: LiveMapOverlay(
          map: data,
          matrix: Matrix4.identity(),
          moving: true,
        ),
      ),
    );
    final first = map(
      [100, 0],
      [
        [1, 0, 0, 100, 0],
      ],
    );
    final second = map(
      [200, 0],
      [
        [1, 0, 0, 100, 0, 200, 0],
      ],
    );
    await tester.pumpWidget(view(first));
    await tester.pumpWidget(view(second));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pumpWidget(
      view(
        map(
          [200, 0],
          [
            [1, 0, 0, 100, 0, 200, 0],
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.hasRunningAnimations, isFalse);
    expect(tester.takeException(), isNull);
  });
}
