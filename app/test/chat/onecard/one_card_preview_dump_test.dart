// One Card 示意图导出（不是断言测试）：用 000729.SZ 燕京啤酒的真实接口数据渲染组件，
// 把 PNG 写到 DSH_ONECARD_PREVIEW_OUT 指定的目录，供 R0 确认设计。
//
//   DSH_TEST_FONT_DIR=<fonts> DSH_ONECARD_PREVIEW_OUT=<folder> \
//     flutter test test/chat/onecard/one_card_preview_dump_test.dart

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dsh_app/ui/chat/onecard/one_card_api.dart';
import 'package:dsh_app/ui/chat/onecard/one_card_models.dart';
import 'package:dsh_app/ui/chat/onecard/one_card_palette.dart';
import 'package:dsh_app/ui/chat/onecard/one_card_widget.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';
import '../../support/test_fonts.dart' show withTestFonts;

final _outDir = Platform.environment['DSH_ONECARD_PREVIEW_OUT'];

Map<String, dynamic> _fixture(String name) =>
    jsonDecode(File('test/chat/onecard/fixtures/$name').readAsStringSync()) as Map<String, dynamic>;

class _FixtureSource implements OneCardDataSource {
  _FixtureSource(this.card, this.history);
  Map<String, dynamic> card;
  Map<String, Map<String, dynamic>> history;
  Object? cardError;

  @override
  Future<OneCardData> fetchCard(String symbol) async {
    if (cardError != null) throw cardError!;
    return OneCardData.fromJson(card);
  }

  @override
  Future<OneHistoryData> fetchHistory(String symbol, {int? period, String? range}) async =>
      OneHistoryData.fromJson(history[range] ?? history['100d']!);
}

_FixtureSource _source() => _FixtureSource(_fixture('000729_card.json'), {
  '100d': _fixture('000729_100d.json'),
  '6m': _fixture('000729_6m.json'),
  '1y': _fixture('000729_1y.json'),
});

ThemeData _theme(Brightness brightness) {
  final base = brightness == Brightness.dark ? buildDarkTheme() : buildLightTheme();
  // 测试环境没有 HarmonyOS_Sans：全篇用已加载的 Noto Sans CJK SC，Latin/数字/CJK 都有字形。
  final named = base.copyWith(
    textTheme: base.textTheme.apply(fontFamily: cjkFamily, fontFamilyFallback: const [cjkFamily]),
  );
  return withTestFonts(named);
}

Widget _stage(GlobalKey shot, Widget child, {required double width, Brightness brightness = Brightness.light}) {
  final palette = brightness == Brightness.dark ? OneCardPalette.darkPalette : OneCardPalette.light;
  return RepaintBoundary(
    key: shot,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: _theme(brightness),
      home: Scaffold(
        backgroundColor: palette.bg,
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: SizedBox(width: width, child: child),
        ),
      ),
    ),
  );
}

Future<void> _dump(WidgetTester tester, GlobalKey shot, String name) async {
  final boundary = shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    await File('$_outDir/$name').writeAsBytes(bytes!.buffer.asUint8List(), flush: true);
  });
}

const _instruction = '{"type":"one_card","code":"000729","market":"SZ"}';

void main() {
  group(
    'one card preview',
    skip: _outDir == null ? 'set DSH_ONECARD_PREVIEW_OUT=<folder> to render the PNGs' : false,
    () {
      setUpAll(() {
        Directory(_outDir!).createSync(recursive: true);
      });

      testWidgets('phone card default (100日)', (tester) async {
        tester.view.devicePixelRatio = 2;
        tester.view.physicalSize = const Size(780, 1400);
        addTearDown(tester.view.reset);
        final shot = GlobalKey();
        await tester.pumpWidget(
          _stage(shot, OneCardBlock(source: _instruction, dataSource: _source(), enablePolling: false), width: 358),
        );
        await tester.pumpAndSettle();
        await _dump(tester, shot, '01-phone-card-100d.png');
      });

      testWidgets('phone card half-year (半年)', (tester) async {
        tester.view.devicePixelRatio = 2;
        tester.view.physicalSize = const Size(780, 1400);
        addTearDown(tester.view.reset);
        final shot = GlobalKey();
        await tester.pumpWidget(
          _stage(shot, OneCardBlock(source: _instruction, dataSource: _source(), enablePolling: false), width: 358),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('半年'));
        await tester.pumpAndSettle();
        await _dump(tester, shot, '02-phone-card-6m.png');
      });

      testWidgets('phone card one year (1年)', (tester) async {
        tester.view.devicePixelRatio = 2;
        tester.view.physicalSize = const Size(780, 1400);
        addTearDown(tester.view.reset);
        final shot = GlobalKey();
        await tester.pumpWidget(
          _stage(shot, OneCardBlock(source: _instruction, dataSource: _source(), enablePolling: false), width: 358),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('1年'));
        await tester.pumpAndSettle();
        await _dump(tester, shot, '03-phone-card-1y.png');
      });

      testWidgets('phone card dark theme', (tester) async {
        tester.view.devicePixelRatio = 2;
        tester.view.physicalSize = const Size(780, 1400);
        addTearDown(tester.view.reset);
        final shot = GlobalKey();
        await tester.pumpWidget(
          _stage(
            shot,
            OneCardBlock(source: _instruction, dataSource: _source(), enablePolling: false),
            width: 358,
            brightness: Brightness.dark,
          ),
        );
        await tester.pumpAndSettle();
        await _dump(tester, shot, '04-phone-card-dark.png');
      });

      testWidgets('tablet card three equal columns', (tester) async {
        tester.view.devicePixelRatio = 2;
        tester.view.physicalSize = const Size(2100, 1000);
        addTearDown(tester.view.reset);
        final shot = GlobalKey();
        await tester.pumpWidget(
          _stage(shot, OneCardBlock(source: _instruction, dataSource: _source(), enablePolling: false), width: 1024),
        );
        await tester.pumpAndSettle();
        await _dump(tester, shot, '05-tablet-card-3col.png');
      });

      testWidgets('state: snapshot not found (404)', (tester) async {
        tester.view.devicePixelRatio = 2;
        tester.view.physicalSize = const Size(780, 420);
        addTearDown(tester.view.reset);
        final shot = GlobalKey();
        final source = _source()
          ..cardError = const OneCardApiException('snapshot_not_found', 'missing', statusCode: 404);
        await tester.pumpWidget(
          _stage(shot, OneCardBlock(source: _instruction, dataSource: source, enablePolling: false), width: 358),
        );
        await tester.pumpAndSettle();
        await _dump(tester, shot, '06-state-not-found.png');
      });

      testWidgets('state: data unavailable with retry', (tester) async {
        tester.view.devicePixelRatio = 2;
        tester.view.physicalSize = const Size(780, 420);
        addTearDown(tester.view.reset);
        final shot = GlobalKey();
        final source = _source()..cardError = const OneCardApiException('network_error', 'offline');
        await tester.pumpWidget(
          _stage(shot, OneCardBlock(source: _instruction, dataSource: source, enablePolling: false), width: 358),
        );
        await tester.pumpAndSettle();
        await _dump(tester, shot, '07-state-unavailable.png');
      });

      testWidgets('state: loading', (tester) async {
        tester.view.devicePixelRatio = 2;
        tester.view.physicalSize = const Size(780, 420);
        addTearDown(tester.view.reset);
        final shot = GlobalKey();
        final pending = _PendingSource();
        await tester.pumpWidget(
          _stage(shot, OneCardBlock(source: _instruction, dataSource: pending, enablePolling: false), width: 358),
        );
        await tester.pump(const Duration(milliseconds: 50));
        await _dump(tester, shot, '08-state-loading.png');
      });
    },
  );
}

class _PendingSource implements OneCardDataSource {
  final Completer<OneCardData> _card = Completer<OneCardData>();
  final Completer<OneHistoryData> _history = Completer<OneHistoryData>();

  @override
  Future<OneCardData> fetchCard(String symbol) => _card.future;

  @override
  Future<OneHistoryData> fetchHistory(String symbol, {int? period, String? range}) => _history.future;
}
