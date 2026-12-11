// One file on the LAN, for the QR sheet: a small HTTP server that answers
// only this file — its page, an inline preview and a download — on a random
// port with a random token, until the sheet closes or the time runs out.
//
// Nothing else is reachable: the file is fixed when the server starts, there
// is no listing and no path from the URL, so a wrong or missing token gets
// 403, an unknown path 404, and an expired share 410 before its port closes.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../../state/artifacts.dart' show baseName, mimeTypeOf;

/// Why a share could not start.
class LanShareException implements Exception {
  const LanShareException(this.code);

  /// `no-network`: no IPv4 address on a Wi-Fi/ethernet interface.
  /// `server`: the port could not be opened.
  final String code;

  @override
  String toString() => 'LanShareException($code)';
}

/// The words the share page shows, in the app's language. Built by the sheet
/// from [AppL10n]; the server itself knows no l10n.
class LanSharePageTexts {
  const LanSharePageTexts({required this.hint, required this.download, required this.noPreview, required this.expired});

  /// 「同一 Wi-Fi 下打开，10 分钟内有效」 under the file name.
  final String hint;

  /// 「下载文件」 on the page's button.
  final String download;

  /// Shown instead of a preview for a type the page cannot show.
  final String noPreview;

  /// Body of the 410, after the share expired or was closed.
  final String expired;
}

/// A running share. [url] is what the QR encodes; [stop] closes the port.
class LanShareServer {
  LanShareServer._(
    this._server,
    this._file,
    this._token,
    this._texts, {
    required this.name,
    required this.url,
    required this.expiresAt,
    required this.ttl,
  });

  /// Writes nothing; serves [file] as [name] until [ttl] passes.
  static Future<LanShareServer> serve(
    File file, {
    required String name,
    required LanSharePageTexts texts,
    Duration ttl = const Duration(minutes: 10),
  }) async {
    final ip = await lanIpv4();
    if (ip == null) throw const LanShareException('no-network');
    final HttpServer server;
    try {
      server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    } on SocketException {
      throw const LanShareException('server');
    }
    final random = Random.secure();
    final token = base64Url.encode(List.generate(16, (_) => random.nextInt(256))).replaceAll('=', '');
    final session = LanShareServer._(
      server,
      file,
      token,
      texts,
      name: name,
      url: Uri.parse('http://$ip:${server.port}/?t=$token'),
      expiresAt: DateTime.now().add(ttl),
      ttl: ttl,
    );
    session._listen();
    return session;
  }

  final HttpServer _server;
  final File _file;
  final String _token;
  final LanSharePageTexts _texts;

  /// How long the server stays up by itself.
  final Duration ttl;

  /// The file's name as the other device sees it.
  final String name;

  /// `http://<ip>:<port>/?t=<token>`.
  final Uri url;

  /// When the share stops answering (a link then gets 410; the port itself
  /// closes a little later).
  final DateTime expiresAt;

  /// How long an expired share keeps answering 410 before the port closes.
  static const expiredGrace = Duration(seconds: 30);

  bool _open = true;
  Timer? _timer;
  final _requests = <Future<void>>{};
  Future<void>? _closing;

  /// The address the QR should point at: a Wi-Fi interface (wlan0 / en0)
  /// first, then ethernet. Null on a phone with only mobile data — a share
  /// that the device next to it could not reach is worse than saying so.
  static Future<String?> lanIpv4() async {
    final List<NetworkInterface> interfaces;
    try {
      interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4, includeLoopback: false);
    } on Object {
      return null;
    }
    String? ethernet;
    for (final interface in interfaces) {
      final name = interface.name.toLowerCase();
      final wifi = name.startsWith('wlan') || name.contains('wifi') || name.startsWith('en');
      final wired = name.startsWith('eth');
      if (!wifi && !wired) continue;
      for (final address in interface.addresses) {
        if (address.isLoopback) continue;
        if (wifi) return address.address;
        ethernet ??= address.address;
      }
    }
    return ethernet;
  }

  void _listen() {
    _server.listen((request) {
      final task = _handle(request);
      _requests.add(task);
      task.whenComplete(() => _requests.remove(task));
    }, onError: (Object _) {});
    _timer = Timer(ttl, _expire);
  }

  /// Time is up: no more content — a link still opened in the next moments
  /// says so (410) — and the port follows after [expiredGrace].
  void _expire() {
    _open = false;
    _timer = Timer(expiredGrace, () => unawaited(stop()));
  }

  /// Stops answering; a no-op once stopped.
  Future<void> stop() => _closing ??= _stop();

  Future<void> _stop() async {
    _open = false;
    _timer?.cancel();
    _timer = null;
    try {
      await _server.close(force: true);
    } on Object {
      // A port already gone is stopped either way.
    }
    await Future.wait(_requests.toList());
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    try {
      if (request.method != 'GET') {
        response.statusCode = HttpStatus.methodNotAllowed;
        response.write('Method Not Allowed');
        return;
      }
      final path = request.uri.path;
      if (path == '/favicon.ico') {
        response.statusCode = HttpStatus.noContent;
        return;
      }
      if (path != '/' && path != '/f' && path != '/v') {
        response.statusCode = HttpStatus.notFound;
        response.write('Not Found');
        return;
      }
      if (!_open) {
        response.statusCode = HttpStatus.gone;
        response.write(_texts.expired);
        return;
      }
      if (request.uri.queryParameters['t'] != _token) {
        response.statusCode = HttpStatus.forbidden;
        response.write('Forbidden');
        return;
      }
      switch (path) {
        case '/':
          response.headers.contentType = ContentType.html;
          response.write(await _page());
        case '/f':
          await _send(response, download: true);
        case '/v':
          await _send(response, download: false);
      }
    } on Object {
      if (response.statusCode == HttpStatus.ok) response.statusCode = HttpStatus.internalServerError;
    } finally {
      try {
        await response.close();
      } on Object {
        // The other device hung up.
      }
    }
  }

  /// The file itself, in one stream: attachments download, previews inline.
  Future<void> _send(HttpResponse response, {required bool download}) async {
    final length = await _file.length();
    response.headers.contentType = _contentType(_file.path);
    final disposition = download ? 'attachment' : 'inline';
    response.headers.set('Content-Disposition', "$disposition; filename*=UTF-8''${Uri.encodeComponent(name)}");
    response.contentLength = length;
    await response.addStream(_file.openRead());
  }

  static ContentType _contentType(String path) {
    final mime = mimeTypeOf(path).split(';').first.trim();
    final textual = mime.startsWith('text/') || mime == 'application/json' || mime == 'application/xml';
    return ContentType.parse(textual ? '$mime; charset=utf-8' : mime);
  }

  Future<String> _page() async {
    final ext = _extensionOf(name);
    final source = '/v?t=$_token';
    final String body;
    if (_imageExtensions.contains(ext)) {
      body = '<img class="image" src="$source" alt="">';
    } else if (ext == 'pdf') {
      body = '<iframe class="pdf" src="$source"></iframe>';
    } else if (_textExtensions.contains(ext)) {
      body = '<pre class="text">${_escape(await _head())}</pre>';
    } else {
      body = '<p class="none">${_escape(_texts.noPreview)}</p>';
    }
    final size = await _file.length();
    return '''<!doctype html>
<html>
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>${_escape(name)}</title>
<style>
  :root { color-scheme: light dark; --bg:#f2f2f7; --card:#fff; --text:#111; --muted:#6b6b70; --accent:#0a84ff; }
  @media (prefers-color-scheme: dark) { :root { --bg:#0f0f10; --card:#1c1c1e; --text:#f5f5f7; --muted:#9b9ba1; --accent:#0a84ff; } }
  * { box-sizing: border-box; }
  html, body { margin:0; min-height:100%; }
  body { background:var(--bg); color:var(--text); font:16px/1.5 -apple-system, BlinkMacSystemFont, "PingFang SC", "Helvetica Neue", Arial, sans-serif; display:flex; flex-direction:column; min-height:100vh; }
  header { padding:22px 20px 10px; }
  .name { font-size:19px; font-weight:600; overflow-wrap:anywhere; }
  .meta { margin-top:4px; color:var(--muted); font-size:13px; }
  main { flex:1; padding:12px 16px 20px; display:flex; align-items:flex-start; justify-content:center; }
  .card { background:var(--card); border-radius:18px; padding:14px; max-width:100%; box-shadow:0 1px 2px rgba(0,0,0,.06); }
  img.image { display:block; max-width:100%; max-height:70vh; height:auto; border-radius:10px; }
  iframe.pdf { display:block; width:min(100%, 860px); height:72vh; border:0; border-radius:10px; }
  pre.text { margin:0; max-width:100%; overflow:auto; white-space:pre-wrap; word-break:break-word; font:13px/1.6 ui-monospace, SFMono-Regular, Menlo, monospace; }
  .none { margin:0; padding:28px 8px; color:var(--muted); text-align:center; }
  footer { position:sticky; bottom:0; padding:12px 16px calc(12px + env(safe-area-inset-bottom)); background:linear-gradient(to top, var(--bg) 70%, transparent); }
  a.download { display:block; max-width:520px; margin:0 auto; padding:15px 18px; border-radius:14px; background:var(--accent); color:#fff; font-weight:600; text-align:center; text-decoration:none; }
  @media (min-width:700px) { header, footer { padding-left: calc((100vw - 660px) / 2); padding-right: calc((100vw - 660px) / 2); } }
</style>
</head>
<body>
<header>
  <div class="name">${_escape(name)}</div>
  <div class="meta">${_sizeText(size)} · ${_escape(_texts.hint)}</div>
</header>
<main><div class="card">$body</div></main>
<footer><a class="download" href="/f?t=$_token">${_escape(_texts.download)}</a></footer>
</body>
</html>''';
  }

  /// The first 200 KB of a text file, for the page's `<pre>`.
  Future<String> _head() async {
    const limit = 200 * 1024;
    final file = await _file.open();
    try {
      final length = await _file.length();
      final bytes = await file.read(length > limit ? limit : length);
      return utf8.decode(bytes, allowMalformed: true);
    } finally {
      await file.close();
    }
  }
}

const _imageExtensions = {'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp', 'svg', 'ico'};

const _textExtensions = {
  'txt',
  'log',
  'md',
  'markdown',
  'json',
  'csv',
  'tsv',
  'xml',
  'yaml',
  'yml',
  'toml',
  'ini',
  'conf',
  'sh',
  'py',
  'js',
  'mjs',
  'ts',
  'dart',
  'java',
  'kt',
  'c',
  'cc',
  'cpp',
  'h',
  'hpp',
  'go',
  'rs',
  'rb',
  'php',
  'sql',
  'html',
  'htm',
  'css',
  'scss',
  'tex',
  'srt',
  'vtt',
};

String _extensionOf(String name) {
  final base = baseName(name);
  final dot = base.lastIndexOf('.');
  return dot <= 0 ? '' : base.substring(dot + 1).toLowerCase();
}

String _escape(String text) => text
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');

String _sizeText(int bytes) {
  if (bytes < 1024) return '$bytes B';
  const units = ['KB', 'MB', 'GB'];
  var value = bytes / 1024;
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${value.toStringAsFixed(value >= 10 ? 0 : 1)} ${units[unit]}';
}
