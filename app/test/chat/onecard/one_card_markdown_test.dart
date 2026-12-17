import 'package:dsh_app/ui/chat/onecard/one_card_widget.dart';
import 'package:dsh_app/ui/chat/render/markdown_body.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/harness.dart';

void main() {
  test('prepareSource drops duplicate one_card blocks', () {
    const text =
        '先看这只：\n\n'
        '```one_card\n{"type":"one_card","code":"000729","market":"SZ"}\n```\n\n'
        '再看一次：\n\n'
        '```one_card\n{"type":"one_card","code":"000729","market":"SZ"}\n```\n';
    final source = MarkdownBody.prepareSource(text, repairBareViews: true);
    expect('```one_card'.allMatches(source).length, 1);
    expect(source, contains('先看这只'));
    expect(source, contains('再看一次'));
  });

  testWidgets('MarkdownBody renders a one_card block as a native card, not code', (tester) async {
    const text =
        '下面是 ⊙ne 卡片：\n\n'
        '```one_card\n{"type":"one_card","code":"000729","market":"SZ"}\n```\n\n'
        '后面是分析。';
    await tester.pumpWidget(
      testApp(
        const Scaffold(
          body: SingleChildScrollView(
            padding: EdgeInsets.all(12),
            child: SizedBox(width: 358, child: MarkdownBody(text: text, repairBareViews: true)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(OneCardBlock), findsOneWidget);
    expect(find.textContaining('"type":"one_card"'), findsNothing);
    expect(find.text('下面是 ⊙ne 卡片：'), findsOneWidget);
    expect(find.text('后面是分析。'), findsOneWidget);
  });

  testWidgets('invalid one_card block is discarded silently', (tester) async {
    const text = '开头\n\n```one_card\n{"type":"one_card","code":"123","market":"SZ"}\n```\n\n结尾';
    await tester.pumpWidget(
      testApp(
        const Scaffold(
          body: SingleChildScrollView(
            padding: EdgeInsets.all(12),
            child: SizedBox(width: 358, child: MarkdownBody(text: text, repairBareViews: true)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(OneCardBlock), findsWidgets); // 块被识别，但内部解析失败不渲染
    expect(find.textContaining('⊙ne'), findsNothing);
    expect(find.textContaining('"code":"123"'), findsNothing);
    expect(find.text('开头'), findsOneWidget);
    expect(find.text('结尾'), findsOneWidget);
  });
}
