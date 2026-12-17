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
import '../common/app_dialog.dart';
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

  /// Shared-storage permission was checked on this launch, and whether it is
  /// granted. It is granted by the install script / system image, never by a
  /// runtime prompt.
  bool _storageChecked = false;
  bool _storageGranted = true;
  bool _storageChecking = false;
  bool _storagePrompting = false;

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
    // Back in the foreground (e.g. support granted it over adb): re-check and
    // start the engine once the shared storage is available.
    if (state == AppLifecycleState.resumed && _storageChecked) unawaited(_checkStorageAccess());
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
    if (_autoStartDone || !_storageChecked || !_storageGranted) return;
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
    await _checkStorageAccess();
  }

  /// Shared-storage access: provisioning (install script / system image) is
  /// the primary grant. If it is still missing, ask the system once at startup
  /// automatically, with no app-side prompt; only when that fails does the
  /// startup show an explicit error with a retry.
  Future<void> _checkStorageAccess({bool manual = false}) async {
    if (_storageChecking) return;
    _storageChecking = true;
    var granted = true;
    try {
      if (Platform.isAndroid && !Platform.environment.containsKey('FLUTTER_TEST')) {
        final bridge = ref.read(runtimeBridgeProvider);
        var access = await bridge.storageStatus();
        if (!access.granted) {
          try {
            access = await bridge.requestStorage();
          } catch (_) {
            access = await bridge.storageStatus();
          }
          if (!access.granted && (manual || (access.permission && !access.legacy))) {
            // Legacy storage unavailable or the dialog was already refused:
            // send to the all-files page; returning re-checks on resume.
            try {
              await bridge.openAllFilesAccess();
            } catch (_) {}
            access = await bridge.storageStatus();
          }
        }
        granted = access.granted;
      }
    } catch (_) {
      granted = false;
    } finally {
      _storageChecking = false;
    }
    if (!mounted) return;
    final changed = !_storageChecked || granted != _storageGranted;
    _storageChecked = true;
    _storageGranted = granted;
    if (changed) setState(() {});
    if (granted) {
      _maybeAutoStart();
    } else {
      unawaited(_promptStoragePermission());
    }
  }

  /// The automatic request did not get access (often a refused system dialog):
  /// ask again in an app dialog and keep asking until the grant lands. Nothing
  /// here is an "error": it is only the next permission request.
  Future<void> _promptStoragePermission() async {
    if (_storagePrompting || _storageGranted || !mounted) return;
    _storagePrompting = true;
    try {
      final retry = await showAppDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialog) => PopScope(
          canPop: false,
          child: AlertDialog(
            title: Text(context.l10n.storagePermissionPromptTitle),
            content: Text(context.l10n.storagePermissionPromptBody),
            actions: [
              FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: Text(context.l10n.storagePermissionPromptAllow),
              ),
            ],
          ),
        ),
      );
      if (retry != true || !mounted) return;
      await _checkStorageAccess(manual: true);
    } finally {
      _storagePrompting = false;
    }
    if (!_storageGranted && mounted) unawaited(_promptStoragePermission());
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
      if (_storageChecked && !_storageGranted) {
        child = const _Splash();
      } else if (!settings.hasApiKey) {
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
