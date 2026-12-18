import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/android_features.dart';
import '../state/connection_state.dart';
import '../state/hosts_state.dart';
import 'local_turn_running.dart';
import 'runtime_state.dart';

/// Tells the native side whether a local turn is running, while the optional
/// background protection needs it. The running state itself comes from the
/// persistent [localTurnRunningMonitorProvider].
final androidBackgroundTurnsProvider = Provider.autoDispose<void>((ref) {
  if (ref.watch(operatingSystemProvider) != 'android') return;
  final localHost = ref.watch(activeHostProvider).isLocal;
  final enabled = ref.watch(
    backgroundProtectionProvider.select((value) {
      final protection = value.value;
      return protection != null && protection.supported && (protection.audioEnabled || protection.locationEnabled);
    }),
  );
  final monitor = ref.watch(localTurnRunningMonitorProvider);
  final client = ref.watch(localConnectionProvider.select((value) => value.value?.client));
  if (client == null) return;
  final bridge = ref.watch(runtimeBridgeProvider);
  Future<void> report(bool running) async {
    try {
      await bridge.setTurnRunning(running);
    } on MissingPluginException {
      // An older native host.
    } on PlatformException {
      // Without this signal, the native enhancement stays idle.
    }
  }

  var reported = false;
  void publish(bool next) {
    if (reported == next) return;
    reported = next;
    unawaited(report(next));
  }

  publish(localHost && enabled && monitor);
  ref.onDispose(() {
    if (reported) unawaited(report(false));
  });
});
