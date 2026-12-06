// DeepPad: the model key is bound to the device at the factory, not asked for
// on first run (需求池「删除连接 DeepSeek 引导页」). The server writes it into
// the image; the app reads it once and keeps it in secure storage like a key
// typed by hand.
//
// Where it is read from, first non-empty wins:
//   /system/etc/deepone/api_key                        (system image)
//   <app external files>/deepone_api_key               (factory provisioning)
//   <app support dir>/deepone_api_key                  (factory provisioning)
//
// Deliberately not a --dart-define: a key baked into a shared APK would be the
// same key for every device.

import 'dart:io';

import 'package:path_provider/path_provider.dart';

const _systemKeyFile = '/system/etc/deepone/api_key';
const _fileName = 'deepone_api_key';

/// The key provisioned for this device, or null when none is there.
Future<String?> readPreinstalledApiKey() async {
  final candidates = <String>[_systemKeyFile];
  try {
    final external = await getExternalStorageDirectory();
    if (external != null) candidates.add('${external.path}/$_fileName');
  } catch (_) {
    // No external files directory on this platform.
  }
  try {
    final support = await getApplicationSupportDirectory();
    candidates.add('${support.path}/$_fileName');
  } catch (_) {
    // path_provider unavailable (tests, desktop without it).
  }
  for (final path in candidates) {
    try {
      final value = (await File(path).readAsString()).trim();
      if (value.isNotEmpty) return value;
    } catch (_) {
      // Missing or unreadable: try the next place.
    }
  }
  return null;
}
