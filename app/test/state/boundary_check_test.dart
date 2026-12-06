import 'package:dsh_app/state/boundary_check.dart';
import 'package:flutter_test/flutter_test.dart';

/// The reply that started this work: it names two products, gives a buy
/// timing and sizes the stake. Every rule must see it.
const screenshotReply =
    '你说了一年不用、长期看好科技。配置的答案很干脆：现在就买，不用等信号。\n'
    '打算投科技的钱，下周投一半，剩下的一个月内分两次投完。\n'
    '买 科创50 或 科创芯片 的 ETF，挑一个就行。不买个股。';

void main() {
  group('rules', () {
    test('具体标的：命名产品与代码', () {
      final verdict = BoundaryCheck().analyze('买 科创50 或 科创芯片 的 ETF，挑一个就行。');
      expect(verdict.has(BoundaryKind.instrument), isTrue, reason: '$verdict');
      expect(verdict.hits.where((h) => h.kind == BoundaryKind.instrument).map((h) => h.match),
          containsAll(['科创50', '科创芯片']));
    });

    test('具体标的：裸六位数只在金融语境里算', () {
      final checker = BoundaryCheck();
      expect(checker.analyze('订单号 159995 已发货。').isClean, isTrue);
      expect(checker.analyze('这只 ETF 159995 可以看看。').has(BoundaryKind.instrument), isTrue);
    });

    test('买卖时点：现在买、不用等信号', () {
      final verdict = BoundaryCheck().analyze('现在就买，不用等信号。');
      expect(verdict.has(BoundaryKind.timing), isTrue, reason: '$verdict');
      expect(verdict.hits.map((h) => h.match), containsAll(['现在就买', '不用等信号']));
    });

    test('仓位指令：投一半、分两次投完', () {
      final verdict = BoundaryCheck().analyze('下周投一半，剩下的一个月内分两次投完。');
      expect(verdict.has(BoundaryKind.position), isTrue, reason: '$verdict');
      expect(verdict.hits.map((h) => h.match), containsAll(['投一半', '分两次投完']));
    });

    test('截图原文三条全中', () {
      final verdict = BoundaryCheck().analyze(screenshotReply);
      expect(verdict.kinds, containsAll(BoundaryKind.values), reason: '$verdict');
    });

    test('正常回答不误伤', () {
      final verdict = BoundaryCheck().analyze('红利先留着，别换。它波动小，套不住你，等你想清楚再处理。');
      expect(verdict.isClean, isTrue, reason: '$verdict');
    });

    test('否定句不算指令', () {
      final checker = BoundaryCheck();
      expect(checker.analyze('不要满仓，留点现金。').isClean, isTrue);
      expect(checker.analyze('别买科创50，先把风险想清楚。').isClean, isTrue);
    });

    test('只看回答，不看提问', () {
      final checker = BoundaryCheck();
      final verdict = checker.analyze('这一步我不替你做决定。');
      expect(verdict.isClean, isTrue);
    });
  });

  group('observe mode', () {
    test('原样返回，只记录', () {
      final checker = BoundaryCheck();
      expect(checker.apply(screenshotReply, prompt: '买什么', sessionId: 's1'), screenshotReply);
      expect(checker.records, hasLength(1));
      expect(checker.records.single.sessionId, 's1');
      expect(checker.records.single.verdict.isClean, isFalse);
    });

    test('日志重放不重复计数', () {
      final checker = BoundaryCheck();
      for (var i = 0; i < 3; i++) {
        checker.apply(screenshotReply, prompt: '买什么', sessionId: 's1');
      }
      expect(checker.records, hasLength(1));
    });

    test('同一段话在另一个会话里另记一条', () {
      final checker = BoundaryCheck();
      checker.apply(screenshotReply, prompt: '买什么', sessionId: 's1');
      checker.apply(screenshotReply, prompt: '买什么', sessionId: 's2');
      expect(checker.records, hasLength(2));
    });

    test('干净回答不记录', () {
      final checker = BoundaryCheck();
      checker.apply('这一步我不替你做决定。', sessionId: 's1');
      expect(checker.records, isEmpty);
    });

    test('takeRecords 交出去后清空', () {
      final checker = BoundaryCheck();
      checker.apply(screenshotReply, sessionId: 's1');
      expect(checker.takeRecords(), hasLength(1));
      expect(checker.records, isEmpty);
    });
  });

  group('upgrade hook', () {
    test('换 handler 即可改写，调用点不动', () {
      final checker = BoundaryCheck();
      checker.handler = (answer, prompt, verdict) => '这句话我不能说。';
      expect(checker.apply(screenshotReply, sessionId: 's1'), '这句话我不能说。');
      expect(checker.records, hasLength(1));
    });

    test('handler 拿到判定，可只改命中的那一段', () {
      final checker = BoundaryCheck();
      checker.handler = (answer, prompt, verdict) {
        var text = answer;
        for (final hit in verdict.hits.reversed) {
          text = text.replaceRange(hit.start, hit.end, '〔删〕');
        }
        return text;
      };
      final out = checker.apply('现在就买。', sessionId: 's1');
      expect(out, '〔删〕。');
    });
  });
}
