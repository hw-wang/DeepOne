// One Card 第三列：⊙ne 历史「个股模拟」图（平板版）。
//
// 颜色 / 字号 / 间距 / 几何全部取自 `one_card_palette.dart` 的 token：
// - 金色粗线 = ⊙ne拟合净值，黑色细线 = 原标的净值，中灰柱 = ⊙ne值（右轴 0–100）
// - 灰色虚线 = 1.00 基准线（左侧标 1.00），不画 Y 轴刻度
// - 横轴起止日期；图例在左侧说明栏（表格式，随 hover 更新）
// - 柱子不画「取满到 100」的补段
// - 时间选项卡下方说明：若减仓，盘中价；若加仓，收盘价

import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'one_card_models.dart';
import 'one_card_palette.dart';

TextStyle _chartTextStyle({
  required double size,
  required Color color,
  FontWeight? weight,
  String? fontFamily,
  List<String>? fontFamilyFallback,
}) => TextStyle(
  fontSize: size,
  color: color,
  fontWeight: weight,
  height: 1.0,
  fontFamily: fontFamily,
  fontFamilyFallback: fontFamilyFallback,
  fontFeatures: OneCardText.tabular,
);

class OneCardChart extends StatefulWidget {
  const OneCardChart({
    super.key,
    required this.history,
    required this.rangeId,
    required this.onRangeChanged,
    this.loading = false,
    this.error,
    this.hideControls = false,  // 隐藏时间选择器和图例
    this.onHoverIndexChanged,
  });

  /// 当前区间的历史数据；首次加载或切区间取数中为 null。
  final OneHistoryData? history;
  final String rangeId;
  final ValueChanged<String> onRangeChanged;
  final bool loading;

  /// 历史取数失败时的提示（卡片其余列仍正常显示）。
  final String? error;

  /// 隐藏控制部分（时间选择器、图例、说明），只显示图表
  final bool hideControls;

  /// 悬停/按住的数据点下标变化时回调（null = 离开）。
  /// 新布局的外部图例表格靠它跟随 hover 更新。
  final ValueChanged<int?>? onHoverIndexChanged;

  @override
  State<OneCardChart> createState() => _OneCardChartState();
}

class _OneCardChartState extends State<OneCardChart> {
  int? _hoverIndex;
  double _width = 500;

  int? _indexAt(double dx) {
    final data = widget.history?.data;
    if (data == null || data.isEmpty) return null;
    final pw = math.max(1.0, _width - OneCardMetrics.chartPadLeft - OneCardMetrics.chartPadRight);
    final t = ((dx - OneCardMetrics.chartPadLeft) / pw).clamp(0.0, 1.0);
    if (data.length == 1) return 0;
    return (t * (data.length - 1)).round();
  }

  void _setHover(double dx) {
    final index = _indexAt(dx);
    if (index != _hoverIndex) {
      setState(() => _hoverIndex = index);
      widget.onHoverIndexChanged?.call(index);
    }
  }

  void _clearHover() {
    if (_hoverIndex != null) {
      setState(() => _hoverIndex = null);
      widget.onHoverIndexChanged?.call(null);
    }
  }

  @override
  void didUpdateWidget(covariant OneCardChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.rangeId != widget.rangeId || oldWidget.history?.snapshotId != widget.history?.snapshotId) {
      _hoverIndex = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = OneCardPalette.of(context);
    final themeText = Theme.of(context).textTheme.bodyMedium;
    final history = widget.history;
    final points = history?.data ?? const <OneHistoryPoint>[];
    final hover = _hoverIndex != null && points.isNotEmpty ? _hoverIndex!.clamp(0, points.length - 1) : null;

    // 如果 hideControls=true，只渲染图表
    if (widget.hideControls) {
      if (history == null) {
        return SizedBox(
          height: OneCardMetrics.chartHeight,
          child: Center(
            child: Text(
              widget.error ?? (widget.loading ? '取数中…' : '暂无历史数据'),
              style: TextStyle(fontSize: OneCardText.fsXs, color: palette.ink3),
            ),
          ),
        );
      }
      if (points.isEmpty) {
        return SizedBox(
          height: OneCardMetrics.chartHeight,
          child: Center(
            child: Text(
              '暂无历史数据',
              style: TextStyle(fontSize: OneCardText.fsXs, color: palette.ink3),
            ),
          ),
        );
      }
      // 只渲染图表
      return LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth.isFinite && constraints.maxWidth > 0
              ? constraints.maxWidth
              : OneCardMetrics.chartFallbackWidth;
          _width = width;
          return MouseRegion(
            cursor: SystemMouseCursors.precise,
            onHover: (event) => _setHover(event.localPosition.dx),
            onExit: (_) => _clearHover(),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => _setHover(d.localPosition.dx),
              onTapUp: (_) => _clearHover(),
              onTapCancel: _clearHover,
              onHorizontalDragStart: (d) => _setHover(d.localPosition.dx),
              onHorizontalDragUpdate: (d) => _setHover(d.localPosition.dx),
              onHorizontalDragEnd: (_) => _clearHover(),
              onHorizontalDragCancel: _clearHover,
              child: CustomPaint(
                size: Size(width, OneCardMetrics.chartHeight),
                painter: _ChartPainter(
                  points: points,
                  palette: palette,
                  hoverIndex: hover,
                  fontFamily: themeText?.fontFamily,
                  fontFamilyFallback: themeText?.fontFamilyFallback,
                ),
              ),
            ),
          );
        },
      );
    }

    // 完整版本（包含控制）
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _rangeBar(palette),
        const SizedBox(height: OneCardMetrics.chartLegendGap),
        if (history != null && points.isNotEmpty) ...[
          _LegendRow(palette: palette, point: points[hover ?? points.length - 1], latest: hover == null),
          const SizedBox(height: OneCardMetrics.chartLegendNoteGap),
          // 说明文字在图例下方，小字灰色
          Text(
            '⊙ne拟合：若减仓，盘中价；若加仓，收盘价',
            style: TextStyle(fontSize: OneCardText.fs3xs, color: palette.ink4, height: 1.3),
          ),
        ],
        const SizedBox(height: OneCardMetrics.chartBottomGap),
        if (history == null)
          SizedBox(
            height: OneCardMetrics.chartHeight,
            child: Center(
              child: Text(
                widget.error ?? (widget.loading ? '取数中…' : '暂无历史数据'),
                style: TextStyle(fontSize: OneCardText.fsXs, color: palette.ink3),
              ),
            ),
          )
        else if (points.isEmpty)
          SizedBox(
            height: OneCardMetrics.chartHeight,
            child: Center(
              child: Text(
                '暂无历史数据',
                style: TextStyle(fontSize: OneCardText.fsXs, color: palette.ink3),
              ),
            ),
          )
        else ...[
          LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth.isFinite && constraints.maxWidth > 0
                  ? constraints.maxWidth
                  : OneCardMetrics.chartFallbackWidth;
              _width = width;
              return MouseRegion(
                cursor: SystemMouseCursors.precise,
                onHover: (event) => _setHover(event.localPosition.dx),
                onExit: (_) => _clearHover(),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) => _setHover(d.localPosition.dx),
                  onTapUp: (_) => _clearHover(),
                  onTapCancel: _clearHover,
                  onHorizontalDragStart: (d) => _setHover(d.localPosition.dx),
                  onHorizontalDragUpdate: (d) => _setHover(d.localPosition.dx),
                  onHorizontalDragEnd: (_) => _clearHover(),
                  onHorizontalDragCancel: _clearHover,
                  child: CustomPaint(
                    size: Size(width, OneCardMetrics.chartHeight),
                    painter: _ChartPainter(
                      points: points,
                      palette: palette,
                      hoverIndex: hover,
                      fontFamily: themeText?.fontFamily,
                      fontFamilyFallback: themeText?.fontFamilyFallback,
                    ),
                  ),
                ),
              );
            },
          ),
          if (_bothUnnormalized(points))
            Padding(
              padding: const EdgeInsets.only(top: OneCardMetrics.chartUnnormalizedTopGap),
              child: Text(
                '基准值为 0，无法归一化',
                style: TextStyle(fontSize: OneCardText.fs2xs, color: palette.ink4),
              ),
            ),
        ],
      ],
    );
  }

  bool _bothUnnormalized(List<OneHistoryPoint> points) =>
      !_normalize([for (final p in points) p.ptoNav]).valid &&
      !_normalize([for (final p in points) p.baselineNav]).valid;

  Widget _rangeBar(OneCardPalette palette) {
    return Wrap(
      spacing: OneCardMetrics.chartRangeBarSpacing,
      runSpacing: OneCardMetrics.rangeBarRunSpacing,
      children: [
        for (final range in oneCardRanges)
          Semantics(
            button: true,
            selected: range.id == widget.rangeId,
            label: range.label,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => widget.onRangeChanged(range.id),
              child: Container(
                padding: const EdgeInsets.only(bottom: OneCardMetrics.rangeIndicatorPadding),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: range.id == widget.rangeId ? palette.ink : Colors.transparent,
                      width: OneCardMetrics.rangeIndicatorWidth,
                    ),
                  ),
                ),
                child: Text(
                  range.label,
                  style: TextStyle(
                    fontSize: OneCardText.fsLabel,
                    height: 1.3,
                    color: range.id == widget.rangeId ? palette.ink : palette.ink3,
                    fontWeight: range.id == widget.rangeId ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// 图表下方一行图例（V2 静观版原始样式）：
///   最新 12-17  ⊙ne拟合 1.05  原标的 0.98  ⊙ne 20%
class _LegendRow extends StatelessWidget {
  const _LegendRow({required this.palette, required this.point, required this.latest});

  final OneCardPalette palette;
  final OneHistoryPoint point;
  final bool latest;

  @override
  Widget build(BuildContext context) {
    final base = TextStyle(fontSize: OneCardText.fsLabel, height: 1.4, fontFeatures: OneCardText.tabular);
    return Wrap(
      spacing: OneCardMetrics.chartLegendSpacing,
      runSpacing: OneCardMetrics.chartLegendRunSpacing,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          latest ? '最新 ${OneCardText.mmdd(point.date)}' : OneCardText.mmdd(point.date),
          style: base.copyWith(color: palette.ink2, fontWeight: FontWeight.w600),
        ),
        Text(
          '⊙ne拟合 ${OneCardText.n2(point.ptoNav)}',
          style: base.copyWith(color: palette.ink, fontWeight: FontWeight.w600),
        ),
        Text(
          '原标的 ${OneCardText.n2(point.baselineNav)}',
          style: base.copyWith(color: palette.counterReadout, fontWeight: FontWeight.w500),
        ),
        Text(
          '⊙ne ${OneCardText.ptoNum(point.ptoPercentile)}%',
          style: base.copyWith(color: palette.gold, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}

class _Normalized {
  const _Normalized(this.values, this.valid);

  final List<double?> values;
  final bool valid;
}

_Normalized _normalize(List<double?> raw) {
  double? base;
  for (final value in raw) {
    if (value != null) {
      base = value;
      break;
    }
  }
  if (base == null || base == 0) {
    return _Normalized(List<double?>.filled(raw.length, null), false);
  }
  return _Normalized([for (final value in raw) value == null ? null : value / base], true);
}

class _ChartPainter extends CustomPainter {
  _ChartPainter({
    required this.points,
    required this.palette,
    required this.hoverIndex,
    this.fontFamily,
    this.fontFamilyFallback,
  });

  final List<OneHistoryPoint> points;
  final OneCardPalette palette;
  final int? hoverIndex;
  final String? fontFamily;
  final List<String>? fontFamilyFallback;


  @override
  void paint(Canvas canvas, Size size) {
    final n = points.length;
    if (n == 0) return;
    final w = size.width;
    final h = size.height;
    const left = OneCardMetrics.chartPadLeft;
    const right = OneCardMetrics.chartPadRight;
    const top = OneCardMetrics.chartPadTop;
    const bottom = OneCardMetrics.chartPadBottom;
    final pw = math.max(OneCardMetrics.chartMinPlot, w - left - right);
    final ph = math.max(OneCardMetrics.chartMinPlot, h - top - bottom);
    final denom = math.max(1, n - 1);
    double xAt(int i) => left + i / denom * pw;

    final pto = _normalize([for (final p in points) p.ptoNav]);
    final hold = _normalize([for (final p in points) p.baselineNav]);
    final p = pto.values;
    final hl = hold.values;
    final v = [for (final p in points) p.ptoPercentile];

    // 纵轴范围：两条净值线 + 1.00 基准，上下留 8% 余量（与 simChart 一致）。
    double lo = 1.0, hi = 1.0;
    var seen = false;
    for (final value in [...p, ...hl]) {
      if (value == null || !value.isFinite) continue;
      if (!seen) {
        lo = hi = value;
        seen = true;
      } else {
        lo = math.min(lo, value);
        hi = math.max(hi, value);
      }
    }
    if (!seen) {
      lo = 0.8;
      hi = 1.2;
    }
    final pad = (hi - lo) * 0.08 == 0 ? 0.02 : (hi - lo) * 0.08;
    lo -= pad;
    hi += pad;

    double yAt(double value) => top + ph - (value - lo) / (hi - lo) * ph;
    double yRight(double value) => top + ph - value / 100.0 * ph;

    // 柱子（个股PTO 0–100，右轴）；不画取满补段。中灰色
    final dense = n > 60;
    final bw = math.max(
      OneCardMetrics.chartStrokeBarMin,
      math.min(OneCardMetrics.chartStrokeBarMax, pw / n * (dense ? 0.75 : 0.55)),
    );
    final barPaint = Paint()..color = palette.bar;
    final bottomY = top + ph;
    for (var i = 0; i < n; i++) {
      final raw = v[i];
      if (raw == null) continue;
      final value = raw.clamp(0.0, 100.0);
      final y = yRight(value);
      final bx = xAt(i) - bw / 2;
      canvas.drawRect(Rect.fromLTRB(bx, y, bx + bw, bottomY), barPaint);
    }

    // 1.00 虚线基准线。
    final xe = xAt(n - 1);
    final baseY = yAt(1.0);
    final dashPaint = Paint()
      ..color = palette.ink4
      ..strokeWidth = OneCardMetrics.chartStrokeBase
      ..style = PaintingStyle.stroke;
    _drawDashed(
      canvas,
      left,
      xe,
      baseY,
      dashPaint,
      OneCardMetrics.chartDash,
      OneCardMetrics.chartDashGap,
    );

    // 两条净值线：黑色细线（原标的）/ 金色粗线（⊙ne拟合）。
    if (hold.valid) {
      canvas.drawPath(
        _linePath(hl, xAt, yAt),
        Paint()
          ..color = palette.ink
          ..strokeWidth = OneCardMetrics.chartStrokeHold
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round,
      );
    }
    if (pto.valid) {
      canvas.drawPath(
        _linePath(p, xAt, yAt),
        Paint()
          ..color = palette.gold
          ..strokeWidth = OneCardMetrics.chartStrokePto
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round,
      );
    }

    final labelStyle = _chartTextStyle(
      size: OneCardText.chartLabel,
      color: palette.ink4,
      fontFamily: fontFamily,
      fontFamilyFallback: fontFamilyFallback,
    );

    // 末端点 + 末端标签（直接标在线尾，上面那条放上、下面那条放下）。
    final last = _lastValidIndex(p, hl);
    if (last != null) {
      final endX = xAt(last);
      final yp = p[last] == null ? null : yAt(p[last]!);
      final yh = hl[last] == null ? null : yAt(hl[last]!);
      if (yh != null && hold.valid) {
        canvas.drawCircle(
          Offset(endX, yh),
          OneCardMetrics.chartEndDotHold,
          Paint()..color = palette.ink,
        );
      }
      if (yp != null && pto.valid) {
        canvas.drawCircle(
          Offset(endX, yp),
          OneCardMetrics.chartEndDotPto,
          Paint()..color = palette.gold,
        );
      }
    }

    // 1.00 基准标注（左侧）。
    _drawText(canvas, '1.00', left - 5, baseY, labelStyle, align: _TextAlign.right, centerY: true);

    // 横轴起止日期。
    _drawText(
      canvas,
      OneCardText.ymd(points.first.date),
      left,
      h - 3,
      labelStyle,
      align: _TextAlign.left,
      centerY: false,
      fromBottom: true,
    );
    _drawText(
      canvas,
      OneCardText.ymd(points.last.date),
      xe,
      h - 3,
      labelStyle,
      align: _TextAlign.right,
      centerY: false,
      fromBottom: true,
    );

    // 按住/悬停：细竖线 + 两条线上的点。
    final hover = hoverIndex;
    if (hover != null && hover >= 0 && hover < n) {
      final hx = xAt(hover);
      canvas.drawLine(
        Offset(hx, top),
        Offset(hx, bottomY),
        Paint()
          ..color = palette.ink2
          ..strokeWidth = OneCardMetrics.chartStrokeHover,
      );
      final hp = p[hover];
      final hh = hl[hover];
      if (hh != null && hold.valid) {
        canvas.drawCircle(
          Offset(hx, yAt(hh)),
          OneCardMetrics.chartHoverDotHold,
          Paint()..color = palette.ink,
        );
      }
      if (hp != null && pto.valid) {
        canvas.drawCircle(
          Offset(hx, yAt(hp)),
          OneCardMetrics.chartHoverDotPto,
          Paint()..color = palette.gold,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _ChartPainter oldDelegate) {
    return oldDelegate.points != points ||
        oldDelegate.palette != palette ||
        oldDelegate.hoverIndex != hoverIndex ||
        oldDelegate.fontFamily != fontFamily ||
        oldDelegate.fontFamilyFallback != fontFamilyFallback;
  }
}

int? _lastValidIndex(List<double?> p, List<double?> hl) {
  for (var i = p.length - 1; i >= 0; i--) {
    if (p[i] != null || hl[i] != null) return i;
  }
  return null;
}

Path _linePath(List<double?> points, double Function(int) xAt, double Function(double) yAt) {
  final path = Path();
  var started = false;
  for (var i = 0; i < points.length; i++) {
    final value = points[i];
    if (value == null || !value.isFinite) {
      started = false;
      continue;
    }
    final x = xAt(i);
    final y = yAt(value);
    if (!started) {
      path.moveTo(x, y);
      started = true;
    } else {
      path.lineTo(x, y);
    }
  }
  return path;
}

void _drawDashed(Canvas canvas, double x1, double x2, double y, Paint paint, double dash, double gap) {
  var x = x1;
  while (x < x2) {
    final end = math.min(x + dash, x2);
    canvas.drawLine(Offset(x, y), Offset(end, y), paint);
    x += dash + gap;
  }
}

enum _TextAlign { left, center, right }

void _drawText(
  Canvas canvas,
  String text,
  double x,
  double y,
  TextStyle style, {
  _TextAlign align = _TextAlign.left,
  Color? halo,
  bool centerY = false,
  bool fromBottom = false,
}) {
  if (text.isEmpty) return;
  final tp = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    maxLines: 1,
  )..layout();
  var dx = x;
  if (align == _TextAlign.center) dx = x - tp.width / 2;
  if (align == _TextAlign.right) dx = x - tp.width;
  final dy = centerY ? y - tp.height / 2 : (fromBottom ? y - tp.height : y);
  if (halo != null) {
    final haloStyle = style.copyWith(
      foreground: Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = OneCardMetrics.chartHaloStroke
        ..strokeJoin = StrokeJoin.round
        ..color = halo,
    );
    final haloPainter = TextPainter(
      text: TextSpan(text: text, style: haloStyle),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    haloPainter.paint(canvas, Offset(dx, dy));
  }
  tp.paint(canvas, Offset(dx, dy));
}
