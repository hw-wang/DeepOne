import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../state/settings_state.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'onboarding_scaffold.dart';

/// Phone registration service, reached only through the public HTTPS gateway.
///
/// The service itself listens on 127.0.0.1:3001; a TLS gateway (Cloudflare
/// Tunnel or a reverse proxy) is the only public entry. Override at build time:
///   --dart-define=DEEPONE_AUTH_BASE_URL=https://auth.example.com
const _authBaseUrl = String.fromEnvironment(
  'DEEPONE_AUTH_BASE_URL',
  defaultValue: 'https://auth.dshtui.com',
);

/// How long before the code can be requested again.
const _resendSeconds = 60;

final _phonePattern = RegExp(r'^\d{11}$');
final _codePattern = RegExp(r'^\d{6}$');

/// First-run phone sign-up: number, code, then straight into the app.
///
/// The code is fixed (123456) while the service is in its test stage; the
/// backend creates a token on the relay for the number and returns it, and
/// it is stored as the account's API key.
class ConnectPage extends ConsumerStatefulWidget {
  const ConnectPage({super.key, required this.onDone});

  /// Called once the token is saved.
  final VoidCallback onDone;

  @override
  ConsumerState<ConnectPage> createState() => _ConnectPageState();
}

class _ConnectPageState extends ConsumerState<ConnectPage> {
  final _phone = TextEditingController();
  final _code = TextEditingController();
  final _codeFocus = FocusNode();

  bool _registering = false;
  int _countdown = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _phone.addListener(_onChanged);
    _code.addListener(_onChanged);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _phone.dispose();
    _code.dispose();
    _codeFocus.dispose();
    super.dispose();
  }

  void _onChanged() => setState(() {});

  String get _phoneText => _phone.text.trim();
  String get _codeText => _code.text.trim();
  bool get _phoneOk => _phonePattern.hasMatch(_phoneText);
  bool get _codeOk => _codePattern.hasMatch(_codeText);
  bool get _canSend => _phoneOk && _countdown == 0;

  /// No SMS is sent in the test stage: the code is always 123456.
  /// The countdown still runs so the page behaves like the real flow.
  void _sendCode() {
    if (!_canSend) return;
    _startCountdown();
    _codeFocus.requestFocus();
    _snack('验证码已发送（测试阶段固定为 123456）');
  }

  void _startCountdown() {
    _timer?.cancel();
    setState(() => _countdown = _resendSeconds);
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || _countdown <= 1) {
        timer.cancel();
        if (mounted) setState(() => _countdown = 0);
        return;
      }
      setState(() => _countdown--);
    });
  }

  Future<void> _register() async {
    if (!_phoneOk || !_codeOk || _registering) return;
    setState(() => _registering = true);
    final String token;
    try {
      final resp = await http
          .post(
            Uri.parse('$_authBaseUrl/api/register'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({'phone': _phoneText, 'code': _codeText}),
          )
          .timeout(const Duration(seconds: 30));
      final body = _decode(resp);
      final value = body?['token'];
      if (body?['success'] != true || value is! String || value.isEmpty) {
        _snack(_message(body) ?? '注册失败，请稍后重试');
        return;
      }
      token = value;
    } on Exception {
      _snack('网络连接失败，请检查网络后重试');
      return;
    } finally {
      if (mounted) setState(() => _registering = false);
    }

    try {
      await ref.read(settingsProvider.notifier).setApiKey(token);
    } catch (_) {
      _snack('保存登录状态失败，请重试');
      return;
    }
    if (!mounted) return;
    FocusScope.of(context).unfocus();
    widget.onDone();
  }

  /// Parses a JSON object response; null when the body is not one.
  Map<String, dynamic>? _decode(http.Response resp) {
    try {
      final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
      return decoded is Map<String, dynamic> ? decoded : null;
    } on FormatException {
      return null;
    }
  }

  String? _message(Map<String, dynamic>? body) {
    final message = body?['message'];
    return message is String && message.isNotEmpty ? message : null;
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final canSubmit = _phoneOk && _codeOk && !_registering;
    final sendLabel = _countdown > 0 ? '$_countdown 秒后重发' : '发送验证码';

    return OnboardingScaffold(
      children: [
        const Spacer(),
        const OnboardingHeader(
          icon: AppIcons.account,
          title: '手机号登录',
          message: '输入手机号和验证码，完成注册后即可开始使用',
        ),
        const SizedBox(height: 28),
        TextField(
          controller: _phone,
          keyboardType: TextInputType.phone,
          textInputAction: TextInputAction.next,
          autofillHints: const [AutofillHints.telephoneNumber],
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(11),
          ],
          decoration: const InputDecoration(hintText: '手机号'),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 56,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: TextField(
                  controller: _code,
                  focusNode: _codeFocus,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.done,
                  autofillHints: const [AutofillHints.oneTimeCode],
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(6),
                  ],
                  decoration: const InputDecoration(hintText: '验证码'),
                  onSubmitted: (_) => _register(),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 124,
                child: OutlinedButton(
                  onPressed: _canSend ? _sendCode : null,
                  child: Text(sendLabel, textAlign: TextAlign.center),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(AppIcons.info, size: 15, color: colors.textTertiary),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '测试阶段验证码固定为 123456',
                style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
              ),
            ),
          ],
        ),
        const Spacer(flex: 2),
        const SizedBox(height: 24),
        FilledButton(
          onPressed: canSubmit ? _register : null,
          child: _registering
              ? SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2.2, color: scheme.onPrimary),
                )
              : const Text('验证并开始使用'),
        ),
      ],
    );
  }
}
