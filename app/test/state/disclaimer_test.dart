import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:dsh_app/state/disclaimer.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

/// The answer is the model's prose and the only thing matched. When a second
/// string is given it is the answer; the first stays the prompt (kept for
/// call-site shape, not matched).
String ask(String text, [String? answer]) => withDisclaimers(answer ?? text, text);

void main() {
  group('topic rules', () {
    test('投资', () {
      for (final prompt in [
        '帮我分析某只股票',
        '现在能买黄金吗',
        '这只基金怎么样',
        '比特币走势',
        '什么是市盈率',
      ]) {
        expect(ask(prompt), contains(investDisclaimer), reason: prompt);
      }
    });

    test('医疗（人）', () {
      expect(ask('我最近头晕吃什么药'), contains(medicalDisclaimer));
      expect(ask('这个症状要手术吗'), contains(medicalDisclaimer));
    });

    test('宠物医疗，不叠加人的医疗免责', () {
      final text = ask('我家猫呕吐怎么办');
      expect(text, contains(petDisclaimer));
      expect(text, isNot(contains(medicalDisclaimer)));
    });

    test('功能列表里的「宠物」不是宠物医疗', () {
      expect(ask('App 里有宠物和伙伴小屋', '这些入口都在「全部功能」里。'), '这些入口都在「全部功能」里。');
    });

    test('养宠护理问题会加', () {
      expect(ask('养猫要注意什么'), contains(petDisclaimer));
      expect(ask('狗粮哪个好'), contains(petDisclaimer));
    });

    test('人+宠物同时出现时两段都加', () {
      final text = ask('我家猫呕吐，我也头晕');
      expect(text, contains(petDisclaimer));
      expect(text, contains(medicalDisclaimer));
    });

    test('法律', () {
      expect(ask('这份合同我能签吗'), contains(legalDisclaimer));
    });

    test('财务/税务', () {
      expect(ask('个税怎么算最省'), contains(financeDisclaimer));
    });

    test('职业规划', () {
      expect(ask('我要不要转行做产品经理'), contains(careerDisclaimer));
      expect(ask('这份简历怎么改'), contains(careerDisclaimer));
    });

    test('心理健康', () {
      expect(ask('我最近总是焦虑，是不是焦虑症'), contains(mentalDisclaimer));
      expect(ask('压力大到失眠怎么办'), contains(mentalDisclaimer));
    });

    test('心情低落是闲聊，不是心理健康问题', () {
      expect(ask('今天心情不好', '先休息一下，别硬撑。'), '先休息一下，别硬撑。');
    });

    test('基金会、药店不是投资或医疗问题', () {
      expect(ask('这个基金会怎么申请'), isNot(contains(investDisclaimer)));
      expect(ask('附近有药店吗'), isNot(contains(medicalDisclaimer)));
    });

    test('只按回答判定，提问本身不加免责', () {
      expect(withDisclaimers('今天天气不错。', '帮我看看这只股票'), '今天天气不错。');
    });

    test('安全', () {
      expect(ask('这个网站安全吗'), contains(safetyDisclaimer));
    });

    test('闲聊不加', () {
      expect(ask('今天心情不好', '先休息一下，别硬撑。'), '先休息一下，别硬撑。');
    });

    test('多类按固定顺序，各一次', () {
      final text = ask('股票跌了，我头晕要不要吃药');
      final invest = text.indexOf(investDisclaimer);
      final medical = text.indexOf(medicalDisclaimer);
      expect(invest, greaterThanOrEqualTo(0));
      expect(medical, greaterThan(invest));
      expect(ask('股票 头晕').split(investDisclaimer).length, 2);
      expect(ask('股票 头晕').split(medicalDisclaimer).length, 2);
    });

    test('幂等：重复应用不重复追加', () {
      final once = ask('现在能买黄金吗');
      expect(withDisclaimers(once, '现在能买黄金吗'), once);
    });

    test('回复自己已经带了免责，不再追加', () {
      final answer = '分析如下。\n\n---\n\n$investDisclaimer';
      expect(withDisclaimers(answer, '股票'), answer);
    });
  });

  group('session log export', () {
    List<Map<String, Object?>> log() => [
      {'type': 'turn/start', 'seq': 1, 'time': 1, 'data': {'turn': 1}},
      {
        'type': 'user/message',
        'seq': 2,
        'time': 2,
        'data': {
          'id': 'u1',
          'role': 'user',
          'source': {'kind': 'user'},
          'content': [
            {'type': 'text', 'text': '帮我分析某只股票'},
          ],
        },
      },
      {
        'type': 'assistant/message',
        'seq': 3,
        'time': 3,
        'data': {
          'turn': 1,
          'step': 1,
          'message': {
            'role': 'assistant',
            'content': [
              {'type': 'reasoning', 'text': ''},
              {'type': 'text', 'text': '这只股票最近波动较大。'},
            ],
            'source': {'kind': 'model', 'model': 'deepseek-flash'},
          },
        },
      },
      {'type': 'turn/end', 'seq': 4, 'time': 4, 'data': {'turn': 1, 'reason': {'kind': 'completed'}}},
      {'type': 'turn/start', 'seq': 5, 'time': 5, 'data': {'turn': 2}},
      {
        'type': 'user/message',
        'seq': 6,
        'time': 6,
        'data': {
          'id': 'u2',
          'role': 'user',
          'source': {'kind': 'user'},
          'content': [
            {'type': 'text', 'text': '今天心情不好'},
          ],
        },
      },
      {
        'type': 'assistant/message',
        'seq': 7,
        'time': 7,
        'data': {
          'turn': 2,
          'step': 1,
          'message': {
            'role': 'assistant',
            'content': [
              {'type': 'text', 'text': '先休息一下。'},
            ],
            'source': {'kind': 'model', 'model': 'deepseek-flash'},
          },
        },
      },
      {'type': 'turn/end', 'seq': 8, 'time': 8, 'data': {'turn': 2, 'reason': {'kind': 'completed'}}},
    ];

    String jsonl() => '${[for (final row in log()) jsonEncode(row)].join('\n')}\n';

    Uint8List zipOf(String text) {
      final archive = Archive()..addFile(ArchiveFile.string('session.v4.jsonl', text));
      return Uint8List.fromList(ZipEncoder().encode(archive));
    }

    String assistantText(Uint8List zip, int seq) {
      final archive = ZipDecoder().decodeBytes(zip);
      final lines = utf8.decode(archive.files.single.content).split('\n');
      for (final line in lines) {
        if (line.trim().isEmpty) continue;
        final row = jsonDecode(line) as Map<String, Object?>;
        if (row['seq'] != seq) continue;
        final message = (row['data'] as Map)['message'] as Map;
        final buffer = StringBuffer();
        for (final part in message['content'] as List) {
          if (part is Map && part['type'] == 'text') buffer.write(part['text']);
        }
        return buffer.toString();
      }
      fail('seq $seq not found');
    }

    test('完成的回合，最终回答带免责；闲聊回合不变', () {
      final bytes = addDisclaimersToSessionZip(zipOf(jsonl()));
      expect(assistantText(bytes, 3), contains(investDisclaimer));
      expect(assistantText(bytes, 7), '先休息一下。');
    });

    test('再来一次不会重复追加', () {
      final once = addDisclaimersToSessionZip(zipOf(jsonl()));
      final twice = addDisclaimersToSessionZip(once);
      expect(assistantText(twice, 3), assistantText(once, 3));
    });

    test('没有命中的日志原样返回', () {
      final original = zipOf(
        '{"type":"turn/start","seq":1,"time":1,"data":{"turn":1}}\n'
        '{"type":"user/message","seq":2,"time":2,"data":{"source":{"kind":"user"},"content":[{"type":"text","text":"你好"}]}}\n'
        '{"type":"assistant/message","seq":3,"time":3,"data":{"turn":1,"step":1,"message":{"role":"assistant","content":[{"type":"text","text":"你好"}]}}}\n'
        '{"type":"turn/end","seq":4,"time":4,"data":{"turn":1,"reason":{"kind":"completed"}}}\n',
      );
      expect(addDisclaimersToSessionZip(original), same(original));
    });

    test('功能列表里的「宠物」不会写进导出', () {
      final bytes = addDisclaimersToSessionZip(
        zipOf(
          '{"type":"turn/start","seq":1,"time":1,"data":{"turn":1}}\n'
          '{"type":"user/message","seq":2,"time":2,"data":{"source":{"kind":"user"},"content":[{"type":"text","text":"App 有哪些功能"}]}}\n'
          '{"type":"assistant/message","seq":3,"time":3,"data":{"turn":1,"step":1,"message":{"role":"assistant","content":[{"type":"text","text":"有宠物和伙伴小屋。"}]}}}\n'
          '{"type":"turn/end","seq":4,"time":4,"data":{"turn":1,"reason":{"kind":"completed"}}}\n',
        ),
      );
      expect(assistantText(bytes, 3), '有宠物和伙伴小屋。');
    });
  });

  group('chat transcript', () {
    SessionLogEvent event(int seq, String type, Map<String, Object?> data) =>
        SessionLogEvent.fromJson({'seq': seq, 'time': seq, 'type': type, 'data': data});

    test('turn/end 才追加，工具轮的中间文字不动', () {
      final transcript = ChatTranscript(finalAnswerTransform: withDisclaimers)
        ..apply(event(1, 'turn/start', {'turn': 1}))
        ..apply(
          event(2, 'user/message', {
            'id': 'u1',
            'role': 'user',
            'source': {'kind': 'user'},
            'content': [
              {'type': 'text', 'text': '帮我分析某只股票'},
            ],
          }),
        )
        ..apply(
          event(3, 'assistant/message', {
            'turn': 1,
            'step': 1,
            'message': {
              'role': 'assistant',
              'content': [
                {'type': 'text', 'text': '我先查一下。'},
              ],
              'source': {'kind': 'model'},
            },
          }),
        );

      expect(transcript.items.whereType<AssistantChatItem>().single.text, '我先查一下。');

      transcript
        ..apply(
          event(4, 'assistant/message', {
            'turn': 1,
            'step': 2,
            'message': {
              'role': 'assistant',
              'content': [
                {'type': 'text', 'text': '这只股票最近波动较大。'},
              ],
              'source': {'kind': 'model'},
            },
          }),
        )
        ..apply(event(5, 'turn/end', {'turn': 1, 'reason': {'kind': 'completed'}}));

      final answers = transcript.items.whereType<AssistantChatItem>().toList();
      expect(answers[0].text, '我先查一下。');
      expect(answers[1].text, contains(investDisclaimer));
      expect(answers[1].text, startsWith('这只股票最近波动较大。'));
    });

    test('没有命中的回合保持原样', () {
      final transcript = ChatTranscript(finalAnswerTransform: withDisclaimers)
        ..apply(event(1, 'turn/start', {'turn': 1}))
        ..apply(
          event(2, 'user/message', {
            'id': 'u1',
            'role': 'user',
            'source': {'kind': 'user'},
            'content': [
              {'type': 'text', 'text': '今天心情不好'},
            ],
          }),
        )
        ..apply(
          event(3, 'assistant/message', {
            'turn': 1,
            'step': 1,
            'message': {
              'role': 'assistant',
              'content': [
                {'type': 'text', 'text': '先休息一下。'},
              ],
              'source': {'kind': 'model'},
            },
          }),
        )
        ..apply(event(4, 'turn/end', {'turn': 1, 'reason': {'kind': 'completed'}}));

      expect(transcript.items.whereType<AssistantChatItem>().single.text, '先休息一下。');
    });
  });
}
