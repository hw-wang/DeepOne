// One Card 接口数据模型：/api/one-card、/api/one-history。

double? _asDouble(Object? value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value);
  return null;
}

int? _asInt(Object? value) {
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value);
  return null;
}

String _asString(Object? value) => value is String ? value : (value == null ? '' : '$value');

/// `GET /api/one-card` 返回的最新快照。
class OneCardData {
  const OneCardData({
    required this.symbol,
    required this.snapshotId,
    required this.securityCode,
    required this.securityName,
    required this.market,
    required this.tradeDate,
    required this.dataTime,
    required this.updateTime,
    required this.latestValue,
    required this.dailyMaxValue,
    required this.dailyMaxDrawdown,
    required this.dailyMaxGain,
    required this.snapshotAlertStatus,
  });

  final String symbol;
  final String snapshotId;
  final String securityCode;
  final String securityName;
  final String market;
  final String tradeDate;
  final String dataTime;
  final String updateTime;
  final double? latestValue;
  final double? dailyMaxValue;
  final double? dailyMaxDrawdown;
  final double? dailyMaxGain;
  final int? snapshotAlertStatus;

  /// 第一列显示的代码（如 `600519.SH`）。
  String get displayCode => '$securityCode.$market';

  factory OneCardData.fromJson(Map<String, dynamic> json) {
    final code = _asString(json['security_code']);
    final market = _asString(json['market']).toUpperCase();
    return OneCardData(
      symbol: _asString(json['symbol']).isNotEmpty ? _asString(json['symbol']) : '$code.$market',
      snapshotId: _asString(json['snapshot_id']),
      securityCode: code,
      securityName: _asString(json['security_name']),
      market: market,
      tradeDate: _asString(json['trade_date']),
      dataTime: _asString(json['data_time']),
      updateTime: _asString(json['update_time']),
      latestValue: _asDouble(json['latest_value']),
      dailyMaxValue: _asDouble(json['daily_max_value']),
      dailyMaxDrawdown: _asDouble(json['daily_max_drawdown']),
      dailyMaxGain: _asDouble(json['daily_max_gain']),
      snapshotAlertStatus: _asInt(json['snapshot_alert_status']),
    );
  }
}

/// 历史序列的单个交易日。
class OneHistoryPoint {
  const OneHistoryPoint({
    required this.date,
    required this.ptoNav,
    required this.baselineNav,
    required this.ptoPercentile,
  });

  final String date;

  /// 使用 PTO 的模拟净值（以区间首日为 1.00）。
  final double? ptoNav;

  /// 原标的买入持有净值（以区间首日为 1.00）。
  final double? baselineNav;

  /// 个股 PTO（0–100 分位）。
  final double? ptoPercentile;

  factory OneHistoryPoint.fromJson(Map<String, dynamic> json) => OneHistoryPoint(
    date: _asString(json['date']),
    ptoNav: _asDouble(json['pto_nav']),
    baselineNav: _asDouble(json['baseline_nav']),
    ptoPercentile: _asDouble(json['pto_percentile']),
  );
}

/// `GET /api/one-history` 返回的区间序列。
class OneHistoryData {
  const OneHistoryData({
    required this.symbol,
    required this.period,
    required this.range,
    required this.startDate,
    required this.endDate,
    required this.snapshotId,
    required this.asOf,
    required this.capThreshold,
    required this.data,
  });

  final String symbol;
  final int period;
  final String? range;
  final String startDate;
  final String endDate;
  final String? snapshotId;
  final String? asOf;
  final double capThreshold;
  final List<OneHistoryPoint> data;

  factory OneHistoryData.fromJson(Map<String, dynamic> json) {
    final raw = json['data'];
    return OneHistoryData(
      symbol: _asString(json['symbol']),
      period: _asInt(json['period']) ?? 0,
      range: json['range'] is String ? json['range'] as String : null,
      startDate: _asString(json['start_date']),
      endDate: _asString(json['end_date']),
      snapshotId: json['snapshot_id'] is String ? json['snapshot_id'] as String : null,
      asOf: json['as_of'] is String ? json['as_of'] as String : null,
      capThreshold: _asDouble(json['cap_threshold']) ?? 70.0,
      data: [
        if (raw is List)
          for (final item in raw)
            if (item is Map<String, dynamic>) OneHistoryPoint.fromJson(item),
      ],
    );
  }
}

/// `snapshot_alert_status` → 显示文案（未命中 / NULL → null，不显示提醒）。
String? oneCardAlertLabel(int? status) => switch (status) {
  -1 => '注意风险',
  0 => '无特殊提醒',
  1 => '关注机会',
  9 => '临近收盘',
  10 => '收盘后',
  _ => null,
};
