import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/device_auth.dart';
import '../../state/settings_state.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'api_key_page.dart';
import 'onboarding_scaffold.dart';

/// The "connect" step: verify this device and sign in with it.
///
/// No phone number and no code — the hardware serial goes to the server
/// together with a TEE key attestation (see [activateDevice]); the token that
/// comes back is saved as the app's model key. On failure the person can retry
/// or fall back to a hand-entered API key.
class DeviceActivationPage extends ConsumerStatefulWidget {
  const DeviceActivationPage({super.key, required this.onDone});

  /// Called once a token is saved (or the manual page finishes).
  final VoidCallback onDone;

  @override
  ConsumerState<DeviceActivationPage> createState() => _DeviceActivationPageState();
}

class _DeviceActivationPageState extends ConsumerState<DeviceActivationPage> {
  bool _running = true;
  bool _manual = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_activate());
  }

  Future<void> _activate() async {
    if (!mounted) return;
    setState(() {
      _running = true;
      _error = null;
    });
    try {
      final activation = await activateDevice();
      await ref.read(settingsProvider.notifier).setApiKey(activation.token);
      if (!mounted) return;
      setState(() => _running = false);
      widget.onDone();
    } on DeviceAuthException catch (error) {
      if (!mounted) return;
      setState(() {
        _running = false;
        _error = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _running = false;
        _error = '设备验证失败，请稍后重试';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_manual) return ApiKeyPage(onDone: widget.onDone);

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final error = _error;

    return OnboardingScaffold(
      children: [
        const Spacer(),
        OnboardingHeader(
          icon: error == null ? AppIcons.verified : AppIcons.securityWarning,
          title: error == null ? '正在验证设备' : '设备验证未通过',
          message: error == null ? '正在用这台设备的安全标识完成登录，请稍候' : '这台设备暂时无法完成安全验证。你可以重试，或改用手动输入 API Key。',
        ),
        const SizedBox(height: 28),
        if (error == null) ...[
          const Center(child: SizedBox.square(dimension: 28, child: CircularProgressIndicator(strokeWidth: 2.4))),
          const SizedBox(height: 16),
          Center(
            child: Text('首次启动只需验证一次', style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
          ),
        ] else ...[
          DecoratedBox(
            decoration: ShapeDecoration(color: scheme.errorContainer, shape: Squircle.border(AppShape.md)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(AppIcons.securityWarning, size: 18, color: scheme.onErrorContainer),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(error, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onErrorContainer)),
                  ),
                ],
              ),
            ),
          ),
        ],
        const Spacer(flex: 2),
        const SizedBox(height: 24),
        if (!_running) FilledButton(onPressed: _activate, child: const Text('重试')),
        if (!_running) ...[
          const SizedBox(height: 4),
          TextButton(onPressed: () => setState(() => _manual = true), child: const Text('使用 API Key 手动登录')),
        ],
      ],
    );
  }
}
