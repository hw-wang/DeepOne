import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/connection_state.dart';
import '../../state/models_state.dart' show findModel;
import '../../state/phone_operator_settings.dart';
import '../../state/settings_state.dart';
import 'phone_operator_config.dart';
import 'phone_operator_model.dart';

/// Native session IDs belong to the local engine, independently of which host
/// or chat is currently visible. Never activate a session to inspect its model.
Future<PhoneOperatorModel?> loadPhoneOperatorModel(Ref ref, String sessionId) async {
  final connection = ref.read(localConnectionProvider).value;
  if (connection == null) return null;
  final client = connection.client;
  final preferred = await ref.read(phoneOperatorModelPreferenceProvider.future);
  if (!ref.mounted || preferred == null) return null;
  final officialKey = ref.read(settingsProvider).apiKey;
  final (projections, catalog) = await (client.projections(sessionId), client.listModels()).wait;
  if (projections == null) return null;
  final model = findModel(catalog, preferred);
  if (model == null || model.provider != 'deepseek-official') return null;
  if (officialKey.trim().isEmpty) return null;
  final section = await client.settingsSection('llm-deepseek');
  return officialPhoneOperatorModel(model, officialKey, verified: await _officialEndpoint(client, section?.value));
}

Future<bool> _officialEndpoint(DshClient client, Map<String, Object?>? settings) async {
  if (settings == null) return false;
  final status = settings['baseURL'] == null ? await client.describeCredentials(['DEEPSEEK_BASE_URL']) : null;
  return phoneOperatorUsesOfficialEndpoint(
    settings,
    baseEnvironmentAbsent: status?['DEEPSEEK_BASE_URL']?.configured == false,
  );
}

/// Lists DeepSeek official models the phone can call directly using this
/// device's configuration.
Future<List<ModelInfo>> listPhoneOperatorModels(Ref ref) async {
  final connection = ref.watch(localConnectionProvider.future);
  final officialKey = ref.watch(settingsProvider.select((settings) => settings.apiKey));
  final local = await connection;
  if (local == null || !local.isLocal) return const [];
  if (officialKey.trim().isEmpty) return const [];
  final client = local.client;
  final (catalog, settings) = await (client.listModels(), client.describeSettings()).wait;
  final official = settings.namespaces['llm-deepseek']?.value;
  final models = catalog.models.where((m) => m.provider == 'deepseek-official').toList();
  if (models.isEmpty) return const [];
  final verified = await _officialEndpoint(client, official);
  return verified ? models : const [];
}
