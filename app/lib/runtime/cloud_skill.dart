// The product skill that ships from the gateway, not from the APK.
//
// The persona is preinstalled in the app-managed AGENTS.md. Everything that
// should be able to change without a store update lives here instead, as a
// normal Skill file under the on-device engine's DSH home:
//
//     $DSH_HOME/skills/deepone-core/SKILL.md
//
// DSH discovers that file as an ordinary local skill, and the engine's
// session-start bridge plugin (runtime/bridge/deepone-core/session-start.mjs)
// reads the same file before a conversation's first step. The app only has to
// keep the file current: one fetch after launch, one when the app comes back
// to the foreground and the cache is over 12 hours old.
//
// Everything here is best-effort. Offline, TLS failure, an invalid body, a
// missing rootfs or a failed write leave the cache as it was; the app and the
// engine work with the local persona alone.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/endpoints.dart';
import '../config/server_config.dart';
import '../diagnostics/app_error_log.dart';
import '../share_code/guest_fs.dart';

/// Skill folder name; also the `name:` its frontmatter must carry.
const cloudSkillName = 'deepone-core';

/// How large the whole Skill file may be, frontmatter included.
const cloudSkillMaxBytes = 16 * 1024;

/// Where the engine's DSH home keeps it, as the engine sees the path:
/// `/root/.dsh/skills/deepone-core/SKILL.md`.
const cloudSkillGuestPath = '${GuestFs.skillsRoot}/$cloudSkillName/SKILL.md';

/// Fetch metadata, kept outside the skill folder so DSH never sees it.
const _metaGuestPath = '${GuestFs.dshHome}/dsh-app/$cloudSkillName.json';

/// Cache freshness for the resume trigger.
const cloudSkillMaxAge = Duration(hours: 12);

/// The public product-instruction endpoint: `apiBaseUrl`'s origin plus the
/// fixed path, i.e. `https://14.103.26.104/skills/deepone-core` by default.
/// No credentials in the URI: the Basic Auth pair from the deployment's
/// `skill_auth.json` is turned into an `Authorization` header by [_httpFetch].
Uri cloudSkillUri() => Uri.parse(apiBaseUrl).resolve('/skills/$cloudSkillName');

/// Why the last refresh did not update the cache; null after a success.
///
/// The split matters: [offline] and [server] are worth retrying, [tls],
/// [unauthorized] and [invalidBody] are configuration errors.
enum CloudSkillFailure { offline, tls, unauthorized, notFound, server, http, invalidBody, write, unknown }

/// A refresh failure carrying its class, for the error log.
final class CloudSkillException implements Exception {
  const CloudSkillException(this.failure, [this.cause]);
  final CloudSkillFailure failure;
  final Object? cause;

  @override
  String toString() => 'cloud skill refresh failed: ${failure.name}${cause == null ? '' : ' ($cause)'}';
}

/// All network phases are bounded by this; the call is not retried.
const _fetchTimeout = Duration(seconds: 5);

/// One gateway answer. [body] is only read for a 200.
final class CloudSkillResponse {
  const CloudSkillResponse({required this.status, this.etag, this.body = const []});

  final int status;
  final String? etag;
  final List<int> body;
}

/// The store's network seam; tests replace it with a canned answer.
typedef CloudSkillFetch = Future<CloudSkillResponse> Function(Uri uri, {String? etag});

/// Fetches, validates and caches the cloud Skill file.
class CloudSkillStore {
  CloudSkillStore({
    required this.resolveFs,
    CloudSkillFetch? fetch,
    DateTime Function()? clock,
  })  : fetch = fetch ?? _httpFetch,
        clock = clock ?? DateTime.now;

  /// The rootfs, or null before the runtime is installed.
  final Future<GuestFs?> Function() resolveFs;

  final CloudSkillFetch fetch;
  final DateTime Function() clock;

  /// Why the last refresh failed, or null after a success. The caller can show
  /// "offline, will retry" apart from "TLS/401, fix the deployment".
  CloudSkillFailure? lastFailure;

  Future<void>? _running;

  /// Fetches and caches the Skill; a call made while one is running joins it.
  /// Never throws.
  Future<void> refresh() {
    final running = _running;
    if (running != null) return running;
    late final Future<void> run;
    run = _run().whenComplete(() {
      if (identical(_running, run)) _running = null;
    });
    _running = run;
    return run;
  }

  /// When the cache was last written, for the resume trigger. Null when there
  /// is none or the runtime is not installed.
  Future<DateTime?> lastSuccessAt() async {
    try {
      final fs = await resolveFs();
      return fs == null ? null : _readMeta(fs)?.fetchedAt;
    } catch (_) {
      return null;
    }
  }

  Future<void> _run() async {
    try {
      final fs = await resolveFs();
      if (fs == null) return;
      final meta = _readMeta(fs);
      final response = await fetch(cloudSkillUri(), etag: meta?.etag);
      if (response.status == HttpStatus.notModified) {
        _writeMeta(fs, etag: meta?.etag, sha: meta?.sha, fetchedAt: clock());
        _failed(null);
        return;
      }
      if (response.status != HttpStatus.ok) {
        _failed(switch (response.status) {
          401 || 403 => CloudSkillFailure.unauthorized,
          404 => CloudSkillFailure.notFound,
          >= 500 => CloudSkillFailure.server,
          _ => CloudSkillFailure.http,
        }, 'HTTP ${response.status}');
        return;
      }
      if (_validatedBody(response.body) == null) {
        _failed(CloudSkillFailure.invalidBody, 'body is not a Skill file');
        return;
      }
      _writeSkill(fs, response.body);
      _writeMeta(
        fs,
        etag: response.etag,
        sha: sha256.convert(response.body).toString(),
        fetchedAt: clock(),
      );
      _failed(null);
    } on HandshakeException catch (error) {
      _failed(CloudSkillFailure.tls, error);
    } on TlsException catch (error) {
      _failed(CloudSkillFailure.tls, error);
    } on SocketException catch (error) {
      _failed(CloudSkillFailure.offline, error);
    } on FileSystemException catch (error) {
      _failed(CloudSkillFailure.write, error);
    } catch (error) {
      _failed(CloudSkillFailure.unknown, error);
    }
  }

  /// Keeps [failure] for the caller and puts configuration errors into the
  /// diagnostics log. Offline and HTTP 5xx are transient and stay quiet.
  void _failed(CloudSkillFailure? failure, [Object? error]) {
    lastFailure = failure;
    if (failure == CloudSkillFailure.tls || failure == CloudSkillFailure.unauthorized) {
      appErrorLog.record(AppErrorSource.platform, CloudSkillException(failure!, error), StackTrace.current);
    }
  }

  /// The body of a valid Skill file, or null when the bytes are not one.
  static String? _validatedBody(List<int> bytes) {
    if (bytes.isEmpty || bytes.length > cloudSkillMaxBytes) return null;
    final String text;
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      return null;
    }
    final open = RegExp(r'^\uFEFF?---[ \t]*\r?\n').firstMatch(text);
    if (open == null) return null;
    final rest = text.substring(open.end);
    final close = RegExp(r'^---[ \t]*(?:\r?\n|$)', multiLine: true).firstMatch(rest);
    if (close == null) return null;
    final front = rest.substring(0, close.start);
    if (!_hasProperty(front, 'name', cloudSkillName) || !_hasProperty(front, 'description')) return null;
    final body = rest.substring(close.end).trim();
    return body.isEmpty ? null : body;
  }

  /// Whether [front] carries `key: value` as a single-line YAML scalar.
  /// [value] null only requires a non-empty value.
  static bool _hasProperty(String front, String key, [String? value]) {
    for (final line in front.split(RegExp(r'\r?\n'))) {
      final match = RegExp('^$key:[ \\t]*(.*?)[ \\t]*\$').firstMatch(line);
      if (match == null) continue;
      final raw = match.group(1)!.replaceAll(RegExp(r'''^["']|["']$'''), '');
      return value == null ? raw.isNotEmpty : raw == value;
    }
    return false;
  }

  static void _writeSkill(GuestFs fs, List<int> bytes) {
    final target = fs.file(cloudSkillGuestPath);
    final tmp = File('${target.path}.tmp');
    target.parent.createSync(recursive: true);
    tmp.writeAsBytesSync(bytes, flush: true);
    tmp.renameSync(target.path);
  }

  static ({String? etag, String? sha, DateTime? fetchedAt})? _readMeta(GuestFs fs) {
    try {
      final file = fs.file(_metaGuestPath);
      if (!file.existsSync()) return null;
      final json = jsonDecode(file.readAsStringSync());
      if (json is! Map<String, dynamic>) return null;
      return (
        etag: json['etag'] is String ? json['etag'] as String : null,
        sha: json['sha256'] is String ? json['sha256'] as String : null,
        fetchedAt: DateTime.tryParse('${json['fetchedAt']}'),
      );
    } catch (_) {
      return null;
    }
  }

  static void _writeMeta(GuestFs fs, {String? etag, String? sha, required DateTime fetchedAt}) {
    final target = fs.file(_metaGuestPath);
    final tmp = File('${target.path}.tmp');
    target.parent.createSync(recursive: true);
    tmp.writeAsStringSync(
      jsonEncode({
        'etag': etag,
        'fetchedAt': fetchedAt.toUtc().toIso8601String(),
        'sha256': sha,
        'version': 2,
      }),
      flush: true,
    );
    tmp.renameSync(target.path);
  }
}

/// One GET with `If-None-Match`; no redirects needed, no retries, 5 s phases.
/// `HttpClient()` goes through `main.dart`'s test CA override when it is set.
Future<CloudSkillResponse> _httpFetch(Uri uri, {String? etag}) async {
  final client = HttpClient()..connectionTimeout = _fetchTimeout;
  try {
    final request = await client.getUrl(uri).timeout(_fetchTimeout);
    request.headers.set(HttpHeaders.acceptHeader, 'text/markdown');
    request.headers.set(HttpHeaders.userAgentHeader, 'DeepOne/Skill');
    // Basic Auth until device identity replaces it: credentials live in the
    // git-ignored skill_auth.json, never in the URI, so logs cannot leak them.
    if (ServerConfig.skillAuthUser.isNotEmpty) {
      final pair = '${ServerConfig.skillAuthUser}:${ServerConfig.skillAuthPass}';
      request.headers.set(HttpHeaders.authorizationHeader, 'Basic ${base64Encode(utf8.encode(pair))}');
    }
    if (etag != null) request.headers.set(HttpHeaders.ifNoneMatchHeader, etag);
    final response = await request.close().timeout(_fetchTimeout);
    final responseEtag = response.headers.value(HttpHeaders.etagHeader);
    if (response.statusCode != HttpStatus.ok) {
      await response.drain<void>().timeout(_fetchTimeout);
      return CloudSkillResponse(status: response.statusCode, etag: responseEtag);
    }
    final bytes = <int>[];
    await for (final chunk in response.timeout(_fetchTimeout)) {
      bytes.addAll(chunk);
      if (bytes.length > cloudSkillMaxBytes) throw const FormatException('skill too large');
    }
    return CloudSkillResponse(status: HttpStatus.ok, etag: responseEtag, body: bytes);
  } finally {
    client.close(force: true);
  }
}

/// Decides when the store runs: once after the first frame, and on returning
/// to the foreground when the cache is missing or over 12 hours old.
class CloudSkillRefresh {
  CloudSkillRefresh({required this.store, DateTime Function()? clock}) : clock = clock ?? DateTime.now;

  final CloudSkillStore store;
  final DateTime Function() clock;

  bool _coldStartStarted = false;

  /// One fetch per process, after the first frame so it cannot delay UI.
  Future<void> coldStart() {
    if (_coldStartStarted) return Future<void>.value();
    _coldStartStarted = true;
    final result = Completer<void>();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      store.refresh().whenComplete(result.complete);
    });
    return result.future;
  }

  /// Back in front: no network while the cache is young.
  Future<void> onForeground() async {
    final last = await store.lastSuccessAt();
    if (last != null && clock().difference(last) < cloudSkillMaxAge) return;
    await store.refresh();
  }
}

/// The store, wired to the on-device rootfs.
final cloudSkillStoreProvider = Provider<CloudSkillStore>((ref) {
  return CloudSkillStore(
    resolveFs: () => ref.read(guestFsProvider.future),
  );
});

/// Kept alive by the app root (`app.dart`); builds start the cold-start fetch,
/// and the app root forwards lifecycle resumes to [CloudSkillRefresh.onForeground].
final cloudSkillRefreshProvider = Provider<CloudSkillRefresh>((ref) {
  final refresh = CloudSkillRefresh(store: ref.watch(cloudSkillStoreProvider));
  unawaited(refresh.coldStart());
  return refresh;
});
