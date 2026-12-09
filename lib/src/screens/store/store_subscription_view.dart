part of 'package:companion_flutter/main.dart';

class _SubscriptionStoreView extends StatefulWidget {
  const _SubscriptionStoreView({
    required this.paymentsEnabled,
    required this.selectedPlan,
    required this.onSelectPlan,
    required this.onSubscribe,
    required this.onRestore,
    required this.onRedeemCode,
    required this.bottomSpace,
    required this.subscribeUi,
    this.activeProductId,
    this.autoRenewEnabled = false,
    this.autoRenewActive = false,
    this.subscriptionExpires,
    this.planPrices = const [],
    this.subscribing = false,
    this.isVip = false,
    this.vipUntil,
    this.showAutoRenewPlan = true,
    this.androidPaymentEnabled = false,
    this.onAndroidPay,
  });

  final bool paymentsEnabled;
  final int selectedPlan;
  final ValueChanged<int> onSelectPlan;
  final VoidCallback onSubscribe;
  final VoidCallback onRestore;
  final VoidCallback onRedeemCode;
  final double bottomSpace;
  final StoreSubscribeUiState subscribeUi;
  final String? activeProductId;
  final bool autoRenewEnabled;
  final bool autoRenewActive;
  final DateTime? subscriptionExpires;

  /// 当前会员状态：驱动标题下方的状态行（是否已开通 / 有效期）。
  final bool isVip;
  final DateTime? vipUntil;

  /// StoreKit 本地化价格（与 _plans 同序）；缺失（未拉到/离线）回退到营销价。
  final List<String?> planPrices;

  /// 购买+校验进行中：按钮转圈禁用。
  final bool subscribing;

  /// 是否展示「连续包月」档位（`_plans[0]`）。连续包月已下架，只对仍有自动续订
  /// 的账号展示（那里是「管理订阅」入口）。
  /// 隐藏只影响渲染：`_plans` 的下标保持不变，`selectedPlan` 仍是真实下标，
  /// 所以 `IapProducts.subscriptionPlans` 与续费判断都不受影响。
  final bool showAutoRenewPlan;

  /// 安卓专用：有没有可用的付款方式（支付宝或微信服务号）。为 true 时购买按钮打开安卓支付页。
  final bool androidPaymentEnabled;

  /// 安卓专用：点购买按钮时调用，打开支付页。
  final VoidCallback? onAndroidPay;

  /// (名称, 营销价, 角标)。营销价只在拉不到 StoreKit 本地化价格时显示，
  /// 必须与 App Store Connect、服务端微信 / 支付宝 catalog 一致。
  static const _plans = [
    ('连续包月', '¥29', null),
    ('月卡', '¥9.9', null),
    ('季卡', '¥19.9', null),
    ('年卡', '¥69', null),
    ('3年卡', '¥99', '最划算'),
  ];

  @override
  State<_SubscriptionStoreView> createState() => _SubscriptionStoreViewState();
}

class _SubscriptionStoreViewState extends State<_SubscriptionStoreView> {
  static const double _planCardWidth = _PlanCard.width;
  static const double _planGap = 12;
  static const double _planLeadPadding = 12;

  late final ScrollController _planController;
  bool _agreementChecked = false;

  @override
  void initState() {
    super.initState();
    _planController = ScrollController();
  }

  @override
  void dispose() {
    _planController.dispose();
    super.dispose();
  }

  /// 可见档位在 `_plans` 中的真实下标（隐藏连续包月时去掉 0）。
  List<int> get _visiblePlans {
    final all = List.generate(_SubscriptionStoreView._plans.length, (i) => i);
    // 连续包月（下标 0）下架后不渲染，其余档位下标不变。
    return widget.showAutoRenewPlan ? all : all.sublist(1);
  }

  /// 安卓的会员购买走安卓支付页（支付宝 / 微信服务号，没有 Apple 内购）。
  /// 「管理订阅」是 Apple 侧的操作，不走这条路。
  bool get _viaAndroidPayment =>
      widget.subscribeUi.action != StoreSubscribeAction.manageSubscription &&
      widget.androidPaymentEnabled &&
      widget.onAndroidPay != null &&
      defaultTargetPlatform != TargetPlatform.iOS;

  VoidCallback? get _onPressed {
    if (widget.subscribeUi.action ==
        StoreSubscribeAction.manageSubscription) {
      return widget.onSubscribe;
    }
    if (_viaAndroidPayment) {
      return _agreementChecked ? widget.onAndroidPay : null;
    }
    return _agreementChecked && widget.paymentsEnabled
        ? widget.onSubscribe
        : null;
  }

  void _selectPlan(int index) {
    widget.onSelectPlan(index);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_planController.hasClients) {
        return;
      }

      final position = _planController.position;
      if (!position.hasViewportDimension) {
        return;
      }

      // 把选中卡尽量居中：两侧自然露出相邻卡片的一角——选季卡能带出年卡，
      // 选月卡能带出连续包月。末端用 clamp 收住，不会滚过头。
      // _planLeadPadding 是横向列表的左内边距，卡片在滚动内容里的起点。
      final slot = _visiblePlans.indexOf(index);
      if (slot < 0) return;
      final cardCenter =
          _planLeadPadding +
          slot * (_planCardWidth + _planGap) +
          _planCardWidth / 2;
      final target = (cardCenter - position.viewportDimension / 2).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );

      if ((_planController.offset - target).abs() < 0.5) {
        return;
      }

      _planController.animateTo(
        target,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    });
  }

  void _toggleAgreement() {
    setState(() {
      _agreementChecked = !_agreementChecked;
    });
  }

  TextStyle _agreementStyle(BuildContext context) => TextStyle(
    color: _W2b.resolve(context).inkSoft,
    fontSize: 12,
    fontWeight: FontWeight.w600,
    letterSpacing: 0,
    decoration: TextDecoration.none,
  );

  Widget _agreementLink(
    BuildContext context,
    String label, {
    required String title,
    required String assetPath,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => Navigator.of(context).push(
        CompanionPageRoute<void>(
          builder: (_) =>
              _LegalDocumentPage(title: title, assetPath: assetPath),
        ),
      ),
      child: Text(
        label,
        style: _agreementStyle(context).copyWith(color: AppColors.accent),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const edge = EdgeInsets.symmetric(horizontal: 12);
    final currentPlanIndex = planIndexForProductId(widget.activeProductId);
    final statusLine = buildMembershipCompactStatusLine(
      isVip: widget.isVip,
      activeProductId: widget.activeProductId,
      vipUntil: widget.vipUntil,
    );
    final visiblePlans = _visiblePlans;
    String priceOf(int index) {
      final localized = index < widget.planPrices.length
          ? widget.planPrices[index]
          : null;
      return localized ?? _SubscriptionStoreView._plans[index].$2;
    }

    final priceFontSize = _PlanCard.priceFontSizeFor(
      context,
      visiblePlans.map(priceOf),
    );
    // 一屏放得下时不接受拖动，保持固定布局；矮屏或系统字体调大放不下时才能滚动，
    // 否则底部的恢复购买 / 兑换激活码会被导航栏挡住、点不到。
    return ListView(
      physics: const ClampingScrollPhysics(),
      padding: EdgeInsets.fromLTRB(8, 8, 8, widget.bottomSpace),
      children: [
        const SizedBox(height: 4),
        const Padding(padding: edge, child: _VipTitle()),
        const SizedBox(height: 6),
        Padding(
          padding: edge,
          child: _MembershipStatusBanner(statusLine: statusLine),
        ),
        const SizedBox(height: 10),
        const _MemberBenefitGrid(),
        const SizedBox(height: 12),
        SizedBox(
          height: 148,
          child: ListView.separated(
            controller: _planController,
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            clipBehavior: Clip.none,
            padding: const EdgeInsets.fromLTRB(12, 0, 24, 0),
            itemCount: visiblePlans.length,
            separatorBuilder: (_, __) => const SizedBox(width: 12),
            itemBuilder: (context, slot) {
              final index = visiblePlans[slot];
              final plan = _SubscriptionStoreView._plans[index];
              return _PlanCard(
                selected: widget.selectedPlan == index,
                isCurrentPlan: currentPlanIndex == index,
                title: plan.$1,
                price: priceOf(index),
                priceFontSize: priceFontSize,
                badge: plan.$3,
                onTap: () => _selectPlan(index),
              );
            },
          ),
        ),
        const SizedBox(height: 10),
        Padding(
          padding: edge,
          child: _StorePrimaryButton(
            // 文案保持原样（立即开通等）：应用市场审核不允许诱导跳转的按钮文字，
            // 支付方式的说明放在点击后的支付页里。
            label: widget.subscribeUi.buttonLabel,
            // 未勾选会员协议则置灰不可点（合规要求用户明示同意续费条款）。
            onPressed: _onPressed,
            loading: widget.subscribing,
            loadingLabel: widget.subscribing ? kIapCreditingLabel : null,
            height: 56,
          ),
        ),
        const SizedBox(height: 8),
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _toggleAgreement,
          child: Padding(
            padding: edge.add(const EdgeInsets.symmetric(vertical: 6)),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  width: 19,
                  height: 19,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _agreementChecked
                        ? AppColors.accent
                        : Colors.transparent,
                    border: Border.all(
                      color: _agreementChecked
                          ? AppColors.accent
                          : const Color(0xFFB7C3CF),
                      width: 1.3,
                    ),
                    boxShadow: _agreementChecked
                        ? [
                            BoxShadow(
                              color: AppColors.accent.withValues(alpha: 0.18),
                              blurRadius: 10,
                              offset: const Offset(0, 4),
                            ),
                          ]
                        : null,
                  ),
                  child: _agreementChecked
                      ? const Icon(Icons.check, color: Colors.white, size: 13)
                      : null,
                ),
                const SizedBox(width: 8),
                // Apple 3.1.2：订阅购买页必须能打开使用条款与隐私政策。
                Flexible(
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text('已阅读同意', style: _agreementStyle(context)),
                      _agreementLink(
                        context,
                        '《会员协议与续费条款》',
                        title: '用户协议',
                        assetPath: 'assets/legal/service_agreement.txt',
                      ),
                      Text('和', style: _agreementStyle(context)),
                      _agreementLink(
                        context,
                        '《隐私政策》',
                        title: '隐私政策',
                        assetPath: 'assets/legal/privacy_policy.txt',
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        // 恢复购买：Apple 审核硬性要求（有订阅必须提供）。换设备/重装后据此
        // 恢复订阅态；消耗型钞票不参与恢复（符合预期）。
        Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              CupertinoButton(
                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
                minimumSize: Size.zero,
                onPressed: widget.subscribing ? null : widget.onRestore,
                child: Text(
                  '恢复购买',
                  style: TextStyle(
                    color: _W2b.resolve(context).inkSoft,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0,
                    decoration: TextDecoration.none,
                  ),
                ),
              ),
              // Apple 3.1.1：iOS 上不能用内购以外的方式解锁 VIP，激活码只在其他端开放。
              if (defaultTargetPlatform != TargetPlatform.iOS) ...[
                Text(
                  '|',
                  style: TextStyle(
                    color: _W2b.resolve(context).inkSoft.withValues(alpha: 0.45),
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    decoration: TextDecoration.none,
                  ),
                ),
                CupertinoButton(
                  padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
                  minimumSize: Size.zero,
                  onPressed: widget.subscribing ? null : widget.onRedeemCode,
                  child: Text(
                    '兑换激活码',
                    style: TextStyle(
                      color: _W2b.resolve(context).inkSoft,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// 标题下的会员状态：订阅 tab 仅一行（类型 + 有效期）。
class _MembershipStatusBanner extends StatelessWidget {
  const _MembershipStatusBanner({required this.statusLine});

  final String statusLine;

  @override
  Widget build(BuildContext context) {
    final w = _W2b.resolve(context);
    final isActive = !statusLine.startsWith('尚未开通');
    final dotColor = isActive ? const Color(0xFF16C6D4) : w.inkSoft;
    return Row(
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(shape: BoxShape.circle, color: dotColor),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            statusLine,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: isActive ? w.ink : w.inkSoft,
              fontSize: 13,
              fontWeight: FontWeight.w700,
              letterSpacing: 0,
              decoration: TextDecoration.none,
            ),
          ),
        ),
      ],
    );
  }
}
