// The share server answers one file: its page, an inline preview and a
// download; a wrong token is refused, an unknown path is not found, time-up
// and closed are gone.

import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/ui/lan_share/lan_share_server.dart';
import 'package:flutter_test/flutter_test.dart';

const _texts = LanSharePageTexts(hint: 'on the same Wi-Fi', download: 'Download', noPreview: 'No preview', expired: 'Ended');

/// A 1×1 PNG.
const _png = <int>[
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, //
  0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4,
  0x89, 0x00, 0x00, 0x00, 0x0a, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9c, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0d, 0x0a, 0x2d, 0xb4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4e, 0x44, 0xae,
  0x42, 0x60, 0x82,
];

Future<({int status, HttpHeaders headers, List<int> body})> _get(Uri url) async {
  final client = HttpClient();
  try {
    final response = await (await client.getUrl(url)).close();
    final body = await response.fold<List<int>>(<int>[], (all, chunk) => all..addAll(chunk));
    return (status: response.statusCode, headers: response.headers, body: body);
  } finally {
    client.close(force: true);
  }
}

void main() {
  late Directory dir;
  late File png;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('lan-share-test-');
    png = File('${dir.path}/photo.png')..writeAsBytesSync(_png);
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  /// A share needs a Wi-Fi/ethernet address to point the QR at.
  Future<bool> hasLan() async {
    if (await LanShareServer.lanIpv4() != null) return true;
    markTestSkipped('No Wi-Fi/ethernet interface on this machine.');
    return false;
  }

  test('serves the page, the preview and the download, and nothing else', () async {
    if (!await hasLan()) return;
    final server = await LanShareServer.serve(png, name: 'photo.png', texts: _texts);
    addTearDown(server.stop);
    final token = server.url.queryParameters['t'];
    expect(token, isNotEmpty);
    expect(server.url.path, '/');
    expect(server.url.queryParameters['t'], token);

    Uri at(String path, {String? token}) => server.url.replace(path: path, queryParameters: {'t': token ?? server.url.queryParameters['t']!});

    final page = await _get(server.url);
    expect(page.status, 200);
    expect(page.headers.contentType?.mimeType, 'text/html');
    final html = utf8.decode(page.body);
    expect(html, contains('photo.png'));
    expect(html, contains('/v?t=$token'));
    expect(html, contains('/f?t=$token'));
    expect(html, contains('on the same Wi-Fi'));

    final preview = await _get(at('/v'));
    expect(preview.status, 200);
    expect(preview.headers.contentType?.mimeType, 'image/png');
    expect(preview.headers.value('content-disposition'), startsWith('inline;'));
    expect(preview.body, _png);

    final download = await _get(at('/f'));
    expect(download.status, 200);
    expect(download.headers.value('content-disposition'), startsWith('attachment;'));
    expect(download.headers.value('content-disposition'), contains('photo.png'));
    expect(download.body, _png);

    expect((await _get(at('/'))).status, 200);
    expect((await _get(at('/v', token: 'wrong'))).status, 403);
    expect((await _get(at('/f', token: ''))).status, 403);
    expect((await _get(at('/etc'))).status, 404);
    expect((await _get(at('/v/../etc'))).status, 404);
    expect((await _get(server.url.replace(path: '/favicon.ico', queryParameters: const {}))).status, 204);
  });

  test('a text file is previewed inline, escaped', () async {
    if (!await hasLan()) return;
    final notes = File('${dir.path}/notes.md')..writeAsStringSync('<b>hi</b>\nsecond line');
    final server = await LanShareServer.serve(notes, name: 'notes.md', texts: _texts);
    addTearDown(server.stop);

    final html = utf8.decode((await _get(server.url)).body);
    expect(html, contains('&lt;b&gt;hi&lt;/b&gt;'));
    expect(html, contains('second line'));

    final preview = await _get(server.url.replace(path: '/v'));
    expect(preview.status, 200);
    expect(preview.headers.contentType?.mimeType, 'text/markdown');
    expect(preview.headers.contentType?.charset, 'utf-8');
  });

  test('time up is 410, then the port closes', () async {
    if (!await hasLan()) return;
    final server = await LanShareServer.serve(
      png,
      name: 'photo.png',
      texts: _texts,
      ttl: const Duration(milliseconds: 200),
    );
    addTearDown(server.stop);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect((await _get(server.url)).status, 410);

    await server.stop();
    await expectLater(_get(server.url), throwsA(isA<SocketException>()));
  });
}
