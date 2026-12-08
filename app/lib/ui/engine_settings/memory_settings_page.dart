// 「记忆」: the meow-memory bridge plugin's settings as a curated page.
//
// The plugin registers its namespace with a loose schema (`z.dict(z.any())`
// + `installSection`), so `settings/describe` gives the generated form no
// typed fields: this page states the fields it edits itself, as 联网搜索 does,
// and writes them through `settings/mutate`. The plugin's config is
// `volatile`: a write takes effect when the plugin reloads.
//
// Storage and clearing go through the plugin's own authenticated routes
// (`GET /meow-memory/library`, `POST /meow-memory/clear`), which resolve the
// workspace from a real session id — the page never sends a bare path.
//
// Reflection timing (plugin `reflectTrigger`):
//   session-close  reflect once, when the conversation is closed (default)
//   steps          reflect after `reflectTurns` consecutive tool steps
//   manual         never auto-reflect (memory_* tools and /dream only)

import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/connection_state.dart';
import '../../state/engine_settings_state.dart';
import '../common/app_dialog.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'field_row.dart';
import 'field_sheets.dart';
import 'schema_fields.dart';
import 'schema_form.dart';

/// The namespace the plugin (runtime/plugins/meow-memory) registers.
const memoryNamespace = 'meow-memory';

const memoryEnabledRef = FieldRef(memoryNamespace, ['enabled']);
const memoryTriggerRef = FieldRef(memoryNamespace, ['reflectTrigger']);
const memoryReflectTurnsRef = FieldRef(memoryNamespace, ['reflectTurns']);
const memoryProjectDirRef = FieldRef(memoryNamespace, ['projectDir']);
const memoryHomeDirRef = FieldRef(memoryNamespace, ['homeDir']);

/// The schema bounds of `reflectTurns` (index.js: `z.number().min(1).max(50)
/// .default(7)`), spelled out because the loose schema carries no node.
const memoryReflectTurnsMeta = SchemaMeta(min: 1, max: 50, step: 1, defaultValue: 7, hasDefault: true);
const _reflectTurnsDefault = 7;

/// `reflectTrigger` values the plugin accepts.
const memoryTriggerSessionClose = 'session-close';
const memoryTriggerSteps = 'steps';
const memoryTriggerManual = 'manual';
const _triggerDefault = memoryTriggerSessionClose;

String _copy(String zh, String en) => AppLocale.isEnglish ? en : zh;

String _triggerLabel(String trigger) => switch (trigger) {
  memoryTriggerSteps => _copy('连续工具步数', 'Tool-step threshold'),
  memoryTriggerManual => _copy('仅手动', 'Manual only'),
  _ => _copy('会话关闭时', 'When the session closes'),
};

String _triggerHint(String trigger) => switch (trigger) {
  memoryTriggerSteps => _copy(
    '单个任务内连续工具步数达到阈值后，在回合结束时反思。',
    'Reflect at the end of a turn once one task reaches the threshold.',
  ),
  memoryTriggerManual => _copy(
    '不自动反思；只由 memory_* 工具和 /dream 手动维护。',
    'No automatic reflection; only memory_* tools and /dream maintain the library.',
  ),
  _ => _copy(
    '会话关闭后，在后台补做一次反思。用户看不到这一轮，不占对话里的 token。',
    'After the session closes, reflect once in the background. The turn stays out of the conversation.',
  ),
};

String _formatBytes(int? bytes) {
  if (bytes == null) return '—';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

/// The plugin's `GET /meow-memory/library` answer.
@immutable
class MemoryLibrary {
  const MemoryLibrary({
    required this.workspace,
    required this.projectDir,
    required this.dbPath,
    required this.homeDir,
    required this.exists,
    required this.total,
    required this.byLevel,
  });

  factory MemoryLibrary.fromJson(Object? json) {
    final map = json is Map ? json : const {};
    final byLevel = <String, int>{};
    final raw = map['byLevel'];
    if (raw is Map) {
      for (final entry in raw.entries) {
        final value = entry.value;
        if (value is num) byLevel['${entry.key}'] = value.toInt();
      }
    }
    return MemoryLibrary(
      workspace: map['workspace'] is String ? map['workspace'] as String : '',
      projectDir: map['projectDir'] is String ? map['projectDir'] as String : '.dsh-meow',
      dbPath: map['dbPath'] is String ? map['dbPath'] as String : '',
      homeDir: map['homeDir'] is String ? map['homeDir'] as String : '',
      exists: map['exists'] == true,
      total: map['total'] is num ? (map['total'] as num).toInt() : 0,
      byLevel: byLevel,
    );
  }

  final String workspace;
  final String projectDir;
  final String dbPath;
  final String homeDir;
  final bool exists;
  final int total;
  final Map<String, int> byLevel;
}

class MemorySettingsPage extends ConsumerStatefulWidget {
  const MemorySettingsPage({super.key});

  @override
  ConsumerState<MemorySettingsPage> createState() => _MemorySettingsPageState();
}

class _MemorySettingsPageState extends ConsumerState<MemorySettingsPage> {
  String? _sessionId;
  String? _workspace;
  DshClient? _client;
  MemoryLibrary? _library;
  List<DshWorkspaceEntry> _files = const [];
  DshFileStat? _dbStat;
  String? _loadError;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_loadLibrary());
    ref.listenManual(activeConnectionProvider.select((c) => c.value?.client), (previous, next) {
      if (!identical(previous, next)) unawaited(_loadLibrary());
    });
  }

  Future<void> _loadLibrary() async {
    final client = ref.read(activeConnectionProvider).value?.client;
    if (client == null) {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadError = _copy('未连接到主机。', 'No host connection.');
        });
      }
      return;
    }
    if (mounted) setState(() => _loading = true);
    try {
      final sessions = await client.listSessions();
      final usable = sessions.where((s) => s.sessionId.isNotEmpty && !s.isSubagent && !s.blank).toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      if (usable.isEmpty) {
        if (mounted) {
          setState(() {
            _loading = false;
            _client = client;
            _loadError = _copy('还没有会话，无法定位工作区。', 'No session yet, so the workspace is unknown.');
          });
        }
        return;
      }
      final session = usable.first;
      final response = await client.connection.get(
        '/meow-memory/library',
        query: {'session': session.sessionId},
        timeout: const Duration(seconds: 10),
        maxResponseBytes: 256 * 1024,
      );
      if (response.statusCode != 200) {
        throw StateError('HTTP ${response.statusCode}');
      }
      final library = MemoryLibrary.fromJson(jsonDecode(response.text));
      List<DshWorkspaceEntry> files = const [];
      DshFileStat? stat;
      try {
        final listing = await client.listWorkspace(session.sessionId, library.projectDir);
        files = listing.entries.where((e) => e.isFile).toList();
      } catch (_) {}
      if (library.exists) {
        try {
          stat = await client.statFile(session.sessionId, '${library.projectDir}/memory.db');
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _client = client;
        _sessionId = session.sessionId;
        _workspace = session.cwd;
        _library = library;
        _files = files;
        _dbStat = stat;
        _loadError = null;
        _loading = false;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _client = client;
        _loadError = _copy('读取记忆库失败：$error', 'Could not read the memory library: $error');
      });
    }
  }

  MemoryLibrary? get _loaded => _library;

  Future<void> _clearMemory() async {
    final client = _client;
    final sessionId = _sessionId;
    if (client == null || sessionId == null) {
      _snack(_copy('还没有可用会话，无法清空。', 'No usable session; nothing to clear.'));
      return;
    }
    final first = await showAppDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(_copy('清空记忆库？', 'Clear the memory library?')),
        content: Text(
          _copy(
            '当前工作区的全部记忆条目都将被删除，无法恢复。',
            "Every entry in this workspace's memory library will be deleted. This cannot be undone.",
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(context.l10n.commonCancel)),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: DshColors.of(context).danger),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(_copy('继续', 'Continue')),
          ),
        ],
      ),
    );
    if (first != true || !mounted) return;
    final second = await showAppDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(_copy('再次确认', 'Confirm again')),
        content: Text(_copy('删除后没有备份。确定清空全部记忆吗？', 'There is no backup after this. Clear every memory now?')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(context.l10n.commonCancel)),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: DshColors.of(context).danger,
              foregroundColor: DshColors.of(context).onDanger,
            ),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(context.l10n.commonDelete),
          ),
        ],
      ),
    );
    if (second != true || !mounted) return;
    try {
      final response = await client.connection.postBytes(
        '/meow-memory/clear',
        utf8.encode(jsonEncode({'sessionId': sessionId})),
        contentType: 'application/json',
        timeout: const Duration(seconds: 20),
        maxResponseBytes: 256 * 1024,
      );
      if (response.statusCode != 200) throw StateError('HTTP ${response.statusCode}');
      final body = jsonDecode(response.text);
      final removed = body is Map && body['total'] is num ? (body['total'] as num).toInt() : 0;
      _snack(_copy('已清空 $removed 条记忆。', 'Cleared $removed memories.'));
      await _loadLibrary();
    } on Object catch (error) {
      _snack(_copy('清空失败：$error', 'Clear failed: $error'));
    }
  }

  Future<void> _openOnHost() async {
    final client = _client;
    final library = _library;
    if (client == null || library == null || library.homeDir.isEmpty) {
      _snack(_copy('还没有可打开的路径。', 'No path to open yet.'));
      return;
    }
    try {
      // Host-side file manager (desktop hosts); mobile hosts refuse this and
      // the app falls back to showing and copying the path.
      await client.rpc.call('session/openWorkspacePath', {'path': library.workspace, 'action': 'reveal'});
    } on Object catch (error) {
      _snack(_copy('宿主无法打开目录：$error', 'The host could not open the folder: $error'));
      if (mounted) await _showFiles();
    }
  }

  Future<void> _showFiles() async {
    final library = _library;
    if (library == null) {
      _snack(_copy('记忆库信息尚未加载。', 'The memory library is not loaded yet.'));
      return;
    }
    final entries = _files;
    await showAppDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(_copy('记忆文件', 'Memory files')),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(
                library.dbPath.isEmpty ? library.projectDir : library.dbPath,
                style: Theme.of(dialog).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              if (entries.isEmpty)
                Text(_copy('目录中还没有文件（尚未写入记忆）。', 'No files yet (nothing written).'))
              else
                for (final entry in entries)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      children: [
                        Expanded(child: Text(entry.name, overflow: TextOverflow.ellipsis)),
                        Text(_formatBytes(entry.size), style: Theme.of(dialog).textTheme.labelSmall),
                      ],
                    ),
                  ),
              if (_dbStat?.bytes != null) ...[
                const SizedBox(height: 8),
                Builder(
                  builder: (context) {
                    final version = _dbStat!.version;
                    final short = version.length > 28 ? '${version.substring(0, 28)}…' : version;
                    return Text(
                      _copy(
                        'memory.db ${_formatBytes(_dbStat!.bytes)} · 版本 $short',
                        'memory.db ${_formatBytes(_dbStat!.bytes)} · version $short',
                      ),
                      style: Theme.of(context).textTheme.labelSmall,
                    );
                  },
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: library.dbPath));
              Navigator.pop(dialog);
              _snack(_copy('路径已复制。', 'Path copied.'));
            },
            child: Text(_copy('复制路径', 'Copy path')),
          ),
          TextButton(onPressed: () => Navigator.pop(dialog), child: Text(context.l10n.commonClose)),
        ],
      ),
    );
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    return EngineFormScaffold(
      title: _copy('记忆', 'Memory'),
      namespaces: const [memoryNamespace],
      builder: (context, settings) {
        final editor = ref.read(engineSettingsProvider.notifier).edit(settings);
        final triggerRaw =
            settings.valueOf(memoryTriggerRef) ?? settings.inheritedOf(memoryTriggerRef, fallback: _triggerDefault);
        final trigger = triggerRaw is String && triggerRaw.isNotEmpty ? triggerRaw : _triggerDefault;
        final library = _loaded;
        String? workspaceDbPath() {
          if (library != null && library.dbPath.isNotEmpty) return library.dbPath;
          final workspace = _workspace;
          if (workspace == null || workspace.isEmpty) return null;
          final dir = _projectDirText(settings) ?? '.dsh-meow';
          return dir.startsWith('/') ? '$dir/memory.db' : '$workspace/$dir/memory.db';
        }

        return schemaFormGroups([
          SchemaFormSection(
            title: _copy('记忆', 'Memory'),
            children: [
              _MemorySwitchRow(settings: settings, editor: editor),
              _TriggerRow(settings: settings, editor: editor, trigger: trigger),
              if (trigger == memoryTriggerSteps) _ReflectTurnsRow(settings: settings, editor: editor),
            ],
            footer: _copy(
              '这些设置属于 meow-memory 插件；保存后重载插件生效。',
              'These settings belong to the meow-memory plugin; they take effect when it reloads.',
            ),
          ),
          SchemaFormSection(
            title: _copy('存储', 'Storage'),
            children: [
              EngineFieldRow(
                icon: AppIcons.folder,
                title: _copy('工作区记忆目录', 'Workspace memory folder'),
                value: _projectDirText(settings),
                subtitle: _loading ? _copy('正在读取…', 'Loading…') : _loadError ?? workspaceDbPath(),
                subtitleColor: _loadError != null ? DshColors.of(context).danger : null,
                onTap: _loading ? null : () => unawaited(_showFiles()),
              ),
              EngineFieldRow(
                icon: AppIcons.sharedStorage,
                title: _copy('全局目录', 'Global folder'),
                value: library?.homeDir.isNotEmpty == true ? library!.homeDir : _homeDirText(settings),
                subtitle: _copy(
                  '日志、窗口索引与提示词覆盖层；每条记忆写入都会记进 dream-debug.log。',
                  'Logs, window index and prompt overrides; every memory write is logged in dream-debug.log.',
                ),
                onTap: _loading ? null : () => unawaited(_openOnHost()),
              ),
              EngineFieldRow(
                icon: AppIcons.files,
                title: _copy('查看记忆文件…', 'View memory files…'),
                subtitle: _copy(
                  '列出工作区 .dsh-meow 下的文件、大小与 memory.db 版本。',
                  'Lists the files under the workspace .dsh-meow folder with sizes and the memory.db version.',
                ),
                onTap: _loading ? null : () => unawaited(_showFiles()),
              ),
              EngineFieldRow(
                icon: AppIcons.refresh,
                title: _copy('刷新', 'Refresh'),
                chevron: false,
                onTap: _loading ? null : () => unawaited(_loadLibrary()),
              ),
            ],
          ),
          SchemaFormSection(
            title: _copy('记忆库', 'Library'),
            children: [
              EngineFieldRow(
                title: _copy('条目数', 'Entries'),
                value: _loading
                    ? '…'
                    : library == null
                    ? '—'
                    : '${library.total}',
                subtitle: library == null ? _loadError : _levelSummary(library.byLevel),
                subtitleColor: _loadError != null ? DshColors.of(context).danger : null,
              ),
              _ClearMemoryRow(
                enabled: !_loading && _client != null && _sessionId != null && (library?.total ?? 0) > 0,
                onTap: () => unawaited(_clearMemory()),
              ),
            ],
          ),
        ], settings: settings);
      },
    );
  }

  String? _projectDirText(EngineSettings settings) {
    final value =
        settings.valueOf(memoryProjectDirRef) ?? settings.inheritedOf(memoryProjectDirRef, fallback: '.dsh-meow');
    return value is String && value.isNotEmpty ? value : '.dsh-meow';
  }

  String? _homeDirText(EngineSettings settings) {
    final value = settings.valueOf(memoryHomeDirRef) ?? settings.inheritedOf(memoryHomeDirRef, fallback: '');
    final raw = value is String ? value.trim() : '';
    if (raw.isEmpty) return _copy('默认（用户主目录）', 'Default (user home)');
    if (raw == 'dsh-storage') return r'$DSH_HOME/storages/meow-memory';
    if (raw == 'plugin-root') return _copy('插件目录 /storage', 'Plugin root /storage');
    return raw;
  }

  String? _levelSummary(Map<String, int> byLevel) {
    if (byLevel.isEmpty) return null;
    const order = ['soul', 'user', 'project', 'fact', 'lesson', 'topic', 'rules'];
    final parts = [
      for (final level in order)
        if ((byLevel[level] ?? 0) > 0) '$level ${byLevel[level]}',
    ];
    return parts.isEmpty ? _copy('暂无条目', 'No entries') : parts.join(' · ');
  }
}

class _MemorySwitchRow extends ConsumerWidget {
  const _MemorySwitchRow({required this.settings, required this.editor});

  final EngineSettings settings;
  final SettingsEditor editor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = DshColors.of(context);
    const field = memoryEnabledRef;
    final value = settings.valueOf(field);
    final inherited = settings.inheritedOf(field, fallback: true);
    final on = (value ?? inherited) == true;
    final saving = settings.isSaving(field);
    final error = settings.errorOf(field);
    final layer = settings.layerOf(field);
    final enabled = settings.canWrite(memoryNamespace) && !saving;
    Future<void> set(bool next) async {
      editor.clearError(field);
      await editor.set(field, next, fallback: true);
    }

    final change = feelToggle(enabled ? (v) => unawaited(set(v)) : null);
    return MergeSemantics(
      child: EngineFieldRow(
        title: _copy('启用记忆', 'Memory on'),
        subtitle:
            error ??
            (layer == FieldLayer.locked
                ? lockedHint
                : _copy(
                    '关闭后不注入、不反思、不注册 memory_* 工具，也不再占用工具 schema 的 token；重载插件后生效。',
                    'Off: no recall, no reflection, no memory_* tools and no tool-schema tokens; takes effect after the plugin reloads.',
                  )),
        subtitleColor: error != null ? colors.danger : null,
        badge: layer == FieldLayer.user && enabled ? modifiedBadge : null,
        enabled: enabled,
        onTap: change == null ? null : () => change(!on),
        trailing: Switch.adaptive(value: on, onChanged: change),
      ),
    );
  }
}

class _TriggerRow extends ConsumerWidget {
  const _TriggerRow({required this.settings, required this.editor, required this.trigger});

  final EngineSettings settings;
  final SettingsEditor editor;
  final String trigger;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = DshColors.of(context);
    const field = memoryTriggerRef;
    final saving = settings.isSaving(field);
    final error = settings.errorOf(field);
    final layer = settings.layerOf(field);
    final enabled = settings.canWrite(memoryNamespace) && !saving;
    final title = _copy('触发时机', 'Reflection timing');

    return EngineFieldRow(
      title: title,
      subtitle: error ?? (layer == FieldLayer.locked ? lockedHint : _triggerHint(trigger)),
      subtitleColor: error != null ? colors.danger : null,
      badge: layer == FieldLayer.user && enabled ? modifiedBadge : null,
      value: _triggerLabel(trigger),
      enabled: enabled,
      onTap: enabled
          ? () => unawaited(
              showChoiceSheet(
                context,
                title: title,
                options: <(Object?, String)>[
                  (memoryTriggerSessionClose, '会话关闭时（默认）'),
                  (memoryTriggerSteps, '连续工具步数'),
                  (memoryTriggerManual, '仅手动'),
                ],
                selected: trigger,
                onSelect: (value) {
                  if (value is! String) return;
                  editor.clearError(field);
                  unawaited(editor.set(field, value, fallback: _triggerDefault));
                },
              ),
            )
          : null,
    );
  }
}

class _ReflectTurnsRow extends ConsumerWidget {
  const _ReflectTurnsRow({required this.settings, required this.editor});

  final EngineSettings settings;
  final SettingsEditor editor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final colors = DshColors.of(context);
    const field = memoryReflectTurnsRef;
    final value = settings.valueOf(field);
    final inherited = settings.inheritedOf(field, fallback: _reflectTurnsDefault);
    final shown = (value ?? inherited) is num ? (value ?? inherited) as num : null;
    final saving = settings.isSaving(field);
    final error = settings.errorOf(field);
    final layer = settings.layerOf(field);
    final enabled = settings.canWrite(memoryNamespace) && !saving;
    final suffix = _copy('步', 'steps');
    final title = _copy('步数阈值', 'Step threshold');

    return EngineFieldRow(
      title: title,
      subtitle:
          error ??
          (layer == FieldLayer.locked
              ? lockedHint
              : _copy(
                  '单个任务内连续工具步数达到该值后，在回合结束时反思（1–50，默认 7）。',
                  'After this many consecutive tool steps in one task, reflect at the end of the turn (1–50, default 7).',
                )),
      subtitleColor: error != null ? colors.danger : null,
      badge: layer == FieldLayer.user && enabled ? modifiedBadge : null,
      value: shown == null ? l10n.commonNotSet : formatFieldNumber(shown, FieldUnit.plain, FieldCopy(suffix: suffix)),
      enabled: enabled,
      onTap: enabled
          ? () => unawaited(
              showNumberSheet(
                context,
                title: title,
                meta: memoryReflectTurnsMeta,
                unit: FieldUnit.plain,
                suffix: suffix,
                current: value is num ? value : null,
                inherited: inherited is num ? inherited : null,
                modified: layer == FieldLayer.user,
                onSubmit: (v) {
                  editor.clearError(field);
                  return editor.set(field, v, fallback: _reflectTurnsDefault);
                },
                onReset: () => editor.reset(field),
              ),
            )
          : null,
    );
  }
}

class _ClearMemoryRow extends StatelessWidget {
  const _ClearMemoryRow({required this.enabled, required this.onTap});

  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    return EngineFieldRow(
      icon: AppIcons.delete,
      title: _copy('清空记忆库…', 'Clear the memory library…'),
      subtitle: _copy(
        '删除当前工作区的全部记忆条目，无法恢复（需二次确认）。',
        "Delete every entry in this workspace's memory library. This cannot be undone (two confirmations).",
      ),
      subtitleColor: colors.danger,
      enabled: enabled,
      onTap: enabled ? onTap : null,
    );
  }
}
