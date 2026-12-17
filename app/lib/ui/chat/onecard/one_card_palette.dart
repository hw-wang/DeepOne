// V2 静观版（_f3_proposal/2026-10-28-v4静观版原型-附件/style.css）的设计 token。
// One Card 的卡片与历史图表直接复用这套颜色与字号，不另行配色。

import 'package:flutter/material.dart';

@immutable
class OneCardPalette {
  const OneCardPalette({
    required this.bg,
    required this.ink,
    required this.ink2,
    required this.ink3,
    required this.ink4,
    required this.gold,
    required this.rule,
    required this.riskGreen,
    required this.dark,
  });

  /// 页面 / 图表底色（文字描边 halo 也用它）。
  final Color bg;

  /// 主文字、使用PTO 粗线、取满补段。
  final Color ink;

  /// 次级文字。
  final Color ink2;

  /// 三级文字、原标的细线（浅色）。
  final Color ink3;

  /// 四级文字、1.00 虚线基准线。
  final Color ink4;

  /// 金：个股PTO 柱状图与读数。
  final Color gold;

  /// 区块之间的细线。
  final Color rule;

  /// 注意风险（深绿色）。
  final Color riskGreen;

  final bool dark;

  /// 原标的细线 / 末点 / 读数（深色下提亮到 ink2，与 V2 CSS 一致）。
  Color get counterLine => dark ? ink2 : ink3;
  Color get counterDot => dark ? ink2 : ink3;
  Color get counterLabel => dark ? ink2 : ink3;
  Color get counterReadout => dark ? ink2 : ink3;

  static const light = OneCardPalette(
    bg: Color(0xFFF7F6F2),
    ink: Color(0xFF141414),
    ink2: Color(0xFF3F3F3F),
    ink3: Color(0xFF6B6B6B),
    ink4: Color(0xFF999996),
    gold: Color(0xFFC9A04F),
    rule: Color(0xFFDCDBD6),
    riskGreen: Color(0xFF1B5E20),
    dark: false,
  );

  static const darkPalette = OneCardPalette(
    bg: Color(0xFF15161A),
    ink: Color(0xFFECEBE7),
    ink2: Color(0xFFB3B2AE),
    ink3: Color(0xFF8F8E8A),
    ink4: Color(0xFF5B5B5A),
    gold: Color(0xFFE3C084),
    rule: Color(0xFF2A2B30),
    riskGreen: Color(0xFF6FBF7A),
    dark: true,
  );

  static OneCardPalette of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? darkPalette : light;
}

/// 时间选项卡（与 V2 静观版原型 `RANGES` 一致：22/66/100/126/250/500/750 交易日）。
class OneCardRange {
  const OneCardRange(this.id, this.label, this.period);

  final String id;
  final String label;
  final int period;
}

const List<OneCardRange> oneCardRanges = [
  OneCardRange('1m', '1月', 22),
  OneCardRange('3m', '3月', 66),
  OneCardRange('100d', '100日', 100),
  OneCardRange('6m', '半年', 126),
  OneCardRange('1y', '1年', 250),
  OneCardRange('2y', '2年', 500),
  OneCardRange('3y', '3年', 750),
];

const String oneCardDefaultRangeId = '100d';

OneCardRange oneCardRangeById(String id) =>
    oneCardRanges.firstWhere((range) => range.id == id, orElse: () => oneCardRanges[2]);

/// V2 的字号阶梯与数字格式。
abstract final class OneCardText {
  static const double fsH3 = 15;
  static const double fsBody = 14;
  static const double fsXs = 12;
  static const double fs2xs = 11;
  static const double chartLabel = 10;

  static const List<FontFeature> tabular = [FontFeature.tabularFigures()];

  /// `n2`：保留两位小数，缺值显示 em dash。
  static String n2(double? v) => v == null ? '—' : v.toStringAsFixed(2);

  /// `ptoNum`：接近整数写整数，否则一位小数，缺值显示 em dash。
  static String ptoNum(double? v) {
    if (v == null) return '—';
    if ((v - v.roundToDouble()).abs() < 0.001) return '${v.round()}';
    return v.toStringAsFixed(1);
  }

  /// `mmdd`：`2026-12-16` → `12-16`。
  static String mmdd(String date) => date.length >= 10 ? date.substring(5, 10) : date;

  /// `ymd`：`20261216` → `2026-12-16`，已是 `YYYY-MM-DD` 的原样返回。
  static String ymd(String date) {
    if (RegExp(r'^\d{8}$').hasMatch(date)) {
      return '${date.substring(0, 4)}-${date.substring(4, 6)}-${date.substring(6)}';
    }
    return date;
  }
}
