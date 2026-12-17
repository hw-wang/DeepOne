// One Card 原生卡片（三列）：基本信息 / ⊙ne 快照 / ⊙ne 历史。
//
// 设计以 `capabilities/deepone-a-one/one-card-design.md` v1.3.1 与 V2 静观版
// （style.css / app.js `m2Result` / `simChart`）为准：平面底色、细线、留白分隔，
// 第三列直接复用 `OneCardChart`。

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
          padding: const EdgeInsets.symmetric(vertical: 6),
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
      padding: const EdgeInsets.symmetric(vertical: 6),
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

    final info = _InfoColumn(card: card, palette: palette);
    final snapshot = _SnapshotColumn(card: card, palette: palette);
    final history = _HistoryColumn(
      palette: palette,
      history: _historyCache[_rangeId],
      rangeId: _rangeId,
      loading: _historyLoading,
      error: _historyError,
      onRangeChanged: _selectRange,
    );

    return Container(
      decoration: BoxDecoration(
        color: palette.bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.rule),
      ),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 720;
          if (wide) {
            // 平板 / 宽屏：三列等宽。
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: info),
                const SizedBox(width: 24),
                Expanded(child: snapshot),
                const SizedBox(width: 24),
                Expanded(child: history),
              ],
            );
          }
          // 手机：信息与快照并排，历史图表占满整行宽度。
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: info),
                  const SizedBox(width: 20),
                  Expanded(child: snapshot),
                ],
              ),
              const SizedBox(height: 16),
              history,
            ],
          );
        },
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
        Container(width: 3, height: 15, color: palette.ink),
        const SizedBox(width: 9),
        Text(
          text,
          style: TextStyle(fontSize: OneCardText.fsH3, fontWeight: FontWeight.w700, height: 1.25, color: palette.ink),
        ),
      ],
    );
  }
}

class _InfoColumn extends StatelessWidget {
  const _InfoColumn({required this.card, required this.palette});

  final OneCardData card;
  final OneCardPalette palette;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _SectionTitle('基本信息', palette: palette),
        const SizedBox(height: 12),
        Text(
          card.displayCode,
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            height: 1.25,
            color: palette.ink,
            fontFeatures: OneCardText.tabular,
          ),
        ),
        if (card.securityName.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            card.securityName,
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, height: 1.4, color: palette.ink2),
          ),
        ],
        const SizedBox(height: 8),
        Text(
          card.updateTime,
          style: TextStyle(fontSize: OneCardText.fsXs, color: palette.ink3, fontFeatures: OneCardText.tabular),
        ),
      ],
    );
  }
}

class _SnapshotColumn extends StatelessWidget {
  const _SnapshotColumn({required this.card, required this.palette});

  final OneCardData card;
  final OneCardPalette palette;

  @override
  Widget build(BuildContext context) {
    final status = card.snapshotAlertStatus;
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
        _SectionTitle('⊙ne 快照', palette: palette),
        const SizedBox(height: 12),
        if (label != null) ...[
          Text(
            label,
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, height: 1.25, color: statusColor),
          ),
          const SizedBox(height: 12),
        ],
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _Metric(label: '最新 ⊙ne', value: OneCardText.ptoNum(card.latestValue), palette: palette),
            ),
            Expanded(
              child: _Metric(label: '当日最高', value: OneCardText.ptoNum(card.dailyMaxValue), palette: palette),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _Metric(label: '当日最大回撤', value: _pct(card.dailyMaxDrawdown), palette: palette),
            ),
            Expanded(
              child: _Metric(label: '当日最大涨幅', value: _pct(card.dailyMaxGain), palette: palette),
            ),
          ],
        ),
      ],
    );
  }

  static String _pct(double? value) => value == null ? '—' : '${value.toStringAsFixed(1)}%';
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value, required this.palette});

  final String label;
  final String value;
  final OneCardPalette palette;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(fontSize: OneCardText.fs2xs, color: palette.ink3, height: 1.3),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: palette.ink,
            height: 1.3,
            fontFeatures: OneCardText.tabular,
          ),
        ),
      ],
    );
  }
}

class _HistoryColumn extends StatelessWidget {
  const _HistoryColumn({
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
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _SectionTitle('⊙ne 历史', palette: palette),
        const SizedBox(height: 12),
        OneCardChart(
          history: history,
          rangeId: rangeId,
          loading: loading,
          error: error,
          onRangeChanged: onRangeChanged,
        ),
      ],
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
      constraints: const BoxConstraints(minHeight: 96),
      decoration: BoxDecoration(
        color: palette.bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.rule),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            code,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: palette.ink,
              fontFeatures: OneCardText.tabular,
            ),
          ),
          const SizedBox(height: 10),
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
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.rule),
      ),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _SectionTitle('⊙ne 卡片', palette: palette),
                const SizedBox(height: 10),
                Text(
                  code,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: palette.ink,
                    fontFeatures: OneCardText.tabular,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  title,
                  style: TextStyle(fontSize: OneCardText.fsBody, color: palette.ink2, height: 1.5),
                ),
                const SizedBox(height: 2),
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
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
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
