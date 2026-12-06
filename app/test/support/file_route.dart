// A local HTTP route for tests: serves bytes from memory, honouring
// `Range: bytes=N-`, so downloads never touch the network.

import 'dart:async';
import 'dart:io';

import 'package:dsh_app/net/http.dart';

typedef Route = FutureOr<UpdateHttpResponse> Function(Uri url, Map<String, String> headers);

/// Serves [bytes] honouring `Range: bytes=N-`. [dropAfter] cuts the stream
/// with an error after that many bytes of this response.
Route fileRoute(List<int> bytes, {int? dropAfter, bool ranges = true, void Function(int? start)? onRequest}) {
  return (url, headers) {
    final range = RegExp(r'bytes=(\d+)-').firstMatch(headers['range'] ?? '');
    final start = ranges && range != null ? int.parse(range.group(1)!) : 0;
    onRequest?.call(range == null ? null : start);
    if (start >= bytes.length && start > 0) {
      return UpdateHttpResponse(status: 416, body: const Stream.empty());
    }
    final slice = bytes.sublist(start);
    Stream<List<int>> body() async* {
      const chunk = 4;
      for (var i = 0; i < slice.length; i += chunk) {
        if (dropAfter != null && i >= dropAfter) throw const SocketException('connection reset');
        yield slice.sublist(i, i + chunk > slice.length ? slice.length : i + chunk);
      }
    }

    return UpdateHttpResponse(
      status: start > 0 ? 206 : 200,
      headers: {if (start > 0) 'content-range': 'bytes $start-${bytes.length - 1}/${bytes.length}'},
      contentLength: slice.length,
      body: body(),
    );
  };
}
