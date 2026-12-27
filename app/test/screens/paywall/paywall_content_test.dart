import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/models/subscription_status.dart';
import 'package:pickstarpet/models/user.dart';
import 'package:pickstarpet/providers/auth_provider.dart';
import 'package:pickstarpet/providers/revenue_cat_provider.dart';
import 'package:pickstarpet/providers/subscription_provider.dart';
import 'package:pickstarpet/screens/paywall/paywall_screen.dart';
import 'package:pickstarpet/screens/personal/companion_scene.dart';
import 'package:pickstarpet/screens/personal/personal_theme.dart';
import 'package:purchases_flutter/purchases_flutter.dart';

class _Account extends StateNotifier<AuthState> implements AuthNotifier {
  _Account()
    : super(
        AuthState(
          isAuthenticated: true,
          user: User(id: 1, publicId: 'A', nickname: '我', role: 'admin'),
        ),
      );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Membership extends StateNotifier<SubscriptionState>
    implements SubscriptionNotifier {
  _Membership(SubscriptionStatus? status)
    : super(SubscriptionState(isInitialized: true, status: status));

  @override
  Future<void> refresh({bool forceBlockingFallback = false}) async {
    state = state.copyWith(isLoading: true, error: null);
  }

  void finish(String status, {String? error, bool premium = false}) =>
      state = state.copyWith(
        isLoading: false,
        status: SubscriptionStatus.fromJson({
          'status': status,
          'is_premium_active': premium,
          if (premium) 'subscription_expires_at': '2027-01-02T12:00:00Z',
        }),
        error: error,
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Store extends StateNotifier<RevenueCatState>
    implements RevenueCatNotifier {
  _Store(List<Package> packages)
    : super(
        RevenueCatState(
          isAvailable: true,
          isInitialized: true,
          customerInfo: const CustomerInfo(
            EntitlementInfos({}, {}),
            {},
            [],
            [],
            [],
            '',
            '1',
            {},
            '',
          ),
          offerings: _offers(packages),
        ),
      );
  Package? purchased;
  int restores = 0;
  int syncs = 0;
  void storeConfirmed() => state = state.copyWith(isPremiumActive: true);
  @override
  Future<bool> retryMembershipSync() async {
    syncs++;
    return false;
  }

  @override
  Future<bool> restorePurchases() async {
    restores++;
    return false;
  }

  void change(List<Package> packages) =>
      state = state.copyWith(offerings: _offers(packages));
  @override
  void selectPackage(Package package) =>
      state = state.copyWith(selectedPackageIdentifier: package.identifier);
  @override
  Future<bool> purchaseSelectedPackage() async {
    purchased = state.selectedPackage;
    return false;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Offerings _offers(List<Package> plans) =>
    Offerings({}, current: Offering('now', '当前', {}, plans));
Package _plan(PackageType type, String price, String period) => Package(
  type.name,
  type,
  StoreProduct(
    type.name,
    '',
    type.name,
    42,
    price,
    'USD',
    subscriptionPeriod: period,
  ),
  const PresentedOfferingContext('now', null, null),
);

Future<void> _open(
  WidgetTester tester,
  _Store store, {
  SubscriptionStatus? status,
  double scale = 1,
  _Membership? membership,
  String? returnRoute,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        revenueCatProvider.overrideWith((_) => store),
        subscriptionProvider.overrideWith(
          (_) =>
              membership ??
              _Membership(
                status ??
                    SubscriptionStatus.fromJson({'status': 'trial_active'}),
              ),
        ),
        authProvider.overrideWith((_) => _Account()),
      ],
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: returnRoute == null
            ? Scaffold(
                body: PaywallContent(
                  mode: PaywallMode.optional,
                  onClose: () {},
                ),
              )
            : PaywallScreen(returnRoute: returnRoute),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('旧后端返回的会员到期时间沿用 UTC', () {
    final legacy = SubscriptionStatus.fromJson({
      'subscription_expires_at': '2026-10-01T22:00:00',
    });
    final offset = SubscriptionStatus.fromJson({
      'subscription_expires_at': '2026-10-02T06:00:00+08:00',
    });
    expect(legacy.subscriptionExpiresAt, DateTime.utc(2026, 10, 1, 22));
    expect(legacy.subscriptionExpiresAt, offset.subscriptionExpiresAt);
  });
  testWidgets('商店已确认但账号权益未到账时可单独重试同步', (tester) async {
    final store = _Store([])..storeConfirmed();
    await _open(
      tester,
      store,
      status: SubscriptionStatus.fromJson({'status': 'trial_active'}),
    );
    expect(find.text('主题会员已开通'), findsNothing);
    expect(find.text('商店已确认，会员待同步'), findsOneWidget);
    expect(find.byKey(const ValueKey('purchase-plan')), findsNothing);
    await tester.ensureVisible(find.text('重新同步会员'));
    await tester.tap(find.text('重新同步会员'));
    await tester.pumpAndSettle();
    expect(store.syncs, 1);
    expect(store.restores, 0);
  });
  testWidgets('恢复失败保留已有会员时仍可重试同步，不再次调用商店', (tester) async {
    final store = _Store([])..storeConfirmed();
    final membership = _Membership(null)
      ..finish('subscribed_active', premium: true, error: '同步会员状态失败');
    await _open(tester, store, membership: membership);
    expect(find.textContaining('会员有效期至'), findsOneWidget);
    expect(find.text('同步会员状态失败'), findsOneWidget);
    expect(find.byKey(const ValueKey('purchase-plan')), findsNothing);
    final retry = find.text('重新同步会员');
    await tester.ensureVisible(retry);
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(store.syncs, 1);
    expect(store.restores, 0);
  });
  testWidgets('会员状态缺失、未确认或刷新失败时只能刷新，恢复后才允许订阅', (tester) async {
    final plan = _plan(PackageType.monthly, '¥12.00', 'P1M');
    final store = _Store([plan]);
    final membership = _Membership(null);
    await _open(tester, store, membership: membership);
    final buy = find.byKey(const ValueKey('purchase-plan'));
    final refresh = find.widgetWithText(TextButton, '刷新会员状态');
    Future<void> retry() async {
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(buy).onPressed, isNull);
      expect(tester.widget<TextButton>(refresh).onPressed, isNotNull);
      await tester.ensureVisible(refresh);
      await tester.tap(refresh);
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(buy).onPressed, isNull);
      expect(tester.widget<TextButton>(refresh).onPressed, isNull);
    }

    await retry();
    membership.finish('offline_unverified_or_expired');
    await retry();
    membership.finish('future_status');
    await retry();
    membership.finish('trial_active', error: '网络异常');
    await retry();
    expect(store.purchased, isNull);
    membership.finish('subscription_expired');
    await tester.pumpAndSettle();
    expect(refresh, findsNothing);
    await tester.ensureVisible(buy);
    final staleClick = tester.widget<FilledButton>(buy).onPressed!;
    membership.finish('future_status');
    staleClick();
    await tester.pumpAndSettle();
    expect(store.purchased, isNull);
    membership.finish('trial_expiring');
    await tester.pumpAndSettle();
    await tester.ensureVisible(buy);
    await tester.tap(buy);
    await tester.pumpAndSettle();
    expect(store.purchased, plan);
  });

  testWidgets('受限账号和账单宽限期不会被当作待刷新或可再购', (tester) async {
    final store = _Store([_plan(PackageType.monthly, '¥12.00', 'P1M')]);
    final membership = _Membership(
      SubscriptionStatus.fromJson({'status': 'blocked'}),
    );
    await _open(tester, store, membership: membership);
    final buy = find.byKey(const ValueKey('purchase-plan'));
    expect(tester.widget<FilledButton>(buy).onPressed, isNull);
    expect(find.text('账号访问受限，请联系客服'), findsOneWidget);
    expect(find.text('刷新会员状态'), findsNothing);
    membership.finish('subscription_grace_period', premium: true);
    await tester.pumpAndSettle();
    expect(buy, findsNothing);
    expect(find.text('账单处于宽限期，请更新付款方式'), findsOneWidget);
    expect(find.text('刷新会员状态'), findsNothing);
  });

  testWidgets('会员头图展示可兑换的实际穿搭和房间物品', (tester) async {
    await _open(tester, _Store([]));
    final scene = tester.widget<CompanionScene>(find.byType(CompanionScene));
    expect(scene.name, '星芽');
    expect(scene.head, 'sea_head');
    expect(scene.neck, 'sea_neck');
    expect(scene.furniture['desk'], ('sea_desk', '贝壳台灯'));
    expect(scene.furniture['window'], ('sea_window', '海蓝盆景'));
    expect(scene.interactive, isFalse);
  });

  testWidgets('仅年度商品时不呈现月度占位价，购买使用商店货币及该商品', (tester) async {
    final annual = _plan(PackageType.annual, 'US\$39.95', 'P1Y');
    final store = _Store([annual]);
    await _open(tester, store);
    expect(find.text('¥9.99'), findsNothing);
    expect(find.text('US\$39.95'), findsOneWidget);
    final buy = find.byKey(const ValueKey('purchase-plan'));
    expect(
      tester.widget<FilledButton>(buy).style!.backgroundColor!.resolve({}),
      const Color(0xffffb65a),
    );
    await tester.ensureVisible(buy);
    await tester.tap(buy);
    await tester.pumpAndSettle();
    expect(store.purchased, annual);
  });
  testWidgets('套餐更新后选中项和购买对象一起更新，小屏大字可以操作和阅读法律链接', (tester) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final month = _plan(PackageType.monthly, '¥12.00', 'P1M');
    final annual = _plan(PackageType.annual, '€41,99', 'P1Y');
    final store = _Store([month, annual]);
    await _open(tester, store, scale: 2, returnRoute: '/personal');
    final option = find.text('€41,99');
    await tester.ensureVisible(option);
    await tester.tap(option);
    await tester.pumpAndSettle();
    final buy = find.byKey(const ValueKey('purchase-plan'));
    expect(
      tester.widget<FilledButton>(buy).style!.backgroundColor!.resolve({}),
      PersonalPalette.pine,
    );
    await tester.ensureVisible(buy);
    await tester.tap(buy);
    await tester.pumpAndSettle();
    expect(store.purchased, annual);
    store.change([month]);
    await tester.pumpAndSettle();
    expect(option, findsNothing);
    await tester.ensureVisible(buy);
    await tester.tap(buy);
    await tester.pumpAndSettle();
    expect(store.purchased, month);
    await tester.ensureVisible(find.text('用户协议'));
    expect(tester.takeException(), isNull);
  });
  testWidgets('没有商店套餐时仍能恢复购买并查看帮助', (tester) async {
    final store = _Store([]);
    await _open(tester, store);
    expect(find.text('暂时没有可购买的套餐'), findsOneWidget);
    expect(find.byKey(const ValueKey('purchase-plan')), findsNothing);
    expect(find.text('恢复购买'), findsOneWidget);
    expect(find.text('联系客服'), findsOneWidget);
    await tester.ensureVisible(find.text('恢复购买'));
    await tester.tap(find.text('恢复购买'));
    await tester.pumpAndSettle();
    expect(store.restores, 1);
  });
  testWidgets('已开通定期会员可管理订阅，商店还未回传权益时也不会重复购买', (tester) async {
    final status = SubscriptionStatus.fromJson({
      'is_premium_active': true,
      'status': 'subscribed_active',
      'subscription_expires_at': '2027-01-02T12:00:00Z',
    });
    await _open(
      tester,
      _Store([_plan(PackageType.monthly, '¥12.00', 'P1M')]),
      status: status,
    );
    expect(find.textContaining('会员有效期至'), findsOneWidget);
    expect(find.byKey(const ValueKey('purchase-plan')), findsNothing);
    await tester.ensureVisible(find.text('管理订阅'));
    await tester.tap(find.text('管理订阅'));
    await tester.pumpAndSettle();
    expect(find.text('知道了'), findsOneWidget);
  });
  testWidgets('后端永久会员不会看到再次购买或恢复入口', (tester) async {
    final status = SubscriptionStatus.fromJson({
      'is_premium_active': true,
      'status': 'subscribed_active',
    });
    await _open(
      tester,
      _Store([_plan(PackageType.monthly, '¥12.00', 'P1M')]),
      status: status,
    );
    expect(find.text('永久会员已开通'), findsOneWidget);
    expect(find.text('¥12.00'), findsNothing);
    expect(find.text('恢复购买'), findsNothing);
  });
}
