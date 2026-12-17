import 'dart:convert';

import 'package:flutter/services.dart';

/// Production settings, bundled from `assets/config/server.json`.
///
/// This file is the single place for the relay, auth, CA-trust, pre-install,
/// Workshop, community-feed, usage and UI-font defaults, and for the
/// Pad's factory access defaults. To move the server or change the font,
/// change the JSON and rebuild: no `--dart-define` flag takes part.
///
/// The skill gateway's Basic Auth is deployment-secret, so it lives in the
/// git-ignored `assets/config/skill_auth.json` (template next to it). Flutter
/// loads it only to pass the pair into the engine's launch environment; the
/// native launcher reads the same asset directly when it starts the engine
/// before Dart runs.
///
/// [load] runs once in `main` before any request or page reads these values.
/// The native engine reads `server.json` on its own (DshProcess.kt), because
/// it starts before Flutter. The version number stays a compile-time define
/// (`DSH_APP_VERSION`), since it belongs to the build, not to the deployment.
abstract final class ServerConfig {
  static const asset = 'assets/config/server.json';
  static const skillAuthAsset = 'assets/config/skill_auth.json';

  static String apiBaseUrl = '';
  static String authBaseUrl = '';
  static bool trustTestCA = false;
  static bool preinstalled = false;
  static String workshopOrigin = '';
  static String communityFeed = '';
  static String usageEndpoint = '';

  /// One Card read-only API base (`ptoApiBaseUrl`, e.g. `https://<host>/pto`
  /// or `https://<host>`). Empty derives the origin from [apiBaseUrl].
  static String ptoApiBaseUrl = '';

  /// Font family for all sans-serif UI text. Empty in JSON falls back to
  /// [defaultUiFont]; it is a UI preference, so a missing value is not an error.
  static const defaultUiFont = 'HarmonyOS_Sans';
  static String uiFont = defaultUiFont;

  /// Basic Auth for the skill gateway, passed into the engine's launch
  /// environment. Product rules are injected by the gateway (New API); the
  /// client no longer fetches them. Empty means no Authorization header.
  static String skillAuthUser = '';
  static String skillAuthPass = '';

  /// Bearer token for the One Card API (`pto-skill-api`). Deployment secret:
  /// read from the git-ignored `skill_auth.json` (`ptoToken`), never `server.json`.
  static String ptoToken = '';

  /// The Pad's first-run permission picks, as [AccessFeature] names, and the
  /// phone confirm mode applied with them. Empty leaves the walk untouched.
  static List<String> padAccessDefaults = const [];
  static String padPhoneConfirmMode = '';

  static Future<void> load([AssetBundle? bundle]) async {
    final raw = await (bundle ?? rootBundle).loadString(asset);
    final map = (jsonDecode(raw) as Map).cast<String, dynamic>();
    String text(String key) => (map[key] as String? ?? '').trim();
    bool flag(String key) => map[key] == true;

    apiBaseUrl = text('apiBaseUrl');
    authBaseUrl = text('authBaseUrl');
    trustTestCA = flag('trustTestCA');
    preinstalled = flag('preinstalled');
    workshopOrigin = text('workshopOrigin');
    communityFeed = text('communityFeed');
    usageEndpoint = text('usageEndpoint');
    ptoApiBaseUrl = text('ptoApiBaseUrl');
    uiFont = text('uiFont');
    if (uiFont.isEmpty) uiFont = defaultUiFont;
    padAccessDefaults = [
      for (final item in (map['padAccessDefaults'] as List? ?? const []))
        if (item is String && item.isNotEmpty) item,
    ];
    padPhoneConfirmMode = text('padPhoneConfirmMode');

    // Deployment secret, git-ignored; its absence is not a build failure.
    skillAuthUser = '';
    skillAuthPass = '';
    ptoToken = '';
    try {
      final authRaw = await (bundle ?? rootBundle).loadString(skillAuthAsset);
      final auth = (jsonDecode(authRaw) as Map).cast<String, dynamic>();
      skillAuthUser = (auth['user'] as String? ?? '').trim();
      skillAuthPass = (auth['pass'] as String? ?? '').trim();
      ptoToken = (auth['ptoToken'] as String? ?? '').trim();
    } on Object {
      // No secret file: the engine sends no Authorization header.
    }

    if (apiBaseUrl.isEmpty) throw StateError('$asset: apiBaseUrl is empty');
    if (authBaseUrl.isEmpty) throw StateError('$asset: authBaseUrl is empty');
    if (preinstalled && padAccessDefaults.isEmpty) {
      throw StateError('$asset: padAccessDefaults is empty while preinstalled is true');
    }
    if (preinstalled && padPhoneConfirmMode.isEmpty) {
      throw StateError('$asset: padPhoneConfirmMode is empty while preinstalled is true');
    }
  }
}
