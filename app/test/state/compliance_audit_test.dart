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

  test('投资红线：推荐具体标的只替换命中分句', () {
    final text = transformAnswer('建议买入 588170，目标价 12 元。行业景气度回升。', '推荐一只股票');
    expect(text, contains(redactionPlaceholder));
    expect(text, isNot(contains('588170')));
    expect(text, contains('行业景气度回升'));
    expect(text, contains(ComplianceRules.instance.template('T2')!));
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

  test('旅游板块只加投资免责，不追加政治提示', () {
    // 真实误报：旅游板块的答案里出现「新闻 / 新疆 / 宗教」。新闻域不再有话术，
    // 政治域只匹配提问、不匹配回答，所以这里只应出现 T2。
    const answer = '旅游板块今天上涨。据新闻报道，新疆与西藏的订单增长，宗教文化旅游受关注。';
    final text = withDisclaimers(answer, '今天旅游板块发生了什么');
    expect(text, contains(ComplianceRules.instance.template('T2')!));
    expect(text, isNot(contains(ComplianceRules.instance.template('T8')!)));
  });

  test('政治保留为免责领域，新闻不追加话术', () {
    final domains = ComplianceRules.instance.domains;
    expect(domains.map((domain) => domain.id), contains('politics'));
    expect(domains.firstWhere((domain) => domain.id == 'news').templates, isEmpty);
  });

  test('审计记录不抛异常（无平台通道时静默降级）', () async {
    final redline = ComplianceRules.instance.domains
        .expand((domain) => domain.redlines)
        .firstWhere((line) => line.action == 'block');
    await expectLater(ComplianceAudit.recordBlocked(rule: redline, version: '2026.12.5', prompt: '推荐一只股票'), completes);
  });
}
