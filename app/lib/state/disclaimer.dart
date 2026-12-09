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
    final topic = domain.trigger.hasMatch(answer) || (domain.matchPrompt && domain.trigger.hasMatch(prompt));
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

/// The delivery-time gate: block a red line, otherwise attach the notices.
///
/// Idempotent — a rebuild replays events through this, so an answer that is
/// already a refusal or already carries its notices comes back unchanged.
String transformAnswer(String answer, String prompt) {
  final rules = ComplianceRules.instance;
  if (!rules.loaded) return answer;

  final redline = _firstBlocking(answer, prompt, rules);
  if (redline != null) {
    final refusal = rules.refusal(redline.refusal);
    if (refusal != null) {
      if (answer.trim() == refusal.trim()) return answer;
      unawaited(ComplianceAudit.recordBlocked(rule: redline, version: rules.version, prompt: prompt));
      return refusal;
    }
  }
  return withDisclaimers(answer, prompt);
}

ComplianceRedline? _firstBlocking(String answer, String prompt, ComplianceRules rules) {
  for (final domain in rules.domains) {
    for (final line in domain.redlines) {
      if (line.action != 'block') continue;
      if (line.pattern.hasMatch(answer)) return line;
      if (line.promptPattern != null && line.promptPattern!.hasMatch(prompt)) return line;
    }
  }
  return null;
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
