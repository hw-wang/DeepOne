import 'package:dsh_app/ui/chat/onecard/one_card_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseOneCardInstruction', () {
    test('parses a valid A-share instruction', () {
      final request = parseOneCardInstruction('{"type":"one_card","code":"000729","market":"SZ"}');
      expect(request, isNotNull);
      expect(request!.code, '000729');
      expect(request.market, 'SZ');
      expect(request.symbol, '000729.SZ');
    });

    test('accepts lowercase market and pads HK codes to 5 digits', () {
      final request = parseOneCardInstruction('{"type":"one_card","code":"700","market":"hk"}');
      expect(request?.symbol, '00700.HK');
    });

    test('accepts US tickers', () {
      final request = parseOneCardInstruction('{"type":"one_card","code":"aapl","market":"US"}');
      expect(request?.symbol, 'AAPL.US');
    });

    test('ignores extra model fields and only trusts code + market', () {
      final request = parseOneCardInstruction(
        '{"type":"one_card","code":"000729","market":"SZ","name":"伪造","latest_value":99}',
      );
      expect(request?.symbol, '000729.SZ');
    });

    test('rejects wrong type, market, code format and bad json', () {
      expect(parseOneCardInstruction('{"type":"stock","code":"000729","market":"SZ"}'), isNull);
      expect(parseOneCardInstruction('{"type":"one_card","code":"000729","market":"XX"}'), isNull);
      expect(parseOneCardInstruction('{"type":"one_card","code":"729","market":"SZ"}'), isNull);
      expect(parseOneCardInstruction('{"type":"one_card","code":"000729"}'), isNull);
      expect(parseOneCardInstruction('{"type":"one_card","code":"00072A","market":"SZ"}'), isNull);
      expect(parseOneCardInstruction('not json'), isNull);
      expect(parseOneCardInstruction(''), isNull);
    });
  });

  group('dedupeOneCardBlocks', () {
    const first = '说明\n\n```one_card\n{"type":"one_card","code":"000729","market":"SZ"}\n```\n\n分析一';
    const duplicate = '```one_card\n{"type":"one_card","code":"000729","market":"SZ"}\n```';
    const other = '```one_card\n{"type":"one_card","code":"600519","market":"SH"}\n```';

    test('keeps the first block and drops repeated code+market', () {
      final result = dedupeOneCardBlocks('$first\n$duplicate\n$other');
      expect('```one_card'.allMatches(result).length, 2);
      expect('000729'.allMatches(result).length, 1);
      expect('600519'.allMatches(result).length, 1);
      expect(result, contains('说明'));
      expect(result, contains('分析一'));
    });

    test('leaves text without one_card untouched', () {
      const text = '普通回复\n\n```json\n{"a":1}\n```';
      expect(dedupeOneCardBlocks(text), text);
    });
  });
}
