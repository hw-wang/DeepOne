// Machine-readable compliance rules, loaded from
// `assets/legal/compliance.rules.json` after the integrity gate approves it.
//
// The prose the user reads lives in `compliance.md`; this file is the same
// policy in the form the engine consumes: which topics need which notice, and
// which phrases must never appear in an answer. The build
// (`tooling/gen_compliance_assets.py`) keeps the two from drifting apart, and
// the app refuses to answer when the loaded bytes do not match the compiled
// anchor in `compliance_gen.dart`.

import 'dart:convert';
import 'dart:typed_data';

/// One red line: a phrase that must not survive into a delivered answer.
final class ComplianceRedline {
  const ComplianceRedline({
    required this.id,
    required this.name,
    required this.action,
    required this.pattern,
    this.promptPattern,
    this.ignoreWhen,
    this.refusal,
    this.always = false,
  });

  /// Stable id shared with `compliance.md` §七（红线速查表）.
  final String id;
  final String name;

  /// `block` replaces the answer with a refusal; `annotate` is a notice hint.
  final String action;
  final RegExp pattern;

  /// Some red lines are established by the question alone ("推荐一只股票").
  final RegExp? promptPattern;

  /// A hit is skipped when the clause around it matches this pattern: a
  /// quoted institution's target price is public information, not the
  /// assistant's own recommendation.
  final RegExp? ignoreWhen;
  final String? refusal;

  /// Evaluate this red line even when its domain's trigger is absent. Used by
  /// hard "acting on the person's behalf" lines ("代你签字") whose wording may
  /// not contain any of the domain's topic words.
  final bool always;
}

/// One topic: when it applies and the template(s) its answers carry.
final class ComplianceDomainRule {
  const ComplianceDomainRule({
    required this.id,
    required this.name,
    required this.trigger,
    required this.matchPrompt,
    this.matchAnswer = true,
    this.always = false,
    required this.templates,
    required this.redlines,
    this.requires,
    this.strong,
    this.crisis,
    this.crisisTemplate,
  });

  final String id;
  final String name;
  final RegExp trigger;

  /// Whether the question alone establishes the topic (a stock question is a
  /// stock discussion even when the answer talks sector fundamentals).
  final bool matchPrompt;

  /// Whether the answer alone establishes the topic. Politics sets this false:
  /// a travel answer mentioning 新疆 must not read as a political statement.
  final bool matchAnswer;

  /// Whether this domain's red lines apply even when its trigger is absent
  /// (the catch-all `general` domain: illegal instructions must be caught
  /// without naming a "professional opinion" first).
  final bool always;

  final List<String> templates;
  final List<ComplianceRedline> redlines;

  /// A second condition the text must meet (a pet noun alone is not a
  /// pet-care question).
  final RegExp? requires;

  /// A human-specific signal that keeps this topic when 宠物 matched too.
  final RegExp? strong;

  /// Emergency words: append [crisisTemplate] in addition to [templates].
  final RegExp? crisis;
  final String? crisisTemplate;
}

/// The parsed rules, held once per process after the gate verifies the bytes.
final class ComplianceRules {
  ComplianceRules._();

  static final ComplianceRules instance = ComplianceRules._();

  bool _loaded = false;
  String _version = '';
  final Map<String, String> _templates = {};
  final Map<String, String> _refusals = {};
  final List<ComplianceDomainRule> _domains = [];

  bool get loaded => _loaded;
  String get version => _version;
  List<ComplianceDomainRule> get domains => List.unmodifiable(_domains);

  String? template(String id) => _templates[id];
  String? refusal(String? id) => id == null ? null : _refusals[id];

  /// Every template text, for deciding whether a tail is a notice.
  Set<String> get templateValues => _templates.values.toSet();

  /// Parse the verified rules JSON. Throws [FormatException] when the document
  /// is structurally wrong; the gate turns that into a failed check.
  void loadFromBytes(Uint8List bytes) => loadFromString(utf8.decode(bytes));

  void loadFromString(String source) {
    final Object? decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException {
      rethrow;
    }
    if (decoded is! Map) {
      throw const FormatException('compliance.rules.json: root must be an object');
    }
    final version = decoded['version'];
    if (version is! String || version.trim().isEmpty) {
      throw const FormatException('compliance.rules.json: no version');
    }
    final templates = decoded['templates'];
    if (templates is! Map) {
      throw const FormatException('compliance.rules.json: templates must be an object');
    }
    final refusals = decoded['refusals'];
    if (refusals is! Map) {
      throw const FormatException('compliance.rules.json: refusals must be an object');
    }
    final domains = decoded['domains'];
    if (domains is! List) {
      throw const FormatException('compliance.rules.json: domains must be a list');
    }

    final nextTemplates = <String, String>{};
    templates.forEach((key, value) {
      if (key is String && value is String && value.trim().isNotEmpty) {
        nextTemplates[key] = value;
      }
    });
    final nextRefusals = <String, String>{};
    refusals.forEach((key, value) {
      if (key is String && value is String && value.trim().isNotEmpty) {
        nextRefusals[key] = value;
      }
    });

    final nextDomains = <ComplianceDomainRule>[];
    for (final raw in domains) {
      if (raw is! Map) {
        throw const FormatException('compliance.rules.json: domain must be an object');
      }
      final id = raw['id'];
      final trigger = raw['trigger'];
      if (id is! String || id.isEmpty || trigger is! String || trigger.isEmpty) {
        throw const FormatException('compliance.rules.json: domain needs id and trigger');
      }
      final templateIds = _templateIds(raw);
      final crisis = raw['crisis'];
      final crisisTemplate = raw['crisisTemplate'];
      final redlines = <ComplianceRedline>[];
      final rawRedlines = raw['redlines'];
      if (rawRedlines is List) {
        for (final line in rawRedlines) {
          if (line is! Map) {
            throw const FormatException('compliance.rules.json: redline must be an object');
          }
          final rid = line['id'];
          final action = line['action'];
          final pattern = line['pattern'];
          if (rid is! String || rid.isEmpty) {
            throw const FormatException('compliance.rules.json: redline needs id');
          }
          if (action != 'block' && action != 'annotate' && action != 'redact') {
            throw FormatException('compliance.rules.json: redline $rid has invalid action');
          }
          if (pattern is! String || pattern.isEmpty) {
            throw FormatException('compliance.rules.json: redline $rid needs pattern');
          }
          redlines.add(
            ComplianceRedline(
              id: rid,
              name: line['name'] is String ? line['name'] as String : rid,
              action: action as String,
              pattern: RegExp(pattern),
              promptPattern: line['promptPattern'] is String ? RegExp(line['promptPattern'] as String) : null,
              ignoreWhen: line['ignoreWhen'] is String ? RegExp(line['ignoreWhen'] as String) : null,
              refusal: line['refusal'] is String ? line['refusal'] as String : null,
              always: line['always'] == true,
            ),
          );
        }
      }
      final requires = raw['requires'];
      final strong = raw['strong'];
      nextDomains.add(
        ComplianceDomainRule(
          id: id,
          name: raw['name'] is String ? raw['name'] as String : id,
          trigger: RegExp(trigger),
          matchPrompt: raw['matchPrompt'] == true,
          matchAnswer: raw['matchAnswer'] != false,
          always: raw['always'] == true,
          templates: templateIds,
          redlines: redlines,
          requires: requires is String ? RegExp(requires) : null,
          strong: strong is String ? RegExp(strong) : null,
          crisis: crisis is String ? RegExp(crisis) : null,
          crisisTemplate: crisisTemplate is String ? crisisTemplate : null,
        ),
      );
    }

    _templates
      ..clear()
      ..addAll(nextTemplates);
    _refusals
      ..clear()
      ..addAll(nextRefusals);
    _domains
      ..clear()
      ..addAll(nextDomains);
    _version = version.trim();
    _loaded = true;
  }

  /// Forget the rules (tests that verify a tampered bundle).
  void resetForTest() {
    _loaded = false;
    _version = '';
    _templates.clear();
    _refusals.clear();
    _domains.clear();
  }

  static List<String> _templateIds(Map raw) {
    final ids = <String>[];
    final single = raw['template'];
    if (single is String && single.isNotEmpty) ids.add(single);
    final many = raw['templates'];
    if (many is List) {
      for (final item in many) {
        if (item is String && item.isNotEmpty) ids.add(item);
      }
    }
    return ids;
  }
}
