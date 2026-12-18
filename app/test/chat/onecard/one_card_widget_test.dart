import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:dsh_app/ui/chat/onecard/one_card_api.dart';
import 'package:dsh_app/ui/chat/onecard/one_card_models.dart';
import 'package:dsh_app/ui/chat/onecard/one_card_chart.dart';
import 'package:dsh_app/ui/chat/onecard/one_card_parser.dart';
import 'package:dsh_app/ui/chat/onecard/one_card_palette.dart';
import 'package:dsh_app/ui/chat/onecard/one_card_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _fixture(String name) =>
    jsonDecode(File('test/chat/onecard/fixtures/$name').readAsStringSync()) as Map<String, dynamic>;

class _FakeSource implements OneCardDataSource {
  _FakeSource(this.card, {Map<String, Map<String, dynamic>>? history}) : history = history ?? {};

  Map<String, dynamic> card;
  final Map<String, Map<String, dynamic>> history;
  final List<String> cardCalls = [];
  final List<String> historyCalls = [];
  Object? cardError;

  @override
  Future<OneCardData> fetchCard(String symbol) async {
    cardCalls.add(symbol);
    if (cardError != null) throw cardError!;
    return OneCardData.fromJson(card);
  }

  @override
  Future<OneHistoryData> fetchHistory(String symbol, {int? period, String? range}) async {
    final key = range ?? '$period';
    historyCalls.add(key);
    final raw = history[key] ?? history['100d']!;
    return OneHistoryData.fromJson(raw);
  }
}

/// One Card 只做平板布局（设计宽度 1024，整屏 1150）。
void _tabletView(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1150, 800);
  addTearDown(tester.view.reset);
}

Widget _host(Widget child, {double width = 1024, Brightness brightness = Brightness.light}) {
  return MaterialApp(
    theme: ThemeData(brightness: brightness),
    home: Scaffold(
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: SizedBox(width: width, child: child),
      ),
    ),
  );
}

_FakeSource _source() => _FakeSource(
  _fixture('000729_card.json'),
  history: {'100d': _fixture('000729_100d.json'), '6m': _fixture('000729_6m.json'), '1y': _fixture('000729_1y.json')},
);

void main() {
  testWidgets('renders 燕京啤酒 One Card with snapshot metrics and history readout', (tester) async {
    _tabletView(tester);
    final source = _source();
    await tester.pumpWidget(
      _host(
        OneCardBlock(
          source: '{"type":"one_card","code":"000729","market":"SZ"}',
          dataSource: source,
          enablePolling: false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(source.cardCalls, ['000729.SZ']);
    expect(source.historyCalls, ['100d']);

    expect(find.text('000729.SZ'), findsOneWidget);
    expect(find.text('燕京啤酒'), findsOneWidget);
    expect(find.text('2026-12-17 15:05'), findsOneWidget);
    expect(find.text('收盘后'), findsOneWidget);
    expect(find.text('20'), findsWidgets); // latest_value = 20（主数值 + 图例）
    expect(find.text('回落 -5 / 上升 0'), findsOneWidget);

    for (final label in ['1月', '3月', '100日', '半年', '1年', '2年', '3年']) {
      expect(find.text(label), findsOneWidget);
    }
    // 左侧表格式图例：日期 12-17 / ⊙ne拟合 1.051 / 原标的 0.982 / ⊙ne值 20
    expect(find.text('日期'), findsOneWidget);
    expect(find.text('12-17'), findsOneWidget);
    expect(find.text('1.051'), findsOneWidget);
    expect(find.text('0.982'), findsOneWidget);
    expect(find.textContaining('使用PTO'), findsNothing);
    expect(find.textContaining('个股PTO'), findsNothing);
  });

  testWidgets('switching range fetches that range and updates the readout', (tester) async {
    _tabletView(tester);
    final source = _source();
    await tester.pumpWidget(
      _host(
        OneCardView(
          request: const OneCardRequest(code: '000729', market: 'SZ'),
          dataSource: source,
          enablePolling: false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('半年'));
    await tester.pumpAndSettle();
    expect(source.historyCalls, ['100d', '6m']);
    expect(find.text('1.185'), findsOneWidget);
    expect(find.text('1.139'), findsOneWidget);

    await tester.tap(find.text('1年'));
    await tester.pumpAndSettle();
    expect(source.historyCalls, ['100d', '6m', '1y']);
    expect(find.text('1.161'), findsOneWidget);
    expect(find.text('1.010'), findsOneWidget);
  });

  testWidgets('hovering the chart updates the legend table', (tester) async {
    _tabletView(tester);
    final source = _source();
    await tester.pumpWidget(
      _host(
        OneCardView(
          request: const OneCardRequest(code: '000729', market: 'SZ'),
          dataSource: source,
          enablePolling: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('12-17'), findsOneWidget);

    final points = (_fixture('000729_100d.json')['data'] as List).cast<Map<String, dynamic>>();
    final rect = tester.getRect(find.byType(OneCardChart));
    final localX = rect.width * 0.3;
    final t = ((localX - OneCardMetrics.chartPadLeft) /
            (rect.width - OneCardMetrics.chartPadLeft - OneCardMetrics.chartPadRight))
        .clamp(0.0, 1.0);
    final index = (t * (points.length - 1)).round();
    final point = points[index];

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await gesture.moveTo(Offset(rect.left + localX, rect.top + rect.height / 2));
    await tester.pumpAndSettle();

    expect(find.text(OneCardText.mmdd(point['date'] as String)), findsOneWidget);
    expect(find.text((point['pto_nav'] as num).toDouble().toStringAsFixed(3)), findsOneWidget);
    expect(find.text((point['baseline_nav'] as num).toDouble().toStringAsFixed(3)), findsOneWidget);
    expect(find.text((point['pto_percentile'] as num).toDouble().toStringAsFixed(0)), findsOneWidget);
  });

  testWidgets('status 0 无特殊提醒 shows dash instead of snapshot value', (tester) async {
    _tabletView(tester);
    final source = _source();
    source.card['snapshot_alert_status'] = 0;
    await tester.pumpWidget(
      _host(
        OneCardView(
          request: const OneCardRequest(code: '000729', market: 'SZ'),
          dataSource: source,
          enablePolling: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('无特殊提醒'), findsOneWidget);
    expect(find.text('-'), findsOneWidget);
    expect(find.text('20'), findsOneWidget); // 图例中的 ⊙ne 值仍保留
  });

  testWidgets('shows unavailable card on 404 and does not render raw instruction', (tester) async {
    final source = _source()..cardError = const OneCardApiException('snapshot_not_found', 'missing', statusCode: 404);
    await tester.pumpWidget(
      _host(
        OneCardBlock(
          source: '{"type":"one_card","code":"000729","market":"SZ"}',
          dataSource: source,
          enablePolling: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('暂无 000729.SZ 的 ⊙ne 快照数据'), findsOneWidget);
    expect(find.textContaining('one_card'), findsNothing);
  });

  testWidgets('network error shows retry and retry reloads', (tester) async {
    _tabletView(tester);
    final source = _source()..cardError = const OneCardApiException('network_error', 'boom');
    await tester.pumpWidget(
      _host(
        OneCardBlock(
          source: '{"type":"one_card","code":"000729","market":"SZ"}',
          dataSource: source,
          enablePolling: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('⊙ne 数据暂不可用'), findsOneWidget);

    source.cardError = null;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(source.cardCalls.length, 2);
    expect(find.text('燕京啤酒'), findsOneWidget);
  });

  testWidgets('invalid instruction block is discarded', (tester) async {
    final source = _source();
    await tester.pumpWidget(
      _host(
        OneCardBlock(
          source: '{"type":"one_card","code":"bad","market":"SZ"}',
          dataSource: source,
          enablePolling: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('⊙ne'), findsNothing);
    expect(source.cardCalls, isEmpty);
  });

  testWidgets('dark theme renders the V2 dark tokens', (tester) async {
    _tabletView(tester);
    final source = _source();
    await tester.pumpWidget(
      _host(
        OneCardBlock(
          source: '{"type":"one_card","code":"000729","market":"SZ"}',
          dataSource: source,
          enablePolling: false,
        ),
        brightness: Brightness.dark,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('燕京啤酒'), findsOneWidget);
  });
}
