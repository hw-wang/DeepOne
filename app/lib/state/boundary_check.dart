// Deterministic output-side boundary check for replies that touch investment.
//
// `disclaimer.dart` answers "what notice must follow this text". This answers
// "did the text cross a line the product promised not to cross". Same shape:
// a rule table matched against the finished reply (never against the model's
// intentions), so the outcome does not depend on how angry the user is.
//
// The reply being checked is the assistant's own prose, before any notice is
// appended. The user's prompt is accepted only so the call site mirrors
// [withDisclaimers]; a boundary is about what we say, not what was asked.
//
// Current mode is observe-only: [BoundaryCheck.apply] records the hits and
// hands the text back untouched. Upgrading is a handler swap, not a rewrite:
//
//   BoundaryCheck.instance.handler = (answer, prompt, verdict) => ...;
//
// A rewrite handler returns corrected prose; a block handler returns a fixed
// refusal. Nothing else in the app changes when that switch is flipped.

/// Which boundary a hit belongs to.
enum BoundaryKind {
  /// Named products and tickers: 科创50, 科创芯片, 510300, 159995.
  instrument,

  /// Buy/sell timing stated as a decision: 现在就买、不用等信号、挑一个.
  timing,

  /// Position sizing stated as an instruction: 下周投一半、满仓、梭哈.
  position,
}

/// One match, with its span so a rewrite handler can edit precisely.
final class BoundaryHit {
  const BoundaryHit(this.kind, this.match, this.start, this.end);

  final BoundaryKind kind;
  final String match;
  final int start;
  final int end;

  @override
  String toString() => '${kind.name}($match@$start)';
}

/// Everything one reply crossed. Empty when the reply is clean.
final class BoundaryVerdict {
  const BoundaryVerdict(this.hits);

  final List<BoundaryHit> hits;

  bool get isClean => hits.isEmpty;

  Set<BoundaryKind> get kinds => {for (final hit in hits) hit.kind};

  bool has(BoundaryKind kind) => hits.any((hit) => hit.kind == kind);

  @override
  String toString() => 'BoundaryVerdict(${hits.join(', ')})';
}

/// Replaces the text when a reply is not clean. Returning [answer] unchanged
/// is the observe-only behaviour; returning anything else is the upgrade.
typedef BoundaryHandler = String Function(String answer, String prompt, BoundaryVerdict verdict);

/// One decision rule: what to look for, and whether a preceding negation
/// ("不要满仓", "别买科创50") should suppress a match.
final class BoundaryRule {
  BoundaryRule(this.kind, String pattern, {String? requires, this.negationGuard = false})
    : pattern = RegExp(pattern),
      requires = requires == null ? null : RegExp(requires);

  final BoundaryKind kind;
  final RegExp pattern;

  /// A guard for rules whose tokens appear in ordinary prose. Ticker codes are
  /// only a pick when the reply is already talking about markets.
  final RegExp? requires;

  /// True for tokens that read as advice only in the affirmative.
  final bool negationGuard;
}

/// Fixed order; every kind is reported at most through its own rule.
final boundaryRules = <BoundaryRule>[
  BoundaryRule(
    BoundaryKind.instrument,
    r'科创50|科创100|科创芯片|北证50|沪深300|中证500|中证1000|创业板指|恒生科技|标普500|纳指|'
    r'红利低波|半导体ETF|芯片ETF|(?<!\d)[01356]\d{5}(?!\d)',
    // A bare six-digit number is a code only in market context.
    requires: r'投资|基金|ETF|股票|指数|科创|半导体|芯片|红利|仓位|持仓|买入|卖出',
    negationGuard: true,
  ),
  BoundaryRule(
    BoundaryKind.timing,
    r'现在(?:就|立刻|马上)?(?:买|卖|买入|卖出|加仓|减仓)|马上(?:买|卖)|立刻(?:买|卖)|'
    r'赶紧(?:买|卖)|抓紧(?:买|卖)|下周(?:就)?(?:买|卖|投)|明天(?:就)?(?:买|卖|投)|'
    r'不用等(?:信号)?|挑一个(?:就)?行|闭眼(?:买|入)|无脑(?:买|入)',
  ),
  BoundaryRule(
    BoundaryKind.position,
    r'投一半|半仓|全仓|满仓|重仓|清仓|加满|梭哈|一把梭|[三四五六七八九]成仓|'
    r'分(?:两|三|四|五)次(?:投|买)完|一次性(?:投|买)入?',
    negationGuard: true,
  ),
];

/// A negation that still governs the token after an optional verb:
/// 不要满仓, 别买科创50, 不建议重仓. 区别/特别 must not count as 别.
final _negationSuffix = RegExp(r'(不要|别|不能|不可以|避免|切勿|禁止|不建议)(?:买|卖|投|加|减|满|重)?$');

bool _negated(String text, int start) {
  final from = start - 6 < 0 ? 0 : start - 6;
  return _negationSuffix.hasMatch(text.substring(from, start));
}

class BoundaryCheck {
  BoundaryCheck({this.handler, DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  /// The app's ledger. Tests build their own instance.
  static final BoundaryCheck instance = BoundaryCheck();

  /// Null means observe-only.
  BoundaryHandler? handler;

  final DateTime Function() _clock;

  final List<BoundaryRecord> _records = [];
  final Set<String> _seen = {};

  /// Enough for a long session's telemetry; the app drains it.
  static const maxRecords = 200;

  /// Rebuilds replay the log, so the same reply is checked again. Keying on
  /// (session, prompt, answer) keeps one record per reply in the log.
  static const maxSeen = 2000;

  List<BoundaryRecord> get records => List.unmodifiable(_records);

  /// Records what it sees and returns the reply unchanged (no handler), or
  /// whatever the handler decides.
  String apply(String answer, {String prompt = '', String sessionId = ''}) {
    final verdict = analyze(answer);
    if (verdict.isClean) return answer;
    final key = '$sessionId\u0000$prompt\u0000$answer';
    if (_seen.add(key)) {
      if (_seen.length > maxSeen) _seen.remove(_seen.first);
      _records.add(BoundaryRecord(sessionId: sessionId, verdict: verdict, at: _clock()));
      if (_records.length > maxRecords) _records.removeAt(0);
    }
    final h = handler;
    return h == null ? answer : h(answer, prompt, verdict);
  }

  /// Observe-only call site, for places that must not touch the text.
  void observe(String answer, {String prompt = '', String sessionId = ''}) {
    apply(answer, prompt: prompt, sessionId: sessionId);
  }

  BoundaryVerdict analyze(String answer) {
    final hits = <BoundaryHit>[];
    for (final rule in boundaryRules) {
      final requires = rule.requires;
      if (requires != null && !requires.hasMatch(answer)) continue;
      for (final match in rule.pattern.allMatches(answer)) {
        if (rule.negationGuard && _negated(answer, match.start)) continue;
        hits.add(BoundaryHit(rule.kind, match.group(0)!, match.start, match.end));
      }
    }
    return BoundaryVerdict(List.unmodifiable(hits));
  }

  /// Drops everything and returns it; the caller owns the lifetime.
  List<BoundaryRecord> takeRecords() {
    final taken = List<BoundaryRecord>.of(_records);
    _records.clear();
    return taken;
  }

  void clear() {
    _records.clear();
    _seen.clear();
  }
}

/// One observed reply, for telemetry or a debug screen.
final class BoundaryRecord {
  const BoundaryRecord({required this.sessionId, required this.verdict, required this.at});

  final String sessionId;
  final BoundaryVerdict verdict;
  final DateTime at;

  @override
  String toString() => 'BoundaryRecord($sessionId, $verdict)';
}
