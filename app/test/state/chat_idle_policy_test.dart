import 'package:dsh_app/state/chat_idle_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('shouldIdleReset', () {
    const threshold = Duration(minutes: 45);
    const due = Duration(minutes: 45);

    test('fires only with a conversation, no work, and enough idle time', () {
      expect(
        shouldIdleReset(
          idleFor: due,
          threshold: threshold,
          currentSessionId: 's1',
          running: false,
          hasPending: false,
        ),
        isTrue,
      );
      expect(
        shouldIdleReset(
          idleFor: const Duration(minutes: 44, seconds: 59),
          threshold: threshold,
          currentSessionId: 's1',
          running: false,
          hasPending: false,
        ),
        isFalse,
      );
    });

    test('a new chat, a running turn, or a waiting approval blocks it', () {
      expect(
        shouldIdleReset(
          idleFor: due,
          threshold: threshold,
          currentSessionId: null,
          running: false,
          hasPending: false,
        ),
        isFalse,
      );
      expect(
        shouldIdleReset(
          idleFor: due,
          threshold: threshold,
          currentSessionId: 's1',
          running: true,
          hasPending: false,
        ),
        isFalse,
      );
      expect(
        shouldIdleReset(
          idleFor: due,
          threshold: threshold,
          currentSessionId: 's1',
          running: false,
          hasPending: true,
        ),
        isFalse,
      );
    });

    test('zero threshold turns it off', () {
      expect(
        shouldIdleReset(
          idleFor: const Duration(days: 1),
          threshold: Duration.zero,
          currentSessionId: 's1',
          running: false,
          hasPending: false,
        ),
        isFalse,
      );
    });
  });

  group('chatIdleRestoreExpired', () {
    const now = 1_800_000_000_000;
    const minute = 60 * 1000;

    test('no recorded activity never expires (older installs)', () {
      expect(
        chatIdleRestoreExpired(
          nowMs: now,
          lastUserInteractionMs: null,
          lastTurnEndedMs: null,
          thresholdMinutes: 45,
        ),
        isFalse,
      );
    });

    test('the later of interaction and turn end is the anchor', () {
      expect(
        chatIdleRestoreExpired(
          nowMs: now,
          lastUserInteractionMs: now - 60 * minute,
          lastTurnEndedMs: now - 10 * minute,
          thresholdMinutes: 45,
        ),
        isFalse,
      );
      expect(
        chatIdleRestoreExpired(
          nowMs: now,
          lastUserInteractionMs: now - 60 * minute,
          lastTurnEndedMs: now - 46 * minute,
          thresholdMinutes: 45,
        ),
        isTrue,
      );
    });

    test('off never expires', () {
      expect(
        chatIdleRestoreExpired(
          nowMs: now,
          lastUserInteractionMs: now - 1000 * minute,
          lastTurnEndedMs: null,
          thresholdMinutes: 0,
        ),
        isFalse,
      );
    });
  });

  test('only the offered thresholds are accepted', () {
    expect(normalizeChatIdleMinutes(null), 45);
    expect(normalizeChatIdleMinutes(0), 0);
    expect(normalizeChatIdleMinutes(30), 30);
    expect(normalizeChatIdleMinutes(45), 45);
    expect(normalizeChatIdleMinutes(60), 60);
    expect(normalizeChatIdleMinutes(17), 45);
  });
}
