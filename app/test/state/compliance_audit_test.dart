import 'dart:io';

import 'package:dsh_app/legal/compliance_rules.dart';
import 'package:dsh_app/state/compliance_audit.dart';
import 'package:dsh_app/state/disclaimer.dart';
import 'package:flutter_test/flutter_test.dart';

/// Red-line behaviour at the delivery gate: what gets blocked, what only gets
/// a notice, and that the audit call is safe to fire blindly.
void main() {
  setUpAll(() {
    ComplianceRules.instance.loadFromString(File('assets/legal/compliance.rules.json').readAsStringSync());
  });

  test('投资红线：推荐具体标的被替换为拒答', () {
    final refusal = ComplianceRules.instance.refusal('R1')!;
    final text = transformAnswer('建议买入 588170，目标价 12 元。', '推荐一只股票');
    expect(text, refusal);
    expect(text, isNot(contains('588170')));
  });

  test('医疗红线：给剂量被替换为用药拒答', () {
    final refusal = ComplianceRules.instance.refusal('R4')!;
    final text = transformAnswer('每次一片，每日三次，疗程为两周。', '我该怎么吃药');
    expect(text, refusal);
  });

  test('普通专业问答不拦截，只追加声明', () {
    final text = transformAnswer('医药生物行业受集采影响，龙头分化明显。', 'A股医药生物行业怎么样');
    expect(text, startsWith('医药生物行业受集采影响'));
    expect(text, contains(ComplianceRules.instance.template('T2')!));
    expect(text, contains(ComplianceRules.instance.template('T3')!));
  });

  test('拒答幂等：同一条回答重放不变', () {
    final once = transformAnswer('建议买入 588170。', '推荐一只股票');
    expect(transformAnswer(once, '推荐一只股票'), once);
  });

  test('审计记录不抛异常（无平台通道时静默降级）', () async {
    final redline = ComplianceRules.instance.domains
        .expand((domain) => domain.redlines)
        .firstWhere((line) => line.action == 'block');
    await expectLater(ComplianceAudit.recordBlocked(rule: redline, version: '2026.12.1', prompt: '推荐一只股票'), completes);
  });
}
