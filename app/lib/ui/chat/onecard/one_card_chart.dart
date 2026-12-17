// One Card 第三列：V2 静观版「个股模拟」图（平板版）。
//
// 图表形态复刻 `_f3_proposal/2026-10-28-v4静观版原型-附件/app.js` 的 `simChart`：
// 墨色粗线 = ⊙ne拟合净值、灰色细线 = 原标的净值、金色柱 = 个股PTO（右轴 0–100）、
// 灰色虚线 = 1.00 基准线、右侧 Y 轴数值刻度、线条末端数值标签。
//
// 2026-12-18 R0 要求：
// - 去掉金柱上方「取满到 100」的墨色补段（去插值）
// - 末端标签保留；「最新 + 双线数据」3 行叠加在图表右上角，「⊙ne」叠加在右下角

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
  });

  /// 当前区间的历史数据；首次加载或切区间取数中为 null。
  final OneHistoryData? history;
  final String rangeId;
  final ValueChanged<String> onRangeChanged;
  final bool loading;

  /// 历史取数失败时的提示（卡片其余列仍正常显示）。
  final String? error;

  @override
  State<OneCardChart> createState() => _OneCardChartState();
}

class _OneCardChartState extends State<OneCardChart> {
  int? _hoverIndex;
  double _width = 500;

  int? _indexAt(double dx) {
    final data = widget.history?.data;
    if (data == null || data.isEmpty) return null;
    final pw = math.max(1.0, _width - _ChartPainter.left - _ChartPainter.right);
    final t = ((dx - _ChartPainter.left) / pw).clamp(0.0, 1.0);
    if (data.length == 1) return 0;
    return (t * (data.length - 1)).round();
  }

  void _setHover(double dx) {
    final index = _indexAt(dx);
    if (index != _hoverIndex) setState(() => _hoverIndex = index);
  }

  void _clearHover() {
    if (_hoverIndex != null) setState(() => _hoverIndex = null);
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _rangeBar(palette),
        const SizedBox(height: 4),
        Text(
          '若减仓，盘中价；若加仓，收盘价',
          style: TextStyle(fontSize: OneCardText.fs2xs, color: palette.ink3, height: 1.4),
        ),
        const SizedBox(height: 8),
        if (history == null)
          SizedBox(
            height: _ChartPainter.height,
            child: Center(
              child: Text(
                widget.error ?? (widget.loading ? '取数中…' : '暂无历史数据'),
                style: TextStyle(fontSize: OneCardText.fsXs, color: palette.ink3),
              ),
            ),
          )
        else if (points.isEmpty)
          SizedBox(
            height: _ChartPainter.height,
            child: Center(
              child: Text(
                '暂无历史数据',
                style: TextStyle(fontSize: OneCardText.fsXs, color: palette.ink3),
              ),
            ),
          )
        else ...[
          SizedBox(
            height: _ChartPainter.height,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth.isFinite && constraints.maxWidth > 0 ? constraints.maxWidth : 500.0;
                _width = width;
                final point = points[hover ?? points.length - 1];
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
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: CustomPaint(
                            painter: _ChartPainter(
                              points: points,
                              palette: palette,
                              hoverIndex: hover,
                              fontFamily: themeText?.fontFamily,
                              fontFamilyFallback: themeText?.fontFamilyFallback,
                            ),
                          ),
                        ),
                        // 图表右上角：最新/所选日期 + 双线数据（叠加在图上）
                        Positioned(
                          top: 2,
                          right: _ChartPainter.right + 6,
                          child: _ChartOverlay(
                            palette: palette,
                            children: [
                              _overlayLine(
                                palette,
                                hover == null ? '最新日期 ${OneCardText.mmdd(point.date)}' : OneCardText.mmdd(point.date),
                                color: palette.ink2,
                                weight: FontWeight.w700,
                              ),
                              _overlayLine(
                                palette,
                                '⊙ne拟合 ${OneCardText.n2(point.ptoNav)}',
                                color: palette.ink,
                                weight: FontWeight.w700,
                              ),
                              _overlayLine(
                                palette,
                                '原标的 ${OneCardText.n2(point.baselineNav)}',
                                color: palette.counterReadout,
                                weight: FontWeight.w400,
                              ),
                            ],
                          ),
                        ),
                        // 图表右下角：个股 PTO（柱状图，不写 %）
                        Positioned(
                          bottom: _ChartPainter.bottom + 4,
                          right: _ChartPainter.right + 6,
                          child: _ChartOverlay(
                            palette: palette,
                            children: [
                              _overlayLine(
                                palette,
                                '⊙ne值 ${OneCardText.ptoNum(point.ptoPercentile)}',
                                color: palette.gold,
                                weight: FontWeight.w700,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          if (_bothUnnormalized(points))
            Padding(
              padding: const EdgeInsets.only(top: 4),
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
      spacing: 14,
      runSpacing: 4,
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
                padding: const EdgeInsets.only(bottom: 2),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: range.id == widget.rangeId ? palette.ink : Colors.transparent, width: 2),
                  ),
                ),
                child: Text(
                  range.label,
                  style: TextStyle(
                    fontSize: OneCardText.fsXs,
                    height: 1.3,
                    color: range.id == widget.rangeId ? palette.ink : palette.ink3,
                    fontWeight: range.id == widget.rangeId ? FontWeight.w700 : FontWeight.w400,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// 叠加在图表上的数据文字底板（不透明底色，保证压在图线上仍可读）。
class _ChartOverlay extends StatelessWidget {
  const _ChartOverlay({required this.palette, required this.children});

  final OneCardPalette palette;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: palette.bg,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      child: Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: children),
    );
  }
}

Widget _overlayLine(OneCardPalette palette, String text, {required Color color, required FontWeight weight}) {
  return Text(
    text,
    style: TextStyle(
      fontSize: OneCardText.fs2xs,
      height: 1.4,
      color: color,
      fontWeight: weight,
      fontFeatures: OneCardText.tabular,
    ),
  );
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

  static const double left = 16;

  /// 右侧预留：末端标签 + 右侧 Y 轴刻度数值。
  static const double right = 150;

  /// 顶部留出右上角 3 行叠加图例的高度，避免压住线条与末端标签。
  static const double top = 52;
  static const double bottom = 20;
  static const double height = 200;

  @override
  void paint(Canvas canvas, Size size) {
    final n = points.length;
    if (n == 0) return;
    final w = size.width;
    final h = size.height;
    final pw = math.max(40.0, w - left - right);
    final ph = math.max(40.0, h - top - bottom);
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

    // 金柱（个股PTO 0–100，右轴）；不画取满补段（去插值）。
    final dense = n > 60;
    final bw = math.max(0.8, math.min(5.0, pw / n * (dense ? 0.75 : 0.55)));
    final barPaint = Paint()..color = palette.gold;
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
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    _drawDashed(canvas, left, xe, baseY, dashPaint, 3, 3);

    // 两条净值线：灰色细线（原标的）/ 墨色粗线（⊙ne拟合）。
    if (hold.valid) {
      canvas.drawPath(
        _linePath(hl, xAt, yAt),
        Paint()
          ..color = palette.counterLine
          ..strokeWidth = 1.1
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round,
      );
    }
    if (pto.valid) {
      canvas.drawPath(
        _linePath(p, xAt, yAt),
        Paint()
          ..color = palette.ink
          ..strokeWidth = 2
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

    // 右侧 Y 轴数值标签（1.00 / 0.95 / 0.90 …）与轴线。
    final axisX = w - 44;
    final axisPaint = Paint()
      ..color = palette.ink4
      ..strokeWidth = 1;
    canvas.drawLine(Offset(axisX, top), Offset(axisX, bottomY), axisPaint);
    for (final tick in _niceTicks(lo, hi)) {
      final y = yAt(tick);
      if (y < top - 0.5 || y > bottomY + 0.5) continue;
      canvas.drawLine(Offset(axisX, y), Offset(axisX + 4, y), axisPaint);
      _drawText(canvas, tick.toStringAsFixed(2), axisX + 7, y, labelStyle, align: _TextAlign.left, centerY: true);
    }

    // 线条末端点 + 末端标签（直接标在线尾，靠右）。
    final last = _lastValidIndex(p, hl);
    if (last != null) {
      final endX = xAt(last);
      final yp = p[last] == null ? null : yAt(p[last]!);
      final yh = hl[last] == null ? null : yAt(hl[last]!);
      if (yh != null && hold.valid) {
        canvas.drawCircle(Offset(endX, yh), 2, Paint()..color = palette.counterDot);
      }
      if (yp != null && pto.valid) {
        canvas.drawCircle(Offset(endX, yp), 2.5, Paint()..color = palette.ink);
      }
      if (yp != null && yh != null) {
        final up = yp <= yh;
        const gap = 13.0;
        var lp = yp;
        var lh = yh;
        if ((lp - lh).abs() < gap) {
          final mid = (lp + lh) / 2;
          lp = mid + (up ? -gap / 2 : gap / 2);
          lh = mid + (up ? gap / 2 : -gap / 2);
        }
        if (pto.valid && p[last] != null) {
          _drawText(
            canvas,
            '⊙ne拟合 ${OneCardText.n2(p[last])}',
            endX + 6,
            lp,
            _chartTextStyle(
              size: OneCardText.chartLabel,
              color: palette.ink,
              weight: FontWeight.w700,
              fontFamily: fontFamily,
              fontFamilyFallback: fontFamilyFallback,
            ),
            halo: palette.bg,
            align: _TextAlign.left,
            centerY: true,
          );
        }
        if (hold.valid && hl[last] != null) {
          _drawText(
            canvas,
            '原标的 ${OneCardText.n2(hl[last])}',
            endX + 6,
            lh,
            _chartTextStyle(
              size: OneCardText.chartLabel,
              color: palette.counterLabel,
              fontFamily: fontFamily,
              fontFamilyFallback: fontFamilyFallback,
            ),
            halo: palette.bg,
            align: _TextAlign.left,
            centerY: true,
          );
        }
      }
    }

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
          ..strokeWidth = 1,
      );
      final hp = p[hover];
      final hh = hl[hover];
      if (hh != null && hold.valid) {
        canvas.drawCircle(Offset(hx, yAt(hh)), 2.5, Paint()..color = palette.counterDot);
      }
      if (hp != null && pto.valid) {
        canvas.drawCircle(Offset(hx, yAt(hp)), 3, Paint()..color = palette.ink);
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

/// 在 [lo, hi] 内取约 4–6 个整齐刻度（0.01 / 0.02 / 0.05 / 0.1 …）。
List<double> _niceTicks(double lo, double hi) {
  final range = hi - lo;
  if (range <= 0 || !range.isFinite) return const [];
  const steps = [0.01, 0.02, 0.05, 0.1, 0.2, 0.25, 0.5, 1.0, 2.0, 5.0];
  var step = steps.last;
  for (final s in steps) {
    if (range / s <= 6) {
      step = s;
      break;
    }
  }
  final first = (lo / step).ceil() * step;
  final ticks = <double>[];
  for (var v = first; v <= hi + step * 1e-6; v += step) {
    ticks.add(double.parse(v.toStringAsFixed(4)));
    if (ticks.length > 12) break;
  }
  return ticks;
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
        ..strokeWidth = 3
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
