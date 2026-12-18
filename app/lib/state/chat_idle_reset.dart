import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../runtime/local_turn_running.dart';
import 'chat_idle_policy.dart';
import 'chat_state.dart';
import 'runtime_monitor.dart';
import 'session_attention_state.dart';
import 'sessions_state.dart';
import 'settings_state.dart';

export 'chat_idle_policy.dart'
    show
        shouldIdleReset,
        chatIdleRestoreExpired,
        ChatIdleKeys,
        ChatIdleResetNotice,
        chatIdleResetNoticeProvider,
        normalizeChatIdleMinutes;

/// Watches the shared runtime activity and switches an idle conversation to a
/// new chat after the configured threshold (关闭 / 30 / 45 / 60 分钟).
///
/// One deadline timer plus the app-resume hook: no polling. Cold-start restore
/// checks the persisted timestamps separately (CurrentSessionController._restore).
class ChatIdleResetController extends Notifier<int> {
  Timer? _timer;
  AppLifecycleListener? _lifecycle;
  DateTime? _startedAt;

  @override
  int build() {
    _startedAt ??= DateTime.now();
    _timer?.cancel();
    _timer = null;
    _lifecycle?.dispose();

    // Rebuild (and reschedule) when any input to the decision changes.
    ref.watch(settingsProvider.select((s) => s.chatIdleNewChatMinutes));
    final sessionId = ref.watch(currentSessionProvider);
    ref.watch(localTurnRunningMonitorProvider);
    ref.watch(pendingInteractionsProvider);
    ref.watch(runtimeMonitorProvider.select((s) => (s.lastUserInteractionAt, s.lastTurnEndedAt)));
    if (sessionId != null) ref.watch(chatProvider(sessionId).select((c) => c.running));
    ref.listen(localTurnRunningMonitorProvider, (was, now) {
      if (was == true && !now) ref.read(runtimeMonitorProvider.notifier).markTurnEnded();
    });

    _lifecycle = AppLifecycleListener(
      onResume: _evaluate,
      onPause: () => unawaited(ref.read(runtimeMonitorProvider.notifier).flush()),
      onHide: () => unawaited(ref.read(runtimeMonitorProvider.notifier).flush()),
    );
    ref.onDispose(() {
      _timer?.cancel();
      _timer = null;
      _lifecycle?.dispose();
      _lifecycle = null;
    });
    _schedule();
    return 0;
  }

  /// Whether the current conversation must stay put for now.
  bool _blocked(String sessionId) {
    if (ref.read(localTurnRunningMonitorProvider)) return true;
    if (ref.read(pendingInteractionsProvider).containsKey(sessionId)) return true;
    final chat = ref.read(chatProvider(sessionId));
    if (chat.running || chat.openApproval != null || chat.questions.isNotEmpty) return true;
    return false;
  }

  DateTime _activityAnchor() =>
      ref.read(runtimeMonitorProvider).lastActivityAt ?? _startedAt ?? DateTime.now();

  void _schedule() {
    _timer?.cancel();
    _timer = null;
    if (!ref.mounted) return;
    final minutes = ref.read(settingsProvider).chatIdleNewChatMinutes;
    final sessionId = ref.read(currentSessionProvider);
    if (minutes <= 0 || sessionId == null) return;
    if (_blocked(sessionId)) return;
    final remaining = Duration(minutes: minutes) - DateTime.now().difference(_activityAnchor());
    _timer = Timer(remaining.isNegative ? Duration.zero : remaining, _evaluate);
  }

  /// Deadline fired or the app came back to the foreground: reset if due.
  void _evaluate() {
    _timer?.cancel();
    _timer = null;
    if (!ref.mounted) return;
    final minutes = ref.read(settingsProvider).chatIdleNewChatMinutes;
    final sessionId = ref.read(currentSessionProvider);
    if (minutes <= 0 || sessionId == null) {
      _schedule();
      return;
    }
    if (_blocked(sessionId)) {
      _schedule();
      return;
    }
    final idleFor = DateTime.now().difference(_activityAnchor());
    if (shouldIdleReset(
      idleFor: idleFor,
      threshold: Duration(minutes: minutes),
      currentSessionId: sessionId,
      running: false,
      hasPending: false,
    )) {
      ref.read(currentSessionProvider.notifier).select(null);
      ref.read(chatIdleResetNoticeProvider.notifier).set(
        ChatIdleResetNotice(fromSessionId: sessionId, minutes: minutes),
      );
      return;
    }
    _schedule();
  }
}

final chatIdleResetProvider = NotifierProvider<ChatIdleResetController, int>(ChatIdleResetController.new);
