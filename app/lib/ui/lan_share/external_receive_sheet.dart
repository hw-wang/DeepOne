// 「外部传入」: the QR receive server on the left, a shortcut to the system
// hotspot settings on the right. The sheet owns the receive server (starts on
// open, stops on close) and never touches the hotspot itself.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../l10n/l10n.dart';
import '../../state/artifacts.dart' show filesChannelProvider, phoneOutputsProvider;
import '../../state/attachments.dart' show DraftAttachment, PickedAttachments, maxFileBytes;
import '../common/app_sheet.dart';
import '../theme/app_icons.dart';
import 'lan_receive_server.dart';
import 'lan_receive_sheet.dart' show lanReceivePageTexts;
import 'lan_share_sheet.dart' show lanShareTtl;

/// MethodChannel `dsh/app` → MainActivity: opens the system hotspot settings.
const _appChannel = MethodChannel('dsh/app');

Future<bool> _openHotspotSettings() async {
  try {
    return await _appChannel.invokeMethod<Object?>('openHotspotSettings') == true;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
}

/// Opens [ExternalReceiveSheet] with the same receive callbacks as
/// [showLanReceiveSheet].
Future<void> showExternalReceiveSheet(
  BuildContext context, {
  ValueChanged<PickedAttachments>? onPicked,
  LanReceiveTextListener? onText,
}) {
  return showAppSheet<void>(
    context,
    isScrollControlled: true,
    builder: (_) => ExternalReceiveSheet(
      texts: lanReceivePageTexts(appL10n),
      ttl: lanShareTtl,
      onPicked: onPicked,
      onText: onText,
    ),
  );
}

class ExternalReceiveSheet extends ConsumerStatefulWidget {
  const ExternalReceiveSheet({
    super.key,
    required this.texts,
    required this.ttl,
    this.onPicked,
    this.onText,
  });

  final LanReceivePageTexts texts;
  final Duration ttl;
  final ValueChanged<PickedAttachments>? onPicked;
  final LanReceiveTextListener? onText;

  @override
  ConsumerState<ExternalReceiveSheet> createState() => _ExternalReceiveSheetState();
}

class _ExternalReceiveSheetState extends ConsumerState<ExternalReceiveSheet> {
  LanReceiveServer? _session;
  String? _error;
  late final Future<void> _starting = _start();
  Timer? _ticker;
  final List<LanReceivedFile> _received = [];

  @override
  void initState() {
    super.initState();
    unawaited(_starting);
  }

  @override
  void dispose() {
    _ticker?.cancel();
    unawaited(_teardown());
    super.dispose();
  }

  Future<void> _start() async {
    try {
      final session = await LanReceiveServer.serve(
        texts: widget.texts,
        save: _save,
        onReceived: (file) {
          if (mounted) setState(() => _received.insert(0, file));
        },
        onText: widget.onText,
        ttl: widget.ttl,
      );
      if (!mounted) {
        await session.stop();
        return;
      }
      _ticker?.cancel();
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _tick(session));
      setState(() => _session = session);
    } on LanReceiveException catch (e) {
      if (mounted) setState(() => _error = e.code);
    } on Object {
      if (mounted) setState(() => _error = 'failed');
    }
  }

  Future<String> _save(File file, String name, String mime) async {
    final where = await ref.read(filesChannelProvider).saveToAppDownload(file.path, name: name, mime: mime);
    unawaited(ref.read(phoneOutputsProvider.notifier).refresh());
    final onPicked = widget.onPicked;
    if (onPicked != null) {
      try {
        final size = await file.length();
        if (size > maxFileBytes) {
          onPicked(PickedAttachments(const [], problem: appL10n.stateAttachmentFileLimit(name)));
        } else {
          onPicked(PickedAttachments([DraftAttachment.sniff(name, await file.readAsBytes())]));
        }
      } on Object {
        // The save succeeded; only attaching to the composer failed.
      }
    }
    return where;
  }

  void _tick(LanReceiveServer session) {
    if (!mounted) return;
    if (session.expiresAt.difference(DateTime.now()).isNegative) {
      _ticker?.cancel();
      _ticker = null;
      Navigator.of(context).maybePop();
    }
  }

  Future<void> _teardown() async {
    try {
      await _starting;
    } on Object {
      // _start reported it.
    }
    await _session?.stop();
  }

  String _errorText(String code) => switch (code) {
    'no-network' => context.l10n.lanReceiveNoNetwork,
    _ => context.l10n.lanReceiveFailed,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final session = _session;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetHeader(l10n.externalReceiveTitle, maxLines: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(kSheetGutter, 4, kSheetGutter, 24),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final left = switch ((session, _error)) {
                    (final LanReceiveServer session, _) => _qrColumn(theme, session),
                    (_, final String error) => _failed(theme, error),
                    _ => _waiting(theme),
                  };
                  final right = _hotspotColumn(theme);
                  if (constraints.maxWidth >= 560) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: left),
                        const SizedBox(width: 24),
                        Expanded(child: right),
                      ],
                    );
                  }
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [left, const SizedBox(height: 24), right],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _waiting(ThemeData theme) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 48),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox.square(dimension: 28, child: CircularProgressIndicator(strokeWidth: 2.5)),
        const SizedBox(height: 16),
        Text(
          context.l10n.lanReceivePreparing,
          style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      ],
    ),
  );

  Widget _failed(ThemeData theme, String code) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 32),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(AppIcons.error, size: 32, color: theme.colorScheme.error),
        const SizedBox(height: 12),
        Text(_errorText(code), textAlign: TextAlign.center, style: theme.textTheme.bodyMedium),
      ],
    ),
  );

  Widget _qrColumn(ThemeData theme, LanReceiveServer session) {
    final l10n = context.l10n;
    final muted = theme.colorScheme.onSurfaceVariant;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.externalReceiveQrHint,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(color: muted),
        ),
        const SizedBox(height: 14),
        LayoutBuilder(
          builder: (context, constraints) {
            final size = math.min(constraints.maxWidth - 24, 240.0);
            return Center(
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20)),
                child: QrImageView(
                  data: session.url.toString(),
                  version: QrVersions.auto,
                  size: size,
                  backgroundColor: Colors.white,
                  padding: EdgeInsets.zero,
                  eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: Colors.black),
                  dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: Colors.black),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 10),
        SelectableText(
          session.url.toString(),
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(
            color: muted,
            fontFamily: 'monospace',
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        if (_received.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(l10n.lanReceiveReceivedTitle, style: theme.textTheme.labelLarge?.copyWith(color: muted)),
          const SizedBox(height: 6),
          for (final file in _received)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Icon(AppIcons.files, size: 18, color: theme.colorScheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }

  Widget _hotspotColumn(ThemeData theme) {
    final l10n = context.l10n;
    final muted = theme.colorScheme.onSurfaceVariant;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.externalReceiveHotspotHint,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(color: muted),
        ),
        const SizedBox(height: 14),
        FilledButton.tonal(
          onPressed: () => unawaited(_openHotspotSettings()),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          child: Text(l10n.externalReceiveOpenHotspotSettings),
        ),
      ],
    );
  }
}
