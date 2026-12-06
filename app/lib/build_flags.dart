/// Build-time switches for the DeepPad pre-installed product.
///
/// The factory image ships the app already set up: no welcome, no runtime
/// page, no permissions walk, no connection page. A plain APK installed by
/// hand keeps the original first-run pages (the flag defaults to off).
///
/// Build the Pad image with:
///
/// ```
/// tooling/build-apk.sh --no-companion --no-star -- \
///   --dart-define=DEEPONE_PREINSTALLED=true \
///   --dart-define=DEEPONE_UPDATE_CHECK=false
/// ```
library;

/// DeepPad pre-installed build: first run goes straight to the home screen.
///
/// `--dart-define=DEEPONE_PREINSTALLED=true`. The runtime still unpacks from
/// the APK's bundled rootfs if the image did not provide one, but it does so
/// behind the home screen; the Pad's access defaults (files, phone control in
/// 全程自动, background) are picked silently.
const bool deeponePreinstalled = bool.fromEnvironment('DEEPONE_PREINSTALLED');
