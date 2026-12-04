import 'package:flutter/services.dart';

/// 支付宝 SDK `payV2` 的返回。到账以服务端订单状态为准，这里只用来决定提示语
/// 和要不要去查单（https://opendocs.alipay.com/open/204/105301）。
class AlipayPayResult {
  const AlipayPayResult({required this.resultStatus, this.memo = ''});

  factory AlipayPayResult.fromMap(Map<Object?, Object?> raw) => AlipayPayResult(
    resultStatus: '${raw['resultStatus'] ?? ''}',
    memo: '${raw['memo'] ?? ''}',
  );

  final String resultStatus;
  final String memo;

  /// 6001：用户中途取消。
  bool get cancelled => resultStatus == '6001';

  /// 4000：订单支付失败，确定没付成功。
  /// 其它（9000 成功、8000 处理中、6002 网络出错、6004 结果未知…）都可能已经
  /// 扣款，要去服务端查单：6002 可能发生在扣款之后。
  bool get failed => resultStatus == '4000';
}

/// 安卓原生桥（`AlipayBridge.kt`，channel `companion/alipay`）。iOS 不接支付宝。
class AlipayPayService {
  const AlipayPayService();

  static const _channel = MethodChannel('companion/alipay');

  Future<AlipayPayResult> pay(
    String orderString, {
    bool sandbox = false,
  }) async {
    final raw = await _channel.invokeMethod<Map<Object?, Object?>>('pay', {
      'orderString': orderString,
      'sandbox': sandbox,
    });
    return AlipayPayResult.fromMap(raw ?? const {});
  }
}
