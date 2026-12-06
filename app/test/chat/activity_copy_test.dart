// What the activity pill says next to its status: the `⏵` narration, and the
// live activity derived from chat state.

import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/ui/chat/activity_copy.dart';
import 'package:dsh_app/ui/chat/run_info.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/run_info_fixture.dart';
import 'support/sample_chat.dart';

void main() {
  group('narration', () {
    test('a ⏵ line at the start of a line, cut at the sentence end', () {
      expect(extractNarration('⏵ 修复登录页样式\n好的，我先看看'), '修复登录页样式');
      expect(extractNarration('先说明。\n⏵ 查一下报错原因。然后再改'), '查一下报错原因');
      expect(extractNarration('⏵ Fixing the login page. Then tests'), 'Fixing the login page');
      expect(extractNarration('⏵ 改 lib/main.dart 的入口'), '改 lib/main.dart 的入口');
      expect(extractNarration('格式是 ⏵ 加一句话'), isNull, reason: 'mid-line');
      expect(extractNarration('⏵   \n正文'), isNull);
      expect(extractNarration('⏵ 第一件\n…\n⏵ 第二件'), '第二件');
    });

    test('cut to 40 Chinese characters, at a comma when there is one', () {
      final long = '⏵ ${'很' * 30}，${'长' * 30}';
      expect(extractNarration(long), '很' * 30);
      expect(extractNarration('⏵ ${'长' * 50}')!.length, 40);
    });

    test('only a document start or LF starts a marked line', () {
      for (final prefix in ['', '\n', '正文\r\n']) {
        expect(extractNarration('$prefix⏵ 更新状态'), '更新状态');
      }
      for (final prefix in [' ', '\t', '\r', ' ', '\n ', '正文']) {
        expect(extractNarration('$prefix⏵ 仅是正文'), isNull, reason: 'prefix ${prefix.codeUnits}');
      }
      expect(extractNarration('⏵ 当前状态\n正文里 ⏵ 不是新状态'), '当前状态');
    });

    test('an empty latest marked line clears the earlier narration', () {
      for (final tail in ['', ' ', '\t\r', '\u0000\u007f', ' ', '⏵ 忽略同一行的第二个标记']) {
        expect(extractNarration('⏵ 旧状态\n正文\n⏵$tail'), isNull, reason: 'tail ${tail.codeUnits}');
      }
    });

    test('a marked line stops at LF or the next marker and strips controls', () {
      expect(extractNarration('⏵\t  第一项⏵第二项\n正文'), '第一项');
      expect(extractNarration('⏵ 旧项\r\n⏵\t 新\u0000状\t态\u007f\r\n正文'), '新状态');
      expect(extractNarration('⏵ 修复 页面 '), '修复 页面');
    });

    test('streamed text keeps the current narration until a new marked line', () {
      var text = '⏵ 当前状态\n';
      for (final unit in '持续输出正文，含行内 ⏵ 格式说明\n'.codeUnits) {
        text += String.fromCharCode(unit);
        expect(extractNarration(text), '当前状态');
      }
      text += '⏵';
      expect(extractNarration(text), isNull);
      text += ' ';
      expect(extractNarration(text), isNull);
      text += '新';
      expect(extractNarration(text), '新');
      text += '状态。后续正文';
      expect(extractNarration(text), '新状态');
    });

    test('keeps sentence, path, and display-column boundaries', () {
      expect(extractNarration('⏵ Read lib/main.dart. Then continue'), 'Read lib/main.dart');
      expect(extractNarration('⏵ Done.Next step'), 'Done');
      expect(extractNarration('⏵ Really? Then continue'), 'Really?');
      expect(extractNarration('⏵ ${'a' * 79}😀'), 'a' * 79);
      expect(extractNarration('⏵ ${'😀' * 41}'), '😀' * 40);
      expect(extractNarration('⏵ ${'a' * 70} ${'b' * 20}'), 'a' * 70);
    });

    test('selects the last marked line in a long reply', () {
      final body = '正文里提及 ⏵ 格式但不改变状态\n' * 6000;
      expect(extractNarration(body), isNull);
      expect(extractNarration('⏵ 初始状态\n$body'), '初始状态');
      expect(extractNarration('⏵ 初始状态\n$body⏵ 最新状态\n正文'), '最新状态');
      expect(extractNarration('${'⏵ 旧状态\n' * 6000}⏵ 最后状态'), '最后状态');
    });

    test('the latest reply of the turn decides; a reply without one clears it', () {
      expect(narrationOf([user(1, '修一下'), assistant(2, '⏵ 看看登录页\n先读文件')]), '看看登录页');
      expect(narrationOf([user(1, '修一下'), assistant(2, '⏵ 看看登录页\n先读文件'), assistant(3, '找到了，原因是……')]), isNull);
      expect(narrationOf([assistant(1, '⏵ 上一轮的事'), user(2, '新问题')]), isNull);
    });
  });

  group('live activity', () {
    test('a running command: short verb, its target, turn clock', () {
      final s = runInfoState();
      final a = runActivityOf(s)!;
      expect(a.kind, ActivityKind.tool);
      expect(a.title, '跑');
      expect(a.detail, 'flutter test');
      expect(a.detailIsCode, isTrue);
      expect(a.since, runInfoTestDispatched);
      expect(a.turnStart, runInfoTurnTwoStart);
      expect(a.narration, isNull, reason: 'tools have their own detail');
    });

    test('streaming: waiting for the first token, reasoning, writing', () {
      ChatState draft({String text = '', String reasoning = ''}) => ChatState(
        running: true,
        items: [
          user(1, 'hi'),
          assistant(2, text, reasoning: reasoning, streaming: true),
        ],
      );
      expect(runActivityOf(draft())!.kind, ActivityKind.waiting);
      expect(runActivityOf(draft())!.title, '模型正在处理');
      final thinking = runActivityOf(draft(reasoning: '嗯'))!;
      expect((thinking.kind, thinking.title), (ActivityKind.thinking, '模型正在处理'));
      final writing = runActivityOf(draft(text: '⏵ 解释一下\n好的'))!;
      expect((writing.kind, writing.title), (ActivityKind.writing, '写回复中'));
      expect(writing.narration, '解释一下');
    });

    test('compaction reads as its own state', () {
      final a = compactionActivity(runInfoState(), runInfoTestDispatched);
      expect(a.kind, ActivityKind.compaction);
      expect(a.title, '压缩上下文');
      expect(a.turnStart, runInfoTurnTwoStart);
    });
  });
}
