import 'dart:async';
import 'dart:convert';
import 'dart:io' show HandshakeException, SocketException;

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../config/endpoints.dart';
import 'app_info.dart';

/// A device that has been verified by the auth service.
class DeviceActivation {
  const DeviceActivation({required this.deviceId, required this.token});

  /// The hardware serial (e.g. `J045BACGEK00007700`).
  final String deviceId;

  /// The new-api token, stored as the app's model key.
  final String token;

  /// The last four characters, for a short "尾号 7700" label.
  String get tail => deviceId.length <= 4 ? deviceId : deviceId.substring(deviceId.length - 4);
}

/// Device login failed in a way the person can act on.
class DeviceAuthException implements Exception {
  const DeviceAuthException(this.message);

  final String message;

  @override
  String toString() => message;
}

const _channel = MethodChannel('dsh/app');
const _keyAlias = 'deepone-device';
const _httpTimeout = Duration(seconds: 30);

/// Signs this device in.
///
/// If a key is already there (factory pre-bound, or an earlier activation),
/// a single-use nonce is signed and exchanged for the token. Otherwise a new
/// TEE-backed key is generated together with the server's challenge and the
/// attestation is registered. The server allowlists serials and verifies the
/// attestation (verified boot, locked device, fresh challenge, attested
/// serial); a rooted pad that fakes its serial fails the check.
Future<DeviceActivation> activateDevice() async {
  final deviceId = await _readSerial();
  if (await _hasKey()) {
    try {
      final token = await _login(deviceId);
      return DeviceActivation(deviceId: deviceId, token: token);
    } on DeviceAuthException catch (error) {
      // Pre-bound key that the server does not know yet (or a device being
      // set up for the first time): fall through to first activation.
      if (!error.message.contains('未绑定')) rethrow;
    }
  }
  final token = await _register(deviceId);
  return DeviceActivation(deviceId: deviceId, token: token);
}

Future<String> _readSerial() async {
  final String? serial;
  try {
    serial = await _channel.invokeMethod<String>('deviceSerial');
  } on PlatformException catch (error) {
    throw DeviceAuthException('读取设备编号失败（${error.code}），请确认设备已授权');
  }
  final deviceId = serial?.trim() ?? '';
  if (deviceId.isEmpty) {
    throw const DeviceAuthException('无法读取设备编号：请在设备上授予读取设备标识的权限后重试');
  }
  return deviceId;
}

Future<bool> _hasKey() async {
  try {
    return await _channel.invokeMethod<bool>('deviceHasKey', {'alias': _keyAlias}) ?? false;
  } on PlatformException {
    return false;
  }
}

Future<String> _challenge(String deviceId) async {
  final body = await _post('/api/device/challenge', {'device_id': deviceId});
  final nonce = body['nonce'];
  if (nonce is! String || nonce.isEmpty) {
    throw DeviceAuthException(_message(body) ?? '服务器没有返回验证挑战，请稍后重试');
  }
  return nonce;
}

Future<Map<String, dynamic>?> _sign(String nonce) async {
  try {
    return await _channel.invokeMapMethod<String, dynamic>('deviceSign', {'alias': _keyAlias, 'challenge': nonce});
  } on PlatformException catch (error) {
    if (kDebugMode) debugPrint('[deviceAuth] sign ${error.code}: ${error.message}');
    return null;
  }
}

Future<String> _login(String deviceId) async {
  final nonce = await _challenge(deviceId);
  final signed = await _sign(nonce);
  if (signed == null) throw const DeviceAuthException('设备密钥不可用，请重新激活');
  final signature = signed['signature'];
  if (signature is! String || signature.isEmpty) {
    throw const DeviceAuthException('设备签名失败，请重试');
  }
  final body = await _post('/api/device/login', {'device_id': deviceId, 'challenge': nonce, 'signature': signature});
  return _token(body);
}

Future<String> _register(String deviceId) async {
  final nonce = await _challenge(deviceId);
  final Map<String, dynamic> attestation;
  try {
    final result = await _channel.invokeMapMethod<String, dynamic>('deviceAttestation', {
      'alias': _keyAlias,
      'challenge': nonce,
    });
    if (result == null) throw const DeviceAuthException('设备没有返回安全证明');
    attestation = result;
  } on PlatformException catch (error) {
    if (kDebugMode) debugPrint('[deviceAuth] attestation ${error.code}: ${error.message}');
    throw DeviceAuthException('设备安全证明生成失败：${error.message ?? error.code}');
  }
  final publicKey = attestation['publicKey'];
  final signature = attestation['signature'];
  final chain = (attestation['chain'] as List?)?.whereType<String>().toList() ?? const <String>[];
  if (publicKey is! String || publicKey.isEmpty || signature is! String || signature.isEmpty || chain.isEmpty) {
    throw const DeviceAuthException('设备安全证明不完整，请更新系统后重试');
  }
  final body = await _post('/api/device/register', {
    'device_id': deviceId,
    'challenge': nonce,
    'public_key': publicKey,
    'attestation_chain': chain,
    'signature': signature,
    'app_version': AppInfo.version,
  });
  return _token(body);
}

String _token(Map<String, dynamic> body) {
  if (body['success'] != true) {
    throw DeviceAuthException(_message(body) ?? '设备验证未通过，请联系售后');
  }
  final token = body['token'];
  if (token is! String || token.isEmpty) {
    throw const DeviceAuthException('设备验证通过，但服务器没有返回令牌');
  }
  return token;
}

Future<Map<String, dynamic>> _post(String path, Map<String, Object?> body) async {
  try {
    final response = await http
        .post(
          Uri.parse('$authBaseUrl$path'),
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode(body),
        )
        .timeout(_httpTimeout);
    final decoded = _decode(response);
    final status = response.statusCode;
    if (kDebugMode) debugPrint('[deviceAuth] $path HTTP $status');
    if (status >= 500) {
      throw const DeviceAuthException('服务器暂时不可用，请稍后重试');
    }
    if (status < 200 || status >= 300) {
      throw DeviceAuthException(_message(decoded) ?? _httpMessage(status));
    }
    return decoded ?? <String, dynamic>{};
  } on TimeoutException {
    throw const DeviceAuthException('请求超时，请检查网络后重试');
  } on HandshakeException {
    throw const DeviceAuthException('安全连接失败，无法验证服务器证书');
  } on SocketException {
    throw const DeviceAuthException('无法连接服务器，请检查网络后重试');
  } on http.ClientException {
    throw const DeviceAuthException('与服务器通信失败，请稍后重试');
  }
}

Map<String, dynamic>? _decode(http.Response response) {
  try {
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    return decoded is Map<String, dynamic> ? decoded : null;
  } on FormatException {
    return null;
  }
}

String? _message(Map<String, dynamic>? body) {
  final message = body?['message'];
  return message is String && message.isNotEmpty ? message : null;
}

String _httpMessage(int status) => switch (status) {
  400 || 401 => '设备验证请求无效，请更新应用后重试',
  403 => '该设备未授权或验证未通过，请联系售后',
  429 => '请求太频繁，请稍后再试',
  _ => '设备登录失败，请稍后重试',
};
