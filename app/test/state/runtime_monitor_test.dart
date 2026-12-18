import 'package:dsh_app/state/chat_idle_policy.dart';
import 'package:dsh_app/state/runtime_monitor.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('persists the last user interaction and turn end', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(runtimeMonitorProvider);
    await pumpEventQueue();

    final interaction = DateTime.fromMillisecondsSinceEpoch(1_800_000_000_000);
    final ended = interaction.add(const Duration(minutes: 3));
    container.read(runtimeMonitorProvider.notifier)
      ..markUserInteraction(interaction)
      ..markTurnEnded(ended);
    await container.read(runtimeMonitorProvider.notifier).flush();
    await pumpEventQueue();

    final monitor = container.read(runtimeMonitorProvider);
    expect(monitor.lastUserInteractionAt, interaction);
    expect(monitor.lastTurnEndedAt, ended);
    expect(monitor.lastActivityAt, ended);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt(ChatIdleKeys.lastUserInteractionAt), interaction.millisecondsSinceEpoch);
    expect(prefs.getInt(ChatIdleKeys.lastTurnEndedAt), ended.millisecondsSinceEpoch);
  });

  test('restores persisted timestamps', () async {
    final interaction = DateTime.fromMillisecondsSinceEpoch(1_800_000_000_000);
    SharedPreferences.setMockInitialValues({
      ChatIdleKeys.lastUserInteractionAt: interaction.millisecondsSinceEpoch,
      ChatIdleKeys.lastTurnEndedAt: interaction.add(const Duration(minutes: 1)).millisecondsSinceEpoch,
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(runtimeMonitorProvider);
    await pumpEventQueue();

    expect(container.read(runtimeMonitorProvider).lastUserInteractionAt, interaction);
    expect(
      container.read(runtimeMonitorProvider).lastTurnEndedAt,
      interaction.add(const Duration(minutes: 1)),
    );
  });
}
