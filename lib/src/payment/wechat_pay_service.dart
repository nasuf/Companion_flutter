import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:fluwx/fluwx.dart';

import '../../models.dart';

/// 微信 OpenSDK `PayResp` 的 errCode。到账以服务端订单状态为准，这里只用来
/// 决定提示语和要不要去查单。[errCode] 为 null：没收到微信回调，结果未知。
class WechatPayResult {
  const WechatPayResult(this.errCode);

  final int? errCode;

  /// -2：用户取消。
  bool get cancelled => errCode == -2;

  /// -1：签名、appid 配置等错误，微信没有扣款。
  bool get failed => errCode == -1;

  /// 0：微信说付款成功（仍要等服务端确认到账）。
  bool get succeeded => errCode == 0;
}

/// 拉起微信前就失败（没装微信、SDK 注册失败）：钱肯定没扣，直接提示 [message]。
class WechatPayUnavailable implements Exception {
  const WechatPayUnavailable(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 安卓 App 内微信支付（APP 支付）。iOS 不接（App Store 3.1.1）。
class WechatPayService {
  const WechatPayService();

  // Fluwx 构造时就订阅原生事件流且不会退订：全局只建一个。
  static final _fluwx = Fluwx();

  // 从多任务切回 App（没走微信的「返回商家」）收不到回调：回到前台这么久还没
  // 结果，就按结果未知交给服务端查单，免得付款页一直转圈。
  static const _resumeGrace = Duration(seconds: 3);

  Future<WechatPayResult> pay(WechatAppPayParams params) async {
    if (!await _fluwx.registerApi(appId: params.appId, doOnIOS: false)) {
      throw const WechatPayUnavailable('微信初始化失败，请稍后重试');
    }
    if (!await _fluwx.isWeChatInstalled) {
      throw const WechatPayUnavailable('请先安装微信');
    }
    final result = Completer<WechatPayResult>();
    void onResponse(WeChatResponse response) {
      if (response is WeChatPaymentResponse && !result.isCompleted) {
        result.complete(WechatPayResult(response.errCode));
      }
    }

    Timer? fallback;
    final lifecycle = AppLifecycleListener(
      onResume: () {
        fallback?.cancel();
        fallback = Timer(_resumeGrace, () {
          if (!result.isCompleted) result.complete(const WechatPayResult(null));
        });
      },
    );
    _fluwx.addSubscriber(onResponse);
    try {
      final launched = await _fluwx.pay(
        which: Payment(
          appId: params.appId,
          partnerId: params.partnerId,
          prepayId: params.prepayId,
          packageValue: params.packageValue,
          nonceStr: params.nonceStr,
          timestamp: params.timestamp,
          sign: params.sign,
        ),
      );
      if (!launched) throw const WechatPayUnavailable('无法拉起微信，请稍后重试');
      return await result.future;
    } finally {
      fallback?.cancel();
      lifecycle.dispose();
      _fluwx.removeSubscriber(onResponse);
    }
  }
}
