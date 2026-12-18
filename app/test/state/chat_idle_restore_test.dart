import 'dart:convert';

import 'package:dsh_app/state/chat_idle_policy.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, Object> _selection(String id) => {
  'last_session_selection': jsonEncode({'host': 'local:local', 'sessionId': id}),
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('an idle conversation is not restored on a cold start', () async {
    final now = DateTime.now().millisecondsSinceEpoch;
    SharedPreferences.setMockInitialValues({
      ..._selection('old'),
      ChatIdleKeys.minutes: 45,
      ChatIdleKeys.lastUserInteractionAt: now - 60 * 60 * 1000,
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(currentSessionProvider);
    await pumpEventQueue();

    expect(container.read(currentSessionProvider), isNull);
    final notice = container.read(chatIdleResetNoticeProvider);
    expect(notice?.fromSessionId, 'old');
    expect(notice?.minutes, 45);
    final prefs = await SharedPreferences.getInstance();
    final saved = jsonDecode(prefs.getString('last_session_selection')!) as Map;
    expect(saved['sessionId'], isNull);
  });

  test('a recent conversation is restored', () async {
    final now = DateTime.now().millisecondsSinceEpoch;
    SharedPreferences.setMockInitialValues({
      ..._selection('recent'),
      ChatIdleKeys.minutes: 45,
      ChatIdleKeys.lastUserInteractionAt: now - 5 * 60 * 1000,
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(currentSessionProvider);
    await pumpEventQueue();

    expect(container.read(currentSessionProvider), 'recent');
    expect(container.read(chatIdleResetNoticeProvider), isNull);
  });

  test('turning the threshold off restores an old conversation', () async {
    final now = DateTime.now().millisecondsSinceEpoch;
    SharedPreferences.setMockInitialValues({
      ..._selection('old'),
      ChatIdleKeys.minutes: 0,
      ChatIdleKeys.lastUserInteractionAt: now - 24 * 60 * 60 * 1000,
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(currentSessionProvider);
    await pumpEventQueue();

    expect(container.read(currentSessionProvider), 'old');
    expect(container.read(chatIdleResetNoticeProvider), isNull);
  });
}
