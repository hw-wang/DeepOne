// First run, step 3 of 4 on this phone, while the runtime unpacks
// (docs/design/onboarding-parallel-setup.md).
//
// DeepPad: the pre-installed image ships with these permissions configured, so
// the page itself is not shown. The step picks the Pad's defaults (files,
// phone control — 全程自动 — and background) and finishes at once; anything
// the phone has not granted yet can be turned on from
// 设置 › 通用 › 系统权限 later. The pick/walk/summary widgets stay for that
// settings page, which walks one item at a time.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/access_state.dart';
import '../../state/android_features.dart';
import '../../state/phone_state.dart';
import 'onboarding_scaffold.dart';

/// Picks the Pad's default features and finishes the step, without showing it.
/// The picks are kept until the step is over, so an interrupted finish (the
/// app killed in system settings) comes back here on the next launch.
class AccessStepPage extends ConsumerStatefulWidget {
  const AccessStepPage({super.key, required this.onDone});

  final VoidCallback onDone;

  @override
  ConsumerState<AccessStepPage> createState() => _AccessStepPageState();
}

class _AccessStepPageState extends ConsumerState<AccessStepPage> {
  bool _started = false;
  ProviderSubscription<AccessSetup>? _sub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _schedule();
    });
  }

  @override
  void dispose() {
    _sub?.close();
    super.dispose();
  }

  /// Waits for the saved answer to load, so choosing the defaults cannot race
  /// the stored features out from under it.
  void _schedule() {
    if (_started) return;
    if (ref.read(accessSetupProvider).loaded) {
      unawaited(_run());
      return;
    }
    _sub ??= ref.listenManual(accessSetupProvider, (_, next) {
      if (!next.loaded || _started) return;
      _sub?.close();
      _sub = null;
      unawaited(_run());
    });
  }

  /// 读写文件、手机操控、后台运行 — the Pad's defaults, as far as this phone
  /// offers them. 手机操控 starts in 全程自动; its hard rules still hold.
  Set<AccessFeature> _defaultFeatures() {
    const wanted = {AccessFeature.files, AccessFeature.phone, AccessFeature.background};
    final os = ref.read(operatingSystemProvider);
    return {
      for (final feature in accessFeaturesFor(os))
        if (wanted.contains(feature)) feature,
    };
  }

  Future<void> _run() async {
    if (_started) return;
    _started = true;
    try {
      final setup = ref.read(accessSetupProvider);
      if (setup.features == null) {
        final picked = _defaultFeatures();
        await ref.read(accessSetupProvider.notifier).choose(
          picked,
          phoneMode: picked.contains(AccessFeature.phone) ? PhoneConfirmMode.always : null,
        );
      }
      await ref.read(accessSetupProvider.notifier).finish();
    } catch (_) {
      // Nothing here blocks first run: whatever could not be written stays in
      // the setup state and is tried again on the next launch.
    }
    if (mounted) widget.onDone();
  }

  @override
  Widget build(BuildContext context) => const OnboardingScaffold(children: [SizedBox.shrink()]);
}
