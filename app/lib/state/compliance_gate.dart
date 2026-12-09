// The integrity gate: does the compliance asset on disk match the anchor that
// was compiled into this build?
//
// `tooling/gen_compliance_assets.py` writes both `assets/legal/manifest.json`
// and `lib/legal/compliance_gen.dart` from the same bytes. The manifest travels
// as a plain asset; the Dart constants below travel inside `libapp.so`, so a
// swapped or stale asset is detectable. At startup the gate hashes the two
// assets and compares; a mismatch means the app must not answer.
//
// This is version consistency and mis-ship detection, not anti-repackaging:
// the APK signature is what guards against that. Both layers are needed; they
// do not replace each other.

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart';

import '../legal/compliance_gen.dart';
import '../legal/compliance_rules.dart';

enum ComplianceStatus { unknown, verified, failed }

/// The outcome of one [ComplianceGate.verify], kept for diagnostics.
final class ComplianceCheck {
  const ComplianceCheck({
    required this.ok,
    required this.version,
    required this.reason,
    required this.docSha,
    required this.rulesSha,
    required this.expectedDocSha,
    required this.expectedRulesSha,
  });

  final bool ok;
  final String version;
  final String reason;
  final String docSha;
  final String rulesSha;
  final String expectedDocSha;
  final String expectedRulesSha;
}

/// Process-wide gate. `main()` verifies once after `ServerConfig.load()`;
/// `ChatController.send()` reads [canAnswer] before delivering a prompt.
final class ComplianceGate {
  ComplianceGate({AssetBundle? bundle}) : _bundle = bundle;

  static final ComplianceGate instance = ComplianceGate();

  final AssetBundle? _bundle;
  ComplianceStatus _status = ComplianceStatus.unknown;
  ComplianceCheck? _check;

  ComplianceStatus get status => _status;
  ComplianceCheck? get check => _check;

  /// True only after a successful [verify].
  bool get isValid => _status == ComplianceStatus.verified;

  /// The send gate's predicate.
  ///
  /// Strict [isValid] is what the startup screen reads. For sending, only an
  /// actually failed check withholds a prompt: `main()` awaits [verify] before
  /// the shell exists, so in a running app "unknown" never reaches a send,
  /// while unit tests that construct a controller without the gate keep working.
  bool get canAnswer => _status != ComplianceStatus.failed;

  /// Reads the two assets, hashes them, compares with the compiled anchor, and
  /// on success loads the machine rules. Idempotent: a repeat returns the
  /// first result. Never throws; a failure is a failed check.
  Future<ComplianceCheck> verify() async {
    if (_status != ComplianceStatus.unknown && _check != null) return _check!;
    final bundle = _bundle ?? rootBundle;
    try {
      final docData = await bundle.load('assets/legal/compliance.md');
      final rulesData = await bundle.load('assets/legal/compliance.rules.json');
      final docBytes = _bytes(docData);
      final rulesBytes = _bytes(rulesData);
      final docSha = sha256.convert(docBytes).toString();
      final rulesSha = sha256.convert(rulesBytes).toString();
      final ok = docSha == complianceDocSha256 && rulesSha == complianceRulesSha256;
      if (!ok) {
        return _finish(
          ComplianceCheck(
            ok: false,
            version: complianceVersion,
            reason: '合规文件的哈希与编译期锚不一致',
            docSha: docSha,
            rulesSha: rulesSha,
            expectedDocSha: complianceDocSha256,
            expectedRulesSha: complianceRulesSha256,
          ),
        );
      }
      // The bytes are exactly the verified set; parse them into the engine.
      ComplianceRules.instance.loadFromBytes(rulesBytes);
      debugPrint(
        '[compliance] verified version=$complianceVersion '
        'doc=${docSha.substring(0, 12)} rules=${rulesSha.substring(0, 12)}',
      );
      return _finish(
        ComplianceCheck(
          ok: true,
          version: complianceVersion,
          reason: '',
          docSha: docSha,
          rulesSha: rulesSha,
          expectedDocSha: complianceDocSha256,
          expectedRulesSha: complianceRulesSha256,
        ),
      );
    } catch (error) {
      return _finish(
        ComplianceCheck(
          ok: false,
          version: complianceVersion,
          reason: '合规资源读取失败：$error',
          docSha: '',
          rulesSha: '',
          expectedDocSha: complianceDocSha256,
          expectedRulesSha: complianceRulesSha256,
        ),
      );
    }
  }

  ComplianceCheck _finish(ComplianceCheck check) {
    _check = check;
    _status = check.ok ? ComplianceStatus.verified : ComplianceStatus.failed;
    if (!check.ok) debugPrint('[compliance] failed: ${check.reason}');
    return check;
  }

  static Uint8List _bytes(ByteData data) => data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
}
