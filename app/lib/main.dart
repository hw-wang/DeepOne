import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'config/server_config.dart';
import 'dev/frame_probe.dart';
import 'diagnostics/app_error_log.dart';
import 'feel/feel.dart';
import 'launch/launch_state.dart';
import 'links/page_links.dart' show registerPageLink, tavernPageLink;
import 'runtime/local_paths.dart';
import 'state/compliance_gate.dart';
import 'state/locale_state.dart';
import 'themes/preinstalled_themes.dart';
import 'ui/common/third_party_licenses.dart';
import 'ui/fx/metal/metal_shader.dart';
import 'ui/fx/waves/distortion_wave.dart';
import 'ui/legal/compliance_blocked_page.dart';
import 'ui/settings/font_licenses.dart';
import 'ui/tavern/tavern_home_page.dart';
import 'ui/theme/external_fonts.dart';
import 'ui/theme/theme.dart';

Future<void> main() => runWithFrameProbe(_startApp);

Future<void> _startApp() async {
  if (!frameProbeEnabled) SteadyFrameBinding();
  WidgetsFlutterBinding.ensureInitialized();
  appErrorCapture.install();
  // Deployment settings first: endpoints, CA trust and the pre-install mode
  // come from assets/config/server.json, and nothing may read them before it.
  await ServerConfig.load();
  // Compliance assets must match the anchor compiled into this build. A
  // mismatch is fail-closed: a read-only screen that can show the document
  // and export a diagnostic, but cannot produce a model answer.
  await ComplianceGate.instance.verify();
  if (!ComplianceGate.instance.isValid) {
    runApp(ProviderScope(child: ComplianceBlockedApp(check: ComplianceGate.instance.check!)));
    return;
  }
  // Test stage: trust the self-signed CA of the IP+443 gateway before any
  // request leaves the app. Off unless the config file says otherwise.
  await _trustTestCertificateIfEnabled();
  // The first frame is already in the chosen language (设置 → 语言), and is the launch
  // window's own picture (启动画面, lib/launch/launch_state.dart).
  await Future.wait([AppLanguageController.load(), LaunchController.begin(), LocalPaths.load()]);
  // DeepOne 默认: shipped in the APK, copied into the theme library
  // before the first frame so the appearance controller reads the default.
  await seedPreinstalledThemes();
  // The DeepPad image puts its fonts on shared storage; without them the
  // system family stays in use.
  await loadExternalFonts();
  // MIT / OFL notices must ship with the APK, not just the sources.
  // 声音与触感: the stored choices and the sounds, off the first frame's path.
  unawaited(Feel.load());
  registerThirdPartyLicenses();
  registerFontLicenses();
  // dshgo://open/tavern: the page lives in ui/, which links/ does not import.
  registerPageLink(tavernPageLink, () => const TavernHomePage());
  // The effects' shaders load now, so the first wave or metal word is not a plain fallback.
  unawaited(DistortionWave.precache());
  unawaited(MetalShader.load());
  // Edge-to-edge with transparent system bars; pages refine the icon brightness
  // through AnnotatedRegion(dshSystemOverlay(...)).
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(dshSystemOverlay(PlatformDispatcher.instance.platformBrightness));
  runApp(const ProviderScope(child: DshApp()));
}

/// Test stage only (`trustTestCA` in `assets/config/server.json`): add the
/// gateway's self-signed CA to a context that still trusts the system roots.
/// The certificate is IP-scoped (SAN IP:14.103.26.104), so normal hostname
/// verification still applies.
Future<void> _trustTestCertificateIfEnabled() async {
  if (!ServerConfig.trustTestCA) return;
  final pem = await rootBundle.loadString('assets/certs/deepone_test_ca.crt');
  final context = SecurityContext(withTrustedRoots: true)..setTrustedCertificatesBytes(utf8.encode(pem));
  HttpOverrides.global = _TrustingHttpOverrides(context);
}

class _TrustingHttpOverrides extends HttpOverrides {
  _TrustingHttpOverrides(this.context);

  final SecurityContext context;

  @override
  HttpClient createHttpClient(SecurityContext? c) => super.createHttpClient(context);
}
