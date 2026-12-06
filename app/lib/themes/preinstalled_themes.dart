// Preinstalled Workshop theme packs (Claude 陶土、钴蓝经卷).
//
// These two packs travel inside the APK and are copied into the ordinary user
// theme library on first launch. After that they are normal local themes: the
// user can switch, export or delete them, and the Workshop can upgrade them
// like any installed pack.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../workshop/workshop_receipt.dart';
import 'theme_pack.dart';

/// Folder ID of the pack the first launch after this build selects.
const preinstalledDefaultTheme = 'user-deep-one-default';

const _themePackKey = 'appearance.theme_pack';
const _seededKey = 'appearance.preinstall_themes_seeded';

/// The Workshop deployment these packs came from; a receipt names an origin.
const _workshopOrigin = String.fromEnvironment('DSH_WORKSHOP_ORIGIN', defaultValue: 'https://go.dshtui.com');

/// Files are listed explicitly: Flutter assets are enumerated at build time,
/// and a folder entry would also bundle stray files.
/// The SHA-256 is the Workshop catalog's value for the exact ZIP the files
/// were taken from, so the Workshop recognises the install instead of showing
/// it as a local folder.
const _packs = <String, ({List<String> files, String sha256})>{
  'claude-paper': (
    files: [
      'theme.json',
      'preview.png',
      'avatar-assistant.png',
      'Poppins.ttf',
      'TerraPaperSerif-SemiBold.ttf',
    ],
    sha256: 'e2678e360f497706d6bd7b830da1ab539c87e520750264c055356db3cec1f823',
  ),
  'cobalt-codex': (
    files: ['theme.json', 'preview.png'],
    sha256: 'dc93d44823cd38642c676bb3a73599eb48412e6e6c88606e64f124e785747cc6',
  ),
};

/// Copies any missing preinstalled pack, then (once) makes Claude 陶土 the
/// selected theme. Idempotent; failures leave the app usable and the Workshop
/// still able to install the packs later.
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
      await File('${staging.path}/$workshopReceiptName').writeAsString(
        jsonEncode({
          'schema': 1,
          'kind': 'theme',
          'id': id,
          'version': '1.0.0',
          'sha256': entry.value.sha256,
          'origin': _workshopOrigin,
        }),
        flush: true,
      );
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
    if (!await Directory('${root.path}/$preinstalledDefaultTheme').exists()) return;
    await prefs.setString(_themePackKey, preinstalledDefaultTheme);
    await prefs.setBool(_seededKey, true);
  } on Object {
    // Preferences unavailable: keep the library, skip the default.
  }
}
