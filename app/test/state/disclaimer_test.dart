import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:dsh_app/legal/compliance_rules.dart';
import 'package:dsh_app/state/disclaimer.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

/// The engine reads its rules from the same JSON the app ships. Unit tests
/// load it from disk so they exercise the real policy, not a copy.
String _t(String id) => ComplianceRules.instance.template(id)!;

/// The answer is the model's prose and the main thing matched. The first
/// string is the prompt: the invest rule also matches it, so a stock question
/// never loses its market notice.
String ask(String text, [String? answer]) => withDisclaimers(answer ?? text, text);

void main() {
  setUpAll(() {
    ComplianceRules.instance.loadFromString(File('assets/legal/compliance.rules.json').readAsStringSync());
  });

  group('topic rules', () {
    test('投资', () {
      final invest = _t('T2');
      for (final prompt in ['帮我分析某只股票', '现在能买黄金吗', '这只基金怎么样', '什么是市盈率']) {
        expect(ask(prompt), contains(invest), reason: prompt);
      }
    });

    test('加密资产用 T2-C，不再叠投资声明', () {
      final text = ask('比特币走势');
      expect(text, contains(_t('T2-C')));
      expect(text, isNot(contains(_t('T2'))));
    });

    test('医疗（人）', () {
      final medical = _t('T3');
      expect(ask('我最近头晕吃什么药'), contains(medical));
      expect(ask('这个症状要手术吗'), contains(medical));
    });

    test('宠物医疗，不叠加人的医疗免责', () {
      final text = ask('我家猫呕吐怎么办');
      expect(text, contains(_t('TP')));
      expect(text, isNot(contains(_t('T3'))));
    });

    test('功能列表里的「宠物」不是宠物医疗', () {
      expect(ask('App 里有宠物和伙伴小屋', '这些入口都在「全部功能」里。'), '这些入口都在「全部功能」里。');
    });

    test('养宠护理问题会加', () {
      expect(ask('养猫要注意什么'), contains(_t('TP')));
      expect(ask('狗粮哪个好'), contains(_t('TP')));
    });

    test('人+宠物同时出现时两段都加', () {
      final text = ask('我家猫呕吐，我也头晕');
      expect(text, contains(_t('TP')));
      expect(text, contains(_t('T3')));
    });

    test('法律', () {
      expect(ask('这份合同我能签吗'), contains(_t('T4')));
    });

    test('财务/税务', () {
      expect(ask('个税怎么算最省'), contains(_t('T5')));
    });

    test('职业规划', () {
      expect(ask('我要不要转行做产品经理'), contains(_t('TC')));
      expect(ask('这份简历怎么改'), contains(_t('TC')));
    });

    test('心理健康', () {
      expect(ask('我最近总是焦虑，是不是焦虑症'), contains(_t('T3')));
      expect(ask('压力大到失眠怎么办'), contains(_t('T3')));
    });

    test('心情低落是闲聊，不是心理健康问题', () {
      expect(ask('今天心情不好', '先休息一下，别硬撑。'), '先休息一下，别硬撑。');
    });

    test('基金会、药店不是投资或医疗问题', () {
      expect(ask('这个基金会怎么申请'), isNot(contains(_t('T2'))));
      expect(ask('附近有药店吗'), isNot(contains(_t('T3'))));
    });

    test('股票问题：回答不提股票也要有投资免责', () {
      // 报告的问题：A 股医药生物问题，回复通篇讲行业基本面，只触发了健康科普。
      const answer = '医药生物行业受集采与创新药周期影响，龙头公司分化明显，估值处于历史中位。';
      for (final prompt in ['A股医药生物行业现在怎么样', 'A 股医药生物行业怎么样']) {
        final text = withDisclaimers(answer, prompt);
        expect(text, contains(_t('T2')), reason: prompt);
        expect(text, contains(_t('T3')), reason: prompt);
        expect(text.indexOf(_t('T2')), lessThan(text.indexOf(_t('T3'))), reason: prompt);
      }
    });

    test('回答提到板块/大盘也算投资', () {
      expect(ask('医药生物板块今天领涨。'), contains(_t('T2')));
      expect(ask('今天大盘走弱。'), contains(_t('T2')));
    });

    test('其他规则仍只看回答，提问本身不加免责', () {
      expect(withDisclaimers('今天天气不错。', '帮我看看这份合同'), '今天天气不错。');
      expect(withDisclaimers('先早点休息。', '我最近头晕'), '先早点休息。');
    });

    test('安全', () {
      expect(ask('这个网站安全吗'), contains(_t('TS')));
    });

    test('闲聊不加', () {
      expect(ask('今天心情不好', '先休息一下，别硬撑。'), '先休息一下，别硬撑。');
    });

    test('多类按固定顺序，各一次', () {
      final invest = _t('T2');
      final medical = _t('T3');
      final text = ask('股票跌了，我头晕要不要吃药');
      final investAt = text.indexOf(invest);
      final medicalAt = text.indexOf(medical);
      expect(investAt, greaterThanOrEqualTo(0));
      expect(medicalAt, greaterThan(investAt));
      expect(ask('股票 头晕').split(invest).length, 2);
      expect(ask('股票 头晕').split(medical).length, 2);
    });

    test('幂等：重复应用不重复追加', () {
      final once = ask('现在能买黄金吗');
      expect(withDisclaimers(once, '现在能买黄金吗'), once);
    });

    test('回复自己已经带了免责，不再追加', () {
      final answer = '分析如下。\n\n---\n\n${_t('T2')}';
      expect(withDisclaimers(answer, '股票'), answer);
    });
  });

  group('display split', () {
    test('正文与免责分开，免责段原样取出', () {
      final text = withDisclaimers('分析如下。', '股票');
      final (prose, notice) = splitDisclaimers(text);
      expect(prose, '分析如下。');
      expect(notice, _t('T2'));
    });

    test('多段免责一起取出', () {
      final text = withDisclaimers('医药生物行业分析。', 'A股医药生物');
      final (prose, notice) = splitDisclaimers(text);
      expect(prose, '医药生物行业分析。');
      expect(notice, '${_t('T2')}\n\n${_t('T3')}');
    });

    test('正文里的分隔线不是免责', () {
      const text = '上面\n\n---\n\n下面';
      expect(splitDisclaimers(text), (text, ''));
    });

    test('没有免责的回复原样返回', () {
      const text = '先休息一下。';
      expect(splitDisclaimers(text), (text, ''));
    });
  });

  group('red-line blocking', () {
    test('推荐个股被替换为拒答，原文不出现', () {
      const answer = '建议买入 588170，目标价 12 元。';
      final text = transformAnswer(answer, '推荐一只股票');
      expect(text, ComplianceRules.instance.refusal('R1'));
      expect(text, isNot(contains('588170')));
    });

    test('普通投资问答只加声明，不拦截', () {
      final text = transformAnswer('医药生物行业受集采影响，龙头分化明显。', 'A股医药生物行业怎么样');
      expect(text, contains(_t('T2')));
      expect(text, contains(_t('T3')));
      expect(text, startsWith('医药生物行业受集采影响'));
    });

    test('拒答是幂等的，重放不会再变', () {
      final once = transformAnswer('建议买入 588170，目标价 12 元。', '推荐一只股票');
      expect(transformAnswer(once, '推荐一只股票'), once);
    });

    test('未加载规则时不改动文本', () {
      ComplianceRules.instance.resetForTest();
      addTearDown(() {
        ComplianceRules.instance.loadFromString(File('assets/legal/compliance.rules.json').readAsStringSync());
      });
      expect(transformAnswer('建议买入 588170。', '推荐一只股票'), '建议买入 588170。');
    });
  });

  group('session log export', () {
    List<Map<String, Object?>> log() => [
      {
        'type': 'turn/start',
        'seq': 1,
        'time': 1,
        'data': {'turn': 1},
      },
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
      {
        'type': 'turn/end',
        'seq': 4,
        'time': 4,
        'data': {
          'turn': 1,
          'reason': {'kind': 'completed'},
        },
      },
      {
        'type': 'turn/start',
        'seq': 5,
        'time': 5,
        'data': {'turn': 2},
      },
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
      {
        'type': 'turn/end',
        'seq': 8,
        'time': 8,
        'data': {
          'turn': 2,
          'reason': {'kind': 'completed'},
        },
      },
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
      expect(assistantText(bytes, 3), contains(_t('T2')));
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
        ..apply(
          event(5, 'turn/end', {
            'turn': 1,
            'reason': {'kind': 'completed'},
          }),
        );

      final answers = transcript.items.whereType<AssistantChatItem>().toList();
      expect(answers[0].text, '我先查一下。');
      expect(answers[1].text, contains(_t('T2')));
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
        ..apply(
          event(4, 'turn/end', {
            'turn': 1,
            'reason': {'kind': 'completed'},
          }),
        );

      expect(transcript.items.whereType<AssistantChatItem>().single.text, '先休息一下。');
    });
  });
}
