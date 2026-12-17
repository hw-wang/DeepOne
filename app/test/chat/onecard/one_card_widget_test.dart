import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/ui/chat/onecard/one_card_api.dart';
import 'package:dsh_app/ui/chat/onecard/one_card_models.dart';
import 'package:dsh_app/ui/chat/onecard/one_card_parser.dart';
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

Widget _host(Widget child, {double width = 390, Brightness brightness = Brightness.light}) {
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
    expect(find.text('2026-12-17 15:05'), findsNWidgets(2)); // 第一列更新时间 + 第二列快照时间
    expect(find.text('收盘后'), findsOneWidget);
    expect(find.text('快照时间'), findsOneWidget);
    expect(find.text('最新 ⊙ne'), findsOneWidget);
    expect(find.text('20'), findsOneWidget); // latest_value = 20
    expect(find.text('最大回撤/上涨'), findsOneWidget);
    expect(find.text('回撤 5 / 上涨 0'), findsOneWidget);

    for (final label in ['1月', '3月', '100日', '半年', '1年', '2年', '3年']) {
      expect(find.text(label), findsOneWidget);
    }
    // 底部读数：最新 12-17 使用PTO 1.14 原标的 0.98 个股PTO 20%
    final readout = tester.widget<Text>(find.byKey(const ValueKey('one-card-readout'))).textSpan!.toPlainText();
    expect(readout, contains('最新 12-17'));
    expect(readout, contains('使用PTO 1.05'));
    expect(readout, contains('原标的 0.98'));
    expect(readout, contains('个股PTO 20%'));
  });

  testWidgets('switching range fetches that range and updates the readout', (tester) async {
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
    var flat = tester.widget<Text>(find.byKey(const ValueKey('one-card-readout'))).textSpan!.toPlainText();
    expect(flat, contains('使用PTO 1.18'));
    expect(flat, contains('原标的 1.14'));

    await tester.tap(find.text('1年'));
    await tester.pumpAndSettle();
    expect(source.historyCalls, ['100d', '6m', '1y']);
    flat = tester.widget<Text>(find.byKey(const ValueKey('one-card-readout'))).textSpan!.toPlainText();
    expect(flat, contains('使用PTO 1.16'));
    expect(flat, contains('原标的 1.01'));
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
