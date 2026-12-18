// One Card 的唯一设计 token 源：颜色、字号、间距、布局比例都在这里。
// widget / chart 中不再出现裸颜色、裸字号或裸布局数字；改样式只改本文件。
// 颜色与字号来自 V2 静观版设计稿（历史原型已不再作为规格源）。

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
    required this.bar,
    required this.legendMuted,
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

  /// 历史图表 ⊙ne 值柱子（中灰）。
  final Color bar;

  /// 图例表格「⊙ne值」一行的数值/标签（50% 灰）。
  final Color legendMuted;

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
    bar: Color(0xFFB0B0B0),
    legendMuted: Color(0xFF808080),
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
    bar: Color(0xFFB0B0B0),
    legendMuted: Color(0xFF808080),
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

/// 字号阶梯与数字格式。
abstract final class OneCardText {
  /// 快照列主数值。
  static const double fsDisplay = 48;

  /// 快照列证券代码。
  static const double fsCode = 22;

  /// 状态标签（注意风险 / 关注机会 等）、加载卡片代码。
  static const double fsHeadline = 18;

  /// 证券简称、指标值、消息卡片代码。
  static const double fsLead = 16;

  /// 区块标题、图例表格数值、回落/上升行。
  static const double fsH3 = 15;
  static const double fsBody = 14;

  /// 图例表格标签、更新时间、图表选项与图例。
  static const double fsLabel = 13;
  static const double fsXs = 12;
  static const double fs2xs = 11;
  static const double fs3xs = 10;
  static const double chartLabel = 11;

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

/// 布局比例、间距与图表几何；与 [OneCardPalette]、[OneCardText] 一起构成唯一 token 源。
abstract final class OneCardMetrics {
  // ---- 主卡片左右两列：⊙ne 快照 : ⊙ne 历史 = 2 : 8 ----
  static const int snapshotFlex = 2;
  static const int historyFlex = 8;

  // ---- 左右两列内部上下分区 = 4 : 6（卡片高度自适应，以固定留白形成分区）----
  static const int columnTopFlex = 4;
  static const int columnBottomFlex = 6;
  static const double columnSplitGap = 40;

  // ---- 历史列内部：左（标题/说明/图例）: 右（时间选项/图表）= 15 : 65 ----
  static const int historySideFlex = 15;
  static const int historyChartFlex = 65;

  // ---- 卡片容器 ----
  static const double cardRadius = 12;
  static const double cardPadding = 16;
  static const double cardTopPadding = 14;
  static const double blockVerticalPadding = 6;
  static const double loadingMinHeight = 96;
  static const double dividerWidth = 1;
  static const double columnGap = 8;
  static const double sectionBarWidth = 3;
  static const double sectionBarHeight = 15;
  static const double sectionBarGap = 9;

  // ---- 间距阶梯 ----
  static const double gap2xs = 2;
  static const double gap3xs = 3;
  static const double gapSm = 4;
  static const double gapMd = 6;
  static const double gap = 8;
  static const double gapLg = 10;
  static const double gapXl = 16;
  static const double legendLabelWidth = 70;
  static const double retryHoverWidth = 8;
  static const double retryHoverHeight = 4;

  // ---- 图表几何 ----
  static const double chartHeight = 280;
  static const double chartPadLeft = 28;
  static const double chartPadRight = 60;
  static const double chartPadTop = 8;
  static const double chartPadBottom = 36;
  static const double chartMinPlot = 40;
  static const double chartFallbackWidth = 500;
  static const double chartStrokeHold = 1.1;
  static const double chartStrokePto = 2;
  static const double chartStrokeBase = 1;
  static const double chartStrokeHover = 1;
  static const double chartStrokeBarMin = 0.8;
  static const double chartStrokeBarMax = 5;
  static const double chartEndDotHold = 2;
  static const double chartEndDotPto = 2.5;
  static const double chartHoverDotHold = 2.5;
  static const double chartHoverDotPto = 3;
  static const double chartDash = 3;
  static const double chartDashGap = 3;
  static const double chartHaloStroke = 3;
  static const double chartLabelGap = 13;
  static const double rangeBarSpacing = 12;
  static const double chartRangeBarSpacing = 16;
  static const double rangeBarRunSpacing = 4;
  static const double rangeIndicatorWidth = 2;
  static const double rangeIndicatorPadding = 2;
  static const double chartLegendSpacing = 16;
  static const double chartLegendRunSpacing = 2;
  static const double chartLegendGap = 4;
  static const double chartLegendNoteGap = 2;
  static const double chartBottomGap = 6;
  static const double chartUnnormalizedTopGap = 4;
}
