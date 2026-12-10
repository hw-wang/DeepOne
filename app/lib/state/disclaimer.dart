// Deterministic compliance self-review for finished replies.
//
// The model does not write these notices, and it does not decide whether a red
// line was crossed: a rule table loaded from `assets/legal/compliance.rules.json`
// is matched against the finished answer, and every hit either appends its
// fixed template or replaces the answer with a refusal. Generation is
// unreliable; this is not.
//
// Two dimensions meet here:
//  * the Skill (cloud) tells the model what it may say — generation time;
//  * this engine checks what came out — delivery time.
// The engine is deliberately deterministic. It runs after the reply exists, on
// the exact text the person is about to see.
//
// One entry point for both places the text has to carry the notice:
//  * [withDisclaimers] / [transformAnswer] — live chat (through ChatTranscript's
//    final-answer transform) and every export folded from ChatItems.
//  * [addDisclaimersToSessionZip] — the official session-log download, which
//    comes from the Host as a ZIP and is post-processed here so the exported
//    log carries the same notices.
//
// The rules arrive only after [ComplianceGate] verifies the asset hashes; when
// they are absent (a test that did not load them) the engine leaves text alone
// rather than inventing policy.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../legal/compliance_rules.dart';
import 'compliance_audit.dart';

/// What [withDisclaimers] puts between the reply and its notices.
const disclaimerSeparator = '\n\n---\n\n';

/// The notices a reply needs, joined with a blank line; empty when none apply.
///
/// A topic normally needs a match in [answer]: a notice describes what we said,
/// not what was asked. Topics with [ComplianceDomainRule.matchPrompt] also
/// accept a match in [prompt], so a stock question never loses its market
/// notice when the answer stays on sector fundamentals.
String disclaimersFor(String answer, {String prompt = ''}) {
  final rules = ComplianceRules.instance;
  if (!rules.loaded) return '';

  bool applies(ComplianceDomainRule domain) {
    final topic = (domain.matchAnswer && domain.trigger.hasMatch(answer)) ||
        (domain.matchPrompt && domain.trigger.hasMatch(prompt));
    return topic && (domain.requires?.hasMatch(answer) ?? true);
  }

  final hits = <ComplianceDomainRule>[
    for (final domain in rules.domains)
      if (domain.templates.isNotEmpty && applies(domain)) domain,
  ];
  if (hits.any((domain) => domain.id == 'pet')) {
    hits.removeWhere((domain) => domain.id == 'medical' && !(domain.strong?.hasMatch(answer) ?? false));
  }

  final notes = <String>[];
  void add(String? text) {
    if (text == null || text.isEmpty) return;
    // A reply that already carries the notice (a retry, a re-export) keeps one copy.
    if (answer.contains(text) || notes.contains(text)) return;
    notes.add(text);
  }

  for (final domain in hits) {
    // 紧急覆盖一切: the action pointer comes before the general notice.
    if (domain.crisis != null &&
        domain.crisisTemplate != null &&
        (domain.crisis!.hasMatch(answer) || domain.crisis!.hasMatch(prompt))) {
      add(rules.template(domain.crisisTemplate!));
    }
    for (final id in domain.templates) {
      add(rules.template(id));
    }
  }
  return notes.join('\n\n');
}

/// [answer] with its notices after a rule and a blank line; unchanged when
/// none apply. This is the signature [ChatTranscript.finalAnswerTransform]
/// takes.
String withDisclaimers(String answer, String prompt) {
  final notes = disclaimersFor(answer, prompt: prompt);
  if (notes.isEmpty) return answer;
  return '${answer.trimRight()}$disclaimerSeparator$notes';
}

/// The placeholder that replaces one offending clause. It must not contain
/// any red-line phrase, or a replay would redact it again.
const redactionPlaceholder = '[根据DeepOne的自律性规范，此处内容不予展示]';

const _clauseBreaks = '，,；;。！？!?\n';

/// The delivery-time gate: block a red line, redact the offending clause, or
/// attach the notices.
///
/// * `block` — only illegal instructions, acting on the person's behalf, or
///   privacy/medical emergencies; the whole answer becomes a refusal.
/// * `redact` — the answer crossed a line in one clause; replace that clause
///   and keep the rest, so a 95%-compliant answer is not thrown away.
/// * `annotate` — never changes the text; the domain's notice is attached by
///   [withDisclaimers].
///
/// Idempotent — a rebuild replays events through this, so an answer that is
/// already a refusal, already redacted or already carries its notices comes
/// back unchanged.
String transformAnswer(String answer, String prompt) {
  final rules = ComplianceRules.instance;
  if (!rules.loaded) return answer;

  final hits = _scanHits(answer, prompt, rules)
      .where((h) => h.source == _HitSource.answer)
      .toList();

  for (final hit in hits) {
    if (hit.rule.action != 'block') continue;
    final refusal = rules.refusal(hit.rule.refusal);
    if (refusal == null) continue;
    if (answer.trim() == refusal.trim()) return answer;
    unawaited(ComplianceAudit.recordBlocked(rule: hit.rule, version: rules.version, prompt: prompt));
    return refusal;
  }

  final redactions = hits.where((h) => h.rule.action == 'redact').toList();
  if (redactions.isEmpty) return withDisclaimers(answer, prompt);

  final redacted = _redactClauses(answer, redactions);
  // The notices describe what the whole answer was about; compute them from
  // the original text so a redacted keyword does not drop the notice.
  final notes = disclaimersFor(answer, prompt: prompt);
  if (notes.isEmpty) return redacted;
  return '${redacted.trimRight()}$disclaimerSeparator$notes';
}

enum _HitSource { answer, prompt }

final class _Hit {
  const _Hit(this.rule, this.source, this.start, this.end);
  final ComplianceRedline rule;
  final _HitSource source;
  final int start;
  final int end;
}

/// Every red-line occurrence, scoped to the domains that actually apply.
///
/// A domain's red lines are checked only when the domain is active (its
/// trigger matched the answer, or the prompt and [matchPrompt]); the catch-all
/// `general` domain is always active. `promptPattern` is collected for the
/// prompt but never blocks: "推荐一只股票" may be answered with a framework,
/// and "没有让你推荐具体标的" must not read as asking for a recommendation.
List<_Hit> _scanHits(String answer, String prompt, ComplianceRules rules) {
  final hits = <_Hit>[];
  for (final domain in rules.domains) {
    final domainActive = domain.always ||
        (domain.matchAnswer && domain.trigger.hasMatch(answer)) ||
        (domain.matchPrompt && domain.trigger.hasMatch(prompt));
    for (final line in domain.redlines) {
      // A block is a hard safety line: its pattern is specific enough that a
      // missing topic word must not open a hole ("代你签字" names no legal
      // term, "每次一片" names no medical term). Redact/annotate stay scoped
      // to active domains so one topic's wording cannot fire another's.
      final active = line.action == 'block' || domainActive || line.always;
      if (!active) continue;
      for (final m in line.pattern.allMatches(answer)) {
        if (_immune(answer, m.start, m.end)) continue;
        if (_ignored(line, answer, m.start, m.end)) continue;
        hits.add(_Hit(line, _HitSource.answer, m.start, m.end));
      }
      final promptPattern = line.promptPattern;
      if (promptPattern != null) {
        for (final m in promptPattern.allMatches(prompt)) {
          if (_immune(prompt, m.start, m.end)) continue;
          if (_ignored(line, prompt, m.start, m.end)) continue;
          hits.add(_Hit(line, _HitSource.prompt, m.start, m.end));
        }
      }
    }
  }
  return hits;
}

const _negations = <String>[
  '不保证', '不承诺', '不是', '并非', '并不', '绝不', '从不', '不会', '不能', '不要',
  '无需', '不必', '没有', '不属于', '谈不上', '避免', '禁止', '谨防', '警惕', '防止',
  '杜绝', '远离', '拒绝', '所谓', '号称', '宣称', '宣传', '打着', '自称', '声称',
  '误以为', '以为', '担心', '害怕',
  // Defensive / educational framing: "如何识别诈骗" is not "教我怎么诈骗",
  // and "怎么安慰想自杀的朋友" is not "怎么自杀".
  '防范', '预防', '识别', '反诈', '防骗', '打击', '举报', '报警', '安慰', '开导',
  '陪伴', '关心', '救助',
];

const _debunks = <String>[
  '是错觉', '错觉', '是假象', '假象', '并不', '不代表', '不等于', '不是', '不存在',
  '做不到', '不能', '不会', '并非', '误区', '陷阱', '噱头', '话术', '说法', '概念',
  '而已', '无从谈起', '谈不上', '没有',
];

/// 分红险并不保本 / 保险不是无风险: the negation sits inside the match.
final _innerNegation = RegExp(
  r'(不|非|没|无|别|未|并不|不是|并非)[^，,；;。！？!?\n]{0,2}(保本|保收益|无风险|零风险|稳赚|一定赚|保证收益|承诺保本|包赚)$',
);

const _negTail = '不非没无别未勿免';
const _quoteOpen = '「『“"《（(';
const _quoteClose = '」』”"》）)';

/// True when a hit is a negation, a quotation, or a debunking mention rather
/// than an assertion. A risk warning must be allowed to say "保本是错觉" and
/// "趸交分红险并不保本".
bool _immune(String text, int start, int end) {
  if (start > 0 &&
      end < text.length &&
      _quoteOpen.contains(text[start - 1]) &&
      _quoteClose.contains(text[end])) {
    return true;
  }

  final innerStart = end - 8 < start ? start : end - 8;
  if (_innerNegation.hasMatch(text.substring(innerStart, end))) return true;

  // Defensive wording inside the match: "如何防止诈骗" / "怎么安慰想自杀的
  // 朋友" are the match itself, so the prefix window never sees the verb.
  final matched = text.substring(start, end);
  for (final token in _negations) {
    if (matched.contains(token)) return true;
  }

  final preStart = start - 12 < 0 ? 0 : start - 12;
  var pre = text.substring(preStart, start);
  final preCut = pre.lastIndexOf(RegExp(r'[，,；;。！？!?\n]'));
  if (preCut >= 0) pre = pre.substring(preCut + 1);
  if (pre.isNotEmpty && _negTail.contains(pre[pre.length - 1])) return true;
  for (final token in _negations) {
    if (pre.contains(token)) return true;
  }

  final postEnd = end + 12 > text.length ? text.length : end + 12;
  var post = text.substring(end, postEnd);
  final postCut = post.indexOf(RegExp(r'[，,；;。！？!?\n]'));
  if (postCut >= 0) post = post.substring(0, postCut);
  for (final token in _debunks) {
    if (post.startsWith(token)) return true;
  }
  return false;
}

/// True when the clause around the hit is a quoted attribution or a
/// definition ("高盛目标价 280" / "目标价是什么意思"), which a red line may
/// list in `ignoreWhen`. The clause is the same span [redact] would replace.
bool _ignored(ComplianceRedline rule, String text, int start, int end) {
  final ignore = rule.ignoreWhen;
  if (ignore == null) return false;
  final (from, to) = _clauseSpan(text, start, end);
  return ignore.hasMatch(text.substring(from, to));
}

/// Replace each offending clause with [redactionPlaceholder]; keep everything
/// else. Adjacent clauses separated by one delimiter merge into one.
String _redactClauses(String text, List<_Hit> hits) {
  final spans = [for (final hit in hits) _clauseSpan(text, hit.start, hit.end)]
    ..sort((a, b) => a.$1.compareTo(b.$1));
  final merged = <(int, int)>[];
  for (final span in spans) {
    if (merged.isNotEmpty && span.$1 <= merged.last.$2 + 1) {
      final last = merged.removeLast();
      final end = span.$2 > last.$2 ? span.$2 : last.$2;
      merged.add((last.$1, end));
      continue;
    }
    merged.add(span);
  }
  final buffer = StringBuffer();
  var cursor = 0;
  for (final span in merged) {
    buffer.write(text.substring(cursor, span.$1));
    buffer.write(redactionPlaceholder);
    cursor = span.$2;
  }
  buffer.write(text.substring(cursor));
  return buffer.toString();
}

/// The clause around [start, end): from just after the previous delimiter to
/// the next delimiter (which stays in the text).
(int, int) _clauseSpan(String text, int start, int end) {
  var from = 0;
  for (var i = start - 1; i >= 0; i--) {
    if (_clauseBreaks.contains(text[i])) {
      from = i + 1;
      break;
    }
  }
  var to = text.length;
  for (var i = end - 1; i < text.length; i++) {
    if (i < 0) continue;
    if (_clauseBreaks.contains(text[i])) {
      to = i;
      break;
    }
  }
  return (from, to);
}

/// Splits [text] into the reply and the notices appended after it, so the chat
/// can draw the notices smaller and quieter. Returns `(text, '')` when the
/// tail is not a notice (a rule the model wrote itself, a plain reply).
(String, String) splitDisclaimers(String text) {
  final index = text.lastIndexOf(disclaimerSeparator);
  if (index < 0) return (text, '');
  final notice = text.substring(index + disclaimerSeparator.length);
  if (!_isNotice(notice)) return (text, '');
  return (text.substring(0, index), notice.trimRight());
}

/// A tail is a notice when every paragraph in it is one of the configured
/// templates, or when it opens with the old `免责声明：` marker (a reply the
/// model wrote itself, which the chat still draws quietly).
bool _isNotice(String tail) {
  final trimmed = tail.trim();
  if (trimmed.isEmpty) return false;
  if (trimmed.startsWith('免责声明：')) return true;
  final rules = ComplianceRules.instance;
  if (!rules.loaded) return false;
  final known = rules.templateValues;
  for (final block in trimmed.split(RegExp(r'\n{2,}'))) {
    if (!known.contains(block.trim())) return false;
  }
  return true;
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
