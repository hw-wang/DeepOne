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

/// `web` edits: point the built-in web_search at the free-search provider and
/// keep fetch on the built-in HTTP provider.
List<SettingsOp> webSearchFallbackOps(Map<String, Object?> value) => [
  if (value['searchProvider'] != 'ddg') SettingsOp.set(const ['searchProvider'], 'ddg'),
  if (value['fetchProvider'] != 'http') SettingsOp.set(const ['fetchProvider'], 'http'),
];

/// `web-search-free` edits: enable exactly [searchFallbackEngines], make them
/// the auto chain in that order, and point DeepSeek Tools at the New API.
///
/// `chainEnabled` is required: `fallbackOrder` only orders engines, it does not
/// put them on the chain. `fetchProviderTakeover: false` keeps the plugin from
/// rewriting `web.fetchProvider` to its own fetch provider on every boot, which
/// would undo the `http` choice above and churn the web service.
List<SettingsOp> freeSearchFallbackOps(Map<String, Object?> value, {String? toolsUrl}) {
  final url = toolsUrl ?? searchToolsUrl;
  return [
    if (value['provider'] != 'auto') SettingsOp.set(const ['provider'], 'auto'),
    if (!_sameList(value['allowedEngines'], searchFallbackEngines))
      SettingsOp.set(const ['allowedEngines'], searchFallbackEngines),
    if (!_sameList(value['chainEnabled'], searchFallbackEngines))
      SettingsOp.set(const ['chainEnabled'], searchFallbackEngines),
    if (!_sameList(value['fallbackOrder'], searchFallbackEngines))
      SettingsOp.set(const ['fallbackOrder'], searchFallbackEngines),
    if (value['fetchProviderTakeover'] != false)
      SettingsOp.set(const ['fetchProviderTakeover'], false),
    if (value['deepseekToolsBaseUrl'] != url) SettingsOp.set(const ['deepseekToolsBaseUrl'], url),
  ];
}

bool _sameList(Object? value, List<String> want) {
  if (value is! List || value.length != want.length) return false;
  for (var i = 0; i < want.length; i++) {
    if (value[i] != want[i]) return false;
  }
  return true;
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

  try {
    final web = await client.settingsSection('web');
    if (web == null || !web.writable) return;
    final webOps = webSearchFallbackOps(web.value);
    if (webOps.isEmpty) return;
    await client.mutateSettings('web', webOps, expectedRevision: web.revision);
  } catch (_) {
    // An overlay owns the field; the plugin will reclaim it at runtime only
    // when the host's own defaults allow that, which is out of our hands.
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
