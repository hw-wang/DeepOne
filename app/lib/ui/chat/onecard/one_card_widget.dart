// One Card 原生卡片：左列（⊙ne 快照 / 基本信息）: 右列（⊙ne 历史）= 2 : 8，
// 列内部上下 4 : 6。布局样式以本目录代码为准，所有颜色 / 字号 / 间距 / 比例
// 都取自 `one_card_palette.dart` 的 token；第三列直接复用 `OneCardChart`。

import 'dart:async';

import 'package:flutter/material.dart';

import 'one_card_api.dart';
import 'one_card_chart.dart';
import 'one_card_models.dart';
import 'one_card_palette.dart';
import 'one_card_parser.dart';

/// Markdown 里 `one_card` 代码块的入口：解析 → 校验 → 拉数 → 渲染卡片。
class OneCardBlock extends StatelessWidget {
  const OneCardBlock({super.key, required this.source, this.closed = true, this.dataSource, this.enablePolling = true});

  final String source;
  final bool closed;
  final OneCardDataSource? dataSource;
  final bool enablePolling;

  @override
  Widget build(BuildContext context) {
    final request = parseOneCardInstruction(source);
    if (request == null) {
      if (!closed) {
        final palette = OneCardPalette.of(context);
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: OneCardMetrics.blockVerticalPadding),
          child: Text(
            '正在生成 ⊙ne 卡片…',
            style: TextStyle(fontSize: OneCardText.fsXs, color: palette.ink3),
          ),
        );
      }
      // 不合法：丢弃该块，不渲染（设计文档：校验不通过则丢弃）。
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: OneCardMetrics.blockVerticalPadding),
      child: OneCardView(
        key: ValueKey('one-card-${request.key}'),
        request: request,
        dataSource: dataSource,
        enablePolling: enablePolling,
      ),
    );
  }
}

class OneCardView extends StatefulWidget {
  const OneCardView({super.key, required this.request, this.dataSource, this.enablePolling = true});

  final OneCardRequest request;
  final OneCardDataSource? dataSource;
  final bool enablePolling;

  @override
  State<OneCardView> createState() => _OneCardViewState();
}

class _OneCardViewState extends State<OneCardView> with WidgetsBindingObserver {
  late final OneCardDataSource _source;

  OneCardData? _card;
  bool _cardLoading = true;
  bool _cardNotFound = false;
  String? _cardError;

  String _rangeId = oneCardDefaultRangeId;
  final Map<String, OneHistoryData> _historyCache = {};
  bool _historyLoading = false;
  String? _historyError;

  Timer? _pollTimer;
  AppLifecycleState _lifecycle = AppLifecycleState.resumed;

  @override
  void initState() {
    super.initState();
    _source = widget.dataSource ?? OneCardApi();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_loadCard());
    if (widget.enablePolling) {
      _pollTimer = Timer.periodic(const Duration(minutes: 5), (_) {
        if (!mounted || _lifecycle != AppLifecycleState.resumed) return;
        if (!_isTradingTime()) return;
        unawaited(_loadCard(silent: true));
      });
    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycle = state;
    // 页面恢复可见时，交易时段内立即刷新一次。
    if (state == AppLifecycleState.resumed && widget.enablePolling && _isTradingTime()) {
      unawaited(_loadCard(silent: true));
    }
  }

  /// 交易时段（工作日 09:25–15:10，Asia/Shanghai）：每 5 分钟轮询；收盘后停止。
  bool _isTradingTime() {
    final now = DateTime.now();
    if (now.weekday > DateTime.friday) return false;
    final minutes = now.hour * 60 + now.minute;
    return minutes >= 9 * 60 + 25 && minutes <= 15 * 60 + 10;
  }

  Future<void> _loadCard({bool silent = false}) async {
    if (!silent && mounted) {
      setState(() {
        _cardLoading = true;
        _cardNotFound = false;
        _cardError = null;
      });
    }
    try {
      final data = await _source.fetchCard(widget.request.symbol);
      if (!mounted) return;
      final old = _card;
      final changed = old == null || old.snapshotId != data.snapshotId;
      setState(() {
        _card = data;
        _cardLoading = false;
        _cardNotFound = false;
        _cardError = null;
      });
      if (changed) {
        _historyCache.clear();
        await _loadHistory(_rangeId);
      }
    } on OneCardApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _cardLoading = false;
        if (error.notFound) {
          _cardNotFound = true;
          _cardError = null;
        } else {
          _cardError = '⊙ne 数据暂不可用';
        }
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _cardLoading = false;
        _cardError = '⊙ne 数据暂不可用';
      });
    }
  }

  Future<void> _loadHistory(String rangeId) async {
    if (!mounted) return;
    if (_historyCache.containsKey(rangeId)) {
      setState(() {
        _historyLoading = false;
        _historyError = null;
      });
      return;
    }
    setState(() {
      _historyLoading = true;
      _historyError = null;
    });
    try {
      final data = await _source.fetchHistory(widget.request.symbol, range: rangeId);
      if (!mounted) return;
      // snapshot_id 与卡片不一致：以卡片为准，丢弃这次响应（等下一次刷新）。
      final card = _card;
      if (card != null && data.snapshotId != null && data.snapshotId != card.snapshotId) {
        if (_rangeId == rangeId) setState(() => _historyLoading = false);
        return;
      }
      setState(() {
        _historyCache[rangeId] = data;
        if (_rangeId == rangeId) {
          _historyLoading = false;
          _historyError = null;
        }
      });
    } on OneCardApiException catch (error) {
      if (!mounted) return;
      setState(() {
        if (_rangeId == rangeId) {
          _historyLoading = false;
          _historyError = error.notFound ? '该标的暂无历史数据' : '历史数据暂不可用';
        }
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        if (_rangeId == rangeId) {
          _historyLoading = false;
          _historyError = '历史数据暂不可用';
        }
      });
    }
  }

  void _selectRange(String id) {
    if (id == _rangeId) return;
    final cached = _historyCache.containsKey(id);
    setState(() {
      _rangeId = id;
      _historyError = null;
      _historyLoading = !cached;
    });
    if (!cached) unawaited(_loadHistory(id));
  }

  @override
  Widget build(BuildContext context) {
    final palette = OneCardPalette.of(context);
    final card = _card;
    if (card == null) {
      if (_cardNotFound) {
        return _MessageCard(
          palette: palette,
          code: widget.request.symbol,
          title: '暂无 ${widget.request.symbol} 的 ⊙ne 快照数据',
          detail: '该标的可能尚未覆盖，或当前没有可用快照。',
        );
      }
      if (_cardError != null) {
        return _MessageCard(
          palette: palette,
          code: widget.request.symbol,
          title: _cardError!,
          detail: '请稍后重试。',
          onRetry: _cardLoading ? null : () => unawaited(_loadCard()),
        );
      }
      return _LoadingCard(palette: palette, code: widget.request.symbol, loading: _cardLoading);
    }

    return Container(
      decoration: BoxDecoration(
        color: palette.bg,
        borderRadius: BorderRadius.circular(OneCardMetrics.cardRadius),
        border: Border.all(color: palette.rule),
      ),
      padding: const EdgeInsets.all(OneCardMetrics.cardPadding),
      // 两大列：左列（快照信息），右列（历史，内部分左右）
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 左列：合并基本信息和快照
          Expanded(
            flex: OneCardMetrics.snapshotFlex,
            child: _SnapshotColumnMerged(card: _card, palette: palette),
          ),
          Container(
            width: OneCardMetrics.dividerWidth,
            margin: const EdgeInsets.symmetric(horizontal: OneCardMetrics.columnGap),
            color: palette.rule,
          ),
          // 右列：⊙ne历史，内部分左右
          Expanded(
            flex: OneCardMetrics.historyFlex,
            child: _HistorySplit(
              palette: palette,
              history: _historyCache[_rangeId],
              rangeId: _rangeId,
              loading: _historyLoading,
              error: _historyError,
              onRangeChanged: _selectRange,
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text, {required this.palette});

  final String text;
  final OneCardPalette palette;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: OneCardMetrics.sectionBarWidth,
          height: OneCardMetrics.sectionBarHeight,
          color: palette.ink,
        ),
        const SizedBox(width: OneCardMetrics.sectionBarGap),
        Text(
          text,
          style: TextStyle(fontSize: OneCardText.fsH3, fontWeight: FontWeight.w700, height: 1.25, color: palette.ink),
        ),
      ],
    );
  }
}

// 合并的快照列：基本信息 + 快照
class _SnapshotColumnMerged extends StatelessWidget {
  const _SnapshotColumnMerged({required this.card, required this.palette});

  final OneCardData? card;
  final OneCardPalette palette;

  @override
  Widget build(BuildContext context) {
    if (card == null) {
      return const SizedBox.shrink();
    }
    final c = card!;
    final status = c.snapshotAlertStatus;
    final label = oneCardAlertLabel(status);
    final statusColor = switch (status) {
      -1 => palette.riskGreen,
      1 => palette.counterLabel,
      _ => palette.ink,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // 上部：标题 + 代码 + 名称
        _SectionTitle('⊙ne 快照', palette: palette),
        const SizedBox(height: OneCardMetrics.gapLg),
        Text(
          c.displayCode,
          style: TextStyle(
            fontSize: OneCardText.fsCode,
            fontWeight: FontWeight.w700,
            height: 1.25,
            color: palette.ink,
            fontFeatures: OneCardText.tabular,
          ),
        ),
        if (c.securityName.isNotEmpty) ...[
          const SizedBox(height: OneCardMetrics.gap2xs),
          Text(
            c.securityName,
            style: TextStyle(
              fontSize: OneCardText.fsLead,
              fontWeight: FontWeight.w500,
              height: 1.4,
              color: palette.ink2,
            ),
          ),
        ],
        // 上下 4:6 分区：固定留白把下部数值推下去
        const SizedBox(height: OneCardMetrics.columnSplitGap),
        // 下部：快照值（status == 0「无特殊提醒」时显示 `-`，其余状态显示实际值）
        Text(
          status == 0 ? '-' : OneCardText.ptoNum(c.latestValue),
          style: TextStyle(
            fontSize: OneCardText.fsDisplay,
            fontWeight: FontWeight.w700,
            color: palette.ink,
            height: 1.1,
            fontFeatures: OneCardText.tabular,
          ),
        ),
        const SizedBox(height: OneCardMetrics.gap),
        if (label != null) ...[
          Text(
            label,
            style: TextStyle(
              fontSize: OneCardText.fsHeadline,
              fontWeight: FontWeight.w600,
              height: 1.2,
              color: statusColor,
            ),
          ),
          const SizedBox(height: OneCardMetrics.gapLg),
        ],
        // 快照更新时间
        Text(
          c.updateTime.isEmpty ? '—' : c.updateTime,
          style: TextStyle(fontSize: OneCardText.fsLabel, color: palette.ink4, height: 1.3),
        ),
        const SizedBox(height: OneCardMetrics.gapLg),
        // 回落/上升（只显示数值，回落用负数）
        Text(
          '回落 ${_points(c.dailyMaxDrawdown, negative: true)} / 上升 ${_points(c.dailyMaxGain, negative: false)}',
          style: TextStyle(fontSize: OneCardText.fsH3, color: palette.ink2, height: 1.3),
        ),
      ],
    );
  }

  /// 回撤/涨幅为 ⊙ne 分值绝对差值（不是百分比）。
  static String _points(double? value, {required bool negative}) {
    if (value == null) return '—';
    final num = OneCardText.ptoNum(value);
    // 零回落不写 "-0"。
    return negative && value > 0 ? '-$num' : num;
  }
}

// ⊙ne历史分左右：左边控制，右边图表
class _HistorySplit extends StatefulWidget {
  const _HistorySplit({
    required this.palette,
    required this.history,
    required this.rangeId,
    required this.loading,
    required this.error,
    required this.onRangeChanged,
  });

  final OneCardPalette palette;
  final OneHistoryData? history;
  final String rangeId;
  final bool loading;
  final String? error;
  final ValueChanged<String> onRangeChanged;

  @override
  State<_HistorySplit> createState() => _HistorySplitState();
}

class _HistorySplitState extends State<_HistorySplit> {
  int? _hoverIndex;

  OneCardPalette get palette => widget.palette;
  String get rangeId => widget.rangeId;
  ValueChanged<String> get onRangeChanged => widget.onRangeChanged;

  @override
  void didUpdateWidget(covariant _HistorySplit oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.rangeId != widget.rangeId ||
        oldWidget.history?.snapshotId != widget.history?.snapshotId) {
      _hoverIndex = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    final history = widget.history;
    final loading = widget.loading;
    final error = widget.error;
    final points = history?.data ?? const <OneHistoryPoint>[];
    final hasData = history != null && points.isNotEmpty;
    final hover = _hoverIndex != null && _hoverIndex! >= 0 && _hoverIndex! < points.length ? _hoverIndex : null;
    final legendPoint = hasData ? points[hover ?? points.length - 1] : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 左边：标题 + 说明在上，图例在下
            Expanded(
              flex: OneCardMetrics.historySideFlex,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _SectionTitle('⊙ne 历史', palette: palette),
                  const SizedBox(height: OneCardMetrics.gap),
                  Text(
                    '若减仓，盘中价\n若加仓，收盘价',
                    style: TextStyle(fontSize: OneCardText.fsXs, color: palette.gold, height: 1.4),
                  ),
                  // 上下 4:6 分区：固定留白把图例推下去
                  const SizedBox(height: OneCardMetrics.columnSplitGap),
                  if (legendPoint != null) _buildLegendTable(legendPoint),
                ],
              ),
            ),
            const SizedBox(width: OneCardMetrics.gapXl),
            // 右边：时间选择器 + 图表
            Expanded(
              flex: OneCardMetrics.historyChartFlex,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // 时间选择器
                  _rangeBar(),
                  const SizedBox(height: OneCardMetrics.gap),
                  // 纯图表
                  _ChartOnly(
                    palette: palette,
                    history: history,
                    loading: loading,
                    error: error,
                    onHoverIndexChanged: (index) {
                      if (index != _hoverIndex) setState(() => _hoverIndex = index);
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildLegendTable(OneHistoryPoint point) {
    final labelStyle = TextStyle(fontSize: OneCardText.fsLabel, height: 1.8, color: palette.ink3);
    final valueStyle = TextStyle(
      fontSize: OneCardText.fsH3,
      height: 1.8,
      fontWeight: FontWeight.w600,
      fontFeatures: OneCardText.tabular,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _legendRow('日期', OneCardText.mmdd(point.date), palette.ink, labelStyle, valueStyle),
        _legendRow('⊙ne拟合', (point.ptoNav ?? 0).toStringAsFixed(3), palette.gold, labelStyle, valueStyle),
        _legendRow('原标的', (point.baselineNav ?? 0).toStringAsFixed(3), palette.ink, labelStyle, valueStyle),
        _legendRow(
          '⊙ne值',
          (point.ptoPercentile ?? 0).toStringAsFixed(0),
          palette.legendMuted,
          labelStyle,
          valueStyle,
        ),
      ],
    );
  }

  Widget _legendRow(String label, String value, Color valueColor, TextStyle labelStyle, TextStyle valueStyle) {
    return Row(
      children: [
        SizedBox(
          width: OneCardMetrics.legendLabelWidth,
          child: Text(label, style: labelStyle.copyWith(color: valueColor)),
        ),
        Text(value, style: valueStyle.copyWith(color: valueColor)),
      ],
    );
  }

  Widget _rangeBar() {
    return Wrap(
      spacing: OneCardMetrics.rangeBarSpacing,
      runSpacing: OneCardMetrics.rangeBarRunSpacing,
      children: [
        for (final range in oneCardRanges)
          GestureDetector(
            onTap: () => onRangeChanged(range.id),
            child: Container(
              padding: const EdgeInsets.only(bottom: OneCardMetrics.rangeIndicatorPadding),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: range.id == rangeId ? palette.ink : Colors.transparent,
                    width: OneCardMetrics.rangeIndicatorWidth,
                  ),
                ),
              ),
              child: Text(
                range.label,
                style: TextStyle(
                  fontSize: OneCardText.fsXs,
                  height: 1.3,
                  color: range.id == rangeId ? palette.ink : palette.ink3,
                  fontWeight: range.id == rangeId ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

// 纯图表（不含时间选择器和图例）
class _ChartOnly extends StatefulWidget {
  const _ChartOnly({
    required this.palette,
    required this.history,
    required this.loading,
    required this.error,
    required this.onHoverIndexChanged,
  });

  final OneCardPalette palette;
  final OneHistoryData? history;
  final bool loading;
  final String? error;
  final ValueChanged<int?> onHoverIndexChanged;

  @override
  State<_ChartOnly> createState() => _ChartOnlyState();
}

class _ChartOnlyState extends State<_ChartOnly> {
  @override
  Widget build(BuildContext context) {
    return OneCardChart(
      history: widget.history,
      rangeId: '100d',  // 不重要，因为时间选择器被隐藏了
      loading: widget.loading,
      error: widget.error,
      onRangeChanged: (_) {},
      hideControls: true,  // 只显示图表
      onHoverIndexChanged: widget.onHoverIndexChanged,
    );
  }
}

class _LoadingCard extends StatelessWidget {
  const _LoadingCard({required this.palette, required this.code, required this.loading});

  final OneCardPalette palette;
  final String code;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: OneCardMetrics.loadingMinHeight),
      decoration: BoxDecoration(
        color: palette.bg,
        borderRadius: BorderRadius.circular(OneCardMetrics.cardRadius),
        border: Border.all(color: palette.rule),
      ),
      padding: const EdgeInsets.all(OneCardMetrics.cardPadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            code,
            style: TextStyle(
              fontSize: OneCardText.fsHeadline,
              fontWeight: FontWeight.w700,
              color: palette.ink,
              fontFeatures: OneCardText.tabular,
            ),
          ),
          const SizedBox(height: OneCardMetrics.gapLg),
          Text(
            loading ? '正在加载 ⊙ne 卡片…' : '暂无 ⊙ne 数据',
            style: TextStyle(fontSize: OneCardText.fsXs, color: palette.ink3),
          ),
        ],
      ),
    );
  }
}

class _MessageCard extends StatelessWidget {
  const _MessageCard({
    required this.palette,
    required this.code,
    required this.title,
    required this.detail,
    this.onRetry,
  });

  final OneCardPalette palette;
  final String code;
  final String title;
  final String detail;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: palette.bg,
        borderRadius: BorderRadius.circular(OneCardMetrics.cardRadius),
        border: Border.all(color: palette.rule),
      ),
      padding: const EdgeInsets.fromLTRB(
        OneCardMetrics.cardPadding,
        OneCardMetrics.cardTopPadding,
        OneCardMetrics.cardPadding,
        OneCardMetrics.cardPadding,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _SectionTitle('⊙ne 卡片', palette: palette),
                const SizedBox(height: OneCardMetrics.gapLg),
                Text(
                  code,
                  style: TextStyle(
                    fontSize: OneCardText.fsLead,
                    fontWeight: FontWeight.w700,
                    color: palette.ink,
                    fontFeatures: OneCardText.tabular,
                  ),
                ),
                const SizedBox(height: OneCardMetrics.gapMd),
                Text(
                  title,
                  style: TextStyle(fontSize: OneCardText.fsBody, color: palette.ink2, height: 1.5),
                ),
                const SizedBox(height: OneCardMetrics.gap2xs),
                Text(
                  detail,
                  style: TextStyle(fontSize: OneCardText.fsXs, color: palette.ink3, height: 1.5),
                ),
              ],
            ),
          ),
          if (onRetry != null)
            Semantics(
              button: true,
              label: '重试',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onRetry,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: OneCardMetrics.retryHoverWidth,
                    vertical: OneCardMetrics.retryHoverHeight,
                  ),
                  child: Text(
                    '重试',
                    style: TextStyle(
                      fontSize: OneCardText.fsXs,
                      fontWeight: FontWeight.w700,
                      color: palette.ink,
                      decoration: TextDecoration.underline,
                      decorationColor: palette.ink,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
