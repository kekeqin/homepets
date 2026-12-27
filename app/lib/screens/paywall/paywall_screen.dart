import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:purchases_flutter/purchases_flutter.dart';
import '../../core/support_links.dart';
import '../personal/companion_scene.dart';
import '../personal/personal_theme.dart';
import '../../providers/auth_provider.dart';
import '../../providers/revenue_cat_provider.dart';
import '../../providers/subscription_provider.dart';
import '../../widgets/app_modal_shell.dart';
import '../../widgets/membership_top_notice.dart';

enum PaywallMode { optional, blocking }

Future<void> showPaywallDialog(
  BuildContext context, {
  bool useRootNavigator = true,
  PaywallMode mode = PaywallMode.optional,
}) {
  return showAppModalDialog<void>(
    context: context,
    useRootNavigator: useRootNavigator,
    barrierLabel: '会员权益',
    barrierDismissible: mode == PaywallMode.optional,
    blurSigma: 7,
    barrierTint: PickStarPetDialogTheme.barrierTint,
    transitionDuration: const Duration(milliseconds: 260),
    beginScale: 0.92,
    beginYOffset: 22,
    pageBuilder: (dialogContext) {
      return _PaywallShell(
        mode: mode,
        onClose: () => Navigator.of(dialogContext).pop(),
      );
    },
  );
}

class _PaywallShell extends StatelessWidget {
  const _PaywallShell({
    required this.mode,
    required this.onClose,
    this.reason,
    this.personal = false,
  });

  final PaywallMode mode;
  final VoidCallback onClose;
  final String? reason;
  final bool personal;

  @override
  Widget build(BuildContext context) {
    final personalStyle = personal ? personalTheme(Theme.of(context)) : null;
    final content = PaywallContent(
      mode: mode,
      reason: reason,
      onClose: onClose,
      colors: personalStyle?.colorScheme.copyWith(
        outline: PersonalPalette.line,
        onPrimaryContainer: PersonalPalette.pine,
        surfaceContainerLow: PersonalPalette.paper,
        secondaryContainer: PersonalPalette.sage,
        onSecondaryContainer: PersonalPalette.pine,
      ),
    );
    return SafeArea(
      minimum: const EdgeInsets.all(12),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480, maxHeight: 760),
          child: personalStyle == null
              ? content
              : Theme(data: personalStyle, child: content),
        ),
      ),
    );
  }
}

class PaywallScreen extends ConsumerWidget {
  const PaywallScreen({
    super.key,
    this.mode = PaywallMode.optional,
    this.reason,
    this.returnRoute,
  });

  final PaywallMode mode;
  final String? reason;
  final String? returnRoute;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen<SubscriptionState>(subscriptionProvider, (previous, next) {
      if (mode != PaywallMode.blocking || !next.accessAllowed) {
        return;
      }
      final target =
          returnRoute == null ||
              returnRoute!.isEmpty ||
              returnRoute == '/paywall'
          ? '/home'
          : returnRoute!;
      context.go(target);
    });

    final personal = Uri.tryParse(returnRoute ?? '')?.path == '/personal';
    return Scaffold(
      backgroundColor: personal ? PersonalPalette.paper : Colors.transparent,
      body: PopScope(
        canPop: mode == PaywallMode.optional,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop && mode == PaywallMode.blocking) {
            MembershipTopNotice.show(context, message: '账号访问受限，请联系客服');
          }
        },
        child: Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _closePaywall(context, ref),
                child: personal
                    ? const SizedBox.expand()
                    : const _PaywallRouteBackdrop(),
              ),
            ),
            SafeArea(
              child: _PaywallShell(
                mode: mode,
                reason: reason,
                personal: personal,
                onClose: () => _closePaywall(context, ref),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _closePaywall(BuildContext context, WidgetRef ref) {
    if (mode == PaywallMode.blocking) {
      final subscriptionState = ref.read(subscriptionProvider);
      final target =
          returnRoute == null ||
              returnRoute!.isEmpty ||
              returnRoute == '/paywall'
          ? '/home'
          : returnRoute!;
      if (subscriptionState.accessAllowed) {
        ref.read(authProvider.notifier).setViewOnly(false);
        context.go(target);
      } else {
        ref.read(authProvider.notifier).setViewOnly(true);
        context.go('/home');
      }
      return;
    }
    if (context.canPop()) {
      context.pop();
      return;
    }
    context.go(returnRoute ?? '/start');
  }
}

class _PaywallRouteBackdrop extends StatelessWidget {
  const _PaywallRouteBackdrop();

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 7, sigmaY: 7),
        child: ColoredBox(
          color: PickStarPetDialogTheme.barrierTint,
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

class PaywallContent extends ConsumerStatefulWidget {
  const PaywallContent({
    super.key,
    required this.mode,
    required this.onClose,
    this.reason,
    this.colors,
  });

  final PaywallMode mode;
  final VoidCallback onClose;
  final String? reason;
  final ColorScheme? colors;

  @override
  ConsumerState<PaywallContent> createState() => _PaywallContentState();
}

class _PaywallContentState extends ConsumerState<PaywallContent> {
  bool submitting = false;

  Future<void> _storeAction({Package? package}) async {
    if (submitting) return;
    final store = ref.read(revenueCatProvider.notifier);
    final buyer = ref.read(authProvider).user;
    final current = ref.read(revenueCatProvider);
    if (buyer == null || !buyer.isAdmin || !current.isAvailable) return;
    if (package != null) {
      if (!current.canPurchase ||
          !ref.read(subscriptionProvider).canStartPurchase) {
        return;
      }
      // Offerings can change while the store is reconnecting. Charge only the displayed product and price.
      if (!_visiblePlans(current).contains(package)) return;
      store.selectPackage(package);
    }
    setState(() => submitting = true);
    try {
      final success = package == null
          ? await store.restorePurchases()
          : await store.purchaseSelectedPackage();
      if (!success || !mounted || ref.read(authProvider).user?.id != buyer.id) {
        return;
      }
      widget.onClose();
    } finally {
      if (mounted) setState(() => submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors =
        widget.colors ?? _familyPaywallColors(Theme.of(context).colorScheme);
    final store = ref.watch(revenueCatProvider);
    final subscription = ref.watch(subscriptionProvider);
    final buyer = ref.watch(authProvider).user;
    final status = subscription.status;
    final permanent = status?.isPermanentPremium == true;
    final active = status?.isPremiumActive == true;
    final awaitingSync =
        store.isPremiumActive &&
        status?.status != 'blocked' &&
        (!active || subscription.error != null);
    final offerPlans = !active && !awaitingSync;
    final needsRefresh =
        offerPlans &&
        status?.status != 'blocked' &&
        !subscription.canStartPurchase;
    final busy = submitting || store.isPurchasing || store.isRestoring;
    final loading = store.isInitializing || store.isLoadingOfferings;
    final plans = _visiblePlans(store);
    final selected =
        plans
            .where(
              (plan) => plan.identifier == store.selectedPackage?.identifier,
            )
            .firstOrNull ??
        plans.firstOrNull;
    final expiration = status?.subscriptionExpiresAt?.toLocal();
    final storeError = store.isAvailable
        ? store.errorMessage
        : store.errorMessage == null
        ? null
        : '当前设备暂时无法连接商店。';
    final membership = permanent
        ? '永久会员已开通'
        : active
        ? (expiration == null
              ? '主题会员已开通'
              : '会员有效期至 ${_formatChineseDate(expiration)}')
        : awaitingSync
        ? '商店已确认，会员待同步'
        : '基础陪伴免费';
    final feedback =
        store.purchaseError ??
        store.restoreError ??
        subscription.error ??
        (active ? null : storeError) ??
        switch (awaitingSync ? null : status?.status) {
          'blocked' => '账号访问受限，请联系客服',
          'subscription_grace_period' => '账单处于宽限期，请更新付款方式',
          'subscription_expired' => '会员已到期，可续订以探索新的主题',
          'offline_unverified_or_expired' => '请联网确认会员状态',
          _ =>
            needsRefresh && !subscription.isLoading
                ? '暂时无法确认会员状态，请刷新后重试。'
                : null,
        };
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(28),
        side: BorderSide(color: colors.outline, width: 1.5),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 8, 0),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      permanent ? '永久主题会员' : '拾星小宠主题会员',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        color: colors.onSurface,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '关闭',
                  onPressed: widget.onClose,
                  icon: Icon(Icons.close_rounded, color: colors.onSurface),
                ),
              ],
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 2, 20, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const _PaywallIllustration(),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.secondaryContainer,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        child: Text(
                          membership,
                          style: TextStyle(
                            color: colors.onSecondaryContainer,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '会员可以探索主题地点，用日常积攒的星星兑换主题衣物和家具。已获得的装扮可一直使用。',
                    style: TextStyle(
                      fontSize: 15,
                      color: colors.onSurface,
                      height: 1.5,
                    ),
                  ),
                  if (offerPlans) ...[
                    const SizedBox(height: 14),
                    if (loading && plans.isEmpty)
                      Text(
                        '正在读取商店套餐…',
                        style: TextStyle(color: colors.onSurface),
                      )
                    else if (plans.isEmpty)
                      Text(
                        '暂时没有可购买的套餐',
                        style: TextStyle(
                          color: colors.onSurface,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    for (final plan in plans)
                      _StorePlan(
                        package: plan,
                        colors: colors,
                        selected: plan == selected,
                        onTap: busy || loading
                            ? null
                            : () => ref
                                  .read(revenueCatProvider.notifier)
                                  .selectPackage(plan),
                      ),
                  ],
                  if (feedback != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          feedback,
                          style: TextStyle(color: colors.error),
                        ),
                      ),
                    ),
                  if (awaitingSync ||
                      needsRefresh ||
                      subscription.error != null)
                    TextButton(
                      onPressed: busy || subscription.isLoading
                          ? null
                          : () async {
                              if (awaitingSync) {
                                await ref
                                    .read(revenueCatProvider.notifier)
                                    .retryMembershipSync();
                              } else {
                                await ref
                                    .read(subscriptionProvider.notifier)
                                    .refresh();
                              }
                            },
                      child: Text(awaitingSync ? '重新同步会员' : '刷新会员状态'),
                    ),
                  if (offerPlans &&
                      !loading &&
                      (plans.isEmpty || store.errorMessage != null))
                    TextButton.icon(
                      onPressed: busy
                          ? null
                          : () => ref
                                .read(revenueCatProvider.notifier)
                                .refreshOfferings(),
                      icon: const Icon(Icons.refresh),
                      label: const Text('刷新套餐'),
                    ),
                  if (offerPlans && selected != null)
                    FilledButton(
                      key: const ValueKey('purchase-plan'),
                      style: FilledButton.styleFrom(
                        backgroundColor: colors.primary,
                        foregroundColor: colors.onPrimary,
                        minimumSize: const Size(48, 48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      onPressed:
                          !busy &&
                              !loading &&
                              subscription.canStartPurchase &&
                              store.canPurchase &&
                              buyer?.isAdmin == true
                          ? () => _storeAction(package: selected)
                          : null,
                      child: Text(
                        busy
                            ? '正在处理商店操作…'
                            : buyer?.isAdmin != true
                            ? '请由账号所有者开通'
                            : '订阅 · ${selected.storeProduct.priceString}',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  if (!permanent)
                    TextButton(
                      onPressed:
                          busy ||
                              !store.isAvailable ||
                              store.customerInfo == null ||
                              buyer?.isAdmin != true
                          ? null
                          : () => _storeAction(),
                      child: const Text('恢复购买'),
                    ),
                  Divider(color: colors.outlineVariant),
                  TextButtonTheme(
                    data: TextButtonThemeData(
                      style: TextButton.styleFrom(
                        foregroundColor: colors.onSurface,
                        minimumSize: const Size(48, 48),
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                      ),
                    ),
                    child: Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 4,
                      children: [
                        if (!permanent)
                          TextButton(
                            onPressed: () => _manage(
                              context,
                              store.customerInfo?.managementURL,
                            ),
                            child: const Text('管理订阅'),
                          ),
                        TextButton(
                          onPressed: () =>
                              SupportLinks.openSupportPage(context),
                          child: const Text('联系客服'),
                        ),
                        TextButton(
                          onPressed: () => SupportLinks.openPrivacy(context),
                          child: const Text('隐私政策'),
                        ),
                        TextButton(
                          onPressed: () => SupportLinks.openTerms(context),
                          child: const Text('用户协议'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

ColorScheme _familyPaywallColors(ColorScheme base) => base.copyWith(
  surface: const Color(0xfffff0d8),
  surfaceContainerLow: const Color(0xfffffaf1),
  onSurface: const Color(0xff513921),
  onSurfaceVariant: const Color(0xff67513c),
  outline: const Color(0xffb99764),
  outlineVariant: const Color(0xffd5bd95),
  primary: const Color(0xffffb65a),
  onPrimary: const Color(0xff513921),
  primaryContainer: const Color(0xffffe3aa),
  onPrimaryContainer: const Color(0xff87521e),
  secondaryContainer: const Color(0xffe6edcf),
  onSecondaryContainer: const Color(0xff445722),
  error: const Color(0xff783e28),
);

List<Package> _visiblePlans(RevenueCatState store) => store.purchasablePackages
    .where(
      (package) =>
          !_isLifetimePackage(package) &&
          package.storeProduct.productCategory !=
              ProductCategory.nonSubscription &&
          package.storeProduct.priceString.trim().isNotEmpty,
    )
    .toList();

Future<void> _manage(BuildContext context, String? storeUrl) async {
  final uri = Uri.tryParse(storeUrl ?? '');
  if (uri != null && uri.scheme == 'https' && uri.host.isNotEmpty) {
    await SupportLinks.open(context, uri);
    return;
  }
  final android = Theme.of(context).platform == TargetPlatform.android;
  await showDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      scrollable: true,
      title: const Text('管理订阅'),
      content: Text(
        android
            ? '打开 Google Play，进入「付款和订阅」中的「订阅」，即可查看、更改或取消。'
            : '在 iPhone 的「设置」中打开 Apple 账号，进入「订阅」，即可查看、更改或取消。',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('知道了'),
        ),
      ],
    ),
  );
}

class _StorePlan extends StatelessWidget {
  const _StorePlan({
    required this.package,
    required this.colors,
    required this.selected,
    required this.onTap,
  });
  final Package package;
  final ColorScheme colors;
  final bool selected;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final product = package.storeProduct;
    final title = _packageTitle(package);
    final period = product.subscriptionPeriod;
    final billing = period != null && period.isNotEmpty
        ? '${_readableSubscriptionPeriod(period)} · 自动续订'
        : '自动续订';
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Semantics(
        button: true,
        enabled: onTap != null,
        selected: selected,
        inMutuallyExclusiveGroup: true,
        label: '$title，${product.priceString}，$billing',
        onTap: onTap,
        child: ExcludeSemantics(
          child: Material(
            color: selected
                ? colors.primaryContainer
                : colors.surfaceContainerLow,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(
                color: selected
                    ? colors.onPrimaryContainer
                    : colors.outlineVariant,
                width: selected ? 2 : 1,
              ),
            ),
            child: InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    Icon(
                      selected
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked,
                      color: selected
                          ? colors.onPrimaryContainer
                          : colors.onSurfaceVariant,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Wrap(
                            spacing: 14,
                            runSpacing: 2,
                            alignment: WrapAlignment.spaceBetween,
                            children: [
                              Text(
                                title,
                                style: TextStyle(
                                  color: colors.onSurface,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 17,
                                ),
                              ),
                              Text(
                                product.priceString,
                                style: TextStyle(
                                  color: colors.onSurface,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 17,
                                ),
                              ),
                            ],
                          ),
                          Text(
                            billing,
                            style: TextStyle(
                              color: colors.onSurfaceVariant,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PaywallIllustration extends StatelessWidget {
  const _PaywallIllustration();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 4, bottom: 12),
    child: Semantics(
      image: true,
      label: '主题装扮预览，星芽戴着水手帽和潮汐领巾，房间里摆着贝壳台灯和海蓝盆景',
      child: const ExcludeSemantics(
        child: TickerMode(
          enabled: false,
          child: CompanionScene(
            name: '星芽',
            head: 'sea_head',
            neck: 'sea_neck',
            furniture: {
              'desk': ('sea_desk', '贝壳台灯'),
              'window': ('sea_window', '海蓝盆景'),
            },
            interactive: false,
          ),
        ),
      ),
    ),
  );
}

bool _isLifetimePackage(Package package) {
  if (package.packageType == PackageType.lifetime) {
    return true;
  }
  final signature =
      '${package.identifier} ${package.storeProduct.identifier} ${package.storeProduct.title}'
          .toLowerCase();
  return signature.contains('lifetime') ||
      signature.contains('forever') ||
      signature.contains('permanent') ||
      signature.contains('永久');
}

String _packageTitle(Package plan) {
  final name = switch (plan.packageType) {
    PackageType.annual => '年度订阅',
    PackageType.monthly => '月度订阅',
    PackageType.weekly => '周度订阅',
    PackageType.twoMonth => '双月订阅',
    PackageType.threeMonth => '季度订阅',
    PackageType.sixMonth => '半年订阅',
    _ => plan.storeProduct.title,
  };
  return name.trim().isEmpty ? '主题会员订阅' : name;
}

String _readableSubscriptionPeriod(String period) {
  return switch (period) {
    'P1W' => '每周',
    'P1M' => '每月',
    'P2M' => '每 2 个月',
    'P3M' => '每季度',
    'P6M' => '每半年',
    'P1Y' => '每年',
    _ => '订阅周期 $period',
  };
}

String _formatChineseDate(DateTime date) {
  return '${date.year}年${date.month}月${date.day}日';
}
