import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../state/app_info.dart';
import '../theme/theme.dart';
import 'brand_glyph.g.dart';

/// The DeepOne mark: a ring with a centre dot.
///
/// Vector geometry generated from the brand masters in `assets/brand/`
/// (`brand_glyph.g.dart`, by `tool/make_brand_mark.py`), so the widget, the
/// launcher icon and the PNG icons rendered by `tool/make_launcher_icons.py`
/// never drift apart.
///
/// - By default the mark in the page's ink: near-black on light pages, near-white
///   on dark, picked by the theme.
/// - [color]: one flat tint (a quiet footer, white on the poster card).
/// - [tile]: the launcher tile, the mark on the icon's gradient rounded square.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 28, this.color, this.tile = false});

  /// Height of the mark (its width is [aspect] × this), or the side of the tile
  /// when [tile] is true.
  final double size;

  /// A flat tint instead of the page's ink. Ignored on a tile.
  final Color? color;

  /// Draw the launcher tile (splash, about, update).
  final bool tile;

  /// Width / height of the mark.
  static const aspect = BrandGlyph.aspect;

  /// The mark's visual centre as fractions of its width and height from the top
  /// left. The mark is symmetric, so this is the middle of the box.
  static final visualCentre = Offset(
    (BrandGlyph.centroid.dx - BrandGlyph.box.left) / BrandGlyph.box.width,
    (BrandGlyph.centroid.dy - BrandGlyph.box.top) / BrandGlyph.box.height,
  );

  /// How far to move a mark of height [size] so its visual centre, not its box,
  /// sits on the centre of the space it is centred in.
  static Offset opticalShift(double size) =>
      Offset((0.5 - visualCentre.dx) * size * aspect, (0.5 - visualCentre.dy) * size);

  @override
  Widget build(BuildContext context) {
    final style = tile
        ? _Style.tile
        : color != null
        ? _Style.mono
        : Theme.of(context).brightness == Brightness.dark
        ? _Style.dark
        : _Style.light;
    return Semantics(
      label: AppInfo.wordmark,
      image: true,
      child: CustomPaint(
        size: tile ? Size.square(size) : Size(size * aspect, size),
        painter: _BrandPainter(style, color),
      ),
    );
  }
}

enum _Style { light, dark, mono, tile }

class _BrandPainter extends CustomPainter {
  const _BrandPainter(this.style, this.color);

  final _Style style;
  final Color? color;

  @override
  void paint(Canvas canvas, Size size) {
    if (style == _Style.tile) {
      const box = BrandGlyph.tileBox;
      canvas
        ..save()
        ..scale(size.width / box.width)
        ..translate(-box.left, -box.top);
      canvas.drawRRect(
        RRect.fromRectAndRadius(box, Radius.circular(box.width * BrandGlyph.tileCorner)),
        Paint()
          ..shader = ui.Gradient.linear(box.topLeft, box.bottomRight, const [BrandGlyph.tileFrom, BrandGlyph.tileTo]),
      );
      paintBrandMark(canvas, BrandGlyph.tileMark, BrandGlyph.tileInk);
      canvas.restore();
      return;
    }
    final ink = switch (style) {
      _Style.mono => color!,
      _Style.dark => BrandGlyph.darkInk,
      _ => BrandGlyph.lightInk,
    };
    paintBrandMark(canvas, Offset.zero & Size(size.height * BrandMark.aspect, size.height), ink);
  }

  @override
  bool shouldRepaint(_BrandPainter old) => old.style != style || old.color != color;
}

/// The ring and the dot, the mark's box drawn into [into], in one flat [ink].
///
/// Shared by the tile painter and the launcher-icon preview, so both draw the
/// same shape as the PNG icons.
void paintBrandMark(Canvas canvas, Rect into, Color ink) {
  const box = BrandGlyph.box;
  canvas
    ..save()
    ..translate(into.left, into.top)
    ..scale(into.width / box.width)
    ..translate(-box.left, -box.top);
  canvas
    ..drawPath(
      BrandGlyph.ring,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = BrandGlyph.ringStroke
        ..color = ink,
    )
    ..drawPath(BrandGlyph.dot, Paint()..color = ink);
  canvas.restore();
}

/// The mark and a wordmark on one line.
///
/// Everything follows the word's size (0.95 × [height] by default, times the app's
/// text scale):
/// - the mark is [glyphScale] × the word's size tall;
/// - its visual centre ([BrandMark.visualCentre]) sits on the centre of the word's
///   main band: the x-height for a lowercase word, the cap height for capitals;
/// - [gapScale] × the word's size separates the mark's ink from the word.
class BrandLockup extends StatelessWidget {
  const BrandLockup({
    super.key,
    this.height = 20,
    this.fontSize,
    this.label = AppInfo.wordmark,
    this.color,
    this.glyphColor,
  });

  /// The lockup's size; the word is set at 0.95 × this unless [fontSize] is given.
  final double height;

  /// The word's size, overriding the one derived from [height].
  final double? fontSize;

  final String label;

  /// The word's colour (default: onSurface).
  final Color? color;

  /// A flat mark tint instead of the page's ink.
  final Color? glyphColor;

  /// Mark height / word size.
  static const glyphScale = 1.0;

  /// Gap between the mark and the word / word size.
  static const gapScale = 0.32;

  /// x-height and cap height of the system sans, in ems (Roboto: 1082 and 1456 of
  /// 2048 units).
  static const xHeight = 0.528;
  static const capHeight = 0.711;

  /// Height above the baseline of the line the mark centres on, for [label] set at
  /// [size].
  static double centreRise(String label, double size) =>
      (label.contains(RegExp('[a-z]')) ? xHeight : capHeight) * size / 2;

  /// Where the word starts, from the lockup's left edge, for a word drawn at [size]
  /// (after text scaling): mark width + gap.
  static double wordInset(double size) => size * glyphScale * BrandMark.aspect + size * gapScale;

  double get _size => fontSize ?? height * 0.95;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // The word's drawn size: the mark and the gap scale with the text.
    final drawn = MediaQuery.textScalerOf(context).scale(_size);
    final glyph = drawn * glyphScale;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        _GlyphBaseline(
          // A baseline this far below the mark's top puts its visual centre on the
          // word's x-height (or cap-height) centre when the row aligns baselines.
          baseline: glyph * BrandMark.visualCentre.dy + centreRise(label, drawn),
          child: BrandMark(size: glyph, color: glyphColor),
        ),
        SizedBox(width: drawn * gapScale),
        Text(
          label,
          style: AppType.wordmark(size: _size, color: color ?? scheme.onSurface),
        ),
      ],
    );
  }
}

/// Reports [baseline] as its child's alphabetic baseline.
class _GlyphBaseline extends SingleChildRenderObjectWidget {
  const _GlyphBaseline({required this.baseline, required super.child});

  final double baseline;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderGlyphBaseline(baseline);

  @override
  void updateRenderObject(BuildContext context, _RenderGlyphBaseline renderObject) {
    renderObject.baseline = baseline;
  }
}

class _RenderGlyphBaseline extends RenderProxyBox {
  _RenderGlyphBaseline(this._baseline);

  double _baseline;

  set baseline(double value) {
    if (value == _baseline) return;
    _baseline = value;
    markNeedsLayout();
  }

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) => _baseline;

  @override
  double? computeDryBaseline(BoxConstraints constraints, TextBaseline baseline) => _baseline;
}
