// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT
// See THIRD_PARTY_NOTICES.md.

// The DeepPad image ships its fonts on shared storage, not in the APK:
// /sdcard/DeepOne/fonts/*.ttf. The app only reads them; deleting the directory
// is a supported way to go back to the system font.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show FontLoader;

import '../../config/server_config.dart';

/// Registers every TTF under `/sdcard/DeepOne/fonts` as the UI family
/// ([ServerConfig.uiFont]). Missing directory, unreadable files or a broken font
/// are skipped: text then falls back to the system family, never fails to start.
Future<void> loadExternalFonts() async {
  final List<File> files;
  try {
    files = await Directory('/sdcard/DeepOne/fonts')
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
