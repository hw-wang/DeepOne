import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/connection_state.dart';

/// Whether any session on the local engine has a turn running.
///
/// Follows the local client's mux directly: `session/status` edges plus one
/// `session/list` snapshot per generation. Kept alive by its watchers (the
/// background-protection adapter and the runtime monitor).
class LocalTurnRunningMonitor extends Notifier<bool> {
  @override
  bool build() {
    final client = ref.watch(localConnectionProvider.select((value) => value.value?.client));
    if (client == null) return false;

    final mux = client.mux;
    var disposed = false;
    MuxGeneration? generation;
    final running = <String>{};
    Set<String>? touched;

    void publish() {
      if (disposed) return;
      final next = running.isNotEmpty;
      if (state != next) state = next;
    }

    Future<void> snapshot(MuxGeneration expected, Set<String> changes) async {
      try {
        final sessions = await client.listSessions();
        if (disposed || !identical(mux.generation, expected)) return;
        running.addAll(sessions.where((s) => s.running && !changes.contains(s.sessionId)).map((s) => s.sessionId));
        publish();
      } on DshException {
        // Keep only live edges if the initial snapshot could not be read.
      } finally {
        if (identical(touched, changes)) touched = null;
      }
    }

    void syncGeneration() {
      if (disposed) return;
      final current = mux.generation;
      if (identical(current, generation)) return;
      generation = current;
      running.clear();
      touched = null;
      publish();
      if (current != null) {
        final changes = <String>{};
        touched = changes;
        unawaited(snapshot(current, changes));
      }
    }

    final states = mux.states.listen((_) => syncGeneration());
    final events = mux.hostEventReceipts.listen((receipt) {
      if (!receipt.provenance.current) return;
      syncGeneration();
      final (id, active) = switch (receipt.event) {
        SessionStatusEvent(:final sessionId, :final running) => (sessionId, running),
        SessionRemovedEvent(:final sessionId) => (sessionId, false),
        _ => (null, false),
      };
      if (id == null) return;
      touched?.add(id);
      if (active) {
        running.add(id);
      } else {
        running.remove(id);
      }
      publish();
    });
    ref.onDispose(() {
      disposed = true;
      unawaited(events.cancel());
      unawaited(states.cancel());
    });
    // Start from the current generation after build returns (state cannot be
    // set while a Notifier is still building).
    scheduleMicrotask(syncGeneration);
    return false;
  }
}

final localTurnRunningMonitorProvider = NotifierProvider<LocalTurnRunningMonitor, bool>(
  LocalTurnRunningMonitor.new,
);
