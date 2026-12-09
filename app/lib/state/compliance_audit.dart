// Delivery-time audit trail for compliance red lines.
//
// When the engine replaces a model answer with a refusal, that decision must
// leave a trace: which rule fired, against which compliance version, and when.
// The line goes to the Flutter console (visible through `adb logcat`) and, on a
// real device, to `<app support>/legal/audit.jsonl` for diagnostics export.
//
// Best-effort: a failure to write the audit never blocks the refusal, because
// the refusal is the safety action and the audit is the record of it.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../legal/compliance_rules.dart';

abstract final class ComplianceAudit {
  /// Records one blocked answer. Never throws.
  static Future<void> recordBlocked({
    required ComplianceRedline rule,
    required String version,
    required String prompt,
  }) async {
    // The prompt is not stored: a digest is enough to correlate and does not
    // turn the audit file into a second copy of what the person typed.
    final digest = sha256.convert(utf8.encode(prompt)).toString().substring(0, 12);
    final entry = <String, Object?>{
      'time': DateTime.now().toUtc().toIso8601String(),
      'event': 'blocked',
      'complianceVersion': version,
      'rule': rule.id,
      'name': rule.name,
      'promptDigest': digest,
    };
    final line = jsonEncode(entry);
    debugPrint('[compliance] $line');
    try {
      final support = await getApplicationSupportDirectory();
      final folder = Directory('${support.path}/legal');
      await folder.create(recursive: true);
      final file = File('${folder.path}/audit.jsonl');
      await file.writeAsString('$line\n', mode: FileMode.append, flush: true);
    } catch (_) {
      // No platform channel (unit tests) or no writable storage: the console
      // line above is still there.
    }
  }
}
