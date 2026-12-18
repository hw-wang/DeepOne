// One Card 平板布局 golden（最终版）：2300×1000 物理像素
// （平板 1150×500 逻辑尺寸 × DPR 2），默认 100日，000729.SZ 燕京啤酒 fixture。
//
//   flutter test test/chat/onecard/one_card_golden_test.dart
// 更新 golden：
//   flutter test --update-goldens test/chat/onecard/one_card_golden_test.dart

import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/ui/chat/onecard/one_card_api.dart';
import 'package:dsh_app/ui/chat/onecard/one_card_models.dart';
import 'package:dsh_app/ui/chat/onecard/one_card_palette.dart';
import 'package:dsh_app/ui/chat/onecard/one_card_widget.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/test_fonts.dart' show withTestFonts, cjkFamily;

Map<String, dynamic> _fixture(String name) =>
    jsonDecode(File('test/chat/onecard/fixtures/$name').readAsStringSync()) as Map<String, dynamic>;

class _FixtureSource implements OneCardDataSource {
  _FixtureSource(this.card, this.history);
  Map<String, dynamic> card;
  Map<String, Map<String, dynamic>> history;

  @override
  Future<OneCardData> fetchCard(String symbol) async => OneCardData.fromJson(card);

  @override
  Future<OneHistoryData> fetchHistory(String symbol, {int? period, String? range}) async =>
      OneHistoryData.fromJson(history[range] ?? history['100d']!);
}

_FixtureSource _source() => _FixtureSource(_fixture('000729_card.json'), {
  '100d': _fixture('000729_100d.json'),
  '6m': _fixture('000729_6m.json'),
  '1y': _fixture('000729_1y.json'),
});

ThemeData _theme() {
  final base = buildLightTheme();
  final named = base.copyWith(
    textTheme: base.textTheme.apply(fontFamily: cjkFamily, fontFamilyFallback: const [cjkFamily]),
  );
  return withTestFonts(named);
}

Widget _stage(GlobalKey shot, Widget child) {
  return RepaintBoundary(
    key: shot,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: _theme(),
      home: Scaffold(
        backgroundColor: OneCardPalette.light.bg,
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: SizedBox(width: 1024, child: child),
        ),
      ),
    ),
  );
}

void _tabletView(WidgetTester tester) {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = const Size(2300, 1000);
  addTearDown(tester.view.reset);
}

const _instruction = '{"type":"one_card","code":"000729","market":"SZ"}';

void main() {
  testWidgets('tablet layout 100日', (tester) async {
    _tabletView(tester);
    final shot = GlobalKey();
    await tester.pumpWidget(
      _stage(shot, OneCardBlock(source: _instruction, dataSource: _source(), enablePolling: false)),
    );
    await tester.pumpAndSettle();
    // 按 DPR 2 导出 2300×1000，与设计确认图一致。
    final boundary = shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 2));
    await expectLater(image, matchesGoldenFile('goldens/01-tablet-card-100d.png'));
    image!.dispose();
  });
}
