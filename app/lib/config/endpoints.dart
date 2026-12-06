/// Centralized endpoint configuration for DeepOne.
///
/// All API base URLs are defined here. Build-time overrides come from
/// --dart-define flags, but the defaults live in this file — edit once
/// and all callers update.

/// DeepOne account registration and login service.
/// Build override: --dart-define=DEEPONE_AUTH_BASE_URL=...
const authBaseUrl = String.fromEnvironment(
  'DEEPONE_AUTH_BASE_URL',
  defaultValue: 'https://14.103.26.104/auth',
);

/// DeepOne relay API (new-api instance).
/// Build override: --dart-define=DEEPONE_API_BASE_URL=...
const apiBaseUrl = String.fromEnvironment(
  'DEEPONE_API_BASE_URL',
  defaultValue: 'https://14.103.26.104/v1',
);

/// Whether to trust the test CA for self-signed TLS (14.103.26.104).
/// Build override: --dart-define=DEEPONE_TRUST_TEST_CA=true
const trustTestCA = String.fromEnvironment(
  'DEEPONE_TRUST_TEST_CA',
  defaultValue: 'false',
) == 'true';
