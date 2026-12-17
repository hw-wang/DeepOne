// One Card 第三列：V2 静观版「个股模拟」图。
//
// 直接复刻 `_f3_proposal/2026-10-28-v4静观版原型-附件/app.js` 的 `simChart` 与
// `style.css` 的图表样式：墨色粗线 = 使用PTO 净值、灰色细线 = 原标的净值、
// 金色柱 = 个股PTO（右轴 0–100）、墨色补段 = 到取满线后的 100%、灰色虚线 = 1.00、
// 末端直接写名字与数值、底部一行读数（最新/按住当天）。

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
  double _width = 352;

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
          LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth.isFinite && constraints.maxWidth > 0 ? constraints.maxWidth : 352.0;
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
                    size: Size(width, _ChartPainter.height),
                    painter: _ChartPainter(
                      points: points,
                      palette: palette,
                      capThreshold: history.capThreshold,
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
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '基准值为 0，无法归一化',
                style: TextStyle(fontSize: OneCardText.fs2xs, color: palette.ink4),
              ),
            ),
          const SizedBox(height: 6),
          _Readout(
            palette: palette,
            point: points[hover ?? points.length - 1],
            latest: hover == null,
            capThreshold: history.capThreshold,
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

class _Readout extends StatelessWidget {
  const _Readout({required this.palette, required this.point, required this.latest, required this.capThreshold});

  final OneCardPalette palette;
  final OneHistoryPoint point;
  final bool latest;
  final double capThreshold;

  @override
  Widget build(BuildContext context) {
    final pct = point.ptoPercentile;
    final full = pct != null && capThreshold > 0 && pct >= capThreshold;
    final base = TextStyle(fontSize: OneCardText.fs2xs, height: 1.45, fontFeatures: OneCardText.tabular);
    return Text.rich(
      key: const ValueKey('one-card-readout'),
      TextSpan(
        style: base,
        children: [
          TextSpan(
            text: latest ? '最新 ${OneCardText.mmdd(point.date)}' : OneCardText.mmdd(point.date),
            style: TextStyle(color: palette.ink2, fontWeight: FontWeight.w700),
          ),
          TextSpan(
            text: '  使用PTO ${OneCardText.n2(point.ptoNav)}',
            style: TextStyle(color: palette.ink, fontWeight: FontWeight.w700),
          ),
          TextSpan(
            text: '  原标的 ${OneCardText.n2(point.baselineNav)}',
            style: TextStyle(color: palette.counterReadout, fontWeight: FontWeight.w400),
          ),
          TextSpan(
            text: '  个股PTO ${OneCardText.ptoNum(pct)}%${full ? ' → 取满 100%' : ''}',
            style: TextStyle(color: palette.gold, fontWeight: FontWeight.w700),
          ),
        ],
      ),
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
    required this.capThreshold,
    required this.hoverIndex,
    this.fontFamily,
    this.fontFamilyFallback,
  });

  final List<OneHistoryPoint> points;
  final OneCardPalette palette;
  final double capThreshold;
  final int? hoverIndex;
  final String? fontFamily;
  final List<String>? fontFamilyFallback;

  static const double left = 28;
  static const double right = 84;
  static const double top = 10;
  static const double bottom = 20;
  static const double height = 168;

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

    // 金柱（个股PTO 0–100，右轴）；达到取满线时上方墨色补到 100%。
    final dense = n > 60;
    final bw = math.max(0.8, math.min(5.0, pw / n * (dense ? 0.75 : 0.55)));
    final barPaint = Paint()..color = palette.gold;
    final capPaint = Paint()..color = palette.ink;
    final bottomY = top + ph;
    for (var i = 0; i < n; i++) {
      final raw = v[i];
      if (raw == null) continue;
      final value = raw.clamp(0.0, 100.0);
      final y = yRight(value);
      final bx = xAt(i) - bw / 2;
      if (capThreshold > 0 && value >= capThreshold && value < 100) {
        canvas.drawRect(Rect.fromLTRB(bx, top, bx + bw, y), capPaint);
      }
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

    // 两条净值线：灰色细线（原标的）/ 墨色粗线（使用PTO）。
    if (hold.valid) {
      final path = _linePath(hl, xAt, yAt);
      canvas.drawPath(
        path,
        Paint()
          ..color = palette.counterLine
          ..strokeWidth = 1.1
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round,
      );
    }
    if (pto.valid) {
      final path = _linePath(p, xAt, yAt);
      canvas.drawPath(
        path,
        Paint()
          ..color = palette.ink
          ..strokeWidth = 2
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round,
      );
    }

    // 末端点 + 末端标签（上面那条的标签放上，下面那条放下；太近就拉开）。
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
            '使用PTO ${OneCardText.n2(p[last])}',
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

    // 1.00 基准标注（左侧）。
    _drawText(
      canvas,
      '1.00',
      left - 5,
      baseY,
      _chartTextStyle(
        size: OneCardText.chartLabel,
        color: palette.ink4,
        fontFamily: fontFamily,
        fontFamilyFallback: fontFamilyFallback,
      ),
      align: _TextAlign.right,
      centerY: true,
    );

    // 横轴起止日期。
    final dateStyle = _chartTextStyle(
      size: OneCardText.chartLabel,
      color: palette.ink4,
      fontFamily: fontFamily,
      fontFamilyFallback: fontFamilyFallback,
    );
    _drawText(
      canvas,
      OneCardText.ymd(points.first.date),
      left,
      h - 3,
      dateStyle,
      align: _TextAlign.left,
      centerY: false,
      fromBottom: true,
    );
    _drawText(
      canvas,
      OneCardText.ymd(points.last.date),
      xe,
      h - 3,
      dateStyle,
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
        oldDelegate.capThreshold != capThreshold ||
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
