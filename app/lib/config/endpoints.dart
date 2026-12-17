import 'server_config.dart';

/// Deployment endpoints, read from `assets/config/server.json` at startup.
///
/// Edit that JSON to move the relay or the auth service; these are getters,
/// not compile-time constants, so the file is the only source of truth.

/// DeepOne relay API (new-api instance).
String get apiBaseUrl => ServerConfig.apiBaseUrl;

/// DeepOne account registration and login service.
String get authBaseUrl => ServerConfig.authBaseUrl;

/// Whether to trust the relay's self-signed test CA.
bool get trustTestCA => ServerConfig.trustTestCA;

/// One Card API base (`ptoApiBaseUrl` from `assets/config/server.json`).
String get ptoApiBaseUrl => ServerConfig.ptoApiBaseUrl;

/// Bearer token for the One Card API (from the git-ignored `skill_auth.json`).
String get ptoToken => ServerConfig.ptoToken;
