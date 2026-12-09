part of 'package:companion_flutter/main.dart';

class _PlanCard extends StatelessWidget {
  static const double width = 124;

  /// 价格可用宽度：卡宽减左右内边距（各 12）和选中描边（各 2.4），
  /// 留出余量，避免选中/取消选中时价格被重新缩放。
  static const double _priceMaxWidth = width - 24 - 6;
  static const double _priceMaxFontSize = 32;

  static TextStyle _priceStyle(double fontSize, [Color? color]) => TextStyle(
    color: color,
    fontSize: fontSize,
    height: 1,
    fontWeight: FontWeight.w900,
    letterSpacing: -0.5,
    decoration: TextDecoration.none,
  );

  /// 所有卡共用的价格字号：按最宽的价格缩到一行放得下，最大 32。
  /// 「¥99」和「¥249.00」、「US$12.99」同屏时字号一致，不会一张大一张小。
  static double priceFontSizeFor(BuildContext context, Iterable<String> prices) {
    final painter = TextPainter(
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    );
    var widest = 0.0;
    for (final price in prices) {
      painter
        ..text = TextSpan(text: price, style: _priceStyle(_priceMaxFontSize))
        ..layout();
      if (painter.width > widest) widest = painter.width;
    }
    painter.dispose();
    if (widest <= _priceMaxWidth) return _priceMaxFontSize;
    return _priceMaxFontSize * _priceMaxWidth / widest;
  }

  const _PlanCard({
    required this.selected,
    required this.title,
    required this.price,
    required this.priceFontSize,
    required this.onTap,
    this.badge,
    this.isCurrentPlan = false,
  });

  final bool selected;
  final bool isCurrentPlan;
  final String title;
  final String price;

  /// 价格字号：由订阅页按所有可见档位里最宽的价格统一算出，保证每张卡字号一致。
  final double priceFontSize;
  final String? badge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final w = _W2b.resolve(context);
    // 卡片始终是浅底：选中只把边框描成深蓝、加一圈蓝光，而不是整卡刷蓝。
    final titleColor = w.ink;
    return CupertinoButton(
      minimumSize: Size.zero,
      padding: EdgeInsets.zero,
      onPressed: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        width: width,
        height: 136,
        // 由容器自己按「边框内沿」裁剪，角标才能严丝合缝贴住内圆角；原来那层
        // 独立 ClipRRect(24) 的圆角中心跟边框内沿不重合，左上角会露月牙缝。
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          // 与天气页指标卡同一套中性玻璃底（不带淡蓝渐变）；选中只改描边。
          color: w.glass,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: selected ? _kStoreBlue : w.glassBorder,
            width: selected ? 2.4 : 1,
          ),
          // 选中只靠深蓝描边表达，不再叠蓝色光晕；投影始终用中性面板阴影。
          boxShadow: w.panelShadow,
        ),
        child: Stack(
          children: [
            if (badge != null)
              Positioned(
                left: 0,
                top: 0,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: const BoxDecoration(
                    color: _kStoreBlue,
                    // 取比边框内沿（≈21.6）更小的圆角，让容器裁剪把它修到内圆角，
                    // 保证两状态都无缝。
                    borderRadius: BorderRadius.only(
                      topLeft: Radius.circular(20),
                      bottomRight: Radius.circular(12),
                    ),
                  ),
                  child: Text(
                    badge!,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ),
              ),
            if (isCurrentPlan)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  decoration: BoxDecoration(
                    color: _kStoreBlue.withValues(alpha: 0.12),
                    borderRadius: const BorderRadius.only(
                      bottomLeft: Radius.circular(24),
                      bottomRight: Radius.circular(24),
                    ),
                  ),
                  child: const Text(
                    '当前方案',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: _kStoreBlue,
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ),
              ),
            Center(
              child: Padding(
                // 上下固定各留出角标 / 「当前方案」条的高度，不随有无角标变化，
                // 所有卡的名称和价格都落在同一水平线上（卡片正中）。
                padding: const EdgeInsets.fromLTRB(12, 28, 12, 28),
                // 卡片定高；系统字体调大后整组等比缩小，不撑破卡片底部。
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          color: titleColor,
                          fontSize: 15,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0,
                          decoration: TextDecoration.none,
                        ),
                      ),
                      const SizedBox(height: 6),
                      // 字号由 [priceFontSize] 统一给定，单行不折行。
                      Text(
                        price,
                        maxLines: 1,
                        softWrap: false,
                        style: _priceStyle(priceFontSize, titleColor),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
