import 'dart:async';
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
    purchaseIdentity: 'user_$id',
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
CustomerInfo _info(String id, {bool active = false}) => CustomerInfo(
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
  '',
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
    return Offerings({}, current: Offering(bound ?? 'anonymous', '', {}, []));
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

void main() {
  test('登录只读一次会员信息，同账号并发刷新共享请求，换号后忽略旧回执', () async {
    final accounts = _Accounts();
    final receipts = _Receipts()..delayReads = true;
    final container = ProviderContainer(
      overrides: [
        authServiceProvider.overrideWithValue(accounts),
        subscriptionServiceProvider.overrideWithValue(receipts),
      ],
    );
    addTearDown(container.dispose);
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
    final container = ProviderContainer(
      overrides: [
        authServiceProvider.overrideWithValue(_Accounts()),
        revenueCatServiceProvider.overrideWithValue(store),
      ],
    );
    addTearDown(container.dispose);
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
    final container = ProviderContainer(
      overrides: [
        authServiceProvider.overrideWithValue(accounts),
        revenueCatServiceProvider.overrideWithValue(store),
        subscriptionServiceProvider.overrideWithValue(receipts),
      ],
    );
    addTearDown(container.dispose);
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
    final container = ProviderContainer(
      overrides: [
        authServiceProvider.overrideWithValue(accounts),
        revenueCatServiceProvider.overrideWithValue(store),
      ],
    );
    addTearDown(container.dispose);
    final provider = container.read(revenueCatProvider.notifier);
    await provider.initialize();
    await container.read(authProvider.notifier).login('13800000001', '123456');
    await Future<void>.delayed(Duration.zero);
    expect(store.offerOwners, ['user_1']);
    expect(container.read(revenueCatProvider).isAvailable, isTrue);
    await provider.restorePurchases();
    expect(store.restores, 1);
    store.failOffers = false;
    await provider.refreshOfferings();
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
    final container = ProviderContainer(
      overrides: [
        authServiceProvider.overrideWithValue(accounts),
        revenueCatServiceProvider.overrideWithValue(store),
      ],
    );
    addTearDown(container.dispose);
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
