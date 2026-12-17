// `one_card` 模型指令：模型只输出代码块
//
//   ```one_card
//   {"type":"one_card","code":"600519","market":"SH"}
//   ```
//
// 前端校验后只信任 `code` + `market`，去拉 `/api/one-card` 与 `/api/one-history`；
// 不合法（type 不对、市场不在枚举内、代码格式不符）就返回 null，由渲染层丢弃。

import 'dart:convert';

/// 一个通过校验的 One Card 指令。
class OneCardRequest {
  const OneCardRequest({required this.code, required this.market});

  final String code;
  final String market;

  /// 接口使用的 ts_code，如 `600519.SH`。
  String get symbol => '$code.$market';

  String get key => symbol;

  @override
  bool operator ==(Object other) => other is OneCardRequest && other.code == code && other.market == market;

  @override
  int get hashCode => Object.hash(code, market);

  @override
  String toString() => 'OneCardRequest($symbol)';
}

const Set<String> oneCardMarkets = {'SH', 'SZ', 'BJ', 'HK', 'US'};

final RegExp _aShareCode = RegExp(r'^\d{6}$');
final RegExp _hkCode = RegExp(r'^\d{1,5}$');
final RegExp _usCode = RegExp(r'^[A-Z][A-Z0-9.\-]{0,9}$');

/// 解析 `one_card` 代码块里的 JSON。不合法返回 null。
OneCardRequest? parseOneCardInstruction(String source) {
  final raw = source.trim();
  if (raw.isEmpty) return null;
  Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } on FormatException {
    return null;
  }
  if (decoded is! Map<String, dynamic>) return null;
  if (decoded['type'] != 'one_card') return null;
  final market = (decoded['market'] is String ? decoded['market'] as String : '').trim().toUpperCase();
  var code = (decoded['code'] is String ? decoded['code'] as String : '').trim().toUpperCase();
  if (code.isEmpty || !oneCardMarkets.contains(market)) return null;
  if (market == 'SH' || market == 'SZ' || market == 'BJ') {
    if (!_aShareCode.hasMatch(code)) return null;
  } else if (market == 'HK') {
    if (!_hkCode.hasMatch(code)) return null;
    code = code.padLeft(5, '0');
  } else {
    if (!_usCode.hasMatch(code)) return null;
  }
  return OneCardRequest(code: code, market: market);
}

final RegExp _oneCardFence = RegExp(
  r'^[ \t]*```+[ \t]*one_card[ \t]*\r?\n([\s\S]*?)^[ \t]*```+[ \t]*(?:\r?\n|$)',
  multiLine: true,
);

/// 去掉重复的 `one_card` 代码块（相同 code + market 只保留第一个）。
String dedupeOneCardBlocks(String markdown) {
  if (!markdown.contains('one_card')) return markdown;
  final seen = <String>{};
  return markdown.replaceAllMapped(_oneCardFence, (match) {
    final request = parseOneCardInstruction(match.group(1) ?? '');
    if (request == null) return match.group(0)!;
    if (seen.add(request.key)) return match.group(0)!;
    return '';
  });
}
