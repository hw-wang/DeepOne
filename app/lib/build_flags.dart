/// Deployment switches for the DeepPad pre-installed product.
///
/// The factory image ships the app already set up: no welcome, no runtime
/// page, no permissions walk, no connection page. A plain APK installed by
/// hand keeps the original first-run pages.
///
/// The switch lives in `assets/config/server.json` (`"preinstalled": true`),
/// together with the other deployment settings; no build flag exists for it.
library;

import 'config/server_config.dart';

/// DeepPad pre-installed mode: first run goes straight to the home screen.
///
/// The runtime still unpacks from the APK's bundled rootfs if the image did
/// not provide one, but it does so behind the home screen; the Pad's access
/// defaults (files, phone control in 全程自动, background) are picked silently.
bool get deeponePreinstalled => ServerConfig.preinstalled;
