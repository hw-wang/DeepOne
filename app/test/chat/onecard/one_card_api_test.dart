import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/ui/chat/onecard/one_card_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, dynamic> _fixture(String name) =>
    jsonDecode(File('test/chat/onecard/fixtures/$name').readAsStringSync()) as Map<String, dynamic>;

void main() {
  test('apiBase strips a trailing /pto and keeps the host', () {
    expect(OneCardApi(baseUrl: 'https://example.test/pto').apiBase, 'https://example.test/api');
    expect(OneCardApi(baseUrl: 'https://example.test').apiBase, 'https://example.test/api');
    expect(OneCardApi(baseUrl: 'https://example.test/api/').apiBase, 'https://example.test/api');
  });

  test('fetchCard sends symbol and bearer token, parses snapshot', () async {
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      return http.Response.bytes(
        utf8.encode(jsonEncode(_fixture('000729_card.json'))),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    final api = OneCardApi(client: client, baseUrl: 'https://example.test/pto', token: 'secret-token');
    final card = await api.fetchCard('000729.SZ');

    expect(requests.single.url.toString(), 'https://example.test/api/one-card?symbol=000729.SZ');
    expect(requests.single.headers['Authorization'], 'Bearer secret-token');
    expect(card.securityCode, '000729');
    expect(card.securityName, '燕京啤酒');
    expect(card.latestValue, 20);
    expect(card.dailyMaxDrawdown, 5);
    expect(card.dailyMaxGain, 0);
    expect(card.snapshotAlertStatus, 10);
    expect(card.updateTime, '2026-12-17 15:05');
  });

  test('fetchHistory passes range and parses points', () async {
    Uri? url;
    final client = MockClient((request) async {
      url = request.url;
      return http.Response.bytes(
        utf8.encode(jsonEncode(_fixture('000729_100d.json'))),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    final api = OneCardApi(client: client, baseUrl: 'https://example.test', token: 't');
    final history = await api.fetchHistory('000729.SZ', range: '100d');

    expect(url.toString(), 'https://example.test/api/one-history?symbol=000729.SZ&range=100d');
    expect(history.period, 100);
    expect(history.capThreshold, 70);
    expect(history.data, hasLength(100));
    expect(history.data.last.date, '2026-12-17');
    expect(history.data.last.ptoNav, 1.1406);
    expect(history.data.last.baselineNav, 0.9824);
    expect(history.data.last.ptoPercentile, 20);
  });

  test('404 maps to OneCardApiException.notFound', () async {
    final client = MockClient(
      (_) async => http.Response(jsonEncode({'error': 'no snapshot for 000001.HK', 'code': 'snapshot_not_found'}), 404),
    );
    final api = OneCardApi(client: client, baseUrl: 'https://example.test', token: 't');
    await expectLater(
      api.fetchCard('000001.HK'),
      throwsA(
        isA<OneCardApiException>()
            .having((e) => e.statusCode, 'statusCode', 404)
            .having((e) => e.code, 'code', 'snapshot_not_found')
            .having((e) => e.notFound, 'notFound', true),
      ),
    );
  });

  test('missing base url fails closed with bad_base_url', () async {
    final api = OneCardApi(client: MockClient((_) async => http.Response('{}', 200)), baseUrl: '', token: 't');
    await expectLater(
      api.fetchCard('000729.SZ'),
      throwsA(isA<OneCardApiException>().having((e) => e.code, 'code', 'bad_base_url')),
    );
  });
}
