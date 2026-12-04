part of 'package:companion_flutter/main.dart';

class StorePage extends StatefulWidget {
  const StorePage({
    super.key,
    required this.api,
    required this.session,
    this.openTicketRecharge = false,
    this.openExchange = false,
    this.openBundle = false,
    this.wechatLogin,
    this.alipay = const AlipayPayService(),
  });

  final CompanionApi api;
  final AuthSession session;
  final bool openTicketRecharge;
  final bool openExchange;

  /// 从聊天/音乐额度弹框跳转购买礼包（音乐畅听券/补签卡）时打开「礼包」tab。
  final bool openBundle;

  /// 手机号账号去微信付款前的绑定流程；测试注入假网关，默认走真实微信授权。
  final WeChatLoginService? wechatLogin;

  /// 安卓支付页拉起支付宝用的原生桥；测试注入假实现。
  final AlipayPayService alipay;

  @override
  State<StorePage> createState() => _StorePageState();
}

class _StorePageState extends State<StorePage> with WidgetsBindingObserver {
  _StoreSection _section = _StoreSection.subscription;
  _GiftSubcategory _giftSubcategory = _GiftSubcategory.drink;
  _StoreCurrency _rechargeCurrency = _StoreCurrency.ticket;
  // 用户主动点过的档位；null = 还没点，用 _selectedPlan 的默认值。
  int? _pickedPlan;
  int _selectedRecharge = 0;
  bool _isVip = false;
  DateTime? _vipUntil; // 会员到期时间（本地显示用），null=未开通/未拉到
  bool _vipTrialAvailable = true;
  bool _autoRenewActive = false;
  bool _autoRenewEnabled = false;
  DateTime? _subscriptionExpires;
  String? _activeProductId;
  final Set<String> _exchangingKinds = {};
  final Set<_BundleKind> _buyingBundles = {};
  late final PageController _sectionController;
  late Future<WalletBalance> _walletFuture;

  // Apple IAP：真实内购（订阅 + 充值消耗型）。价格从 StoreKit 拉本地化值。
  late final IapService _iap;
  StreamSubscription<IapEvent>? _iapSub;
  Timer? _paymentSettingsTimer;
  bool _realMoneyPaymentsEnabled = false;
  // 安卓商城开关（微信支付入口 / 连续包月档位），只在安卓读取。
  AndroidStoreSettings _androidStore = AndroidStoreSettings.closed;
  bool _openingWechatStore = false;
  bool _openingPaymentPage = false;
  // 当前账号是否已绑定微信。初值来自进入商城时的会话，绑定成功后就地更新。
  late bool _wechatBound = widget.session.wechatBound;
  late final WeChatLoginService _wechatLogin =
      widget.wechatLogin ?? WeChatLoginService();
  bool _paymentRefreshRunning = false;
  bool _paymentAuthorizationRunning = false;
  int _paymentGeneration = 0;
  bool _iapReady = false; // 商品价格已拉到，可用本地化价渲染
  bool _subscribing = false; // 订阅购买+校验进行中
  bool _rechargeSubmitting = false; // 充值购买+校验进行中

  @override
  void initState() {
    super.initState();
    if (widget.openTicketRecharge) {
      _section = _StoreSection.recharge;
      _rechargeCurrency = _StoreCurrency.ticket;
    } else if (widget.openExchange) {
      _section = _StoreSection.exchange;
    } else if (widget.openBundle) {
      _section = _StoreSection.bundle;
    }
    _sectionController = PageController(initialPage: _sectionIndex(_section));
    _walletFuture = _loadWallet();
    _loadMembership();
    _iap = IapService(
      onVerify: _verifyPurchase,
      beforePurchase: _authorizeRealMoneyPurchase,
      applicationUserName: widget.session.userId,
    );
    _iapSub = _iap.events.listen(_onIapEvent);
    _initIap();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refreshPaymentSettings());
    unawaited(_refreshAndroidStoreSettings());
    _startPaymentSettingsTimer();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _paymentSettingsTimer?.cancel();
    _paymentGeneration++;
    _sectionController.dispose();
    _iapSub?.cancel();
    _iap.dispose();
    super.dispose();
  }

  void _startPaymentSettingsTimer() {
    _paymentSettingsTimer?.cancel();
    _paymentSettingsTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (mounted && (ModalRoute.of(context)?.isCurrent ?? true)) {
        unawaited(_refreshPaymentSettings());
        unawaited(_refreshAndroidStoreSettings());
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      setState(() {
        _realMoneyPaymentsEnabled = false;
      });
      unawaited(_refreshPaymentSettings());
      unawaited(_refreshAndroidStoreSettings());
      _startPaymentSettingsTimer();
    } else {
      _paymentSettingsTimer?.cancel();
    }
  }

  Future<void> _refreshPaymentSettings() async {
    if (_paymentRefreshRunning || _paymentAuthorizationRunning) return;
    _paymentRefreshRunning = true;
    final generation = ++_paymentGeneration;
    try {
      final enabled = await widget.api.getRealMoneyPaymentsEnabled().timeout(
        const Duration(seconds: 5),
      );
      if (!mounted || generation != _paymentGeneration) return;
      setState(() {
        _realMoneyPaymentsEnabled = enabled;
      });
    } catch (_) {
      if (!mounted || generation != _paymentGeneration) return;
      setState(() {
        _realMoneyPaymentsEnabled = false;
      });
    } finally {
      _paymentRefreshRunning = false;
    }
  }

  Future<void> _refreshAndroidStoreSettings() async {
    // iOS 不读也不展示（App Store 3.1.1）。
    if (defaultTargetPlatform != TargetPlatform.android) return;
    AndroidStoreSettings settings;
    try {
      settings = await widget.api.getAndroidStoreSettings().timeout(
        const Duration(seconds: 5),
      );
    } catch (_) {
      settings = AndroidStoreSettings.closed;
    }
    if (mounted && settings != _androidStore) {
      setState(() => _androidStore = settings);
    }
  }

  /// 安卓且后台开了支付宝或微信支付：购买按钮改走安卓支付页（iOS 永远为 false）。
  bool get _viaAndroidPayment =>
      defaultTargetPlatform == TargetPlatform.android &&
      _androidStore.anyPaymentEnabled;

  /// 购买按钮能否点击。安卓只看支付宝 / 微信支付开关（没有 Apple 内购，Apple
  /// 开关对安卓无意义）；其它平台只看 Apple 内购开关。
  bool get _purchaseEnabled => defaultTargetPlatform == TargetPlatform.android
      ? _androidStore.anyPaymentEnabled
      : _realMoneyPaymentsEnabled;

  /// 连续包月（档位 0）只能走微信：支付宝 APP 支付没有自动续费。
  /// 非安卓平台不受影响。
  bool get _androidPlanPayable =>
      defaultTargetPlatform != TargetPlatform.android ||
      _selectedPlan != 0 ||
      _androidStore.wechatPayEnabled;

  /// 安卓独立支付页：支付宝在 App 内直接付款，微信沿用服务号引导
  /// （[_openWechatStore]，流程不变）。支付宝到账后刷新会员与钱包。
  Future<void> _openPaymentPage(StorePaymentItem item) async {
    // 快速双击购买按钮不能推两个支付页。
    if (_openingPaymentPage) return;
    _openingPaymentPage = true;
    final bool? paid;
    try {
      paid = await Navigator.of(context).push<bool>(
        CompanionPageRoute(
          builder: (context) => StorePaymentPage(
            api: widget.api,
            session: widget.session,
            item: item,
            alipayEnabled: _androidStore.alipayEnabled,
            wechatEnabled: _androidStore.wechatPayEnabled,
            onWechatPay: _openWechatStore,
            alipay: widget.alipay,
          ),
        ),
      );
    } finally {
      _openingPaymentPage = false;
    }
    if (paid != true || !mounted) return;
    setState(() {
      _walletFuture = _loadWallet();
    });
    await _loadMembership();
  }

  /// 安卓购买入口：引导用户去服务号付款。
  ///
  /// 安卓没有 Apple 内购，微信 APP 支付又要求 App 先上架，所以只能走服务号
  /// H5。微信 SDK 不开放「在微信内打开指定网页」（实测 bad_param），这里
  /// 只能复制服务号名称 + 拉起微信，剩下的步骤由弹窗文字说明。
  /// 手机号注册、还没绑定微信的账号先绑定：服务号按微信身份认账号，不绑定
  /// 付了款也到不了这个账号。
  /// 由安卓支付页（[StorePaymentPage]）在用户选择微信支付时调用。
  Future<void> _openWechatStore(String what) async {
    if (_openingWechatStore) return;
    _openingWechatStore = true;
    try {
      final wasBound = _wechatBound;
      if (!await _ensureWechatBound() || !mounted) return;
      // 刚在这里绑定成功：结果写进引导框，底部提示会被弹框盖住看不到。
      final boundNotice = wasBound ? '' : '微信已绑定成功，接下来去服务号完成支付。\n\n';
      final proceed = await showCupertinoDialog<bool>(
        context: context,
        builder: (context) => CupertinoAlertDialog(
          title: const Text('前往微信服务号支付'),
          content: Text(
            '$boundNotice'
            '安卓版的$what需要在微信服务号「$kWechatServiceAccountName」内完成支付。\n\n'
            '1. 点「打开微信」，服务号名称已复制\n'
            '2. 在微信顶部搜索框粘贴并搜索\n'
            '3. 进入服务号，点底部菜单进入商城\n\n'
            '请用与本 App 绑定的同一个微信号购买，权益会自动到账。',
          ),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('打开微信'),
            ),
          ],
        ),
      );
      if (proceed != true || !mounted) return;
      await Clipboard.setData(
        const ClipboardData(text: kWechatServiceAccountName),
      );
      await openWechatForStore();
    } on WeChatLoginException catch (error) {
      if (mounted) _showToast(error.message);
    } catch (_) {
      if (mounted) _showToast('无法打开微信，请稍后重试');
    } finally {
      _openingWechatStore = false;
    }
  }

  /// 已绑定返回 true；未绑定先弹框让用户在 App 内绑定（与「隐私与安全中心 -
  /// 绑定微信」同一流程），绑定成功才返回 true。
  Future<bool> _ensureWechatBound() async {
    // 不用 /auth/me 复查：它会顺带撤销冷静期内的注销申请。会话过期时
    // 最多多问一次，重复绑定同一个微信在服务端是幂等的。
    if (_wechatBound) return true;
    final bind = await showCupertinoDialog<bool>(
      context: context,
      builder: (context) => CupertinoAlertDialog(
        title: const Text('请先绑定微信'),
        content: const Text(
          '微信支付需要先把微信绑定到当前账号，付款后的权益才能自动到账。\n\n'
          '绑定后也可以用微信登录这个账号。',
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('绑定微信'),
          ),
        ],
      ),
    );
    if (bind != true || !mounted) return false;
    try {
      final updated = await _wechatLogin.bind(api: widget.api);
      if (!mounted) return false;
      _wechatBound = updated.wechatBound;
      if (!_wechatBound) {
        _showToast('微信绑定未完成，请稍后重试');
        return false;
      }
      // 交给 AuthGate：否则「隐私与安全中心」仍显示「去绑定」，下次进商城
      // 也会再要求绑定一次。
      _authSessionUpdates.add(updated);
      return true;
    } catch (error) {
      if (mounted) _showToast(_asMessage(error));
      return false;
    }
  }

  Future<void> _authorizeRealMoneyPurchase(String productId) async {
    _paymentAuthorizationRunning = true;
    final generation = ++_paymentGeneration;
    try {
      await widget.api
          .authorizeRealMoneyPurchase(productId: productId)
          .timeout(const Duration(seconds: 5));
      if (!mounted) throw const IapPurchaseUnavailable('购买页面已关闭');
      if (generation != _paymentGeneration) {
        throw const IapPurchaseUnavailable('请重试购买');
      }
      setState(() {
        _realMoneyPaymentsEnabled = true;
      });
    } catch (error) {
      // 体验已用过（任一渠道）或会员期内：服务端在扣款前拒绝。开关没变，
      // 不能像下面那样把付费按钮置灰。
      if (error is ApiException &&
          error.statusCode == 409 &&
          error.message == 'trial_already_used') {
        if (mounted) setState(() => _vipTrialAvailable = false);
        throw const IapPurchaseUnavailable(kIapTrialUsedMessage);
      }
      final disabled =
          error is ApiException &&
          error.statusCode == 403 &&
          error.message == 'real_money_payments_disabled';
      if (mounted && generation == _paymentGeneration) {
        setState(() {
          _realMoneyPaymentsEnabled = false;
        });
      }
      throw IapPurchaseUnavailable(disabled ? '付费购买暂未开放' : '购买服务暂不可用，请稍后重试');
    } finally {
      _paymentAuthorizationRunning = false;
    }
  }

  Future<void> _initIap() async {
    final ok = await _iap.init();
    if (!ok) return; // 模拟器无 StoreKit / 设备不支持：价格回退营销价，按钮点了给提示
    await _iap.queryProducts(IapProducts.all);
    if (!mounted) return;
    setState(() => _iapReady = _iap.hasProducts);
    // StoreKit 重放完成后用服务端权威状态刷新（避免只信 verify 回放快照）。
    await _loadMembership();
  }

  /// 安卓默认隐藏连续包月（服务号 H5 付款没有自动续费能力）。但已有活跃续费
  /// 的账号必须留着这个档位：否则在 iOS 订阅、换到安卓登录的用户看不到
  /// 「管理订阅」，没有任何地方能停掉扣款。
  bool get _showAutoRenewPlan =>
      defaultTargetPlatform != TargetPlatform.android ||
      _androidStore.autoRenewPlanEnabled ||
      _autoRenewActive;

  /// 选中的档位。连续包月是 `_plans[0]`，它被隐藏时落到月卡，避免选中一个
  /// 界面上不存在的档位。开关与会员状态都是异步到的、后台还能随时改，所以
  /// 这里每次按当前可见性重算：用户点过连续包月后开关又被关掉，也会回到月卡。
  int get _selectedPlan {
    final picked = _pickedPlan;
    if (picked == 0 && !_showAutoRenewPlan) return 1;
    return picked ?? (_showAutoRenewPlan && _autoRenewDefaultPayable ? 0 : 1);
  }

  /// 安卓只开了支付宝时，连续包月买不了（只能走微信），默认别选中它，
  /// 否则一进订阅页按钮就是灰的。已有续费的账号仍默认在连续包月上，
  /// 那里是「管理订阅」的入口。
  bool get _autoRenewDefaultPayable =>
      defaultTargetPlatform != TargetPlatform.android ||
      _autoRenewActive ||
      _androidStore.wechatPayEnabled ||
      !_androidStore.anyPaymentEnabled;

  StoreSubscribeUiState get _subscribeUi => resolveStoreSubscribeUi(
    isVip: _isVip,
    vipUntil: _vipUntil,
    selectedPlanIndex: _selectedPlan,
    autoRenewActive: _autoRenewActive,
    subscriptionExpires: _subscriptionExpires,
  );

  /// 购买成功回调：把 transactionId 交后端校验+到账。抛异常 = 不 complete。
  Future<IapVerifyResponse> _verifyPurchase({
    required String productId,
    required String transactionId,
    required String signedTransaction,
  }) {
    return widget.api.verifyAppleIap(
      productId: productId,
      transactionId: transactionId,
      signedTransaction: signedTransaction,
      agentId: widget.session.agentId,
    );
  }

  void _onIapEvent(IapEvent event) {
    if (!mounted) return;
    switch (event.type) {
      case IapEventType.pending:
      case IapEventType.verifying:
        // 保持按钮 loading（在发起处已置位），无需额外处理。
        break;
      case IapEventType.success:
        final r = event.result;
        setState(() {
          if (r != null) {
            _walletFuture = Future.value(r.wallet);
            _isVip = r.vip.isVip;
            _vipUntil = r.vip.vipUntil;
            _vipTrialAvailable = r.vip.vipTrialAvailable;
          }
        });
        if (event.replay) {
          setState(() {
            _subscribing = false;
            _rechargeSubmitting = false;
          });
          unawaited(_pollAfterPurchase(event.productId));
        } else {
          _showToast(kIapCreditingLabel);
          unawaited(_finishPurchasePolling(event.productId));
        }
      case IapEventType.canceled:
        setState(() {
          _subscribing = false;
          _rechargeSubmitting = false;
        });
      case IapEventType.error:
        setState(() {
          _subscribing = false;
          _rechargeSubmitting = false;
        });
        _showToast(event.message ?? '购买失败');
      case IapEventType.verifyFailed:
        // 交易属于设备上登录过的另一个账号：不 complete，原账号登录后照常到账。
        if (event.message == kIapOwnerMismatchReason) {
          setState(() {
            _subscribing = false;
            _rechargeSubmitting = false;
          });
          _showToast(kIapOwnerMismatchToast);
          return;
        }
        _showToast(kIapCreditingLabel);
        unawaited(_finishPurchasePolling(event.productId));
    }
  }

  /// Keeps purchase buttons in loading until poll finishes, then toasts outcome.
  Future<void> _finishPurchasePolling(String? productId) async {
    var credited = false;
    try {
      credited = await _pollAfterPurchase(productId);
    } finally {
      if (mounted) {
        setState(() {
          _subscribing = false;
          _rechargeSubmitting = false;
        });
      }
    }
    if (!mounted) return;
    _showToast(credited ? kIapCreditedToast : kIapCreditDelayedToast);
  }

  Future<WalletBalance> _loadWallet() {
    return widget.api.getWallet(agentId: widget.session.agentId);
  }

  /// 拉会员中心（GET /me/iap/membership）：VIP、连续包月态、购买历史缓存。
  Future<void> _loadMembership() async {
    try {
      final membership = await widget.api.getIapMembership();
      if (!mounted) return;
      _applyMembership(membership);
    } catch (_) {
      // 失败时回退只拉 VIP；清掉订阅态避免按钮文案沿用旧缓存。
      if (mounted) {
        setState(() {
          _autoRenewActive = false;
          _autoRenewEnabled = false;
          _subscriptionExpires = null;
          _activeProductId = null;
        });
      }
      await _loadVipStatus();
    }
  }

  void _applyMembership(IapMembership membership) {
    setState(() {
      _isVip = membership.vip.isVip;
      _vipUntil = membership.vip.vipUntil;
      _vipTrialAvailable = membership.vip.vipTrialAvailable;
      _autoRenewActive = membership.autoRenewActive;
      _autoRenewEnabled = membership.subscription?.autoRenewEnabled ?? false;
      _subscriptionExpires = membership.subscription?.expiresDate;
      _activeProductId = resolveActiveProductId(
        subscription: membership.subscription,
        history: membership.history,
      );
    });
  }

  /// Webhook may grant before verify returns; poll until VIP/tickets reflect payment.
  Future<bool> _pollAfterPurchase(String? productId) async {
    final baselineIsVip = _isVip;
    final baselineVipUntil = _vipUntil;
    num baselineTickets = 0;
    try {
      baselineTickets = (await _walletFuture).ticketBalance;
    } catch (_) {}

    final pid = productId;
    final wantsPoll =
        pid != null &&
        (iapProductGrantsVip(pid) || iapProductGrantsTickets(pid));

    IapMembership? polled;
    if (wantsPoll) {
      polled = await pollMembershipUntilCredited(
        fetchMembership: widget.api.getIapMembership,
        productId: productId,
        baselineIsVip: baselineIsVip,
        baselineVipUntil: baselineVipUntil,
        baselineTicketBalance: baselineTickets,
      );
      if (polled != null && mounted) {
        _applyMembership(polled);
      }
    }

    if (mounted) {
      setState(() {
        _walletFuture = _loadWallet();
      });
    }

    if (polled != null) return true;
    if (!wantsPoll) {
      await _loadMembership();
      return true;
    }

    await _loadMembership();
    if (!mounted) return false;

    if (iapProductGrantsVip(pid)) {
      if (_isVip &&
          (!baselineIsVip ||
              (_vipUntil != null &&
                  (baselineVipUntil == null ||
                      _vipUntil!.isAfter(baselineVipUntil))))) {
        return true;
      }
    }
    if (iapProductGrantsTickets(pid)) {
      try {
        final wallet = await _loadWallet();
        if (mounted) {
          setState(() => _walletFuture = Future.value(wallet));
        }
        if (wallet.ticketBalance > baselineTickets) return true;
      } catch (_) {}
    }
    return false;
  }

  /// 拉统一 VIP 状态（GET /me/vip）：会员是否生效、到期时间、¥1 体验是否可购。
  /// 用它驱动「订阅」tab 的当前状态横幅与「礼包」tab 的体验卡可购态。
  Future<void> _loadVipStatus() async {
    try {
      final vip = await widget.api.getVipStatus();
      if (!mounted) return;
      setState(() {
        _isVip = vip.isVip;
        _vipUntil = vip.vipUntil;
        _vipTrialAvailable = vip.vipTrialAvailable;
      });
    } catch (_) {
      // 拉取失败不阻塞商城渲染；购买成功回调（_onIapEvent）会再刷新一次。
    }
  }

  Future<void> _openMembershipHistory() async {
    await Navigator.of(context).push<void>(
      CompanionPageRoute(
        builder: (context) => StoreSubscriptionHistoryPage(api: widget.api),
      ),
    );
    if (!mounted) return;
    await _loadMembership();
  }

  Future<void> _openWalletLedger() async {
    await Navigator.of(context).push<void>(
      CompanionPageRoute(
        builder: (context) =>
            StoreWalletLedgerPage(api: widget.api, currency: _rechargeCurrency),
      ),
    );
    if (!mounted) return;
    setState(() {
      _walletFuture = _loadWallet();
    });
    await _walletFuture;
  }

  Future<void> _openAppleSubscriptions({DateTime? expires}) async {
    final dateText = expires != null ? formatVipDisplayDate(expires) : '当前周期结束';
    final proceed = await showCupertinoDialog<bool>(
      context: context,
      builder: (context) => CupertinoAlertDialog(
        title: const Text('管理自动续费'),
        content: Text(
          '关闭自动续费后，当前会员权益保留至 $dateText，到期后不再自动扣款。\n\n'
          '将在 Apple 订阅管理中继续操作，本 App 无法代您取消扣款。',
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('前往管理'),
          ),
        ],
      ),
    );
    if (proceed != true || !mounted) return;
    final uri = Uri.parse(kAppleSubscriptionsUrl);
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened && mounted) {
      _showToast('无法打开订阅管理，请前往 设置 → Apple ID → 订阅');
    }
  }

  Future<void> _handleSubscribe() async {
    if (_subscribing) return;
    final ui = _subscribeUi;
    if (ui.action == StoreSubscribeAction.manageSubscription) {
      await _openAppleSubscriptions(expires: _subscriptionExpires ?? _vipUntil);
      return;
    }
    if (ui.needsAutoRenewWarning) {
      final proceed = await showCupertinoDialog<bool>(
        context: context,
        builder: (context) => CupertinoAlertDialog(
          title: const Text('确认叠加购买'),
          content: const Text(
            '您已开通连续包月，购买时长包不会停止自动扣款。\n\n'
            '如需停止续费，请先在会员记录中管理自动续费。是否继续购买？',
          ),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('继续购买'),
            ),
          ],
        ),
      );
      if (proceed != true || !mounted) return;
    }
    final productId =
        (_selectedPlan >= 0 &&
            _selectedPlan < IapProducts.subscriptionPlans.length)
        ? IapProducts.subscriptionPlans[_selectedPlan]
        : IapProducts.vipMonthlyAuto;
    if (!_iap.available || _iap.priceLabel(productId) == null) {
      _showToast('内购暂不可用，请稍后再试');
      return;
    }
    setState(() => _subscribing = true);
    try {
      if (IapProducts.isAutoRenew(productId)) {
        await _iap.buySubscription(productId);
      } else {
        await _iap.buyConsumable(productId);
      }
      // 后续 success/canceled/error 由 _onIapEvent 处理并清 _subscribing。
    } catch (e) {
      if (mounted) {
        setState(() => _subscribing = false);
        _showToast('发起购买失败：$e');
      }
    }
  }

  Future<void> _handleRestore() async {
    if (!_iap.available) {
      _showToast('内购暂不可用');
      return;
    }
    await _iap.restore();
    _showToast('正在恢复购买…');
  }

  Future<void> _handleRedeemCode() async {
    final codeCtrl = TextEditingController();
    final submitted = await showCupertinoDialog<bool>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('兑换 VIP 激活码'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            CupertinoTextField(
              controller: codeCtrl,
              placeholder: 'XXXX-XXXX',
              autocorrect: false,
              textCapitalization: TextCapitalization.characters,
            ),
          ],
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('兑换'),
          ),
        ],
      ),
    );
    final code = codeCtrl.text.trim();
    codeCtrl.dispose();
    if (submitted != true || code.isEmpty || !mounted) return;

    try {
      final result = await widget.api.redeemVipCode(code);
      if (!mounted) return;
      setState(() {
        _isVip = result.vip.isVip;
        _vipUntil = result.vip.vipUntil;
        _walletFuture = _loadWallet();
      });
      final untilText = result.vip.vipUntil == null
          ? ''
          : '，有效期至 ${_formatVipUntil(result.vip.vipUntil!)}';
      _showToast('兑换成功${untilText.isEmpty ? '' : untilText}');
    } on ApiException catch (e) {
      if (!mounted) return;
      const labels = {
        'invalid_code': '激活码无效',
        'code_disabled': '激活码已停用',
        'code_expired': '激活码已过期',
        'code_exhausted': '激活码已被兑完',
        'already_redeemed': '你已兑换过此激活码',
      };
      _showToast(labels[e.message] ?? e.message);
    } catch (e) {
      if (!mounted) return;
      _showToast('兑换失败：$e');
    }
  }

  String _formatVipUntil(DateTime until) {
    final local = until.toLocal();
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')}';
  }

  void _openRechargeTickets() {
    setState(() {
      _rechargeCurrency = _StoreCurrency.ticket;
      _selectedRecharge = 0;
    });
    _selectSection(_StoreSection.recharge);
  }

  void _openRechargePoints() {
    setState(() {
      _rechargeCurrency = _StoreCurrency.point;
      _selectedRecharge = 0;
    });
    _selectSection(_StoreSection.recharge);
  }

  int _sectionIndex(_StoreSection section) {
    return _StoreSection.values.indexOf(section);
  }

  void _selectSection(_StoreSection section) {
    if (_section == section) {
      return;
    }

    setState(() => _section = section);
    if (!_sectionController.hasClients) {
      return;
    }

    _sectionController.jumpToPage(_sectionIndex(section));
  }

  Future<void> _handleRecharge() async {
    final pack = _activeRechargePacks[_selectedRecharge];
    if (_rechargeCurrency == _StoreCurrency.point) {
      // 兑换积分实际花的是永久钞票 (exchangeTicketsToPoints 服务端只查
      // ticket_balance, 不含 VIP 限时赠送的那部分), 先按这个字段判断余额
      // 是否够, 够就弹确认框, 不够直接弹"去充值" —— 之前这里完全没有确认
      // 步骤, 点一下就真扣钞票了。
      WalletBalance? wallet;
      try {
        wallet = await _walletFuture;
      } catch (_) {
        wallet = null; // 加载失败就跳过预检, 交给下面的 409 兜底
      }
      if (!mounted) return;
      if (wallet != null && wallet.ticketBalance < pack.cost) {
        _showInsufficientTickets();
        return;
      }
      final confirmed = await showCupertinoDialog<bool>(
        context: context,
        builder: (context) {
          return CupertinoAlertDialog(
            title: const Text('确认兑换'),
            content: Text('将消耗 ${pack.cost} 钞票兑换 ${pack.amount} 积分，是否继续？'),
            actions: [
              CupertinoDialogAction(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('取消'),
              ),
              CupertinoDialogAction(
                isDefaultAction: true,
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('确认兑换'),
              ),
            ],
          );
        },
      );
      if (confirmed != true || !mounted) return;
      try {
        final balance = await widget.api.exchangeTicketsToPoints(
          ticketAmount: pack.cost,
        );
        if (!mounted) return;
        setState(() => _walletFuture = Future.value(balance));
        _showToast('已兑换 ${pack.amount} 积分');
      } on ApiException catch (error) {
        if (!mounted) return;
        if (error.statusCode == 409) {
          _showInsufficientTickets();
          return;
        }
        _showToast('兑换失败：${error.message}');
      }
      return;
    }

    // 钞票充值 = Apple IAP 消耗型商品（App Store 规定虚拟货币必须走 IAP）。
    if (_rechargeSubmitting) return;
    final productId = IapProducts.ticket(pack.amount);
    final priceLabel = _iap.priceLabel(productId);
    if (!_iap.available || priceLabel == null) {
      _showToast('内购暂不可用，请稍后再试');
      return;
    }
    final confirmed = await showCupertinoDialog<bool>(
      context: context,
      builder: (context) {
        return CupertinoAlertDialog(
          title: const Text('确认充值'),
          content: Text('将支付 $priceLabel 获得 ${pack.amount} 钞票，是否继续？'),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('去支付'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    setState(() => _rechargeSubmitting = true);
    try {
      await _iap.buyConsumable(productId);
      // 后续 success/canceled/error 由 _onIapEvent 处理并清 _rechargeSubmitting。
    } catch (e) {
      if (mounted) {
        setState(() => _rechargeSubmitting = false);
        _showToast('发起支付失败：$e');
      }
    }
  }

  Future<void> _openGamePointConvert() async {
    GameWallet wallet;
    try {
      wallet = await widget.api.getGameWallet();
    } on ApiException catch (error) {
      if (!mounted) return;
      _showToast('无法获取游戏积分：${error.message}');
      return;
    }
    if (!mounted) return;
    final convertible = wallet.convertible;
    if (convertible <= 0) {
      await showCupertinoDialog<void>(
        context: context,
        builder: (context) {
          return CupertinoAlertDialog(
            title: const Text('暂无可兑换积分'),
            content: Text(
              '游戏积分超过 ${wallet.convertFloor} 的部分才能按 1:1 兑换为商城积分，'
              '当前可兑换 0（需保留 ${wallet.convertFloor} 分继续玩游戏）。',
            ),
            actions: [
              CupertinoDialogAction(
                isDefaultAction: true,
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('知道了'),
              ),
            ],
          );
        },
      );
      return;
    }

    final controller = TextEditingController(text: '$convertible');
    final int? amount;
    try {
      amount = await showCupertinoDialog<int>(
        context: context,
        builder: (context) {
          return CupertinoAlertDialog(
            title: const Text('游戏积分兑换积分'),
            content: Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '当前游戏积分 ${wallet.balance}，可兑换 $convertible。\n'
                    '按 1:1 兑换为商城积分，兑换不可逆。',
                    style: const TextStyle(fontSize: 13),
                  ),
                  const SizedBox(height: 12),
                  CupertinoTextField(
                    controller: controller,
                    keyboardType: TextInputType.number,
                    placeholder: '兑换数量',
                    autofocus: true,
                  ),
                ],
              ),
            ),
            actions: [
              CupertinoDialogAction(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('取消'),
              ),
              CupertinoDialogAction(
                isDefaultAction: true,
                onPressed: () {
                  final value = int.tryParse(controller.text.trim());
                  Navigator.of(context).pop(value);
                },
                child: const Text('兑换'),
              ),
            ],
          );
        },
      );
    } finally {
      controller.dispose();
    }
    if (!mounted || amount == null) return;
    if (amount <= 0 || amount > convertible) {
      _showToast('请输入 1 - $convertible 之间的数量');
      return;
    }
    try {
      final result = await widget.api.convertGamePointsToShop(amount: amount);
      if (!mounted) return;
      // Refresh the shop wallet so the credited points show immediately.
      setState(() => _walletFuture = _loadWallet());
      _showToast('已兑换 ${result.shopPointDelta} 积分');
    } on ApiException catch (error) {
      if (!mounted) return;
      if (error.statusCode == 409) {
        _showToast('可兑换积分不足');
        return;
      }
      _showToast('兑换失败：${error.message}');
    }
  }

  void _showInsufficientTickets() {
    showCupertinoDialog<void>(
      context: context,
      builder: (context) {
        return CupertinoAlertDialog(
          title: const Text('钞票不足'),
          content: const Text('当前钞票余额不足，去充值后即可购买。'),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('取消'),
            ),
            CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: () {
                Navigator.of(context).pop();
                _openRechargeTickets();
              },
              child: const Text('去充值'),
            ),
          ],
        );
      },
    );
  }

  void _showInsufficientPoints() {
    showCupertinoDialog<void>(
      context: context,
      builder: (context) {
        return CupertinoAlertDialog(
          title: const Text('积分不足'),
          content: const Text('当前积分余额不足，去充值后即可兑换。'),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('取消'),
            ),
            CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: () {
                Navigator.of(context).pop();
                _openRechargePoints();
              },
              child: const Text('去充值'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _showVipTrialUnavailable() {
    return showCupertinoDialog<void>(
      context: context,
      builder: (context) => CupertinoAlertDialog(
        title: const Text('月度 VIP 体验'),
        content: Text(
          _isVip
              ? '会员有效期内不能购买体验，会员到期后可以购买。'
              : '每个账号只能体验一次，你已经体验过了。',
        ),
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
        duration: const Duration(milliseconds: 1300),
      ),
    );
  }

  List<_RechargePack> get _activeRechargePacks {
    return _rechargeCurrency == _StoreCurrency.ticket
        ? _ticketRechargePacks
        : _pointRechargePacks;
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      backgroundColor: _W2b.resolve(context).base,
      resizeToAvoidBottomInset: false,
      body: FutureBuilder<WalletBalance>(
        future: _walletFuture,
        builder: (context, snapshot) {
          final wallet =
              snapshot.data ??
              const WalletBalance(
                ticketBalance: 0,
                pointBalance: 0,
                achievementPointsSynced: 0,
              );
          return Stack(
            children: [
              const Positioned.fill(child: _StoreBackground()),
              SafeArea(
                bottom: false,
                child: Column(
                  children: [
                    _StoreTopBar(
                      // 标题即当前底部 tab 的名字（订阅 / 礼包 / 兑换 / 充值）。
                      title: _section.label,
                      trailing: _section == _StoreSection.exchange
                          ? _StoreBalancePill(
                              amount: wallet.pointBalance,
                              currency: _StoreCurrency.point,
                              onTap: _openRechargePoints,
                            )
                          : _section == _StoreSection.bundle
                          ? _StoreBalancePill(
                              amount: wallet.ticketBalance,
                              currency: _StoreCurrency.ticket,
                              onTap: _openRechargeTickets,
                            )
                          : _section == _StoreSection.subscription
                          ? CupertinoButton(
                              padding: EdgeInsets.zero,
                              minimumSize: Size.zero,
                              onPressed: _openMembershipHistory,
                              child: Icon(
                                CupertinoIcons.doc_text,
                                color: AppColors.text,
                                size: 27,
                              ),
                            )
                          : _section == _StoreSection.recharge
                          ? CupertinoButton(
                              padding: EdgeInsets.zero,
                              minimumSize: Size.zero,
                              onPressed: _openWalletLedger,
                              child: Icon(
                                CupertinoIcons.doc_text,
                                color: AppColors.text,
                                size: 27,
                              ),
                            )
                          : null,
                    ),
                    Expanded(
                      child: PageView(
                        controller: _sectionController,
                        // 分区只能靠底部 tab 点击切换，禁止左右滑动。
                        physics: const NeverScrollableScrollPhysics(),
                        onPageChanged: (index) {
                          final section = _StoreSection.values[index];
                          if (_section != section) {
                            setState(() => _section = section);
                          }
                        },
                        children: [
                          for (final section in _StoreSection.values)
                            KeyedSubtree(
                              key: ValueKey(section),
                              child: _buildSection(section, wallet, bottom),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Positioned(
                left: 28,
                right: 28,
                bottom: math.max(10, bottom - 2),
                child: _StoreBottomBar(
                  selected: _section,
                  onSelected: _selectSection,
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildSection(
    _StoreSection section,
    WalletBalance wallet,
    double safeBottom,
  ) {
    final bottomSpace = safeBottom + 98;
    // 订阅页一屏放得下时不能滚动，所以底部只留到「导航栏上沿 + 12」：
    // 再多留的空白会变成几像素的可拖动空间。导航栏位置见 build() 里的 Positioned。
    final subscriptionBottomSpace =
        math.max(10.0, safeBottom - 2) + _StoreBottomBar.height + 12;
    return switch (section) {
      _StoreSection.subscription => _SubscriptionStoreView(
        selectedPlan: _selectedPlan,
        onSelectPlan: (value) => setState(() => _pickedPlan = value),
        onSubscribe: _handleSubscribe,
        onRestore: _handleRestore,
        onRedeemCode: _handleRedeemCode,
        subscribing: _subscribing,
        // 安卓的连续包月只能走微信：只开支付宝时这一档不可买，也不能落回
        // Apple 内购那条路径。
        paymentsEnabled: _purchaseEnabled && _androidPlanPayable,
        // 安卓默认隐藏连续包月（服务号 H5 付款没有自动续费能力）。但已有
        // 活跃续费的账号必须留着这个档位：否则在 iOS 订阅、换到安卓登录的
        // 用户看不到「管理订阅」，没有任何地方能停掉扣款。
        showAutoRenewPlan: _showAutoRenewPlan,
        androidPaymentEnabled:
            _androidStore.anyPaymentEnabled && _androidPlanPayable,
        onAndroidPay: () =>
            _openPaymentPage(StorePaymentItem.vipPlan(_selectedPlan)),
        isVip: _isVip,
        vipUntil: _vipUntil,
        subscribeUi: _subscribeUi,
        activeProductId: _activeProductId,
        autoRenewEnabled: _autoRenewEnabled,
        autoRenewActive: _autoRenewActive,
        subscriptionExpires: _subscriptionExpires,
        planPrices: _iapReady
            ? [
                for (final id in IapProducts.subscriptionPlans)
                  _iap.priceLabel(id),
              ]
            : const [],
        bottomSpace: subscriptionBottomSpace,
      ),
      _StoreSection.bundle => _BundleStoreView(
        paymentsEnabled: _purchaseEnabled,
        ticketBalance: wallet.ticketBalance,
        onBuy: _handleBuyBundle,
        isBuying: (offer) => _buyingBundles.contains(offer.kind),
        onInsufficientTickets: _showInsufficientTickets,
        bottomSpace: bottomSpace,
      ),
      _StoreSection.exchange => _ExchangeStoreView(
        points: wallet.pointBalance,
        isVip: _isVip,
        selectedGiftSubcategory: _giftSubcategory,
        onGiftSubcategoryChanged: (value) =>
            setState(() => _giftSubcategory = value),
        onInsufficientPoints: _showInsufficientPoints,
        onExchange: _handleExchangeProduct,
        isExchanging: (product) =>
            _exchangingKinds.contains(product.productKind),
        bottomSpace: bottomSpace,
      ),
      _StoreSection.recharge => _RechargeStoreView(
        currency: _rechargeCurrency,
        ticketBalance: wallet.ticketBalance,
        pointBalance: wallet.pointBalance,
        selectedIndex: _selectedRecharge,
        packs: _activeRechargePacks,
        onCurrencyChanged: (value) {
          setState(() {
            _rechargeCurrency = value;
            _selectedRecharge = 0;
          });
        },
        onSelectPack: (value) => setState(() => _selectedRecharge = value),
        onSubmit: _handleRecharge,
        onConvertGamePoints: _openGamePointConvert,
        submitting: _rechargeSubmitting,
        paymentsEnabled: _purchaseEnabled,
        androidPaymentEnabled: _androidStore.anyPaymentEnabled,
        onAndroidPay: () {
          final pack = _activeRechargePacks[_selectedRecharge];
          _openPaymentPage(StorePaymentItem.tickets(pack.amount, pack.cost));
        },
        priceLabelFor: (pack) => pack.currency == _StoreCurrency.ticket
            ? _iap.priceLabel(IapProducts.ticket(pack.amount))
            : null,
        bottomSpace: bottomSpace,
      ),
    };
  }

  Future<void> _handleBuyBundle(_BundleOffer offer, _BundleTier? tier) async {
    // 体验卡账号终身限购 1 次、会员期内不卖：按钮照常可点（与订阅 tab 一致），
    // 不能买的账号在这里说明原因，不拉起 Apple 支付也不去微信。
    if (offer.isVipTrial && !_vipTrialAvailable) {
      await _showVipTrialUnavailable();
      return;
    }
    if (offer.isVipTrial && _viaAndroidPayment) {
      await _openPaymentPage(StorePaymentItem.vipTrial);
      return;
    }
    if (offer.isVipTrial) {
      // ¥1 体验 = Apple IAP 消耗型商品，到账后端记 30 天 VIP（账号限购一次）。
      if (_subscribing) return;
      const productId = IapProducts.vipTrial;
      final priceLabel = _iap.priceLabel(productId);
      if (!_iap.available || priceLabel == null) {
        _showToast('内购暂不可用，请稍后再试');
        return;
      }
      final confirmed = await showCupertinoDialog<bool>(
        context: context,
        builder: (context) {
          return CupertinoAlertDialog(
            title: const Text('月度 VIP 体验'),
            content: Text('将支付 $priceLabel 获得 30 天会员权益（账号限购一次）。到期不自动续费。'),
            actions: [
              CupertinoDialogAction(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('取消'),
              ),
              CupertinoDialogAction(
                isDefaultAction: true,
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('去支付'),
              ),
            ],
          );
        },
      );
      if (confirmed != true || !mounted) return;
      setState(() => _subscribing = true);
      try {
        await _iap.buyConsumable(productId);
      } on IapPurchaseUnavailable catch (e) {
        if (!mounted) return;
        setState(() => _subscribing = false);
        // 服务端在扣款前判定不能买（另一渠道已体验过 / 会员期内）。
        if (e.message == kIapTrialUsedMessage) {
          await _showVipTrialUnavailable();
        } else {
          _showToast('发起支付失败：$e');
        }
      } catch (e) {
        if (mounted) {
          setState(() => _subscribing = false);
          _showToast('发起支付失败：$e');
        }
      }
      return;
    }
    if (tier == null) {
      return;
    }
    if (_buyingBundles.contains(offer.kind)) return;
    final grantLabel = switch (offer.kind) {
      _BundleKind.music => '音乐畅听券 x${tier.grantAmount}',
      _BundleKind.makeup => '补签卡 x${tier.grantAmount}',
      _ => '${tier.grantAmount} 游戏积分',
    };
    final confirmed = await showCupertinoDialog<bool>(
      context: context,
      builder: (context) {
        return CupertinoAlertDialog(
          title: Text(offer.title),
          content: Text('将消耗 ${tier.ticketPrice} 钞票，获得 $grantLabel。'),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('购买'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    setState(() => _buyingBundles.add(offer.kind));
    try {
      final result = await widget.api.purchaseStoreBundle(
        bundleKind: switch (offer.kind) {
          _BundleKind.music => 'music_coupon',
          _BundleKind.makeup => 'makeup_card',
          _ => 'game_points',
        },
        tierId: tier.id,
      );
      if (!mounted) return;
      setState(() => _walletFuture = Future.value(result.wallet));
      switch (offer.kind) {
        case _BundleKind.music:
          _showToast(
            '已放入背包：音乐畅听券 x${result.inventoryItem?.quantity ?? tier.grantAmount}',
          );
        case _BundleKind.makeup:
          _showToast(
            '已放入背包：补签卡 x${result.inventoryItem?.quantity ?? tier.grantAmount}',
          );
        default:
          _showToast('已发放 ${tier.grantAmount} 游戏积分');
      }
    } on ApiException catch (error) {
      if (!mounted) return;
      if (error.statusCode == 409) {
        _showInsufficientTickets();
        return;
      }
      _showToast('购买失败：${error.message}');
    } finally {
      if (mounted) {
        setState(() => _buyingBundles.remove(offer.kind));
      }
    }
  }

  Future<void> _handleExchangeProduct(_StoreProduct product) async {
    if (_exchangingKinds.contains(product.productKind)) {
      return;
    }
    final price = product.priceFor(isVip: _isVip);
    final priceLine = _isVip
        ? '将消耗会员价 $price 积分（原价 ${product.listPrice}）'
        : '将消耗 $price 积分（会员价 ${product.memberPrice}）';
    final contents = product.contents;
    final body = contents == null || contents.isEmpty
        ? priceLine
        : '${_previewBlindContents(contents)}\n\n$priceLine';
    final confirmed = await showCupertinoDialog<bool>(
      context: context,
      builder: (context) {
        return CupertinoAlertDialog(
          title: Text(product.title),
          content: Text(body),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('兑换'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    setState(() => _exchangingKinds.add(product.productKind));
    try {
      final result = await widget.api.exchangeStoreProduct(
        productKind: product.productKind,
      );
      if (!mounted) return;
      setState(() => _walletFuture = Future.value(result.wallet));
      _showToast('已放入背包：${product.title} x${result.inventoryItem.quantity}');
    } on ApiException catch (error) {
      if (!mounted) return;
      if (error.statusCode == 409) {
        // 客户端已预检余额，这里是服务端兜底：仍走同一个「去充值」确认框。
        _showInsufficientPoints();
        return;
      }
      _showToast('兑换失败：${error.message}');
    } finally {
      if (mounted) {
        setState(() => _exchangingKinds.remove(product.productKind));
      }
    }
  }
}

String _previewBlindContents(String raw) {
  final parts = raw
      .split('、')
      .map((item) => item.trim())
      .where((item) => item.isNotEmpty)
      .toList();
  if (parts.length <= 4) {
    return '随机开出一份：$raw';
  }
  return '随机开出一份：${parts.take(4).join('、')} 等${parts.length}种';
}
