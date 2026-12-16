// 「扫码上传」: a QR code the phone on the same Wi-Fi scans to open the upload
// page. The sheet owns the server: it starts when the sheet opens, shows the
// files that arrived, and stops when the sheet closes or the time runs out.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../l10n/l10n.dart';
import '../../state/artifacts.dart' show filesChannelProvider, phoneOutputsProvider;
import '../../state/attachments.dart' show DraftAttachment, PickedAttachments, maxFileBytes;
import '../common/app_sheet.dart';
import '../theme/app_icons.dart';
import 'lan_receive_server.dart';
import 'lan_share_sheet.dart' show lanShareTtl;

/// Opens the receive sheet: a QR code, a countdown, and the files received.
Future<void> showLanReceiveSheet(
  BuildContext context, {
  ValueChanged<PickedAttachments>? onPicked,
  LanReceiveTextListener? onText,
}) {
  final texts = lanReceivePageTexts(appL10n);
  return showAppSheet<void>(
    context,
    isScrollControlled: true,
    builder: (_) => LanReceiveSheet(texts: texts, ttl: lanShareTtl, onPicked: onPicked, onText: onText),
  );
}

/// The upload page's text in [l10n]; shared by the sheets that host [LanReceiveServer].
LanReceivePageTexts lanReceivePageTexts(L10n l10n) => LanReceivePageTexts(
  title: l10n.lanReceivePageTitle,
  hint: l10n.lanReceivePageHint,
  pick: l10n.lanReceivePick,
  photo: l10n.lanReceiveTakePhoto,
  uploading: l10n.lanReceiveUploading,
  uploaded: l10n.lanReceiveUploaded,
  failed: l10n.lanReceiveUploadFailed,
  expired: l10n.lanReceiveUploadExpired,
  largeTip: l10n.lanReceiveLargeTip,
  pasteLink: l10n.lanReceivePasteLink,
  textHint: l10n.lanReceiveTextHint,
  send: l10n.lanReceiveSend,
  sending: l10n.lanReceiveSending,
  sent: l10n.lanReceiveSent,
  sendFailed: l10n.lanReceiveSendFailed,
  pasteFailed: l10n.lanReceivePasteFailed,
  textEmpty: l10n.lanReceiveTextEmpty,
);

/// The QR sheet itself.
class LanReceiveSheet extends ConsumerStatefulWidget {
  const LanReceiveSheet({super.key, required this.texts, required this.ttl, this.onPicked, this.onText});

  final LanReceivePageTexts texts;
  final Duration ttl;

  /// Each received file, as a composer attachment; the chat adds it to its
  /// draft tray (same path as a pick from the ＋ menu).
  final ValueChanged<PickedAttachments>? onPicked;

  /// A link/text posted from the phone; the chat sends it as a user message
  /// in the open conversation. Returns whether it went in.
  final LanReceiveTextListener? onText;

  @override
  ConsumerState<LanReceiveSheet> createState() => _LanReceiveSheetState();
}

class _LanReceiveSheetState extends ConsumerState<LanReceiveSheet> {
  LanReceiveServer? _session;
  String? _error;
  late final Future<void> _starting = _start();
  Timer? _ticker;
  Duration _left = Duration.zero;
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
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
      setState(() {
        _session = session;
        _left = session.expiresAt.difference(DateTime.now());
      });
    } on LanReceiveException catch (e) {
      if (mounted) setState(() => _error = e.code);
    } on Object {
      if (mounted) setState(() => _error = 'failed');
    }
  }

  /// Saves the received temp file into the app output folder (DeepOne/Download), refreshes the
  /// phone outputs, and hands the bytes to the chat as a composer attachment.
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

  /// The countdown; at zero the session is over and the sheet closes.
  void _tick() {
    final session = _session;
    if (session == null || !mounted) return;
    final left = session.expiresAt.difference(DateTime.now());
    setState(() => _left = left.isNegative ? Duration.zero : left);
    if (left.isNegative || left == Duration.zero) {
      _ticker?.cancel();
      _ticker = null;
      if (mounted) Navigator.of(context).maybePop();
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

  String _clock(Duration left) {
    final seconds = left.inSeconds;
    return '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';
  }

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
            SheetHeader(l10n.lanReceiveTitle, maxLines: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(kSheetGutter, 4, kSheetGutter, 24),
              child: switch ((session, _error)) {
                (final LanReceiveServer session, _) => _live(context, theme, session),
                (_, final String error) => _failed(theme, error),
                _ => _waiting(theme),
              },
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
        const SizedBox(height: 20),
        TextButton(onPressed: () => Navigator.of(context).maybePop(), child: Text(context.l10n.commonClose)),
      ],
    ),
  );

  Widget _live(BuildContext context, ThemeData theme, LanReceiveServer session) {
    final l10n = context.l10n;
    final muted = theme.colorScheme.onSurfaceVariant;
    final size = math.min(MediaQuery.sizeOf(context).width - 2 * kSheetGutter - 48, 260.0);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.lanReceiveHint,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(color: muted),
        ),
        const SizedBox(height: 18),
        Center(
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
        ),
        const SizedBox(height: 14),
        SelectableText(
          session.url.toString(),
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(
            color: muted,
            fontFamily: 'monospace',
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: 16),
        Text(
          l10n.lanReceiveExpires(_clock(_left)),
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(color: muted),
        ),
        if (_received.isNotEmpty) ...[
          const SizedBox(height: 20),
          Text(
            l10n.lanReceiveReceivedTitle,
            style: theme.textTheme.labelLarge?.copyWith(color: muted),
          ),
          const SizedBox(height: 8),
          for (final file in _received)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Icon(AppIcons.files, size: 20, color: theme.colorScheme.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          file.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium,
                        ),
                        Text(
                          file.where,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(color: muted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
        const SizedBox(height: 14),
        FilledButton.tonal(
          onPressed: () => Navigator.of(context).maybePop(),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          child: Text(l10n.lanReceiveStop),
        ),
      ],
    );
  }
}
