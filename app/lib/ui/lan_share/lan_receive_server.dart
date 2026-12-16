// 扫码上传: a small HTTP server on the Pad that accepts files from a phone on
// the same Wi-Fi. It answers the upload page at `/` and one file per POST at
// `/u?t=<token>&name=<name>`, writes the body straight to a temp file (never
// the whole file in memory), hands it to [save] (FilesChannel.saveToAppDownload
// → DeepOne/Download) and deletes the temp copy. A link or text is posted
// to `/text?t=<token>` and handed to [onText] (inserted into the open chat).
//
// Only this session's token gets in: missing/wrong token 403, expired or
// stopped 410, unknown path 404, wrong method 405. One upload at a time
// (429 while busy), a file count cap (429) and a size cap (413).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../../state/artifacts.dart' show mimeTypeOf;
import 'lan_share_server.dart' show LanShareServer;

/// Why receiving could not start.
class LanReceiveException implements Exception {
  const LanReceiveException(this.code);

  /// `no-network`: no IPv4 address on a Wi-Fi/ethernet interface.
  /// `server`: the port could not be opened.
  final String code;

  @override
  String toString() => 'LanReceiveException($code)';
}

/// The words the upload page shows, in the app's language. Built by the sheet
/// from [AppL10n]; the server itself knows no l10n.
class LanReceivePageTexts {
  const LanReceivePageTexts({
    required this.title,
    required this.hint,
    required this.pick,
    required this.photo,
    required this.uploading,
    required this.uploaded,
    required this.failed,
    required this.expired,
    required this.largeTip,
    required this.pasteLink,
    required this.textHint,
    required this.send,
    required this.sending,
    required this.sent,
    required this.sendFailed,
    required this.pasteFailed,
    required this.textEmpty,
  });

  final String title;
  final String hint;
  final String pick;
  final String photo;
  final String uploading;
  final String uploaded;
  final String failed;
  final String expired;
  final String largeTip;

  /// 「粘贴链接」 button: reads the phone clipboard into the text box.
  final String pasteLink;

  /// Placeholder of the text box.
  final String textHint;

  /// Sends the text box to the open conversation.
  final String send;
  final String sending;
  final String sent;
  final String sendFailed;

  /// The browser refused clipboard access (HTTP page): paste by hand.
  final String pasteFailed;
  final String textEmpty;
}

/// A file that arrived and was saved.
class LanReceivedFile {
  const LanReceivedFile({required this.name, required this.where, required this.bytes});

  /// The cleaned name it was saved under.
  final String name;

  /// Shown location from `FilesChannel.saveToAppDownload` (e.g. `DeepOne/Download/a.png`).
  final String where;

  final int bytes;
}

/// Saves the temp file under [name]; returns where it landed.
typedef LanReceiveSave = Future<String> Function(File file, String name, String mime);

/// Called for each saved file, after the save succeeded.
typedef LanReceiveListener = void Function(LanReceivedFile file);

/// Called with a link or text posted to `/text`; returns whether it went into
/// the conversation. False or a throw answers the phone with 500.
typedef LanReceiveTextListener = Future<bool> Function(String text);

/// A running receive session. [url] is what the QR encodes; [stop] closes the port.
class LanReceiveServer {
  LanReceiveServer._(
    this._server,
    this._token,
    this._texts,
    this._save,
    this._onReceived,
    this._onText, {
    required this.url,
    required this.expiresAt,
    required this.ttl,
    required this.maxFileBytes,
    required this.maxFiles,
    required this.maxTextBytes,
  });

  /// Opens a receive session until [ttl] passes (or [stop] is called).
  static Future<LanReceiveServer> serve({
    required LanReceivePageTexts texts,
    required LanReceiveSave save,
    LanReceiveListener? onReceived,
    LanReceiveTextListener? onText,
    Duration ttl = const Duration(minutes: 10),
    int maxFileBytes = 2 * 1024 * 1024 * 1024,
    int maxFiles = 100,
    int maxTextBytes = 64 * 1024,
  }) async {
    final ip = await LanShareServer.lanIpv4();
    if (ip == null) throw const LanReceiveException('no-network');
    final HttpServer server;
    try {
      server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    } on SocketException {
      throw const LanReceiveException('server');
    }
    final random = Random.secure();
    final token = base64Url.encode(List.generate(16, (_) => random.nextInt(256))).replaceAll('=', '');
    final session = LanReceiveServer._(
      server,
      token,
      texts,
      save,
      onReceived,
      onText,
      url: Uri.parse('http://$ip:${server.port}/?t=$token'),
      expiresAt: DateTime.now().add(ttl),
      ttl: ttl,
      maxFileBytes: maxFileBytes,
      maxFiles: maxFiles,
      maxTextBytes: maxTextBytes,
    );
    session._listen();
    return session;
  }

  final HttpServer _server;
  final String _token;
  final LanReceivePageTexts _texts;
  final LanReceiveSave _save;
  final LanReceiveListener? _onReceived;
  final LanReceiveTextListener? _onText;

  /// `http://<ip>:<port>/?t=<token>`.
  final Uri url;

  /// When the session stops answering (a link then gets 410; the port itself
  /// closes a little later).
  final DateTime expiresAt;

  /// How long the server stays up by itself.
  final Duration ttl;

  /// Largest single file accepted.
  final int maxFileBytes;

  /// Largest number of files accepted.
  final int maxFiles;

  /// Largest link/text body accepted.
  final int maxTextBytes;

  /// How long an expired session keeps answering 410 before the port closes.
  static const expiredGrace = Duration(seconds: 30);

  bool _open = true;
  bool _uploading = false;
  int _receivedCount = 0;
  int _seq = 0;
  Timer? _timer;
  final _requests = <Future<void>>{};
  Future<void>? _closing;
  Directory? _tempDir;

  void _listen() {
    _server.listen((request) {
      final task = _handle(request);
      _requests.add(task);
      task.whenComplete(() => _requests.remove(task));
    }, onError: (Object _) {});
    _timer = Timer(ttl, _expire);
  }

  /// Time is up: no more uploads (410 for the next moments), then close.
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
    final dir = _tempDir;
    _tempDir = null;
    if (dir != null) {
      try {
        await dir.delete(recursive: true);
      } on Object {
        // Already gone.
      }
    }
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    try {
      final path = request.uri.path;
      final method = request.method;
      if (path == '/favicon.ico') {
        if (method != 'GET') {
          _notAllowed(response, 'GET');
          return;
        }
        response.statusCode = HttpStatus.noContent;
        return;
      }
      if (path != '/' && path != '/u' && path != '/text') {
        response.statusCode = HttpStatus.notFound;
        response.write('Not Found');
        return;
      }
      if (path == '/' && method != 'GET') {
        _notAllowed(response, 'GET');
        return;
      }
      if (path == '/u' && method != 'POST') {
        _notAllowed(response, 'POST');
        return;
      }
      if (path == '/text' && method != 'POST') {
        _notAllowed(response, 'POST');
        return;
      }
      if (!_open) {
        response.statusCode = HttpStatus.gone;
        response.headers.contentType = ContentType.text;
        response.write(_texts.expired);
        return;
      }
      if (request.uri.queryParameters['t'] != _token) {
        response.statusCode = HttpStatus.forbidden;
        response.headers.contentType = ContentType.text;
        response.write('Forbidden');
        return;
      }
      if (path == '/') {
        response.headers.contentType = ContentType.html;
        response.write(_page());
        return;
      }
      if (path == '/text') {
        await _receiveText(request, response);
        return;
      }
      await _upload(request, response);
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

  static void _notAllowed(HttpResponse response, String allow) {
    response.statusCode = HttpStatus.methodNotAllowed;
    response.headers.set(HttpHeaders.allowHeader, allow);
    response.write('Method Not Allowed');
  }

  Future<void> _receiveText(HttpRequest request, HttpResponse response) async {
    final length = request.contentLength;
    if (length < 0 || length > maxTextBytes) {
      _json(response, HttpStatus.requestEntityTooLarge, {'ok': false, 'error': 'too_large'});
      return;
    }
    final bytes = <int>[];
    await for (final chunk in request) {
      if (bytes.length + chunk.length > maxTextBytes) {
        _json(response, HttpStatus.requestEntityTooLarge, {'ok': false, 'error': 'too_large'});
        return;
      }
      bytes.addAll(chunk);
    }
    final String decoded;
    try {
      decoded = utf8.decode(bytes);
    } on FormatException {
      _json(response, HttpStatus.badRequest, {'ok': false, 'error': 'encoding'});
      return;
    }
    final text = decoded.trim();
    if (text.isEmpty) {
      _json(response, HttpStatus.badRequest, {'ok': false, 'error': 'empty'});
      return;
    }
    final onText = _onText;
    bool inserted = false;
    if (onText != null) {
      try {
        inserted = await onText(text);
      } on Object {
        inserted = false;
      }
    }
    if (!inserted) {
      _json(response, HttpStatus.internalServerError, {'ok': false, 'error': 'insert'});
      return;
    }
    _json(response, HttpStatus.ok, {'ok': true});
  }

  Future<void> _upload(HttpRequest request, HttpResponse response) async {
    if (_uploading) {
      _json(response, HttpStatus.tooManyRequests, {'ok': false, 'error': 'busy'});
      return;
    }
    if (_receivedCount >= maxFiles) {
      _json(response, HttpStatus.tooManyRequests, {'ok': false, 'error': 'too_many'});
      return;
    }
    final length = request.contentLength;
    if (length < 0 || length > maxFileBytes) {
      _json(response, HttpStatus.requestEntityTooLarge, {'ok': false, 'error': 'too_large'});
      return;
    }
    _uploading = true;
    File? temp;
    IOSink? sink;
    try {
      final name = sanitizeLanReceiveName(request.uri.queryParameters['name'] ?? '');
      final file = await _nextTempFile();
      temp = file;
      final out = file.openWrite();
      sink = out;
      var count = 0;
      var tooLarge = false;
      await for (final chunk in request) {
        count += chunk.length;
        if (count > maxFileBytes) {
          tooLarge = true;
          break;
        }
        out.add(chunk);
      }
      await out.flush();
      await out.close();
      sink = null;
      if (tooLarge) {
        await _deleteQuietly(file);
        temp = null;
        _json(response, HttpStatus.requestEntityTooLarge, {'ok': false, 'error': 'too_large'});
        return;
      }
      final mime = mimeTypeOf(name);
      final String where;
      try {
        where = await _save(file, name, mime);
      } on Object {
        await _deleteQuietly(file);
        temp = null;
        _json(response, HttpStatus.internalServerError, {'ok': false, 'error': 'save'});
        return;
      }
      await _deleteQuietly(file);
      temp = null;
      _receivedCount++;
      try {
        _onReceived?.call(LanReceivedFile(name: name, where: where, bytes: count));
      } on Object {
        // A UI listener must not fail the upload.
      }
      _json(response, HttpStatus.ok, {'ok': true, 'name': name, 'where': where, 'bytes': count});
    } on Object {
      final pending = sink;
      if (pending != null) {
        try {
          await pending.close();
        } on Object {
          // The client aborted mid-body.
        }
      }
      final leftover = temp;
      if (leftover != null) await _deleteQuietly(leftover);
      _json(response, HttpStatus.internalServerError, {'ok': false, 'error': 'aborted'});
    } finally {
      _uploading = false;
    }
  }

  Future<File> _nextTempFile() async {
    final dir = _tempDir ??= await Directory.systemTemp.createTemp('deepone-lan-receive-');
    return File('${dir.path}/upload-${_seq++}');
  }

  static Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on Object {
      // Already gone.
    }
  }

  static void _json(HttpResponse response, int status, Map<String, Object?> body) {
    response.statusCode = status;
    response.headers.contentType = ContentType('application', 'json', charset: 'utf-8');
    response.write(jsonEncode(body));
  }

  String _page() {
    final t = _texts;
    final token = Uri.encodeQueryComponent(_token);
    final strings = jsonEncode({
      'uploading': t.uploading,
      'uploaded': t.uploaded,
      'failed': t.failed,
      'expired': t.expired,
      'sending': t.sending,
      'sent': t.sent,
      'sendFailed': t.sendFailed,
      'pasteFailed': t.pasteFailed,
      'textEmpty': t.textEmpty,
    }).replaceAll('<', r'<');
    return '''<!doctype html>
<html>
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>${_escape(t.title)}</title>
<style>
  :root { color-scheme: light dark; --bg:#f2f2f7; --card:#fff; --text:#111; --muted:#6b6b70; --accent:#0a84ff; --ok:#34c759; --bad:#ff3b30; }
  @media (prefers-color-scheme: dark) { :root { --bg:#0f0f10; --card:#1c1c1e; --text:#f5f5f7; --muted:#9b9ba1; --accent:#0a84ff; } }
  * { box-sizing: border-box; }
  html, body { margin:0; min-height:100%; }
  body { background:var(--bg); color:var(--text); font:16px/1.5 -apple-system, BlinkMacSystemFont, "PingFang SC", "Helvetica Neue", Arial, sans-serif; }
  header { padding:22px 20px 10px; }
  .title { font-size:19px; font-weight:600; }
  .meta { margin-top:4px; color:var(--muted); font-size:13px; }
  main { padding:12px 16px 28px; max-width:560px; margin:0 auto; }
  .card { background:var(--card); border-radius:18px; padding:16px; display:flex; flex-direction:column; gap:10px; box-shadow:0 1px 2px rgba(0,0,0,.06); }
  label.pick, label.secondary { display:block; padding:15px 18px; border-radius:14px; font-weight:600; text-align:center; }
  label.pick { background:var(--accent); color:#fff; }
  label.secondary { background:rgba(127,127,127,.14); color:var(--text); }
  button.pick, button.secondary { display:block; width:100%; border:0; font:inherit; padding:15px 18px; border-radius:14px; font-weight:600; text-align:center; cursor:pointer; }
  button.pick { background:var(--accent); color:#fff; }
  button.secondary { background:rgba(127,127,127,.14); color:var(--text); }
  button:disabled { opacity:.55; }
  textarea { width:100%; min-height:96px; resize:vertical; border:1px solid rgba(127,127,127,.3); border-radius:14px; padding:12px 14px; font:inherit; color:var(--text); background:transparent; }
  .card + .card { margin-top:12px; }
  .text-state { min-height:18px; font-size:12px; color:var(--muted); text-align:center; }
  .text-state.ok { color:var(--ok); }
  .text-state.bad { color:var(--bad); }
  .tip { color:var(--muted); font-size:12px; text-align:center; }
  ul { list-style:none; margin:16px 0 0; padding:0; display:flex; flex-direction:column; gap:10px; }
  li { background:var(--card); border-radius:14px; padding:12px 14px; }
  li .name { font-size:14px; font-weight:600; overflow-wrap:anywhere; }
  li .bar { margin-top:8px; height:5px; border-radius:3px; background:rgba(127,127,127,.22); overflow:hidden; }
  li .bar span { display:block; height:100%; width:0; background:var(--accent); transition:width .15s; }
  li.done .bar span { width:100%; background:var(--ok); }
  li.fail .bar span { width:100%; background:var(--bad); }
  li .state { margin-top:6px; font-size:12px; color:var(--muted); }
  li.done .state { color:var(--ok); }
  li.fail .state { color:var(--bad); }
</style>
</head>
<body>
<header>
  <div class="title">${_escape(t.title)}</div>
  <div class="meta">${_escape(t.hint)}</div>
</header>
<main>
  <div class="card">
    <label class="pick" for="files">${_escape(t.pick)}</label>
    <input id="files" type="file" multiple hidden>
    <label class="secondary" for="camera">${_escape(t.photo)}</label>
    <input id="camera" type="file" accept="image/*" capture="environment" hidden>
    <div class="tip">${_escape(t.largeTip)}</div>
  </div>
  <div class="card">
    <button class="pick" id="pasteLink" type="button">${_escape(t.pasteLink)}</button>
    <textarea id="text" placeholder="${_escape(t.textHint)}"></textarea>
    <button class="secondary" id="sendText" type="button">${_escape(t.send)}</button>
    <div class="text-state" id="textState"></div>
  </div>
  <ul id="list"></ul>
</main>
<script>
(function () {
  var token = "$token";
  var texts = $strings;
  var files = document.getElementById('files');
  var camera = document.getElementById('camera');
  var list = document.getElementById('list');
  var queue = Promise.resolve();
  function row(file) {
    var li = document.createElement('li');
    li.innerHTML = '<div class="name"></div><div class="bar"><span></span></div><div class="state"></div>';
    li.querySelector('.name').textContent = file.name;
    list.appendChild(li);
    return li;
  }
  function upload(file) {
    return new Promise(function (resolve) {
      var li = row(file);
      var bar = li.querySelector('.bar span');
      var state = li.querySelector('.state');
      state.textContent = texts.uploading;
      var xhr = new XMLHttpRequest();
      xhr.open('POST', '/u?t=' + encodeURIComponent(token) + '&name=' + encodeURIComponent(file.name));
      xhr.upload.onprogress = function (e) {
        if (e.lengthComputable) bar.style.width = Math.round(e.loaded / e.total * 90) + '%';
      };
      xhr.onload = function () {
        var ok = false;
        try { ok = xhr.status === 200 && JSON.parse(xhr.responseText).ok === true; } catch (_) {}
        if (ok) {
          bar.style.width = '100%';
          li.className = 'done';
          state.textContent = texts.uploaded;
        } else {
          li.className = 'fail';
          state.textContent = xhr.status === 410 ? texts.expired : (texts.failed + ' (' + xhr.status + ')');
        }
        resolve();
      };
      xhr.onerror = function () {
        li.className = 'fail';
        state.textContent = texts.failed;
        resolve();
      };
      xhr.send(file);
    });
  }
  function enqueue(input) {
    var picked = Array.prototype.slice.call(input.files || []);
    input.value = '';
    for (var i = 0; i < picked.length; i++) {
      (function (file) { queue = queue.then(function () { return upload(file); }); })(picked[i]);
    }
  }
  files.addEventListener('change', function () { enqueue(files); });
  camera.addEventListener('change', function () { enqueue(camera); });
  var textBox = document.getElementById('text');
  var pasteLink = document.getElementById('pasteLink');
  var sendText = document.getElementById('sendText');
  var textState = document.getElementById('textState');
  function say(message, kind) {
    textState.textContent = message;
    textState.className = 'text-state' + (kind ? ' ' + kind : '');
  }
  pasteLink.addEventListener('click', function () {
    if (!navigator.clipboard || !navigator.clipboard.readText) {
      say(texts.pasteFailed, 'bad');
      textBox.focus();
      return;
    }
    navigator.clipboard.readText().then(function (value) {
      if (!value) { say(texts.textEmpty, 'bad'); textBox.focus(); return; }
      textBox.value = value;
      say('', '');
    }, function () {
      say(texts.pasteFailed, 'bad');
      textBox.focus();
    });
  });
  sendText.addEventListener('click', function () {
    var value = textBox.value.trim();
    if (!value) { say(texts.textEmpty, 'bad'); textBox.focus(); return; }
    sendText.disabled = true;
    say(texts.sending, '');
    var xhr = new XMLHttpRequest();
    xhr.open('POST', '/text?t=' + encodeURIComponent(token));
    xhr.setRequestHeader('Content-Type', 'text/plain;charset=UTF-8');
    xhr.onload = function () {
      sendText.disabled = false;
      var ok = false;
      try { ok = xhr.status === 200 && JSON.parse(xhr.responseText).ok === true; } catch (_) {}
      if (ok) {
        textBox.value = '';
        say(texts.sent, 'ok');
      } else {
        say(xhr.status === 410 ? texts.expired : (texts.sendFailed + ' (' + xhr.status + ')'), 'bad');
      }
    };
    xhr.onerror = function () {
      sendText.disabled = false;
      say(texts.sendFailed, 'bad');
    };
    xhr.send(value);
  });
})();
</script>
</body>
</html>''';
  }
}

/// A name safe for a file on disk: last path segment, no control characters
/// or separators, never empty or `..`, extension kept when shortened.
String sanitizeLanReceiveName(String raw) {
  var name = raw.replaceAll('\\', '/');
  final slash = name.lastIndexOf('/');
  if (slash >= 0) name = name.substring(slash + 1);
  name = name.replaceAll(RegExp(r'[\u0000-\u001f\u007f<>:"|?*]'), '_').trim();
  if (name == '.' || name == '..') name = '';
  if (name.isEmpty) return 'file';
  if (name.length > 200) {
    final dot = name.lastIndexOf('.');
    final ext = dot > 0 && dot >= name.length - 12 ? name.substring(dot) : '';
    name = name.substring(0, 200 - ext.length) + ext;
  }
  return name;
}

String _escape(String text) => text
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');
