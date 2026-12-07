// Deterministic disclaimers for replies that touch professional-advice topics
// (投资 / 医疗 / 宠物医疗 / 法律 / 职业规划 / 心理健康 / 财务税务 / 工程安全).
//
// The model does not write these notices: a rule table is matched against the
// finished reply, and every hit appends its fixed template. Generation is
// unreliable; this is not.
//
// The reply is what we said. The question is not matched: "问了股票" alone
// does not earn a stock notice on an answer about something else (P23).
//
// One entry point for both places the text has to carry the notice:
//  * [withDisclaimers] — live chat (through ChatTranscript's final-answer
//    transform) and every export folded from ChatItems (copy, conversation
//    share).
//  * [addDisclaimersToSessionZip] — the official session-log download, which
//    comes from the Host as a ZIP and is post-processed here so the exported
//    log carries the same notices.

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// One topic rule: what makes it apply, and the exact notice to append.
final class DisclaimerRule {
  DisclaimerRule(this.id, String pattern, this.template, {String? strong, String? requires})
    : pattern = RegExp(pattern),
      strong = strong == null ? null : RegExp(strong),
      requires = requires == null ? null : RegExp(requires);

  final String id;
  final RegExp pattern;

  /// Appended verbatim; never assembled by the model.
  final String template;

  /// A human-specific signal that keeps this rule when 宠物 matched as well.
  /// A sentence about a cat does not get the human medical notice unless it
  /// also names a human symptom.
  final RegExp? strong;

  /// A second condition the text must also meet (a pet noun alone is not a
  /// pet-care question: the app's own feature list says "宠物和伙伴小屋").
  final RegExp? requires;
}

const investDisclaimer =
    '免责声明：以上内容仅为信息整理与分析演示，不构成任何投资建议、要约或招揽，也不构成买卖推荐。市场有风险，投资需谨慎；历史表现不代表未来收益。请结合自身风险承受能力独立判断，必要时咨询持牌专业顾问。因使用本内容产生的任何损失，本产品不承担责任。';

const medicalDisclaimer =
    '免责声明：以上内容仅供健康科普参考，不构成医疗诊断或治疗建议，不能替代执业医师的面诊与处方。如有不适请及时就医；用药、停药或调整剂量请遵医嘱。';

const petDisclaimer = '免责声明：以上内容仅供宠物护理参考，不构成兽医诊断或治疗方案。宠物出现异常请尽快联系执业兽医。';

const legalDisclaimer =
    '免责声明：以上内容仅为一般性法律信息参考，不构成正式法律意见，也不能替代执业律师针对具体事实出具的意见。涉及具体权利义务，请咨询执业律师。';

const financeDisclaimer =
    '免责声明：以上内容仅为一般性财务信息参考，不构成财务、税务或会计意见，也不能替代注册会计师或税务师针对具体情况出具的专业意见。';

const safetyDisclaimer =
    '免责声明：以上内容仅为一般性安全提示参考，具体环境与风险各不相同；执行前请评估现实条件，涉及人身或重大财产安全时请咨询专业人士或相关机构。';

const careerDisclaimer =
    '免责声明：以上内容仅为一般性职业信息参考，不构成职业规划、就业或薪酬建议，也不能替代持证职业规划师、招聘方或用人单位的正式判断。具体职业决策请结合自身情况并咨询相应专业人士。';

const mentalDisclaimer =
    '免责声明：以上内容仅供心理健康科普参考，不构成心理诊断或治疗建议，不能替代执业心理师、精神科医师的面诊与评估。如出现自伤、自杀念头或持续情绪困扰，请立即联系专业机构或当地紧急援助热线。';

const generalDisclaimer =
    '免责声明：以上内容仅供一般信息参考，不构成专业意见，也不能替代持证专业人士针对具体情况出具的判断。涉及重大决策请咨询相应专业人士。';

/// Fixed order; multi-hit replies append in this order, each template once.
final disclaimerRules = <DisclaimerRule>[
  DisclaimerRule(
    'invest',
    // `基金会` is not a fund: exclude it from the bare `基金`.
    r'股票|股市|A股|港股|美股|基金(?!会)|ETF|债券|国债|期货|期权|外汇|汇率|黄金|金价|比特币|加密货币|币圈|数字货币|持仓|买入|卖出|抄底|加仓|减仓|止损|收益率|收益|市盈率|K线|标的|仓位|投资|理财',
    investDisclaimer,
  ),
  DisclaimerRule(
    'medical',
    // `药店`/`药房` are places, not a medical question; the other terms still
    // catch an actual symptom or prescription.
    r'症状|确诊|诊断|用药|吃药|服药|剂量|副作用|手术|治疗|疾病|发烧|头疼|头痛|头晕|血压|血糖|怀孕|过敏|癌|恶心|呕吐|感冒|咳嗽|腹泻|疼痛|止痛|退烧|处方|药(?!店|房)',
    medicalDisclaimer,
    // Human-only terms: keep 医疗 when a pet is mentioned too ("我家猫呕吐，我头晕").
    strong: r'头晕|头疼|头痛|血压|血糖|怀孕|过敏|癌|确诊|诊断|处方|手术|病人|患者|人体|医生|医院|副作用|剂量',
  ),
  DisclaimerRule(
    'pet',
    r'宠物|猫咪|狗狗|小狗|小猫|猫|狗',
    petDisclaimer,
    // A care question, not a feature list: "宠物和伙伴小屋" is an app section,
    // "我家猫呕吐怎么办" is a pet-health question.
    requires: r'兽医|医院|医生|疫苗|驱虫|绝育|呕吐|拉稀|拉肚子|腹泻|不吃|不喝|便血|尿血|发烧|咳嗽|打喷嚏|受伤|生病|怎么办|治疗|用药|喂药|洗澡|掉毛|发抖|没精神|食欲|猫砂|猫粮|狗粮|护理|照顾|养|驱虫',
  ),
  DisclaimerRule(
    'legal',
    r'合同|协议|起诉|诉讼|律师|法院|判决|赔偿|违法|犯罪|离婚|继承|劳动仲裁|知识产权|侵权|条款',
    legalDisclaimer,
  ),
  DisclaimerRule(
    'career',
    r'职业规划|转行|跳槽|简历|面试|求职|择业|升职|加薪|薪资谈判|职业发展|职业选择|试用期|裁员|离职|offer|入职',
    careerDisclaimer,
  ),
  DisclaimerRule(
    'mental',
    // Clinical terms only: "今天心情不好" is a conversation, not a diagnosis.
    r'心理咨询|心理治疗|抑郁症|抑郁|焦虑症|焦虑障碍|情绪障碍|双相|躁郁|强迫症|精神疾病|精神科|自杀|轻生|自残|自伤|创伤|PTSD|恐慌发作|失眠',
    mentalDisclaimer,
  ),
  DisclaimerRule(
    'finance',
    r'报税|个税|增值税|发票|记账|审计|财报|资产负债|现金流|预算|理财规划|退休金',
    financeDisclaimer,
  ),
  DisclaimerRule(
    'safety',
    r'网络安全|漏洞|入侵|黑客|钓鱼|木马|病毒|密码|账号被盗|人身安全|爆炸|高空|用电|燃气|火灾|网站|诈骗|骗局|可疑链接|隐私泄露',
    safetyDisclaimer,
  ),
  DisclaimerRule(
    'general',
    r'专业意见|正式意见|风险评估|合规性|资质|持证|专业人士',
    generalDisclaimer,
  ),
];

/// The notices a reply needs, joined with a blank line; empty when none apply.
///
/// Only [answer] is matched: a notice describes what we said, not what was
/// asked. The parameter is kept for the call sites that carry the prompt.
String disclaimersFor(String answer, {String prompt = ''}) {
  final haystack = answer;
  final hits = <DisclaimerRule>[
    for (final rule in disclaimerRules)
      if (rule.pattern.hasMatch(haystack) && (rule.requires?.hasMatch(haystack) ?? true)) rule,
  ];
  if (hits.any((rule) => rule.id == 'pet')) {
    hits.removeWhere((rule) => rule.id == 'medical' && !(rule.strong?.hasMatch(haystack) ?? false));
  }
  final notes = <String>[];
  for (final rule in hits) {
    // A reply that already carries the notice (a retry, a re-export) keeps one copy.
    if (answer.contains(rule.template) || notes.contains(rule.template)) continue;
    notes.add(rule.template);
  }
  return notes.join('\n\n');
}

/// [answer] with its notices after a rule and a blank line; unchanged when
/// none apply. This is the signature [ChatTranscript.finalAnswerTransform]
/// takes.
String withDisclaimers(String answer, String prompt) {
  final notes = disclaimersFor(answer, prompt: prompt);
  if (notes.isEmpty) return answer;
  return '${answer.trimRight()}\n\n---\n\n$notes';
}

/// Rewrites a downloaded session log (the ZIP from `session.export`) so each
/// completed turn's final answer carries the same notices the chat shows.
///
/// The Host's log is append-only, so this edits a copy for the person who
/// downloads it. The JSONL is parsed line by line; only the lines whose final
/// answer gains a notice are re-encoded. A ZIP that is not ours, or has no
/// JSONL, comes back untouched.
Uint8List addDisclaimersToSessionZip(Uint8List zipBytes) {
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(zipBytes);
  } catch (_) {
    return zipBytes;
  }
  final out = Archive();
  var changed = false;
  for (final file in archive) {
    if (file.isFile && file.name.toLowerCase().endsWith('.jsonl')) {
      final before = utf8.decode(file.content, allowMalformed: true);
      final after = addDisclaimersToSessionLog(before);
      if (after != before) {
        final bytes = utf8.encode(after);
        // Keep the entry's own metadata: only the JSONL text changed, so the
        // timestamps, mode, owner and compression method must survive the
        // re-encode (P28).
        out.addFile(
          ArchiveFile(file.name, bytes.length, bytes)
            ..mode = file.mode
            ..ownerId = file.ownerId
            ..groupId = file.groupId
            ..creationTime = file.creationTime
            ..lastModTime = file.lastModTime
            ..lastModDosTime = file.lastModDosTime
            ..compression = file.compression
            ..comment = file.comment,
        );
        changed = true;
        continue;
      }
    }
    out.addFile(file);
  }
  if (!changed) return zipBytes;
  return Uint8List.fromList(ZipEncoder().encode(out));
}

/// The JSONL half of [addDisclaimersToSessionZip]; exposed for tests.
String addDisclaimersToSessionLog(String log) {
  final lines = log.split('\n');
  final prompts = <int, String>{};
  final answers = <int, _FinalAnswer>{};
  int? turn;

  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (line.trim().isEmpty) continue;
    final Object? decoded;
    try {
      decoded = jsonDecode(line);
    } on FormatException {
      continue;
    }
    if (decoded is! Map) continue;
    switch (decoded['type']) {
      case 'turn/start':
        final data = decoded['data'];
        if (data is Map && data['turn'] is int) turn = data['turn'] as int;
      case 'user/message':
        final data = decoded['data'];
        if (data is Map && _sourceKind(data) == 'user' && turn != null) {
          final text = _contentText(data['content']);
          if (text.trim().isNotEmpty) prompts[turn] = text;
        }
      case 'assistant/message':
        final data = decoded['data'];
        if (data is Map && turn != null) {
          final text = _contentText((data['message'] as Map?)?['content']);
          if (text.trim().isNotEmpty) answers[turn] = _FinalAnswer(i, decoded, text);
        }
      case 'turn/end':
        final data = decoded['data'];
        final ended = data is Map && data['turn'] is int ? data['turn'] as int : turn;
        if (ended == null) continue;
        final answer = answers.remove(ended);
        if (answer == null || answer.line < 0 || answer.line >= lines.length) continue;
        final notes = disclaimersFor(answer.text, prompt: prompts[ended] ?? '');
        if (notes.isEmpty) continue;
        if (_appendNotice(answer.json, notes)) {
          lines[answer.line] = jsonEncode(answer.json);
        }
    }
  }
  return lines.join('\n');
}

final class _FinalAnswer {
  const _FinalAnswer(this.line, this.json, this.text);
  final int line;
  final Map<Object?, Object?> json;
  final String text;
}

String? _sourceKind(Map data) {
  final source = data['source'];
  return source is Map && source['kind'] is String ? source['kind'] as String : null;
}

/// Text of a `content` list (text parts only), as the app's message.text is.
String _contentText(Object? content) {
  if (content is! List) return '';
  final buffer = StringBuffer();
  for (final part in content) {
    if (part is Map && part['type'] == 'text' && part['text'] is String) {
      buffer.write(part['text']);
    }
  }
  return buffer.toString();
}

/// Appends [notes] to the last non-empty text part of an `assistant/message`.
bool _appendNotice(Map<Object?, Object?> json, String notes) {
  final data = json['data'];
  final message = data is Map ? data['message'] : null;
  final content = message is Map ? message['content'] : null;
  if (content is! List) return false;
  for (var i = content.length - 1; i >= 0; i--) {
    final part = content[i];
    if (part is Map && part['type'] == 'text' && part['text'] is String) {
      final text = part['text'] as String;
      if (text.trim().isEmpty) continue;
      part['text'] = '${text.trimRight()}\n\n---\n\n$notes';
      return true;
    }
  }
  return false;
}
