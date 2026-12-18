import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_idle_policy.dart';

/// Shared activity timestamps for the runtime monitor.
///
/// [lastUserInteractionAt] is the last real user action (pointer, typing,
/// send/stop, selecting a conversation); [lastTurnEndedAt] is the last time
/// the local engine finished a turn, so a finished reply is not hidden at once.
class RuntimeMonitorState {
  const RuntimeMonitorState({this.lastUserInteractionAt, this.lastTurnEndedAt});

  final DateTime? lastUserInteractionAt;
  final DateTime? lastTurnEndedAt;

  DateTime? get lastActivityAt => lastChatActivity(
    lastUserInteractionAt: lastUserInteractionAt,
    lastTurnEndedAt: lastTurnEndedAt,
  );

  RuntimeMonitorState copyWith({DateTime? lastUserInteractionAt, DateTime? lastTurnEndedAt}) => RuntimeMonitorState(
    lastUserInteractionAt: lastUserInteractionAt ?? this.lastUserInteractionAt,
    lastTurnEndedAt: lastTurnEndedAt ?? this.lastTurnEndedAt,
  );
}

/// Keeps the shared activity timestamps in memory and persists them to
/// SharedPreferences (wall clock, so they survive screen off and restarts).
/// Writes are throttled; turn ends and [flush] write at once.
class RuntimeMonitorController extends Notifier<RuntimeMonitorState> {
  /// Minimum gap between throttled interaction writes.
  static const writeThrottle = Duration(seconds: 15);

  DateTime? _lastWriteAt;
  Future<void>? _writing;
  bool _dirtyInteraction = false;
  bool _dirtyTurnEnded = false;

  @override
  RuntimeMonitorState build() {
    unawaited(_load());
    return const RuntimeMonitorState();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!ref.mounted) return;
      final cur = state;
      final interaction = cur.lastUserInteractionAt ?? _fromMs(prefs.getInt(ChatIdleKeys.lastUserInteractionAt));
      final ended = cur.lastTurnEndedAt ?? _fromMs(prefs.getInt(ChatIdleKeys.lastTurnEndedAt));
      if (interaction != cur.lastUserInteractionAt || ended != cur.lastTurnEndedAt) {
        state = RuntimeMonitorState(lastUserInteractionAt: interaction, lastTurnEndedAt: ended);
      }
    } catch (_) {
      // No preferences backend (tests) or unreadable store: keep in memory.
    }
  }

  static DateTime? _fromMs(int? value) =>
      value == null ? null : DateTime.fromMillisecondsSinceEpoch(value);

  /// Records a real user action (pointer, typing, send/stop, selecting a chat).
  void markUserInteraction([DateTime? at]) {
    state = state.copyWith(lastUserInteractionAt: at ?? DateTime.now());
    _dirtyInteraction = true;
    unawaited(_persist(force: false));
  }

  /// Records that the local engine finished a turn.
  void markTurnEnded([DateTime? at]) {
    state = state.copyWith(lastTurnEndedAt: at ?? DateTime.now());
    _dirtyTurnEnded = true;
    unawaited(_persist(force: true));
  }

  /// Writes pending timestamps now, ignoring the throttle (app going to background).
  Future<void> flush() => _persist(force: true);

  Future<void> _persist({required bool force}) async {
    final inFlight = _writing;
    if (inFlight != null) await inFlight;
    if (!_dirtyInteraction && !_dirtyTurnEnded) return;
    final now = DateTime.now();
    if (!force && _lastWriteAt != null && now.difference(_lastWriteAt!) < writeThrottle) return;
    final interaction = state.lastUserInteractionAt;
    final ended = state.lastTurnEndedAt;
    final writeInteraction = _dirtyInteraction;
    final writeEnded = _dirtyTurnEnded;
    _dirtyInteraction = false;
    _dirtyTurnEnded = false;
    _lastWriteAt = now;
    final future = () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        if (writeInteraction && interaction != null) {
          await prefs.setInt(ChatIdleKeys.lastUserInteractionAt, interaction.millisecondsSinceEpoch);
        }
        if (writeEnded && ended != null) {
          await prefs.setInt(ChatIdleKeys.lastTurnEndedAt, ended.millisecondsSinceEpoch);
        }
      } catch (_) {
        // Storage unavailable: keep the timestamps in memory; a later write retries.
        if (writeInteraction) _dirtyInteraction = true;
        if (writeEnded) _dirtyTurnEnded = true;
      }
    }();
    _writing = future;
    await future;
    if (identical(_writing, future)) _writing = null;
  }
}

final runtimeMonitorProvider = NotifierProvider<RuntimeMonitorController, RuntimeMonitorState>(
  RuntimeMonitorController.new,
);
