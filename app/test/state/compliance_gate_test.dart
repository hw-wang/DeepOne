import 'dart:io';

import 'package:dsh_app/legal/compliance_rules.dart';
import 'package:dsh_app/state/compliance_gate.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// An [AssetBundle] backed by bytes in the test, so the gate can be exercised
/// with the real assets and with tampered copies without touching rootBundle.
final class _BytesBundle extends CachingAssetBundle {
  _BytesBundle(this.files);

  final Map<String, Uint8List> files;

  @override
  Future<ByteData> load(String key) async {
    final bytes = files[key];
    if (bytes == null) throw StateError('missing asset $key');
    return ByteData.sublistView(bytes);
  }
}

Uint8List _asset(String name) => File('assets/legal/$name').readAsBytesSync();

void main() {
  setUp(() {
    ComplianceRules.instance.resetForTest();
  });

  test('资产与锚一致时通过，并载入规则', () async {
    final gate = ComplianceGate(
      bundle: _BytesBundle({
        'assets/legal/compliance.md': _asset('compliance.md'),
        'assets/legal/compliance.rules.json': _asset('compliance.rules.json'),
      }),
    );

    final check = await gate.verify();

    expect(check.ok, isTrue);
    expect(gate.isValid, isTrue);
    expect(gate.canAnswer, isTrue);
    expect(check.docSha, check.expectedDocSha);
    expect(check.rulesSha, check.expectedRulesSha);
    expect(ComplianceRules.instance.loaded, isTrue);
    expect(ComplianceRules.instance.version, '2026.12.1');
  });

  test('文档被改一个字节：校验失败，不载入规则', () async {
    final tampered = Uint8List.fromList([..._asset('compliance.md'), 0x20]);
    final gate = ComplianceGate(
      bundle: _BytesBundle({
        'assets/legal/compliance.md': tampered,
        'assets/legal/compliance.rules.json': _asset('compliance.rules.json'),
      }),
    );

    final check = await gate.verify();

    expect(check.ok, isFalse);
    expect(gate.isValid, isFalse);
    expect(gate.canAnswer, isFalse);
    expect(check.reason, contains('哈希'));
    expect(check.docSha, isNot(check.expectedDocSha));
    expect(ComplianceRules.instance.loaded, isFalse);
  });

  test('规则被改：校验失败', () async {
    final tampered = Uint8List.fromList([..._asset('compliance.rules.json'), 0x20]);
    final gate = ComplianceGate(
      bundle: _BytesBundle({
        'assets/legal/compliance.md': _asset('compliance.md'),
        'assets/legal/compliance.rules.json': tampered,
      }),
    );

    final check = await gate.verify();

    expect(check.ok, isFalse);
    expect(check.reason, contains('哈希'));
    expect(check.rulesSha, isNot(check.expectedRulesSha));
  });

  test('资产缺失：读取失败，不放行', () async {
    final gate = ComplianceGate(bundle: _BytesBundle(const {}));

    final check = await gate.verify();

    expect(check.ok, isFalse);
    expect(check.reason, contains('读取失败'));
    expect(gate.canAnswer, isFalse);
  });

  test('verify 幂等：重复调用返回第一次的结果', () async {
    final gate = ComplianceGate(
      bundle: _BytesBundle({
        'assets/legal/compliance.md': _asset('compliance.md'),
        'assets/legal/compliance.rules.json': _asset('compliance.rules.json'),
      }),
    );

    final first = await gate.verify();
    final second = await gate.verify();

    expect(identical(first, second), isTrue);
  });
}
