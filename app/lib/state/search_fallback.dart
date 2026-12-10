import 'package:dsh_client/dsh_client.dart';

import '../config/endpoints.dart';

/// Free engines the model may use, in fallback order. `deepseek-tools` is the
/// New API's native search endpoint and must stay last: it bills per request,
/// so it only runs after every free engine failed or returned nothing.
///
/// The chain is short on purpose: the plugin's whole chain shares a 30 s
/// budget, and engines that hang would otherwise eat the budget before the
/// paid fallback is reached.
const searchFallbackEngines = <String>[
  'exa',
  'tavily',
  'keenable',
  'parallel',
  'bing',
  'anysearch',
  'deepseek-tools',
];

/// The plugin entry the free-search bundle inserts.
const freeSearchEntryId = 'web-search-free';
const freeSearchPackage = 'dsh-free-search';

/// New API's native search endpoint. Follows [apiBaseUrl], so moving the relay
/// is a one-line change in endpoints.dart.
String get searchToolsUrl => '${apiBaseUrl.replaceAll(RegExp(r'/+$'), '')}/tools/search';

/// `web` edits: point the built-in web_search at the new Search API provider
/// and fetch at the new Fetch API provider — only where the person (or the
/// host's own defaults) has not already chosen. On by default: 联网搜索 is a
/// core capability, not something to discover in settings first.
List<SettingsOp> webSearchFallbackOps(Map<String, Object?> value) => [
  if (_blank(value['searchProvider'])) SettingsOp.set(const ['searchProvider'], 'deepseek-search-api'),
  if (_blank(value['fetchProvider'])) SettingsOp.set(const ['fetchProvider'], 'deepseek-fetch-api'),
];

/// `web-search-free` edits: fill in the free engines and the New API tools URL
/// **only where the field is empty**. A choice the person or the plugin's own
/// defaults already made is never rewritten; `deepseekToolsBaseUrl` follows the
/// relay because it is an endpoint, not a preference.
///
/// `chainEnabled` is required for the chain to run: `fallbackOrder` only orders
/// engines, it does not put them on the chain. `fetchProviderTakeover: false`
/// keeps the plugin from rewriting `web.fetchProvider` on every boot.
List<SettingsOp> freeSearchFallbackOps(Map<String, Object?> value, {String? toolsUrl}) {
  final url = toolsUrl ?? searchToolsUrl;
  return [
    if (_blank(value['provider'])) SettingsOp.set(const ['provider'], 'auto'),
    if (_blank(value['allowedEngines'])) SettingsOp.set(const ['allowedEngines'], searchFallbackEngines),
    if (_blank(value['chainEnabled'])) SettingsOp.set(const ['chainEnabled'], searchFallbackEngines),
    if (_blank(value['fallbackOrder'])) SettingsOp.set(const ['fallbackOrder'], searchFallbackEngines),
    if (value['fetchProviderTakeover'] != false)
      SettingsOp.set(const ['fetchProviderTakeover'], false),
    if (value['deepseekToolsBaseUrl'] != url) SettingsOp.set(const ['deepseekToolsBaseUrl'], url),
  ];
}

/// Missing, empty string, or empty list: a field nobody has filled yet.
bool _blank(Object? value) => switch (value) {
  null => true,
  String text => text.trim().isEmpty,
  List<Object?> list => list.isEmpty,
  _ => false,
};

/// Writes the web-search provider defaults when nobody has chosen one. Runs on
/// every local connect and only fills blank fields; a stored choice stays.
Future<void> applyWebSearchDefaults(DshClient client) async {
  try {
    final web = await client.settingsSection('web');
    if (web == null || !web.writable) return;
    final webOps = webSearchFallbackOps(web.value);
    if (webOps.isEmpty) return;
    await client.mutateSettings('web', webOps, expectedRevision: web.revision);
  } catch (_) {
    // An overlay owns the field; an older bridge may not offer it either.
  }
}

/// Makes free-search the first provider and the New API the last resort,
/// without the person touching any setting.
///
/// Only switches `web.searchProvider` after the plugin entry is proven present
/// and active: pointing at `ddg` with nothing registering it would break web
/// search outright (the plugin deliberately avoids that static pin). Every
/// failure is swallowed — a missing/older bridge, a read-only profile or an
/// overlay covering a field must leave the host exactly as it was.
Future<void> applySearchFallback(DshClient client) async {
  final entry = await _freeSearchEntry(client);
  if (entry == null || entry.state != 'active' || !entry.configurable) return;

  PluginConfigEntryDetail detail;
  try {
    detail = await client.readPluginConfig(entry.entryId);
  } catch (_) {
    return;
  }
  final ops = freeSearchFallbackOps(detail.value);
  if (ops.isNotEmpty) {
    if (!detail.writable) return;
    try {
      await client.writePluginConfig(
        entry.entryId,
        revision: detail.revision,
        ops: ops,
        // The entry is reconciled by the Host; a slow answer must not hold the
        // connection open. A timeout leaves the outcome unknown, but the next
        // start re-reads and re-applies the diff.
        timeout: const Duration(seconds: 20),
      );
    } catch (_) {
      return;
    }
  }
}

Future<PluginConfigEntrySummary?> _freeSearchEntry(DshClient client) async {
  try {
    for (final entry in await client.listPluginConfig() ?? const <PluginConfigEntrySummary>[]) {
      if (entry.package == freeSearchPackage || entry.entryId == freeSearchEntryId) return entry;
    }
  } catch (_) {}
  return null;
}
