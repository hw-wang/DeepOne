import '../config/server_config.dart';
import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import '../runtime/runtime_bridge.dart';
import '../runtime/container_paths.dart';
import '../runtime/runtime_state.dart';
import 'network_watch.dart';
import 'hosts_state.dart';
import 'permission_default_repair.dart';
import 'search_fallback.dart';
import 'settings_state.dart';
import 'workspaces_state.dart';

/// A connected DSH host: the on-device engine.
class HostConnection {
  const HostConnection({
    required this.client,
    this.fixedLabel,
    required this.isLocal,
    this.kind = HostKind.local,
    this.hostId,
    this.name,
    this.workingDirectory,
  });

  final DshClient client;

  /// A fixed label (tests); null builds it from [kind] and [name].
  final String? fixedLabel;

  final String? name;

  /// Shown in the chat header: "本机".
  String get label => fixedLabel ?? hostLabel(kind, name);
  final bool isLocal;
  final HostKind kind;
  final String? hostId;

  /// Default cwd for new sessions; null lets the engine pick.
  final String? workingDirectory;
}

typedef LocalClientConnector = Future<DshClient> Function({required Uri baseUri, required String token});

/// [DshClient.connect]; tests swap it to decide when a connect finishes.
final localClientConnectorProvider = Provider<LocalClientConnector>(
  (ref) =>
      ({required baseUri, required token}) =>
          DshClient.connect(baseUri: baseUri, token: token, backgroundLists: true, startMux: false),
);

/// Network changes and app resumes; the connection re-checks on each.
final networkKicksProvider = Provider<Stream<void>>((ref) => networkKicks());

/// Connects to the local `dsh web` once the native runtime reports it running.
class LocalConnectionController extends AsyncNotifier<HostConnection?> {
  @override
  Future<HostConnection?> build() async {
    // This build's ref: `ref` always points at the newest build, so only
    // `r.mounted` tells that a token change superseded this one.
    final r = ref;
    // Riverpod's own retries give up after a while; resume and network
    // changes try a failed connect again.
    final kicks = r.read(networkKicksProvider).listen((_) {
      if (!r.mounted) return;
      final mux = state.value?.client.mux;
      if (state.hasError && !state.isLoading) {
        r.invalidateSelf();
      } else if (mux?.state == DshConnectionState.reconnecting) {
        // Back on screen (after a phone task, say) while the link waits out a
        // backoff of up to 10 s: try now, on the same client.
        mux!.reconnect();
      }
    });
    r.onDispose(() => unawaited(kicks.cancel()));
    final endpoint = r.watch(
      localRuntimeProvider.select((s) {
        final st = s.status;
        return st.phase == RuntimePhase.running ? (st.baseUrl, st.token) : (null, null);
      }),
    );
    final (baseUrl, token) = endpoint;
    if (baseUrl == null || token == null) return null;

    if (ContainerPaths.enabled) {
      final paths = await ContainerPaths.refresh();
      if (!r.mounted) return null;
      await r.read(workspacePrefsProvider.notifier).relocate(paths);
      if (!r.mounted) return null;
    }

    final client = await r.read(localClientConnectorProvider)(baseUri: Uri.parse(baseUrl), token: token);
    if (!r.mounted) {
      await client.close();
      return null;
    }
    r.onDispose(() => unawaited(client.close()));
    (Object, StackTrace)? readyFailure;
    final ready = client.mux.ready(timeout: const Duration(seconds: 20));
    unawaited(
      ready.then<void>(
        (_) {},
        onError: (Object error, StackTrace stack) {
          readyFailure = (error, stack);
          // Error/retry states retain their previous value. Retire our published
          // connection before closing it, without changing an unpublished build.
          if (r.mounted && identical(state.value?.client, client)) {
            state = const AsyncData(null);
          }
          unawaited(client.close());
        },
      ),
    );

    // Keep DSH's own credential store in sync with the key saved in the app.
    r.listen(settingsProvider.select((s) => s.apiKey), (prev, next) {
      if (next == prev) return;
      if (next.isNotEmpty) {
        unawaited(_pushKey(client, next));
      } else if (prev != null && prev.isNotEmpty) {
        unawaited(client.clearProviderKey().catchError((_) {}));
      }
    });
    final apiKey = r.read(settingsProvider).apiKey;
    if (apiKey.isNotEmpty) await _pushKey(client, apiKey);
    if (!r.mounted) return null;
    if (readyFailure case final failure?) Error.throwWithStackTrace(failure.$1, failure.$2);
    final connection = HostConnection(client: client, isLocal: true);
    // HTTP is usable now; keep build pending so ready failures retain Riverpod's retry policy.
    state = AsyncData(connection);
    await ready;
    if (!r.mounted) return null;
    await _pushModelEndpoint(client);
    await _pushMessagesSearchEndpoint(client);
    await _pushWebSearchEndpoint(client);
    // 联网搜索 starts on the new Search API: fill the provider fields only
    // where nobody has chosen one, so settings shows it enabled from the start.
    await applyWebSearchDefaults(client);
    // Free search first, New API last, without asking the person to configure
    // anything. No-op when the plugin is missing or a profile overlay owns it.
    await applySearchFallback(client);
    // An Auto default an older app saved keeps DSH's permission presets from
    // starting; it comes out once, with a restart.
    unawaited(clearAutoDefaultPreset(r.container));

    return connection;
  }

  Future<void> _pushKey(DshClient client, String key) async {
    try {
      await client.setProviderKey(key);
    } catch (_) {
      // Rejected when the launch environment already provides the key; harmless.
    }
  }

  /// Point the built-in model route at the relay this build was compiled for.
  Future<void> _pushModelEndpoint(DshClient client) async {
    try {
      await client.setSetting('llm-deepseek', const ['baseURL'], ServerConfig.apiBaseUrl);
    } catch (_) {
      // A read-only engine or a home patch owns this route; the model call
      // then keeps failing with whatever that endpoint reports.
    }
  }

  /// Point the built-in Messages search at this build's relay.
  Future<void> _pushMessagesSearchEndpoint(DshClient client) async {
    try {
      await client.mutateSettings('web-search-deepseek', [
        SettingsOp.set(const ['baseURL'], ServerConfig.apiBaseUrl),
        SettingsOp.set(const ['model'], 'deepseek-flash-search'),
      ]);
    } catch (_) {
      // A read-only engine or a home patch owns this route.
    }
  }

  /// Point the web-search API provider at this build's relay.
  Future<void> _pushWebSearchEndpoint(DshClient client) async {
    final toolsUrl = '${ServerConfig.apiBaseUrl.replaceAll(RegExp(r'/+$'), '')}/tools';
    try {
      await client.setSetting('web-deepseek-api', const ['baseURL'], toolsUrl);
    } catch (_) {
      // A read-only engine or a home patch owns this route.
    }
  }
}

final localConnectionProvider = AsyncNotifierProvider<LocalConnectionController, HostConnection?>(
  LocalConnectionController.new,
);

/// Display name of the active host: always 本机.
final hostNameProvider = Provider.autoDispose.family<String?, HostRef>(
  (ref, host) => appL10n.commonThisPhone,
);

/// Passive observations of the active connection. Exported values contain
/// enum names, booleans and numbers, never host identifiers or raw errors.
/// Reading a snapshot does not observe or rebuild any connection provider.
class ConnectionDiagnostics {
  static const _unobserved = <String, Object?>{'host': 'not_observed', 'state': 'not_observed'};
  Map<String, Object?> _value = _unobserved;
  final _changes = StreamController<void>.broadcast();

  Map<String, Object?> get snapshot => Map.unmodifiable(_value);

  /// Passive notifications from connections already observed by their normal
  /// callers. Subscribing never creates or retries a connection.
  Stream<void> get changes => _changes.stream;

  void _changed() {
    if (!_changes.isClosed) _changes.add(null);
  }

  void dispose() {
    _value = _unobserved;
    unawaited(_changes.close());
  }

  void _observe(Ref ref, HostRef host, AsyncValue<HostConnection?> connection) {
    final error = connection.error;
    final value = <String, Object?>{
      'host': host.kind.name,
      'state': switch (connection) {
        AsyncData(:final value) => value == null ? 'disconnected' : 'connected',
        AsyncError() => 'failed',
        _ => 'connecting',
      },
      'observedAtEpochMs': DateTime.now().millisecondsSinceEpoch,
      if (error != null) 'error': error.runtimeType.toString(),
    };
    _value = value;
    _changed();
    ref.onDispose(() {
      if (!identical(_value, value)) return;
      _value = _unobserved;
      _changed();
    });
  }
}

final connectionDiagnosticsProvider = Provider((ref) {
  final diagnostics = ConnectionDiagnostics();
  ref.onDispose(diagnostics.dispose);
  return diagnostics;
});

/// The host the chat UI talks to: this phone's engine.
///
/// `AsyncData(null)` while not connected, loading while connecting, the
/// [HostConnection] once ready.
final activeConnectionProvider = Provider<AsyncValue<HostConnection?>>((ref) {
  final host = ref.watch(activeHostProvider);
  final connection = ref.watch(localConnectionProvider);
  ref.read(connectionDiagnosticsProvider)._observe(ref, host, connection);
  return connection;
});
