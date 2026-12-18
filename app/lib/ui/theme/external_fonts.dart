// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT
// See THIRD_PARTY_NOTICES.md.

// HarmonyOS Sans SC lives only inside the Linux runtime rootfs
// (filesDir/runtime/rootfs/usr/share/fonts/truetype/harmonyos). The app reads
// that same copy from its own sandbox; no second copy on shared storage.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show FontLoader;
import 'package:path_provider/path_provider.dart';

import '../../config/server_config.dart';
import '../../runtime/local_paths.dart';

/// Registers the HarmonyOS Sans SC TTFs from the runtime rootfs as the UI
/// family ([ServerConfig.uiFont]).
///
/// On a cold start the runtime rootfs may not be unpacked yet: wait briefly for
/// it to appear, then skip on timeout. Missing/unreadable/broken fonts never
/// stop the app; text then falls back to the system family.
Future<void> loadExternalFonts({
  Duration waitForRuntime = const Duration(seconds: 120),
}) async {
  final root = LocalPaths.root ??
      '${(await getApplicationSupportDirectory()).path}/runtime/rootfs';
  final dir = Directory('$root/usr/share/fonts/truetype/harmonyos');
  var waited = Duration.zero;
  while (!dir.existsSync()) {
    if (waited >= waitForRuntime) return;
    await Future<void>.delayed(const Duration(milliseconds: 300));
    waited += const Duration(milliseconds: 300);
  }
  final List<File> files;
  try {
    files = await dir
        .list(followLinks: false)
        .where((entity) => entity is File && entity.path.toLowerCase().endsWith('.ttf'))
        .cast<File>()
        .toList();
  } on FileSystemException {
    return;
  }
  if (files.isEmpty) return;
  files.sort((a, b) => a.path.compareTo(b.path));
  try {
    final loader = FontLoader(ServerConfig.uiFont);
    for (final file in files) {
      loader.addFont(file.readAsBytes().then((bytes) => ByteData.sublistView(bytes)));
    }
    await loader.load();
  } on Object {
    // A half-copied or malformed font must not stop the app.
  }
}
