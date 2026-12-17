// One Card 只读 API 客户端：GET /api/one-card、GET /api/one-history。
//
// 地址取自 `server.json` 的 `ptoApiBaseUrl`（可以是 `https://<host>` 或
// `https://<host>/pto`，都会归一到 origin）；Bearer 令牌取自 git-ignored 的
// `skill_auth.json`（`ptoToken`），与 `/pto/*` 鉴权一致。

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../../config/endpoints.dart' as endpoints;
import 'one_card_models.dart';

/// 接口或网络错误。
class OneCardApiException implements Exception {
  const OneCardApiException(this.code, this.message, {this.statusCode});

  final String code;
  final String message;
  final int? statusCode;

  bool get notFound => statusCode == 404;

  @override
  String toString() => 'OneCardApiException($statusCode $code: $message)';
}

/// One Card 数据源；测试和示意图可注入假实现。
abstract interface class OneCardDataSource {
  Future<OneCardData> fetchCard(String symbol);

  Future<OneHistoryData> fetchHistory(String symbol, {int? period, String? range});
}

class OneCardApi implements OneCardDataSource {
  OneCardApi({http.Client? client, this.baseUrl, this.token, this.timeout = const Duration(seconds: 12)})
    : _client = client ?? http.Client();

  final http.Client _client;
  final String? baseUrl;
  final String? token;
  final Duration timeout;

  /// `https://<host>/api`
  String get apiBase {
    var base = (baseUrl ?? endpoints.ptoApiBaseUrl).trim();
    if (base.isEmpty) {
      final api = Uri.tryParse(endpoints.apiBaseUrl);
      base = api == null ? '' : '${api.scheme}://${api.authority}';
    }
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    if (base.endsWith('/pto')) base = base.substring(0, base.length - 4);
    if (base.endsWith('/api')) base = base.substring(0, base.length - 4);
    return base.isEmpty ? '/api' : '$base/api';
  }

  Map<String, String> get _headers {
    final token = this.token ?? endpoints.ptoToken;
    return {'Accept': 'application/json', if (token.isNotEmpty) 'Authorization': 'Bearer $token'};
  }

  @override
  Future<OneCardData> fetchCard(String symbol) async {
    final json = await _getJson({'symbol': symbol});
    return OneCardData.fromJson(json);
  }

  @override
  Future<OneHistoryData> fetchHistory(String symbol, {int? period, String? range}) async {
    final json = await _getJson({
      'symbol': symbol,
      if (range != null && range.isNotEmpty) 'range': range,
      if (period != null) 'period': '$period',
    }, path: '/one-history');
    return OneHistoryData.fromJson(json);
  }

  Future<Map<String, dynamic>> _getJson(Map<String, String> query, {String path = '/one-card'}) async {
    final base = apiBase;
    final uri = Uri.tryParse('$base$path');
    if (uri == null || uri.host.isEmpty) {
      throw const OneCardApiException('bad_base_url', 'One Card API 地址未配置');
    }
    try {
      final response = await _client.get(uri.replace(queryParameters: query), headers: _headers).timeout(timeout);
      final body = response.body.isEmpty ? null : jsonDecode(utf8.decode(response.bodyBytes));
      if (response.statusCode != 200) {
        final map = body is Map<String, dynamic> ? body : const <String, dynamic>{};
        throw OneCardApiException(
          map['code'] is String ? map['code'] as String : 'http_${response.statusCode}',
          map['error'] is String ? map['error'] as String : 'HTTP ${response.statusCode}',
          statusCode: response.statusCode,
        );
      }
      if (body is! Map<String, dynamic>) {
        throw const OneCardApiException('bad_response', 'One Card 返回格式错误');
      }
      return body;
    } on OneCardApiException {
      rethrow;
    } on TimeoutException {
      throw const OneCardApiException('timeout', 'One Card 请求超时');
    } on Object catch (error) {
      throw OneCardApiException('network_error', 'One Card 网络错误：$error');
    }
  }
}
