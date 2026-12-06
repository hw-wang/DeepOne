// The activity indicator: the DeepOne mark, breathing while a run is going.
// The same ring and dot as the launcher icon and the brand lockup
// (`ui/shell/brand_mark.dart`), so the app's one moving glyph is its mark.

import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../../shell/brand_glyph.g.dart';
import '../../shell/brand_mark.dart';

/// The mark's ink on a quiet page, by brightness.
Color markColorFor(Brightness brightness) => brightness == Brightness.dark ? BrandGlyph.darkInk : BrandGlyph.lightInk;

/// The mark, breathing. Running, it never stops; only how fast it breathes
/// follows the run:
///
/// | [level] | when | pace |
/// |---|---|---|
/// | 0 | waiting for you | 0.3× |
/// | 1 | running tools, waiting for the first token | 0.5× |
/// | 2 | writing slowly | 1× |
/// | 3 | normal | 1× |
/// | 4 | fast | 1× |
///
/// - The pace eases between levels (time constant about 0.35 s), never jumps.
/// - [still] draws the mark at rest (the empty state's hero), with no ticker.
/// - With the system's animations off, the same still mark.
class MarkPulse extends StatefulWidget {
  const MarkPulse({super.key, this.level = 1, required this.color, this.height = 20, this.still = false});

  final int level;
  final Color color;

  /// Height of the mark; it is square.
  final double height;

  /// At rest: the still mark, no ticker.
  final bool still;

  @override
  State<MarkPulse> createState() => MarkPulseState();
}

class MarkPulseState extends State<MarkPulse> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_onTick);
  final _repaint = ValueNotifier<int>(0);

  /// Time constant of the pace easing (seconds).
  static const _ease = 0.35;

  /// One breath, at 1× pace.
  static const _breath = Duration(milliseconds: 1600);

  double _rate = 0;
  double _phase = 0;
  Duration _last = Duration.zero;
  bool _reduced = false;

  static double rateOf(int level) => switch (level) {
    <= 0 => 0.3,
    1 => 0.5,
    _ => 1.0,
  };

  @override
  void initState() {
    super.initState();
    _rate = rateOf(widget.level);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _sync();
  }

  @override
  void didUpdateWidget(MarkPulse oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _repaint.dispose();
    super.dispose();
  }

  bool get _moving => !widget.still && !_reduced;

  /// The pace it is breathing at now (eased towards [MarkPulse.level]'s).
  @visibleForTesting
  double get rate => _rate;

  /// 0 → 1 through one breath.
  @visibleForTesting
  double get phase => _phase;

  void _sync() {
    if (_moving && !_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    } else if (!_moving && _ticker.isActive) {
      _ticker.stop();
      _repaint.value++;
    }
  }

  void _onTick(Duration elapsed) {
    final dt = (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;
    if (dt <= 0) return;
    final target = rateOf(widget.level);
    _rate += (target - _rate) * (1 - math.exp(-dt / _ease));
    _phase = (_phase + dt * _rate * 1000 / _breath.inMilliseconds) % 1;
    _repaint.value++;
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox.square(
      dimension: widget.height,
      child: CustomPaint(painter: _MarkPulsePainter(this, _repaint, widget.color)),
    ),
  );
}

class _MarkPulsePainter extends CustomPainter {
  _MarkPulsePainter(this.state, Listenable repaint, this.color) : super(repaint: repaint);

  final MarkPulseState state;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    // A gentle breath, never a blink: the ring opens a little and dims, the dot
    // stays put so the mark never loses its centre.
    final t = state._moving ? math.sin(2 * math.pi * state.phase) : 0.0;
    final scale = 1 + 0.05 * t;
    final alpha = 1 - 0.18 * (0.5 + 0.5 * t);
    final box = Rect.fromCenter(
      center: size.center(Offset.zero),
      width: size.shortestSide * scale,
      height: size.shortestSide * scale,
    );
    paintBrandMark(canvas, box, color.withValues(alpha: color.a * alpha));
  }

  @override
  bool shouldRepaint(_MarkPulsePainter old) => old.color != color || old.state != state;
}
