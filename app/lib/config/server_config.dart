import 'dart:convert';

import 'package:flutter/services.dart';

/// Production settings, bundled from `assets/config/server.json`.
///
/// This file is the single place for the relay, auth, CA-trust, pre-install,
/// Workshop, community-feed and usage endpoints. To move the server, change
/// the JSON and rebuild: no `--dart-define` flag takes part.
///
/// [load] runs once in `main` before any request or page reads these values.
/// The native engine reads the same asset on its own (DshProcess.kt), because
/// it starts before Flutter. The version number stays a compile-time define
/// (`DSH_APP_VERSION`), since it belongs to the build, not to the deployment.
abstract final class ServerConfig {
  static const asset = 'assets/config/server.json';

  static String apiBaseUrl = '';
  static String authBaseUrl = '';
  static bool trustTestCA = false;
  static bool preinstalled = false;
  static String workshopOrigin = '';
  static String communityFeed = '';
  static String usageEndpoint = '';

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

    if (apiBaseUrl.isEmpty) throw StateError('$asset: apiBaseUrl is empty');
    if (authBaseUrl.isEmpty) throw StateError('$asset: authBaseUrl is empty');
  }
}
