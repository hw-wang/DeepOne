// 免责声明在聊天里的样子：比正文小、用次要色、不用斜体。文案本身由
// withDisclaimers 追加，这里只验证显示层把它单独画小。

import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';

const _notice = '免责声明：以上内容仅为信息整理与分析演示，不构成任何投资建议、要约或招揽，也不构成买卖推荐。';

AssistantChatItem _answer(String text) =>
    AssistantChatItem(id: 'a2', seq: 2, time: DateTime(2026, 12, 9), text: text, reasoning: '');

void main() {
  setUpAll(loadTestFonts);

  testWidgets('免责声明比正文小，用次要色，不斜体', (tester) async {
    usePhoneView(tester);
    mockClipboard(tester);
    final state = ChatState(
      items: [
        UserChatItem(seq: 1, time: DateTime(2026, 12, 9), text: '看看这只股票', images: const [], files: const []),
        _answer('分析如下。\n\n---\n\n$_notice'),
      ],
      title: '测试',
      loading: false,
    );
    final harness = ChatHarness(session: 's1', states: {'s1': state});
    await tester.pumpWidget(testApp(const ChatScreen(), overrides: harness.overrides));
    await pumpFrames(tester);

    final finder = find.text(_notice);
    expect(finder, findsOneWidget);
    final style = tester.widget<Text>(finder).style!;
    final scheme = Theme.of(tester.element(finder)).colorScheme;
    // 正文 bodyLarge 是 16；免责 0.75 × 16 = 12。
    expect(style.fontSize, 12);
    expect(style.color, scheme.onSurfaceVariant);
    expect(style.fontStyle, isNot(FontStyle.italic));
  });
}
