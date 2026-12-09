// The fail-closed screen: shown instead of the app when the compliance assets
// do not match the compiled anchor.
//
// It is deliberately read-only. The person can read the full compliance text,
// export a diagnostic, and be told to reinstall — but no model answer can be
// produced until the bytes and the anchor agree again. Allowing a manual
// "continue anyway" would make the check bypassable and defeat its purpose.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../state/compliance_gate.dart';
import '../chat/render/markdown_body.dart';
import '../theme/app_theme.dart';

/// Root widget for the blocked state; a minimal app of its own so the normal
/// shell (which would offer chat) never builds.
class ComplianceBlockedApp extends StatelessWidget {
  const ComplianceBlockedApp({super.key, required this.check});

  final ComplianceCheck check;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '合规校验未通过',
      debugShowCheckedModeBanner: false,
      theme: buildLightTheme(),
      home: ComplianceBlockedPage(check: check),
    );
  }
}

class ComplianceBlockedPage extends StatelessWidget {
  const ComplianceBlockedPage({super.key, required this.check});

  final ComplianceCheck check;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('合规校验未通过')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
        children: [
          Icon(Icons.gpp_bad_outlined, size: 56, color: theme.colorScheme.error),
          const SizedBox(height: 16),
          Text('已停止回答', style: theme.textTheme.headlineSmall),
          const SizedBox(height: 12),
          Text(
            '合规文件与本次安装的校验锚不一致。为安全起见，在恢复一致前不会产生任何模型回答。'
            '你可以查看完整的合规与免责说明，或导出诊断信息用于排查。',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 20),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _row('合规版本', check.version),
                  _row('原因', check.reason.isEmpty ? '未知' : check.reason),
                  _row('文档哈希（实算）', _short(check.docSha)),
                  _row('文档哈希（期望）', _short(check.expectedDocSha)),
                  _row('规则哈希（实算）', _short(check.rulesSha)),
                  _row('规则哈希（期望）', _short(check.expectedRulesSha)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: () =>
                Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ComplianceDocumentPage())),
            icon: const Icon(Icons.description_outlined),
            label: const Text('查看合规文档'),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => _exportDiagnostic(context),
            icon: const Icon(Icons.file_download_outlined),
            label: const Text('导出诊断'),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => _showReinstall(context),
            icon: const Icon(Icons.refresh),
            label: const Text('重新安装'),
          ),
        ],
      ),
    );
  }

  Widget _row(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 120,
          child: Text(label, style: const TextStyle(fontSize: 13, color: Colors.grey)),
        ),
        Expanded(child: SelectableText(value, style: const TextStyle(fontSize: 13))),
      ],
    ),
  );

  static String _short(String hash) => hash.isEmpty ? '（空）' : hash.substring(0, hash.length < 16 ? hash.length : 16);

  Future<void> _exportDiagnostic(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final support = await getApplicationSupportDirectory();
      final stamp = DateTime.now().toUtc().toIso8601String().replaceAll(':', '-');
      final file = File('${support.path}/compliance-diagnostic-$stamp.txt');
      await file.writeAsString(
        <String>[
          'DeepOne compliance diagnostic',
          'time: ${DateTime.now().toUtc().toIso8601String()}',
          'platform: ${Platform.operatingSystem}',
          'complianceVersion: ${check.version}',
          'ok: ${check.ok}',
          'reason: ${check.reason}',
          'docSha256 (actual): ${check.docSha}',
          'docSha256 (expected): ${check.expectedDocSha}',
          'rulesSha256 (actual): ${check.rulesSha}',
          'rulesSha256 (expected): ${check.expectedRulesSha}',
          '',
        ].join('\n'),
      );
      messenger.showSnackBar(SnackBar(content: Text('诊断已导出：${file.path}')));
    } catch (error) {
      messenger.showSnackBar(SnackBar(content: Text('导出失败：$error')));
    }
  }

  void _showReinstall(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('重新安装'),
        content: const Text('请先卸载当前版本，再安装最新版本的 DeepOne。重装会恢复与安装包一致的合规文件。'),
        actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('知道了'))],
      ),
    );
  }
}

/// The full compliance text, rendered from the asset the app ships with.
class ComplianceDocumentPage extends StatelessWidget {
  const ComplianceDocumentPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('合规与免责说明')),
      body: FutureBuilder<String>(
        future: rootBundle.loadString('assets/legal/compliance.md'),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: Padding(padding: const EdgeInsets.all(24), child: Text('无法读取合规文档：${snapshot.error}')),
            );
          }
          final data = snapshot.data;
          if (data == null) return const Center(child: CircularProgressIndicator());
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
            child: MarkdownBody(text: data, selectable: true),
          );
        },
      ),
    );
  }
}
