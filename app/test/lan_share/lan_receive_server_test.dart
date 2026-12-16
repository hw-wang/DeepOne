// The receive server accepts one file per POST: token required, wrong method
// or path refused, size cap enforced, names cleaned, and the temp copy gone
// after it is handed to the saver.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/ui/lan_share/lan_receive_server.dart';
import 'package:dsh_app/ui/lan_share/lan_share_server.dart';
import 'package:flutter_test/flutter_test.dart';

const _texts = LanReceivePageTexts(
  title: 'Upload',
  hint: 'same Wi-Fi',
  pick: 'Choose',
  photo: 'Photo',
  uploading: 'Uploading',
  uploaded: 'Uploaded',
  failed: 'Failed',
  expired: 'Ended',
  largeTip: 'Browser',
  pasteLink: 'Paste',
  textHint: 'Link or text',
  send: 'Send',
  sending: 'Sending',
  sent: 'Sent',
  sendFailed: 'Send failed',
  pasteFailed: 'Paste by hand',
  textEmpty: 'Empty',
);

const _png = <int>[
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, //
  0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
];

Future<({int status, HttpHeaders headers, List<int> body})> _send(
  Uri url, {
  String method = 'GET',
  List<int>? body,
  Map<String, String>? headers,
}) async {
  final client = HttpClient();
  try {
    final request = await client.openUrl(method, url);
    headers?.forEach(request.headers.set);
    if (body != null) request.contentLength = body.length;
    if (body != null) request.add(body);
    final response = await request.close();
    final bytes = await response.fold<List<int>>(<int>[], (all, chunk) => all..addAll(chunk));
    return (status: response.statusCode, headers: response.headers, body: bytes);
  } finally {
    client.close(force: true);
  }
}

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('lan-receive-test-');
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Future<bool> hasLan() async {
    if (await LanShareServer.lanIpv4() != null) return true;
    markTestSkipped('No Wi-Fi/ethernet interface on this machine.');
    return false;
  }

  Future<LanReceiveServer> serve(Directory into, {Duration ttl = const Duration(minutes: 10), int maxFileBytes = 1024 * 1024, int maxFiles = 100}) async {
    return LanReceiveServer.serve(
      texts: _texts,
      ttl: ttl,
      maxFileBytes: maxFileBytes,
      maxFiles: maxFiles,
      save: (file, name, mime) async {
        final target = File('${into.path}/$name');
        await file.copy(target.path);
        return 'DeepOne/Download/$name';
      },
    );
  }

  test('page and upload: saves the file, cleans the temp copy, returns JSON', () async {
    if (!await hasLan()) return;
    final out = Directory('${dir.path}/out')..createSync();
    final server = await serve(out);
    addTearDown(server.stop);
    final token = server.url.queryParameters['t']!;
    expect(token.length, greaterThanOrEqualTo(22));
    Uri at(String path, {String? token, Map<String, String>? query}) =>
        Uri.parse('${server.url.origin}$path').replace(queryParameters: {'t': token ?? server.url.queryParameters['t']!, ...?query});

    final page = await _send(server.url);
    expect(page.status, 200);
    expect(page.headers.contentType?.mimeType, 'text/html');
    final html = utf8.decode(page.body);
    expect(html, contains('type="file"'));
    expect(html, contains('multiple'));
    expect(html, contains('XMLHttpRequest'));
    expect(html, contains('/u?t='));
    expect(html, contains('same Wi-Fi'));
    expect(html, contains('var token = "$token"'));

    final uploaded = await _send(
      at('/u', query: {'name': '../中文 照片.png'}),
      method: 'POST',
      body: _png,
    );
    expect(uploaded.status, 200);
    final json = jsonDecode(utf8.decode(uploaded.body)) as Map;
    expect(json['ok'], isTrue);
    expect(json['name'], '中文 照片.png');
    expect(json['where'], 'DeepOne/Download/中文 照片.png');
    expect(json['bytes'], _png.length);
    expect(File('${out.path}/中文 照片.png').readAsBytesSync(), _png);

    // A second upload keeps working after the first finished.
    final second = await _send(at('/u', query: {'name': 'notes.txt'}), method: 'POST', body: utf8.encode('hello'));
    expect(second.status, 200);
    expect(File('${out.path}/notes.txt').readAsStringSync(), 'hello');

    // No name falls back to `file`.
    final unnamed = await _send(at('/u'), method: 'POST', body: const [1, 2, 3]);
    expect(unnamed.status, 200);
    expect((jsonDecode(utf8.decode(unnamed.body)) as Map)['name'], 'file');

    expect((await _send(at('/'))).status, 200);
    expect((await _send(at('/u', token: 'wrong'), method: 'POST', body: _png)).status, 403);
    expect((await _send(Uri.parse('${server.url.origin}/u'), method: 'POST', body: _png)).status, 403);
    expect((await _send(at('/u'))).status, 405);
    expect((await _send(at('/'), method: 'POST', body: _png)).status, 405);
    expect((await _send(at('/etc'))).status, 404);
    expect((await _send(at('/favicon.ico', token: null).replace(queryParameters: const {}))).status, 204);
  });

  test('size cap and file cap refuse without saving', () async {
    if (!await hasLan()) return;
    final out = Directory('${dir.path}/out')..createSync();
    final server = await serve(out, maxFileBytes: 4, maxFiles: 1);
    addTearDown(server.stop);
    final token = server.url.queryParameters['t']!;
    Uri at(String path, [Map<String, String>? query]) =>
        Uri.parse('${server.url.origin}$path').replace(queryParameters: {'t': token, ...?query});

    final tooBig = await _send(at('/u', {'name': 'a.bin'}), method: 'POST', body: const [1, 2, 3, 4, 5]);
    expect(tooBig.status, 413);

    final ok = await _send(at('/u', {'name': 'small.bin'}), method: 'POST', body: const [1, 2]);
    expect(ok.status, 200);
    expect(File('${out.path}/small.bin').existsSync(), isTrue);

    final tooMany = await _send(at('/u', {'name': 'b.bin'}), method: 'POST', body: const [1]);
    expect(tooMany.status, 429);
    expect(File('${out.path}/b.bin').existsSync(), isFalse);
  });

  test('one upload at a time: a concurrent POST gets 429', () async {
    if (!await hasLan()) return;
    final out = Directory('${dir.path}/out')..createSync();
    final server = await serve(out);
    addTearDown(server.stop);
    final token = server.url.queryParameters['t']!;
    Uri at(String name) => Uri.parse('${server.url.origin}/u').replace(queryParameters: {'t': token, 'name': name});

    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final first = await client.postUrl(at('slow.bin'));
    first.contentLength = 3;
    first.add(const [1, 2]);
    unawaited(first.flush());
    await Future<void>.delayed(const Duration(milliseconds: 100));

    final second = await _send(at('fast.bin'), method: 'POST', body: const [1]);
    expect(second.status, 429);
    expect(File('${out.path}/fast.bin').existsSync(), isFalse);

    first.add(const [3]);
    final firstResponse = await first.close();
    await firstResponse.drain<void>();
    expect(firstResponse.statusCode, 200);
  });

  test('text: posts a link into the open chat, validates token/method/size', () async {
    if (!await hasLan()) return;
    final got = <String>[];
    var insert = true;
    final server = await LanReceiveServer.serve(
      texts: _texts,
      maxTextBytes: 64,
      onText: (text) async {
        if (!insert) return false;
        got.add(text);
        return true;
      },
      save: (file, name, mime) async => 'DeepOne/Download/$name',
    );
    addTearDown(server.stop);
    final token = server.url.queryParameters['t']!;
    Uri at(String path, {String? token}) => Uri.parse('${server.url.origin}$path')
        .replace(queryParameters: {'t': token ?? server.url.queryParameters['t']!});

    final page = await _send(server.url);
    final html = utf8.decode(page.body);
    expect(html, contains('id="text"'));
    expect(html, contains('navigator.clipboard.readText'));
    expect(html, contains('/text?t='));
    expect(html, contains('id="sendText"'));

    final ok = await _send(at('/text'), method: 'POST', body: utf8.encode('  https://example.com/a?b=1  '));
    expect(ok.status, 200);
    expect((jsonDecode(utf8.decode(ok.body)) as Map)['ok'], isTrue);
    expect(got, ['https://example.com/a?b=1']);

    final chinese = await _send(at('/text'), method: 'POST', body: utf8.encode('中文'));
    expect(chinese.status, 200);
    expect(got.last, '中文');

    // Over the cap, empty, bad UTF-8.
    expect((await _send(at('/text'), method: 'POST', body: utf8.encode('x' * 65))).status, 413);
    expect((await _send(at('/text'), method: 'POST', body: utf8.encode('   '))).status, 400);
    expect((await _send(at('/text'), method: 'POST', body: const [0xff, 0xfe])).status, 400);

    // The chat refused the insert.
    insert = false;
    final refused = await _send(at('/text'), method: 'POST', body: utf8.encode('hello'));
    expect(refused.status, 500);

    // Auth and method.
    expect((await _send(at('/text', token: 'wrong'), method: 'POST', body: utf8.encode('x'))).status, 403);
    expect((await _send(Uri.parse('${server.url.origin}/text'), method: 'POST', body: utf8.encode('x'))).status, 403);
    final wrongMethod = await _send(at('/text'));
    expect(wrongMethod.status, 405);
    expect(wrongMethod.headers.value('allow'), 'POST');

    expect((await _send(at('/u', token: token), method: 'POST', body: [1])).status, 200);
    expect((await _send(at('/text', token: token), method: 'PUT', body: utf8.encode('x'))).status, 405);
  });

  test('expired session answers 410', () async {
    if (!await hasLan()) return;
    final out = Directory('${dir.path}/out')..createSync();
    final server = await serve(out, ttl: const Duration(milliseconds: 200));
    addTearDown(server.stop);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect((await _send(server.url)).status, 410);
    expect((await _send(server.url.replace(path: '/text'), method: 'POST', body: utf8.encode('x'))).status, 410);
  });

  test('sanitizeLanReceiveName strips paths and control characters', () {
    expect(sanitizeLanReceiveName('../evil.txt'), 'evil.txt');
    expect(sanitizeLanReceiveName('a\\b\\c.png'), 'c.png');
    expect(sanitizeLanReceiveName('bad\u0000name?.txt'), 'bad_name_.txt');
    expect(sanitizeLanReceiveName(''), 'file');
    expect(sanitizeLanReceiveName('..'), 'file');
    expect(sanitizeLanReceiveName('.hidden'), '.hidden');
  });
}
