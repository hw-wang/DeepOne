// Preinstalled theme pack (DeepOne 默认).
//
// This pack travels inside the APK and is copied into the ordinary user theme
// library on first launch. After that it is a normal local theme: the user can
// switch, export or delete it.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/server_config.dart';
import '../workshop/workshop_receipt.dart';
import 'theme_pack.dart';

/// Folder ID of the pack the first launch after this build selects, from
/// `assets/config/server.json` (`defaultTheme`).
String get preinstalledDefaultTheme => ServerConfig.defaultTheme;

const _themePackKey = 'appearance.theme_pack';
const _seededKey = 'appearance.preinstall_themes_seeded';

/// The Workshop deployment these packs came from; a receipt names an origin.
String get _workshopOrigin => ServerConfig.workshopOrigin;

/// Files are listed explicitly: Flutter assets are enumerated at build time,
/// and a folder entry would also bundle stray files.
/// A pack that is not on the Workshop catalog carries no SHA-256 (`null`), and
/// no receipt is written: it stays an ordinary local theme.
const _packs = <String, ({List<String> files, String? sha256})>{
  'deep-one-default': (
    files: ['theme.json'],
    sha256: null, // Not on the Workshop: no receipt.
  ),
};

/// Copies any missing preinstalled pack, then (once) makes DeepOne 默认 the
/// selected theme. Idempotent; failures leave the app usable.
Future<void> seedPreinstalledThemes() async {
  final Directory root;
  try {
    root = Directory('${(await getApplicationSupportDirectory()).path}/themes');
  } catch (_) {
    return; // path_provider unavailable (tests, desktop without it).
  }

  var present = true;
  for (final entry in _packs.entries) {
    final id = entry.key;
    final folder = userThemeIdFor(id);
    try {
      if (await Directory('${root.path}/$folder').exists()) continue;
      await root.create(recursive: true);
      final staging = Directory('${root.path}/.preinstall-$id');
      if (await staging.exists()) await staging.delete(recursive: true);
      await staging.create(recursive: true);
      for (final name in entry.value.files) {
        final data = await rootBundle.load('assets/themes/$id/$name');
        await File('${staging.path}/$name')
            .writeAsBytes(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes), flush: true);
      }
      final sha256 = entry.value.sha256;
      if (sha256 != null) {
        await File('${staging.path}/$workshopReceiptName').writeAsString(
          jsonEncode({
            'schema': 1,
            'kind': 'theme',
            'id': id,
            'version': '1.0.0',
            'sha256': sha256,
            'origin': _workshopOrigin,
          }),
          flush: true,
        );
      }
      await staging.rename('${root.path}/$folder');
    } on Object {
      present = false; // Incomplete packs stay out of the library.
    }
  }

  try {
    final prefs = await SharedPreferences.getInstance();
    // The default is chosen once per install, not on every launch: a theme
    // the user picks afterwards must survive an update.
    if (!present || (prefs.getBool(_seededKey) ?? false)) return;
    final defaultTheme = preinstalledDefaultTheme;
    if (defaultTheme.isEmpty) return;
    if (!await Directory('${root.path}/$defaultTheme').exists()) return;
    await prefs.setString(_themePackKey, defaultTheme);
    await prefs.setBool(_seededKey, true);
  } on Object {
    // Preferences unavailable: keep the library, skip the default.
  }
}
