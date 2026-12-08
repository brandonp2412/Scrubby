import 'package:flutter_test/flutter_test.dart';
import 'package:scrubby/core/home_assistant.dart';
import 'package:scrubby/core/notifications.dart';

void main() {
  test('retries while Home Assistant is unreachable', () async {
    var attempts = 0;
    final connected = await connectUntilReachable(
      () async {
        if (++attempts < 3) throw Exception('offline');
      },
      isStopping: () => false,
      retryDelay: Duration.zero,
    );

    expect(connected, isTrue);
    expect(attempts, 3);
  });

  test('stops retrying when the service is stopped', () async {
    var attempts = 0;
    final connected = await connectUntilReachable(
      () async {
        attempts++;
        throw Exception('offline');
      },
      isStopping: () => attempts == 2,
      retryDelay: Duration.zero,
    );

    expect(connected, isFalse);
    expect(attempts, 2);
  });

  test('does not retry rejected credentials', () async {
    await expectLater(
      connectUntilReachable(
        () async => throw const HomeAssistantAuthenticationException(),
        isStopping: () => false,
        retryDelay: Duration.zero,
      ),
      throwsA(isA<HomeAssistantAuthenticationException>()),
    );
  });
}
