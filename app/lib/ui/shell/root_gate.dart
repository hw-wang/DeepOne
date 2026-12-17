import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../launch/launch_state.dart';
import '../../launch/startup_trace.dart';
import '../../diagnostics/diagnostics_publish.dart';
import '../../diagnostics/automatic_diagnostics.dart';
import '../../runtime/runtime_bridge.dart';
import '../../runtime/runtime_state.dart';
import '../../share_code/guest_fs.dart';
import '../../state/android_features.dart';
import '../../state/engine_control.dart';
import '../../state/hosts_state.dart';
import '../../state/notify_state.dart';
import '../../state/ohos_linux_state.dart';
import '../../state/preinstalled_key.dart';
import '../../state/settings_state.dart';
import '../onboarding/device_activation_page.dart';
import '../onboarding/setup_progress.dart';
import '../theme/theme.dart';
import '../web/mode_home.dart';
import 'brand_mark.dart';
import 'usage_upgrade_notice.dart';

/// App root: waits for settings and the native runtime to report in, then shows
/// the device activation gate (when nothing is connected yet) or the home
/// shell, and auto-starts the local engine once per launch.
class RootGate extends ConsumerStatefulWidget {
  const RootGate({super.key, this.home});

  /// Stands in for [ModeHome] (tests).
  @visibleForTesting
  final Widget? home;

  @override
  ConsumerState<RootGate> createState() => _RootGateState();
}

class _RootGateState extends ConsumerState<RootGate> with WidgetsBindingObserver {
  /// Published this engine run's diagnostics snapshot (the agent reads it on demand).
  bool _publishedDiagnostics = false;
  bool _launchReady = false;
  bool _autoStartDone = false;

  /// Silent first-launch defaults were started once this launch.
  bool _defaultsStarted = false;

  /// Storage permission was checked on this launch, and whether it was granted.
  bool _storageChecked = false;
  bool _storageGranted = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from the system storage / all-files page: re-check and restart the
    // engine so the shared sessions mount without another launch.
    if (state == AppLifecycleState.resumed && _storageChecked) unawaited(_ensureStorageAccess(ask: false));
  }

  /// The unpack, through the one entry (a second request is the first one).
  void _startUnpack() {
    // Time left is estimated from the first progress report on.
    ref.read(installEtaProvider);
    unawaited(ref.read(runtimeInstallProvider.notifier).install());
  }

  /// Writes the diagnostics snapshot once per engine run, after the frame that saw it.
  /// Widget tests have no rootfs and must not leave diagnostics timeouts behind.
  void _publishDiagnostics() {
    if (_publishedDiagnostics || Platform.environment.containsKey('FLUTTER_TEST')) return;
    _publishedDiagnostics = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(ref.read(diagnosticsPublisherProvider).publish());
    });
  }

  void _maybeAutoStart() {
    if (_autoStartDone) return;
    _autoStartDone = true;
    final settings = ref.read(settingsProvider);
    if (!settings.autoStartLocal) return;
    final status = ref.read(localRuntimeProvider).status;
    // After repeated crashes with automatic safe mode off, the failure card
    // waits for the user instead of starting again.
    if (EngineControl.startsAtLaunch(status)) {
      unawaited(ref.read(localRuntimeProvider.notifier).start());
    }
  }

  /// The Pad's silent defaults: shared phone storage on (sessions and
  /// attachments live on /sdcard/DeepOne so an uninstall keeps them).
  Future<void> ensurePadDefaults() async {
    try {
      if (!ref.read(settingsProvider).phoneStorage) {
        await ref.read(settingsProvider.notifier).setPhoneStorage(true);
      }
    } catch (_) {
      // No preferences backend (tests): nothing to write.
    }
    await _ensureStorageAccess(ask: true);
  }

  /// Asks the system for shared-storage access when the Pad has not granted it
  /// yet: without this the engine cannot mount /sdcard/DeepOne/sessions and old
  /// conversations look lost. A grant after the engine started restarts it so
  /// the mounts apply immediately.
  Future<void> _ensureStorageAccess({required bool ask}) async {
    if (!Platform.isAndroid || Platform.environment.containsKey('FLUTTER_TEST')) return;
    try {
      final bridge = ref.read(runtimeBridgeProvider);
      var access = await bridge.storageStatus();
      if (!access.granted && ask && !_storageChecked) {
        _storageChecked = true;
        access = await bridge.requestStorage();
        if (!access.granted && access.permission && !access.legacy) {
          // The device ignores legacy storage: 「所有文件访问」 is the way.
          await bridge.openAllFilesAccess();
          return;
        }
      }
      if (!access.granted) return;
      final wasGranted = _storageGranted;
      _storageGranted = true;
      _storageChecked = true;
      if (!wasGranted && ref.read(localRuntimeProvider).status.phase == RuntimePhase.running) {
        await EngineControl.restart(ProviderScope.containerOf(context, listen: false));
      }
    } catch (_) {
      // Missing native side or a disappearing activity: nothing to grant.
    }
  }

  /// No-page first run: silently turn on background protection, create the
  /// notification channels, seed a factory-provisioned key when present, and
  /// unpack a missing or outdated runtime behind the home screen.
  void _startSilentDefaults() {
    if (_defaultsStarted) return;
    _defaultsStarted = true;
    unawaited(ensurePadDefaults());
    unawaited(() async {
      try {
        await ref.read(runtimeBridgeProvider).setBackgroundProtection(audioEnabled: true, locationEnabled: true);
      } catch (_) {
        // No native side (tests/desktop): nothing to switch on.
      }
    }());
    // Reading the status creates the channels without asking for anything.
    unawaited(ref.read(notifyChannelProvider).status().then<void>((_) {}, onError: (_) {}));
    unawaited(_seedPreinstalledKey());
    final status = ref.read(localRuntimeProvider).status;
    final installedCurrent = status.installedVersion != null && status.installedVersion == status.bundledVersion;
    if (!installedCurrent && status.phase != RuntimePhase.installing) _startUnpack();
  }

  /// The device's factory-bound key, when one was provisioned. A key already
  /// saved (typed or from an earlier image) wins.
  Future<void> _seedPreinstalledKey() async {
    if (ref.read(settingsProvider).hasApiKey) return;
    final key = await readPreinstalledApiKey();
    if (key == null || !mounted) return;
    await ref.read(settingsProvider.notifier).setApiKey(key);
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(automaticDiagnosticsProvider);
    final settings = ref.watch(settingsProvider);
    final runtime = ref.watch(localRuntimeProvider.select((s) => (status: s.status, loaded: s.loaded)));
    // The last host comes back while the splash shows, so a phone without
    // the runtime doesn't open on 本机 for a frame before its remote host.
    ref.read(activeHostProvider);

    // "重置运行环境" removes the runtime while staying home: unpack again
    // silently behind the home screen.
    ref.listen(localRuntimeProvider.select((s) => s.status.phase), (prev, next) {
      if (_defaultsStarted && next == RuntimePhase.notInstalled && prev != RuntimePhase.notInstalled) {
        _startUnpack();
      }
    });
    // The rootfs came or went: files read straight from it look again.
    ref.listen(localRuntimeProvider.select((s) => s.status.installedVersion), (prev, next) {
      if (prev != next) ref.invalidate(guestFsProvider);
    });
    // The engine is up: write this run's diagnostics where its agent can read them.
    // A restart publishes the next snapshot.
    ref.listen(localRuntimeProvider.select((s) => s.status.phase), (_, next) {
      if (next == RuntimePhase.running) {
        _publishDiagnostics();
        // The engine forgets the Linux switch and proxy on every start.
        if (ref.read(operatingSystemProvider) == 'ohos') unawaited(ref.read(ohosLinuxProvider.notifier).restore());
      } else {
        _publishedDiagnostics = false;
      }
    });
    if (runtime.status.phase == RuntimePhase.running) _publishDiagnostics();

    final Widget child;
    if (!settings.loaded || !runtime.loaded) {
      StartupTrace.mark('waiting: settings ${settings.loaded}, engine ${runtime.loaded}');
      child = const _Splash();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _startSilentDefaults();
      });
      if (!settings.hasApiKey) {
        // Device verification is the only startup gate.
        child = DeviceActivationPage(onDone: () {});
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _maybeAutoStart();
        });
        // The native shell or the web page, by 界面 (ui_mode_state.dart); an
        // install from before usage statistics is told about them there, once.
        child = UsageUpgradeNotice(child: widget.home ?? const ModeHome());
      }
    }
    if (child is! _Splash && !_launchReady) {
      // 启动画面: the first page is up. The launch screen goes once its motion has played its round.
      _launchReady = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        StartupTrace.mark('first page');
        final launch = LaunchController.active.value;
        if (launch == null) return StartupTrace.finished();
        launch.ready();
      });
    }
    return AnimatedSwitcher(
      duration: AppMotion.of(context, AppMotion.page),
      switchInCurve: AppMotion.enter,
      switchOutCurve: AppMotion.exit,
      child: KeyedSubtree(
        key: ValueKey(child is _Splash ? 'splash' : (settings.hasApiKey ? 'home' : 'activation')),
        child: child,
      ),
    );
  }
}

/// Shown for the few hundred ms before settings and runtime status arrive. Same
/// colour as the Android launch window; the mark fades in only if loading is slow.
class _Splash extends StatefulWidget {
  const _Splash();

  @override
  State<_Splash> createState() => _SplashState();
}

/// HarmonyOS finishes a reset as the app opens, before the first status: a
/// reinstall can take a while under the mark.
class _ResetFinishing extends ConsumerWidget {
  const _ResetFinishing();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(operatingSystemProvider) != 'ohos' ||
        ref.watch(localRuntimeProvider.select((s) => s.progress)) == null) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Text(context.l10n.harmonyResetFinishing, style: Theme.of(context).textTheme.bodySmall),
    );
  }
}

class _SplashState extends State<_Splash> {
  bool _visible = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(milliseconds: 400), () {
      if (mounted) setState(() => _visible = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: dshSystemOverlay(Theme.of(context).brightness),
      child: AppBackdrop(
        child: Center(
          child: AnimatedOpacity(
            opacity: _visible ? 1 : 0,
            duration: AppMotion.of(context, AppMotion.slow),
            child: const Column(
              mainAxisSize: MainAxisSize.min,
              children: [BrandMark(size: 64, tile: true), _ResetFinishing()],
            ),
          ),
        ),
      ),
    );
  }
}
