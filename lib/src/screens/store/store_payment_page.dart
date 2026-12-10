part of 'package:companion_flutter/main.dart';

/// 安卓支付页上的一件商品。
class StorePaymentItem {
  const StorePaymentItem({
    required this.title,
    required this.priceFen,
    required this.wechatWhat,
    required this.sku,
    this.detail,
  });

  /// 会员档位的商品与价格（分）。必须与服务端支付宝、微信 catalog
  /// （`app/services/payments/{alipay,wechat}/catalog.py`）逐项一致。
  static const _vipPlans = {
    1: ('vip.month', '月卡', 990, '31 天会员权益'),
    2: ('vip.quarter', '季卡', 1990, '93 天会员权益'),
    3: ('vip.year', '年卡', 6900, '372 天会员权益'),
    4: ('vip.year3', '3年卡', 9900, '1095 天会员权益'),
  };

  /// 订阅页档位（下标同 `_SubscriptionStoreView._plans`）。连续包月（0）已下架，
  /// 只对有 Apple 自动续订的账号展示「管理订阅」，不会走到安卓支付页。
  factory StorePaymentItem.vipPlan(int index) {
    final plan = _vipPlans[index]!;
    return StorePaymentItem(
      title: '会员${plan.$2}',
      priceFen: plan.$3,
      wechatWhat: '会员',
      sku: plan.$1,
      detail: '${plan.$4}，到期不自动续费',
    );
  }

  factory StorePaymentItem.tickets(int amount, int costYuan) =>
      StorePaymentItem(
        title: '$amount 钞票',
        priceFen: costYuan * 100,
        wechatWhat: '钞票',
        sku: 'ticket.$amount',
      );

  static const vipTrial = StorePaymentItem(
    title: '月度 VIP 体验',
    priceFen: 100,
    wechatWhat: '月度 VIP 体验',
    sku: 'vip.trial',
    detail: '30 天会员权益，每个账号限购一次',
  );

  final String title;
  final int priceFen;

  /// 微信服务号引导框里的「安卓版的 X 需要在微信服务号内完成支付」。
  final String wechatWhat;

  /// 不带渠道前缀的商品 id：支付宝下单用 `ali.<sku>`，微信用 `wx.<sku>`。
  final String sku;
  final String? detail;

  String get priceLabel {
    final yuan = priceFen ~/ 100;
    final fen = priceFen % 100;
    return fen == 0 ? '¥$yuan' : '¥$yuan.${fen.toString().padLeft(2, '0')}';
  }
}

/// 微信一行只会是其中一种：后台开了 App 内微信支付就直接拉起，否则去服务号。
enum _PayMethod { alipay, wechatApp, wechatServiceAccount }

/// 支付 SDK 回到 App 时的结论。到账仍以服务端订单状态为准。
enum _SdkOutcome {
  /// 用户取消，没扣款。
  cancelled,

  /// 渠道明确说付款失败，没扣款。
  failed,

  /// 渠道说已付或处理中。
  likelyPaid,

  /// 结果未知（网络出错等）：多半没扣款，但不能排除。
  unknown;

  static _SdkOutcome of({
    required bool cancelled,
    required bool failed,
    required bool likelyPaid,
  }) {
    if (cancelled) return _SdkOutcome.cancelled;
    if (failed) return _SdkOutcome.failed;
    return likelyPaid ? _SdkOutcome.likelyPaid : _SdkOutcome.unknown;
  }
}

typedef _PendingOrder = ({
  String outTradeNo,
  int amountFen,
  Future<_SdkOutcome> Function() launch,
});

/// 安卓独立支付页：确认商品与账号，选支付宝或微信付款。两者都在 App 内直接
/// 拉起；后台没开 App 内微信支付时，微信改为去服务号付款的引导。
///
/// 返回 true 表示已确认到账（或结果待确认），调用方据此刷新会员与钱包。
class StorePaymentPage extends StatefulWidget {
  const StorePaymentPage({
    super.key,
    required this.api,
    required this.session,
    required this.item,
    required this.settings,
    required this.onWechatPay,
    this.alipay = const AlipayPayService(),
    this.wechatPay = const WechatPayService(),
    this.pollInterval = const Duration(milliseconds: 1500),
  });

  final CompanionApi api;
  final AuthSession session;
  final StorePaymentItem item;

  /// 后台开关：决定显示哪些付款方式。
  final AndroidStoreSettings settings;

  /// 微信（没开 App 内微信支付时）：沿用商城原有的服务号引导（绑定检查 → 引导框 → 复制服务号名 → 打开微信）。
  final Future<void> Function(String what) onWechatPay;
  final AlipayPayService alipay;
  final WechatPayService wechatPay;
  final Duration pollInterval;

  @override
  State<StorePaymentPage> createState() => _StorePaymentPageState();
}

class _StorePaymentPageState extends State<StorePaymentPage> {
  // SDK 回来后，服务端通知通常几秒内到；查不到就交给后台对账补发。
  static const _maxPolls = 8;
  // HTTP 客户端只有连接超时，响应挂住时请求会一直等；付款期间又拦着返回键，
  // 不设上限用户就被困在这一页。
  static const _orderTimeout = Duration(seconds: 15);
  static const _pollTimeout = Duration(seconds: 5);

  late _PayMethod? _method = _defaultMethod;
  bool _agreementChecked = false;
  bool _paying = false;

  /// 微信一行的付款方式：App 内优先于服务号引导；都没开为 null。
  _PayMethod? get _wechatMethod {
    if (widget.settings.wechatAppPayEnabled) return _PayMethod.wechatApp;
    if (widget.settings.wechatPayEnabled) {
      return _PayMethod.wechatServiceAccount;
    }
    return null;
  }

  _PayMethod? get _defaultMethod =>
      widget.settings.alipayEnabled ? _PayMethod.alipay : _wechatMethod;

  String get _accountLabel {
    final name = widget.session.displayNameOr('当前账号');
    final phone = widget.session.phone;
    final tail = phone != null && phone.length >= 4
        ? '（手机尾号 ${phone.substring(phone.length - 4)}）'
        : '';
    return '$name$tail';
  }

  VoidCallback? get _onConfirm {
    if (_paying || !_agreementChecked) return null;
    return switch (_method) {
      _PayMethod.alipay => _payWithAlipay,
      _PayMethod.wechatApp => _payWithWechatApp,
      _PayMethod.wechatServiceAccount => _payWithWechat,
      null => null,
    };
  }

  Future<void> _payWithWechat() async {
    await widget.onWechatPay(widget.item.wechatWhat);
  }

  Future<void> _payWithAlipay() => _pay(
    sdkName: '支付宝',
    createOrder: () async {
      final order = await widget.api.createAlipayOrder(
        'ali.${widget.item.sku}',
      );
      return (
        outTradeNo: order.outTradeNo,
        amountFen: order.amountFen,
        launch: () async {
          final result = await widget.alipay.pay(
            order.orderString,
            sandbox: order.sandbox,
          );
          // 9000 / 8000：支付宝说已付或处理中。其它（6002 网络出错、6004 未知）
          // 多半没扣款，但不能排除，所以同样查单，只是结论措辞不同。
          return _SdkOutcome.of(
            cancelled: result.cancelled,
            failed: result.failed,
            likelyPaid:
                result.resultStatus == '9000' || result.resultStatus == '8000',
          );
        },
      );
    },
    status: widget.api.getAlipayOrderStatus,
  );

  Future<void> _payWithWechatApp() => _pay(
    sdkName: '微信',
    createOrder: () async {
      final order = await widget.api.createWechatAppOrder(
        'wx.${widget.item.sku}',
      );
      return (
        outTradeNo: order.outTradeNo,
        amountFen: order.amountFen,
        launch: () async {
          final result = await widget.wechatPay.pay(order.params);
          return _SdkOutcome.of(
            cancelled: result.cancelled,
            failed: result.failed,
            likelyPaid: result.succeeded,
          );
        },
      );
    },
    status: widget.api.getWechatOrderStatus,
  );

  /// 支付宝、微信 App 内付款的共同流程：下单 → 核对价格 → 拉起 SDK → 查单。
  Future<void> _pay({
    required String sdkName,
    required Future<_PendingOrder> Function() createOrder,
    required Future<PaymentOrderStatus> Function(String outTradeNo) status,
  }) async {
    setState(() => _paying = true);
    try {
      final order = await createOrder().timeout(_orderTimeout);
      // 付款期间返回键被 PopScope 拦着，这里再兜一层：页面已不在就不拉起收银台。
      if (!mounted) return;
      // 页面上的价格是客户端常量；服务端改价后不能让用户按旧价确认、按新价扣款。
      if (order.amountFen != widget.item.priceFen) {
        _showToast('价格已调整，请更新 App 后购买');
        return;
      }
      final outcome = await order.launch();
      if (!mounted) return;
      switch (outcome) {
        case _SdkOutcome.cancelled:
          _showToast('已取消支付');
        case _SdkOutcome.failed:
          _showToast('支付未完成，请稍后重试');
        case _SdkOutcome.likelyPaid || _SdkOutcome.unknown:
          await _confirmPaid(
            order.outTradeNo,
            status: status,
            sdkName: sdkName,
            likelyPaid: outcome == _SdkOutcome.likelyPaid,
          );
      }
    } on ApiException catch (error) {
      if (!mounted) return;
      if (error.statusCode == 409 && error.message == 'trial_already_used') {
        await _showMessage('月度 VIP 体验', '会员有效期内或已体验过的账号不能购买体验。');
      } else if (error.statusCode == 403) {
        _showToast('付费购买暂未开放');
      } else if (error.statusCode == 429) {
        _showToast('操作太频繁，请稍后再试');
      } else {
        _showToast('支付服务暂不可用，请稍后重试');
      }
    } on WechatPayUnavailable catch (error) {
      if (mounted) _showToast(error.message);
    } on PlatformException {
      if (mounted) _showToast('无法拉起$sdkName，请稍后重试');
    } catch (_) {
      if (mounted) _showToast('支付服务暂不可用，请稍后重试');
    } finally {
      if (mounted) setState(() => _paying = false);
    }
  }

  /// 以服务端为准：SDK 说成功也要等订单变成 granted 才提示到账。
  Future<void> _confirmPaid(
    String outTradeNo, {
    required Future<PaymentOrderStatus> Function(String outTradeNo) status,
    required String sdkName,
    required bool likelyPaid,
  }) async {
    for (var attempt = 0; attempt < _maxPolls; attempt++) {
      try {
        final order = await status(outTradeNo).timeout(_pollTimeout);
        if (!mounted) return;
        if (order.granted) {
          _showToast('支付成功，权益已到账');
          Navigator.of(context).pop(true);
          return;
        }
        if (order.finalWithoutGrant) {
          await _showMessage('支付未到账', '订单未能完成，如已扣款将原路退回。请联系客服处理。');
          if (mounted) Navigator.of(context).pop(true);
          return;
        }
      } catch (_) {
        // 查单失败不判定结果，继续下一次。
      }
      await Future<void>.delayed(widget.pollInterval);
      if (!mounted) return;
    }
    if (likelyPaid) {
      await _showMessage('支付结果确认中', '$sdkName已收到付款时，权益会在几分钟内自动到账，无需重复支付。');
    } else {
      await _showMessage('暂未确认到付款', '如已扣款，权益会在几分钟内自动到账；未扣款可以重新购买。');
    }
    if (mounted) Navigator.of(context).pop(true);
  }

  Future<void> _showMessage(String title, String content) {
    return showCupertinoDialog<void>(
      context: context,
      builder: (context) => CupertinoAlertDialog(
        title: Text(title),
        content: Text(content),
        actions: [
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  void _showToast(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(milliseconds: 1600),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final w = _W2b.resolve(context);
    final bottom = MediaQuery.paddingOf(context).bottom;
    // 下单、付款、查单期间不许返回：否则已付款却不刷新权益，用户可能再付一次。
    return PopScope(
      canPop: !_paying,
      child: Scaffold(
        backgroundColor: w.base,
        body: Stack(
          children: [
            const Positioned.fill(child: _StoreBackground()),
            SafeArea(
              bottom: false,
              child: Column(
                children: [
                  const _StoreTopBar(
                    title: '确认支付',
                    trailing: SizedBox.shrink(),
                  ),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                      children: [
                        _itemCard(w),
                        const SizedBox(height: 14),
                        _accountCard(w),
                        const SizedBox(height: 14),
                        _methodCard(w),
                      ],
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(20, 4, 20, bottom + 16),
                    child: Column(
                      children: [
                        _agreementRow(w),
                        const SizedBox(height: 10),
                        _StorePrimaryButton(
                          label: '确认付款 ${widget.item.priceLabel}',
                          onPressed: _onConfirm,
                          loading: _paying,
                          loadingLabel: _paying ? '正在确认支付结果' : null,
                          height: 54,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  TextStyle _label(_W2b w) => TextStyle(
    color: w.inkSoft,
    fontSize: 13,
    fontWeight: FontWeight.w600,
    decoration: TextDecoration.none,
  );

  Widget _itemCard(_W2b w) {
    final detail = widget.item.detail;
    return _GlassCard(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
      child: Column(
        children: [
          Text(widget.item.title, style: _label(w).copyWith(fontSize: 15)),
          const SizedBox(height: 8),
          Text(
            widget.item.priceLabel,
            style: TextStyle(
              color: w.ink,
              fontSize: 38,
              fontWeight: FontWeight.w800,
              decoration: TextDecoration.none,
            ),
          ),
          if (detail != null) ...[
            const SizedBox(height: 6),
            Text(detail, style: _label(w)),
          ],
        ],
      ),
    );
  }

  Widget _accountCard(_W2b w) {
    return _GlassCard(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
      radius: 20,
      child: Row(
        children: [
          Text('购买账号', style: _label(w)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  _accountLabel,
                  textAlign: TextAlign.end,
                  style: TextStyle(
                    color: w.ink,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    decoration: TextDecoration.none,
                  ),
                ),
                const SizedBox(height: 2),
                Text('支付后权益无法转移到其他账号', style: _label(w).copyWith(fontSize: 11)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _methodCard(_W2b w) {
    final rows = <Widget>[
      if (widget.settings.alipayEnabled)
        _methodRow(
          w,
          method: _PayMethod.alipay,
          icon: const _PayMethodIcon('assets/payment/alipay.png'),
          title: '支付宝',
          subtitle: '在支付宝中直接完成付款',
        ),
      if (_wechatMethod case final wechat?)
        _methodRow(
          w,
          method: wechat,
          icon: const _PayMethodIcon('assets/payment/wechat.png'),
          title: '微信支付',
          subtitle: wechat == _PayMethod.wechatApp
              ? '在微信中直接完成付款'
              : '前往微信服务号「$kWechatServiceAccountName」付款',
        ),
    ];
    return _GlassCard(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 6),
      radius: 20,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('支付方式', style: _label(w)),
          const SizedBox(height: 6),
          if (rows.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Text('付费购买暂未开放', style: _label(w)),
            )
          else
            ...rows,
        ],
      ),
    );
  }

  Widget _methodRow(
    _W2b w, {
    required _PayMethod method,
    required Widget icon,
    required String title,
    required String subtitle,
  }) {
    final selected = _method == method;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _paying ? null : () => setState(() => _method = method),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            icon,
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: w.ink,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      decoration: TextDecoration.none,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(subtitle, style: _label(w).copyWith(fontSize: 12)),
                ],
              ),
            ),
            _CheckDot(checked: selected),
          ],
        ),
      ),
    );
  }

  Widget _agreementRow(_W2b w) {
    final style = _label(w).copyWith(fontSize: 12);
    Widget link(String label, String title, String assetPath) =>
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => Navigator.of(context).push(
            CompanionPageRoute<void>(
              builder: (_) =>
                  _LegalDocumentPage(title: title, assetPath: assetPath),
            ),
          ),
          child: Text(label, style: style.copyWith(color: AppColors.accent)),
        );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => _agreementChecked = !_agreementChecked),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _CheckDot(checked: _agreementChecked, size: 19),
            const SizedBox(width: 8),
            Flexible(
              child: Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('已阅读同意', style: style),
                  link(
                    '《会员协议与续费条款》',
                    '用户协议',
                    'assets/legal/service_agreement.txt',
                  ),
                  Text('和', style: style),
                  link('《隐私政策》', '隐私政策', 'assets/legal/privacy_policy.txt'),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 与订阅页协议勾选同款的圆形勾。
class _CheckDot extends StatelessWidget {
  const _CheckDot({required this.checked, this.size = 22});

  final bool checked;
  final double size;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: checked ? AppColors.accent : Colors.transparent,
        border: Border.all(
          color: checked ? AppColors.accent : const Color(0xFFB7C3CF),
          width: 1.3,
        ),
      ),
      child: checked
          ? Icon(Icons.check, color: Colors.white, size: size * 0.68)
          : null,
    );
  }
}

/// 支付方式图标：支付宝、微信官方的 App 图标（支付宝开放平台收银台素材、
/// 微信视觉形象指引），不自行绘制。
class _PayMethodIcon extends StatelessWidget {
  const _PayMethodIcon(this.asset);

  final String asset;

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      asset,
      width: 36,
      height: 36,
      filterQuality: FilterQuality.medium,
    );
  }
}
