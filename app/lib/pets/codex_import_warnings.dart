// What a Codex pet conversion left behind, in words. The pet picker used to
// show these after an import; with the pet UI gone, only the library's tests
// still read them.

import 'dart:convert';
import 'dart:io';

import '../l10n/l10n.dart';
import 'pet_pack.dart';

/// What a pet converted from a Codex pet left behind (C901 writes the codes
/// into its pack.json); empty for any other pet, or when it can't be read.
/// Read once, right after an import: a pack.json is small (256 KiB at most).
List<String> codexImportWarnings(PetPack pack) {
  final dir = pack.dir;
  if (dir == null) return const [];
  try {
    final json = jsonDecode(File('$dir/pack.json').readAsStringSync());
    final warnings = json is Map && json['codexImport'] is Map ? (json['codexImport'] as Map)['warnings'] : null;
    return [
      if (warnings is List)
        for (final code in warnings)
          if (code is String && code.isNotEmpty) code,
    ];
  } on Object {
    return const [];
  }
}

/// One conversion code in words; an unknown one as it is.
String codexWarningText(L10n l10n, String code) => switch (code) {
  'dsh-state-loops-replace-codex-settle-to-idle' => l10n.botsPetCodexLoops,
  'roam-left-mirrors-right-track' => l10n.botsPetCodexRoamLeft,
  'drag-direction-uses-right-track' => l10n.botsPetCodexDrag,
  'sleep-uses-first-idle-frame' => l10n.botsPetCodexSleep,
  'look-directions-not-bound' => l10n.botsPetCodexLook,
  'webp-transcoded-to-png' => l10n.botsPetCodexWebp,
  'custom-tracks-not-bound' => l10n.botsPetCodexCustomTracks,
  'fps-rounded-to-milliseconds' => l10n.botsPetCodexFps,
  'one-shot-return-controlled-by-dsh' => l10n.botsPetCodexOneShot,
  'missing-author' => l10n.botsPetCodexMissingAuthor,
  'missing-license' => l10n.botsPetCodexMissingLicense,
  'missing-source' => l10n.botsPetCodexMissingSource,
  _ => code,
};
