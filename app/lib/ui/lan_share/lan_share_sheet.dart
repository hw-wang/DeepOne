// 「扫码分享」: a QR code the other device on the same Wi-Fi scans to see and
// download one file. The sheet owns the server: it starts when the sheet
// opens and stops (with the phone's temp copy) when the sheet closes.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../l10n/l10n.dart';
import '../../state/artifacts.dart' show baseName;
import '../common/app_sheet.dart';
import '../theme/app_icons.dart';
import 'lan_share_server.dart';

/// The bytes to share (the same shape as the picture viewer's loader).
typedef LanShareBytes = Future<Uint8List> Function();

/// How long a share stays up without being closed.
const lanShareTtl = Duration(minutes: 10);

/// Shares [file] (already on disk: an artifact, a cache copy) under [name]:
/// the QR sheet, then the server stops.
Future<void> showLanShareSheet(BuildContext context, {required File file, required String name}) =>
    _open(context, name: name, prepare: () async => file);

/// Shares [load]'s bytes: written to a temp file the sheet deletes when it
/// closes (after the server has stopped).
Future<void> shareBytesOverLan(BuildContext context, {required String name, required LanShareBytes load}) async {
  Directory? temp;
  await _open(
    context,
    name: name,
    prepare: () async {
      final bytes = await load();
      temp = await Directory.systemTemp.createTemp('deepone-lan-share-');
      final file = File('${temp!.path}/${_fileName(name)}');
      await file.writeAsBytes(bytes, flush: true);
      return file;
    },
    cleanup: () async {
      try {
        await temp?.delete(recursive: true);
      } on Object {
        // Already gone, or the phone's temp cleaner took it.
      }
    },
  );
}

Future<void> _open(
  BuildContext context, {
  required String name,
  required Future<File> Function() prepare,
  Future<void> Function()? cleanup,
}) async {
  final l10n = appL10n;
  final texts = LanSharePageTexts(
    hint: l10n.lanSharePageHint(lanShareTtl.inMinutes),
    download: l10n.lanShareDownload,
    noPreview: l10n.lanShareNoPreview,
    expired: l10n.lanShareExpired,
  );
  await showAppSheet<void>(
    context,
    isScrollControlled: true,
    builder: (sheet) => LanShareSheet(name: name, texts: texts, prepare: prepare, cleanup: cleanup, ttl: lanShareTtl),
  );
}

/// The QR sheet itself.
class LanShareSheet extends StatefulWidget {
  const LanShareSheet({
    super.key,
    required this.name,
    required this.texts,
    required this.prepare,
    required this.ttl,
    this.cleanup,
  });

  final String name;
  final LanSharePageTexts texts;
  final Future<File> Function() prepare;
  final Future<void> Function()? cleanup;
  final Duration ttl;

  @override
  State<LanShareSheet> createState() => _LanShareSheetState();
}

class _LanShareSheetState extends State<LanShareSheet> {
  LanShareServer? _session;
  String? _error;
  late final Future<void> _starting = _start();
  Timer? _ticker;
  Duration _left = Duration.zero;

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
      final file = await widget.prepare();
      if (!mounted) return;
      final session = await LanShareServer.serve(file, name: widget.name, texts: widget.texts, ttl: widget.ttl);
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
    } on LanShareException catch (e) {
      if (mounted) setState(() => _error = e.code);
    } on Object {
      if (mounted) setState(() => _error = 'failed');
    }
  }

  /// The countdown; at zero the share is over and the sheet closes.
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
    await widget.cleanup?.call();
  }

  String _errorText(String code) => switch (code) {
    'no-network' => context.l10n.lanShareNoNetwork,
    _ => context.l10n.lanShareFailed,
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
            SheetHeader(l10n.lanShareTitle, maxLines: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(kSheetGutter, 4, kSheetGutter, 24),
              child: switch ((session, _error)) {
                (final LanShareServer session, _) => _live(context, theme, session),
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
          context.l10n.lanSharePreparing,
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

  Widget _live(BuildContext context, ThemeData theme, LanShareServer session) {
    final l10n = context.l10n;
    final muted = theme.colorScheme.onSurfaceVariant;
    final size = math.min(MediaQuery.sizeOf(context).width - 2 * kSheetGutter - 48, 260.0);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          widget.name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: 6),
        Text(
          l10n.lanShareHint,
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
          l10n.lanShareExpires(_clock(_left)),
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(color: muted),
        ),
        const SizedBox(height: 14),
        FilledButton.tonal(
          onPressed: () => Navigator.of(context).maybePop(),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          child: Text(l10n.lanShareStop),
        ),
      ],
    );
  }
}

/// A name safe for a file on disk and for a browser's Content-Disposition.
String _fileName(String name) {
  final base = baseName(name).replaceAll(RegExp(r'[\u0000-\u001f/\\:*?"<>|]'), '_').trim();
  return base.isEmpty ? 'file' : base;
}
