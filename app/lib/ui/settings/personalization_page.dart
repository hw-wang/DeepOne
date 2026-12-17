// 个性化: how AI answers (可视化回复). It lives in this phone's engine, so a
// remote host does not show it.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../runtime/runtime_bridge.dart';
import '../../runtime/runtime_state.dart';
import '../../state/engine_control.dart';
import '../../state/hosts_state.dart';
import '../../state/settings_state.dart';
import '../shell/page_frame.dart';
import 'settings_widgets.dart';

class PersonalizationPage extends ConsumerWidget {
  const PersonalizationPage({super.key});

  /// The engine reads its instructions at launch, so the switch takes effect on
  /// the next start; offer one now rather than restarting behind the user's back.
  Future<void> _onVisualReplies(BuildContext context, WidgetRef ref, bool next) async {
    await ref.read(settingsProvider.notifier).setVisualReplies(next);
    if (!context.mounted || ref.read(localRuntimeProvider).status.phase != RuntimePhase.running) return;
    final container = ProviderScope.containerOf(context, listen: false);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(context.l10n.hubSettingsRestartRequired),
          persist: false,
          action: SnackBarAction(
            label: context.l10n.hubSettingsRestartNow,
            onPressed: () => unawaited(EngineControl.restart(container)),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final local = ref.watch(activeHostProvider).isLocal;
    return AppPage.list(
      title: l10n.hubPersonalization,
      children: [
        if (local)
          SettingsSection(
            title: l10n.hubPersonalizationReplies,
            children: [
              SettingsSwitchTile(
                spot: Spots.visualReplies,
                subtitle: l10n.hubSettingsVisualRepliesHint,
                value: ref.watch(settingsProvider.select((s) => s.visualReplies)),
                onChanged: (v) => unawaited(_onVisualReplies(context, ref, v)),
              ),
            ],
          ),
      ],
    );
  }
}
