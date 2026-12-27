import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/models/subscription_status.dart';
import 'package:pickstarpet/models/user.dart';
import 'package:pickstarpet/providers/auth_provider.dart';
import 'package:pickstarpet/providers/revenue_cat_provider.dart';
import 'package:pickstarpet/providers/subscription_provider.dart';
import 'package:pickstarpet/services/subscription_service.dart';
import 'package:pickstarpet/services/auth_service.dart';
import 'package:pickstarpet/services/revenue_cat_service.dart';
import 'package:purchases_flutter/purchases_flutter.dart';

class _Accounts extends Fake implements AuthService {
  int id = 1;
  String? purchaseIdentity;
  @override
  Future<String?> getSavedToken() async => null;
  @override
  Future<String> login({required String phone, required String code}) async =>
      'authenticated';
  @override
  Future<User> getMe() async => User(
    id: id,
    publicId: 'ABC234',
    nickname: '我',
    role: 'admin',
    purchaseIdentity: purchaseIdentity ?? 'user_$id',
  );
  @override
  Future<void> logout() async {}
}

const _premium = EntitlementInfo(
  'premium',
  true,
  true,
  '2026-01-01',
  '2026-01-01',
  'monthly',
  true,
);
CustomerInfo _info(String id, {bool active = false, String requested = ''}) =>
    CustomerInfo(
      active
          ? const EntitlementInfos({'premium': _premium}, {'premium': _premium})
          : const EntitlementInfos({}, {}),
      const {},
      const [],
      const [],
      const [],
      '',
      id,
      const {},
      requested,
    );

class _Store extends RevenueCatService {
  final firstLogin = Completer<LogInResult>();
  final started = Completer<void>();
  final identities = <String>[];
  CustomerInfoUpdateListener? listener;
  @override
  Future<void> initialize({
    CustomerInfoUpdateListener? onCustomerInfoUpdated,
  }) async {
    listener = onCustomerInfoUpdated;
  }

  @override
  Future<Offerings> fetchOfferings() async => const Offerings({});
  @override
  Future<LogInResult> logIn(String appUserId) async {
    identities.add(appUserId);
    if (appUserId == 'user_1') {
      started.complete();
      return firstLogin.future;
    }
    return LogInResult(created: false, customerInfo: _info(appUserId));
  }

  @override
  Future<void> logout() async {}
}

class _CatalogStore extends _Store {
  String? bound;
  final offerOwners = <String?>[];
  int restores = 0;
  int purchases = 0;
  bool failOffers = true;
  bool failSdk = false;
  bool restoreActive = false;
  @override
  Future<void> initialize({
    CustomerInfoUpdateListener? onCustomerInfoUpdated,
  }) async {
    if (failSdk) throw StateError('offline');
    await super.initialize(onCustomerInfoUpdated: onCustomerInfoUpdated);
  }

  @override
  Future<LogInResult> logIn(String appUserId) async {
    bound = appUserId;
    return LogInResult(created: false, customerInfo: _info(appUserId));
  }

  @override
  Future<Offerings> fetchOfferings() async {
    offerOwners.add(bound);
    if (failOffers) throw StateError('offline');
    const monthly = Package(
      'monthly',
      PackageType.monthly,
      StoreProduct('monthly', '', '月度', 9, '¥9', 'CNY'),
      PresentedOfferingContext('now', null, null),
    );
    return Offerings(
      {},
      current: Offering(bound ?? 'anonymous', '', {}, [monthly]),
    );
  }

  @override
  Future<CustomerInfo> purchasePackage(Package package) async {
    purchases++;
    return _info(bound!, active: true, requested: '2026-12-22T12:00:00Z');
  }

  @override
  Future<CustomerInfo> restorePurchases() async {
    restores++;
    final info = _info(bound!, active: restoreActive);
    listener?.call(info);
    return info;
  }
}

class _Receipts extends Fake implements SubscriptionService {
  final reads = <Completer<SubscriptionStatus>>[];
  bool delayReads = false;
  final verifications = <Completer<SubscriptionStatus>>[];
  @override
  Future<SubscriptionStatus> fetchStatus() async {
    if (!delayReads) {
      return SubscriptionStatus.fromJson({'status': 'trial_active'});
    }
    final next = Completer<SubscriptionStatus>();
    reads.add(next);
    return next.future;
  }

  @override
  Future<SubscriptionStatus> syncStatus({
    required int accountId,
    required String revenueCatAppUserId,
  }) {
    expect(accountId, 1);
    expect(revenueCatAppUserId, 'user_1');
    final next = Completer<SubscriptionStatus>();
    verifications.add(next);
    return next.future;
  }
}

ProviderContainer _container({
  _Accounts? accounts,
  _Store? store,
  _Receipts? receipts,
}) {
  final container = ProviderContainer(
    overrides: [
      authServiceProvider.overrideWithValue(accounts ?? _Accounts()),
      if (store != null) revenueCatServiceProvider.overrideWithValue(store),
      if (receipts != null)
        subscriptionServiceProvider.overrideWithValue(receipts),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  test('个人内测包遇到旧版购买账号时会在调用商店前停止', () {
    final store = RevenueCatService(personalTestFlight: true);
    for (final id in ['family_1', 'user_1', '']) {
      expect(
        () => store.logIn(id),
        throwsA(isA<RevenueCatConfigurationException>()),
      );
    }
  });

  test('正式包不能用内测账号进入商店', () {
    final store = RevenueCatService(personalTestFlight: false);
    expect(
      () => store.logIn('sandbox_fixture'),
      throwsA(isA<RevenueCatConfigurationException>()),
    );
  });

  for (final restore in [false, true]) {
    test('${restore ? '恢复' : '购买'}未获后端确认时不采用旧回执，重试仅核对会员', () async {
      final store = _CatalogStore()
        ..failOffers = false
        ..restoreActive = true;
      final container = _container(store: store);
      final requests = <RequestOptions>[];
      final dio = container.read(apiClientProvider).dio;
      addTearDown(dio.close);
      void respond(RequestOptions request, RequestInterceptorHandler handler) {
        void ok(Map<String, dynamic> data) => handler.resolve(
          Response(requestOptions: request, statusCode: 200, data: data),
        );
        if (request.path == '/api/subscription/status') {
          return ok({
            'status': restore ? 'subscribed_active' : 'trial_active',
            'is_premium_active': restore,
            if (restore) 'product_id': 'existing',
          });
        }
        requests.add(request);
        if (requests.length == 2) {
          return handler.reject(
            DioException(
              requestOptions: request,
              type: DioExceptionType.connectionError,
            ),
          );
        }
        ok({
          if (requests.length == 1)
            'synced': false
          else if (!restore)
            'synced': true,
          'subscription': {
            'status': 'subscribed_active',
            'is_premium_active': true,
            'product_id': 'monthly',
          },
        });
      }

      dio.interceptors
        ..clear()
        ..add(InterceptorsWrapper(onRequest: respond));
      final provider = container.read(revenueCatProvider.notifier);
      await container
          .read(authProvider.notifier)
          .login('13800000001', '123456');
      await container.read(subscriptionProvider.notifier).refresh();
      await provider.refreshOfferings();
      final result = restore
          ? await provider.restorePurchases()
          : await provider.purchaseSelectedPackage();
      expect(result, isFalse);
      final failed = container.read(subscriptionProvider);
      expect(failed.error, contains('同步会员状态失败'));
      expect(failed.status?.productId, restore ? 'existing' : isNull);
      expect(failed.canStartPurchase, isFalse);
      expect(await provider.purchaseSelectedPackage(), isFalse);
      expect(await provider.retryMembershipSync(), isFalse);
      expect(container.read(subscriptionProvider).status, same(failed.status));
      expect(await provider.purchaseSelectedPackage(), isFalse);
      expect(await provider.retryMembershipSync(), isTrue);
      expect(container.read(subscriptionProvider).status?.productId, 'monthly');
      expect(container.read(subscriptionProvider).error, isNull);
      expect(store.purchases, restore ? 0 : 1);
      expect(store.restores, restore ? 1 : 0);
      expect(requests, hasLength(3));
      for (final request in requests) {
        expect(request.path, '/api/subscription/sync');
        expect(request.method, 'POST');
        expect(request.extra['expectedUserId'], 1);
        expect(request.data, {'revenuecat_app_user_id': 'user_1'});
      }
    });
  }

  test('账号权益未确认或已生效时不扣款，确认未购买后只提交一次', () async {
    final store = _CatalogStore()..failOffers = false;
    final receipts = _Receipts()..delayReads = true;
    final container = _container(store: store, receipts: receipts);
    final provider = container.read(revenueCatProvider.notifier);
    final subscription = container.read(subscriptionProvider.notifier);
    await container.read(authProvider.notifier).login('13800000001', '123456');
    await Future<void>.delayed(Duration.zero);
    expect(container.read(revenueCatProvider).canPurchase, isTrue);
    final unknown = provider.purchaseSelectedPackage();
    await Future<void>.delayed(Duration.zero);
    expect(store.purchases, 0);
    expect(await unknown, isFalse);
    final premium = SubscriptionStatus.fromJson({'is_premium_active': true});
    receipts.reads.single.complete(premium);
    await Future<void>.delayed(Duration.zero);
    expect(await provider.purchaseSelectedPackage(), isFalse);
    expect(store.purchases, 0);
    for (final status in [
      null,
      'future_status',
      'blocked',
      'subscribed_active',
      'subscription_grace_period',
      'offline_unverified_or_expired',
    ]) {
      final checking = subscription.refresh();
      receipts.reads.last.complete(
        SubscriptionStatus.fromJson({'status': ?status}),
      );
      await checking;
      final attempt = provider.purchaseSelectedPackage();
      await Future<void>.delayed(Duration.zero);
      expect(store.purchases, 0, reason: 'status=$status');
      expect(await attempt, isFalse);
    }
    final trial = SubscriptionStatus.fromJson({
      'status': 'trial_active',
      'is_premium_active': false,
    });
    final renewed = subscription.refresh();
    receipts.reads.last.complete(trial);
    await renewed;
    final failed = subscription.refresh();
    receipts.reads.last.completeError(StateError('offline'));
    await failed;
    expect(container.read(subscriptionProvider).status, isNull);
    expect(await provider.purchaseSelectedPackage(), isFalse);
    expect(store.purchases, 0);
    final recovered = subscription.refresh();
    receipts.reads.last.complete(trial);
    await recovered;
    final buying = provider.purchaseSelectedPackage();
    expect(await provider.purchaseSelectedPackage(), isFalse);
    await Future<void>.delayed(Duration.zero);
    expect(store.purchases, 1);
    receipts.verifications.single.complete(premium);
    expect(await buying, isTrue);
    expect(container.read(revenueCatProvider).isPurchasing, isFalse);
    store.listener!(_info('user_1', requested: '2026-12-22T11:59:59Z'));
    expect(container.read(revenueCatProvider).isPremiumActive, isTrue);
    expect(receipts.verifications, hasLength(1));
  });

  test('切换登录用户时即使家庭购买编号相同也重新确认商店身份', () async {
    final store = _Store();
    final accounts = _Accounts()..purchaseIdentity = 'family_9';
    final container = _container(accounts: accounts, store: store);
    container.read(revenueCatProvider);
    final auth = container.read(authProvider.notifier);
    await auth.login('13800000001', '123456');
    await Future<void>.delayed(Duration.zero);
    accounts.id = 2;
    await auth.refreshUser();
    await Future<void>.delayed(Duration.zero);
    expect(store.identities, ['family_9', 'family_9']);
  });

  test('同一账号更换购买身份后忽略原身份的状态和核单', () async {
    final accounts = _Accounts();
    final receipts = _Receipts()..delayReads = true;
    final container = _container(accounts: accounts, receipts: receipts);
    final subscription = container.read(subscriptionProvider.notifier);
    final auth = container.read(authProvider.notifier);
    await auth.login('13800000001', '123456');
    final first = subscription.refresh();
    accounts.purchaseIdentity = 'family_9';
    await auth.refreshUser();
    final second = subscription.refresh();
    expect(receipts.reads, hasLength(2));
    final stale = subscription.syncAfterStorePurchase(
      accountId: 1,
      revenueCatAppUserId: 'user_1',
    );
    expect(receipts.verifications, isEmpty);
    expect(await stale, isFalse);
    receipts.reads.last.complete(
      SubscriptionStatus.fromJson({'status': 'trial_active'}),
    );
    receipts.reads.first.complete(
      SubscriptionStatus.fromJson({'status': 'trial_expired'}),
    );
    await Future.wait([first, second]);
    expect(container.read(subscriptionProvider).status?.status, 'trial_active');
  });

  test('同时收到多次会员限制时，只启动一次新的状态检查', () async {
    final receipts = _Receipts()..delayReads = true;
    final container = _container(receipts: receipts);
    final subscription = container.read(subscriptionProvider.notifier);
    await container.read(authProvider.notifier).login('13800000001', '123456');
    final first = subscription.refresh();
    final bus = container.read(subscriptionAccessBusProvider);
    for (var i = 0; i < 100; i++) {
      bus.notifyEntitlementRequired(reason: 'trial_expired');
    }
    await Future<void>.delayed(Duration.zero);
    final second = subscription.refresh();
    expect(receipts.reads.length, 2);
    receipts.reads.last.complete(
      SubscriptionStatus.fromJson({'status': 'trial_expired'}),
    );
    receipts.reads.first.complete(
      SubscriptionStatus.fromJson({'status': 'trial_active'}),
    );
    await Future.wait([first, second]);
    expect(
      container.read(subscriptionProvider).status?.status,
      'trial_expired',
    );
  });

  test('商店正在绑定账号时，刷新不会再次触发登录', () async {
    final store = _Store();
    final container = _container(store: store);
    final provider = container.read(revenueCatProvider.notifier);
    await container.read(authProvider.notifier).login('13800000001', '123456');
    await store.started.future;
    final refresh = provider.refreshOfferings();
    store.firstLogin.complete(
      LogInResult(created: false, customerInfo: _info('user_1')),
    );
    await refresh;
    expect(store.identities, ['user_1']);
    expect(
      container.read(revenueCatProvider).customerInfo?.originalAppUserId,
      'user_1',
    );
  });

  test('登录只读一次会员信息，同账号并发刷新共享请求，换号后忽略旧回执', () async {
    final accounts = _Accounts();
    final receipts = _Receipts()..delayReads = true;
    final container = _container(accounts: accounts, receipts: receipts);
    final subscription = container.read(subscriptionProvider.notifier);
    final auth = container.read(authProvider.notifier);
    await auth.login('13800000001', '123456');
    expect(receipts.reads, hasLength(1));
    final oldRead = subscription.refresh();
    expect(receipts.reads, hasLength(1));
    await auth.logout();
    accounts.id = 2;
    await auth.login('13800000002', '123456');
    final newRead = subscription.refresh();
    expect(receipts.reads, hasLength(2));
    receipts.reads.last.complete(
      SubscriptionStatus.fromJson({'status': 'trial_active'}),
    );
    await newRead;
    receipts.reads.first.complete(
      SubscriptionStatus.fromJson({'status': 'trial_expired'}),
    );
    await oldRead;
    expect(container.read(subscriptionProvider).status?.status, 'trial_active');
    final retry = subscription.refresh();
    expect(receipts.reads, hasLength(3));
    receipts.reads.last.completeError(StateError('offline'));
    await retry;
    expect(container.read(subscriptionProvider).error, isNotNull);
    final recovered = subscription.refresh();
    receipts.reads.last.complete(
      SubscriptionStatus.fromJson({'status': 'trial_active'}),
    );
    await recovered;
    expect(container.read(subscriptionProvider).error, isNull);
  });

  test('开启 App 时商店连不上，登录后能在同一页面重试', () async {
    final store = _CatalogStore()..failSdk = true;
    final container = _container(store: store);
    final provider = container.read(revenueCatProvider.notifier);
    await provider.initialize();
    await container.read(authProvider.notifier).login('13800000001', '123456');
    await Future<void>.delayed(Duration.zero);
    expect(container.read(revenueCatProvider).isLoadingOfferings, isFalse);
    store.failSdk = false;
    store.failOffers = false;
    await provider.refreshOfferings();
    await Future<void>.delayed(Duration.zero);
    expect(
      container.read(revenueCatProvider).currentOffering?.identifier,
      'user_1',
    );
  });

  test('连续恢复只向商店申请一次，服务端未确认时能独立重试核单', () async {
    final accounts = _Accounts();
    final store = _CatalogStore()..restoreActive = true;
    final receipts = _Receipts();
    final container = _container(
      accounts: accounts,
      store: store,
      receipts: receipts,
    );
    final provider = container.read(revenueCatProvider.notifier);
    await provider.initialize();
    await container.read(authProvider.notifier).login('13800000001', '123456');
    await Future<void>.delayed(Duration.zero);
    final first = provider.restorePurchases();
    expect(await provider.restorePurchases(), isFalse);
    await Future<void>.delayed(Duration.zero);
    expect(store.restores, 1);
    expect(receipts.verifications, hasLength(1));
    final coalesced = provider.retryMembershipSync();
    final refresh = container.read(subscriptionProvider.notifier).refresh();
    receipts.verifications.single.complete(
      SubscriptionStatus.fromJson({'status': 'trial_active'}),
    );
    expect(await first, isFalse);
    expect(await coalesced, isFalse);
    await refresh;
    final retry = provider.retryMembershipSync();
    expect(receipts.verifications, hasLength(2));
    receipts.verifications.last.complete(
      SubscriptionStatus.fromJson({
        'status': 'subscribed_active',
        'is_premium_active': true,
      }),
    );
    expect(await retry, isTrue);
    expect(store.restores, 1);
    expect(
      container.read(subscriptionProvider).status?.isPremiumActive,
      isTrue,
    );
  });

  test('套餐查询失败不影响恢复购买，重试使用已登录的商店账号', () async {
    final accounts = _Accounts();
    final store = _CatalogStore();
    final container = _container(accounts: accounts, store: store);
    final provider = container.read(revenueCatProvider.notifier);
    await provider.initialize();
    await container.read(authProvider.notifier).login('13800000001', '123456');
    await Future<void>.delayed(Duration.zero);
    expect(store.offerOwners, ['user_1']);
    expect(container.read(revenueCatProvider).isAvailable, isTrue);
    await provider.restorePurchases();
    expect(store.restores, 1);
    store.failOffers = false;
    await Future.wait(List.generate(100, (_) => provider.refreshOfferings()));
    expect(store.offerOwners.length, 2);
    expect(
      container.read(revenueCatProvider).currentOffering?.identifier,
      'user_1',
    );
    await container.read(authProvider.notifier).logout();
    expect(container.read(revenueCatProvider).offerings, isNull);
    accounts.id = 2;
    await container.read(authProvider.notifier).login('13800000002', '123456');
    await Future<void>.delayed(Duration.zero);
    expect(
      container.read(revenueCatProvider).currentOffering?.identifier,
      'user_2',
    );
  });

  test('切换账号后，迟到的商店登录与旧账号通知不会覆盖当前购买身份', () async {
    final accounts = _Accounts();
    final store = _Store();
    final container = _container(accounts: accounts, store: store);
    final provider = container.read(revenueCatProvider.notifier);
    await provider.initialize();
    final auth = container.read(authProvider.notifier);
    await auth.login('13800000001', '123456');
    await store.started.future;
    await auth.logout();
    accounts.id = 2;
    await auth.login('13800000002', '123456');
    expect(container.read(revenueCatProvider).customerInfo, isNull);
    store.firstLogin.complete(
      LogInResult(created: false, customerInfo: _info('user_1')),
    );
    await Future<void>.delayed(Duration.zero);
    expect(store.identities, ['user_1', 'user_2']);
    expect(
      container.read(revenueCatProvider).customerInfo?.originalAppUserId,
      'user_2',
    );
    store.listener!(_info('user_1'));
    expect(
      container.read(revenueCatProvider).customerInfo?.originalAppUserId,
      'user_2',
    );
    await auth.logout();
    expect(container.read(revenueCatProvider).customerInfo, isNull);
    expect(await provider.restorePurchases(), isFalse);
  });
}
