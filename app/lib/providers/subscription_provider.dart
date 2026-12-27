import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/subscription_access_bus.dart';
import '../models/subscription_status.dart';
import '../models/user.dart';
import '../services/subscription_service.dart';
import 'auth_provider.dart';

final subscriptionServiceProvider = Provider<SubscriptionService>((ref) {
  return SubscriptionService(ref.read(apiClientProvider));
});

final subscriptionProvider =
    StateNotifierProvider<SubscriptionNotifier, SubscriptionState>((ref) {
      return SubscriptionNotifier(ref.read(subscriptionServiceProvider), ref);
    });

final coreMutationBlockedProvider = Provider<bool>((ref) {
  return ref.watch(authProvider.select((auth) => auth.viewOnly));
});

String revenueCatAppUserIdFor(User user) =>
    user.purchaseIdentity ??
    (user.familyId == null ? 'user_${user.id}' : 'family_${user.familyId}');

bool homeGuideBlockedByEntitlement(AuthState authState) {
  return authState.viewOnly;
}

class SubscriptionState {
  static const _unset = Object();
  static const _purchasableStatuses = {
    'trial_active',
    'trial_expiring',
    'trial_expired_unsubscribed',
    'subscription_expired',
  };

  const SubscriptionState({
    this.isLoading = false,
    this.isInitialized = false,
    this.status,
    this.error,
    this.lastEntitlementReason,
  });

  final bool isLoading;
  final bool isInitialized;
  final SubscriptionStatus? status;
  final String? error;
  final String? lastEntitlementReason;

  bool get accessAllowed => status?.accessAllowed == true;
  bool get paywallRequired => status?.paywallRequired == true;
  bool get shouldBlockCoreAccess => isInitialized && paywallRequired;
  bool get isTrialActive => status?.isTrialActive == true;
  int get trialDaysRemaining => status?.trialDaysRemaining ?? 0;

  // The paywall, tap handler and queued store call must agree on eligibility.
  bool get canStartPurchase =>
      isInitialized &&
      !isLoading &&
      error == null &&
      status?.isPremiumActive == false &&
      _purchasableStatuses.contains(status?.status);

  SubscriptionState copyWith({
    bool? isLoading,
    bool? isInitialized,
    Object? status = _unset,
    Object? error = _unset,
    Object? lastEntitlementReason = _unset,
  }) {
    return SubscriptionState(
      isLoading: isLoading ?? this.isLoading,
      isInitialized: isInitialized ?? this.isInitialized,
      status: identical(status, _unset)
          ? this.status
          : status as SubscriptionStatus?,
      error: identical(error, _unset) ? this.error : error as String?,
      lastEntitlementReason: identical(lastEntitlementReason, _unset)
          ? this.lastEntitlementReason
          : lastEntitlementReason as String?,
    );
  }
}

// A denial supersedes a read started before it. Store verification takes
// precedence over both and returns the authoritative membership status.
enum _StatusCheck { refresh, afterDenial, verifyPurchase }

class SubscriptionNotifier extends StateNotifier<SubscriptionState> {
  SubscriptionNotifier(this._service, this._ref)
    : super(const SubscriptionState()) {
    _authSubscription = _ref.listen<AuthState>(authProvider, (previous, next) {
      if (!next.isInitialized) return;
      if (previous?.isInitialized == true &&
          previous?.user?.id == next.user?.id &&
          previous?.user?.familyId == next.user?.familyId &&
          previous?.user?.purchaseIdentity == next.user?.purchaseIdentity &&
          previous?.isAuthenticated == next.isAuthenticated) {
        return;
      }
      _pending = null;
      state = SubscriptionState(isInitialized: !next.isAuthenticated);
      // A restored token may still need renewal before the profile arrives.
      if (next.isAuthenticated && next.user != null) unawaited(refresh());
    }, fireImmediately: true);
    _accessSubscription = _ref
        .read(subscriptionAccessBusProvider)
        .stream
        .listen((event) {
          if (_ref.read(authProvider).user == null) return;
          if (event.reason != state.lastEntitlementReason) {
            state = state.copyWith(lastEntitlementReason: event.reason);
          }
          unawaited(refresh(forceBlockingFallback: true));
        });
  }

  final SubscriptionService _service;
  final Ref _ref;
  late final ProviderSubscription<AuthState> _authSubscription;
  late final StreamSubscription<SubscriptionAccessEvent> _accessSubscription;
  ({_StatusCheck type, Future<bool> result})? _pending;

  Future<void> refresh({bool forceBlockingFallback = false}) {
    final auth = _ref.read(authProvider);
    if (!auth.isAuthenticated || auth.user == null) return Future.value();
    return _request(
      forceBlockingFallback ? _StatusCheck.afterDenial : _StatusCheck.refresh,
      _service.fetchStatus,
    );
  }

  Future<bool> syncAfterStorePurchase({
    required int accountId,
    required String revenueCatAppUserId,
  }) {
    final user = _ref.read(authProvider).user;
    if (user == null ||
        user.id != accountId ||
        revenueCatAppUserIdFor(user) != revenueCatAppUserId) {
      return Future.value(false);
    }
    return _request(
      _StatusCheck.verifyPurchase,
      () => _service.syncStatus(
        accountId: accountId,
        revenueCatAppUserId: revenueCatAppUserId,
      ),
    );
  }

  Future<bool> _request(
    _StatusCheck type,
    Future<SubscriptionStatus> Function() load,
  ) {
    final active = _pending;
    if (active != null && active.type.index >= type.index) return active.result;
    // Register before notifying listeners, which may request another refresh.
    final result = Completer<bool>();
    _pending = (type: type, result: result.future);
    result.complete(_load(type, result.future, load));
    return result.future;
  }

  Future<bool> _load(
    _StatusCheck type,
    Future<bool> result,
    Future<SubscriptionStatus> Function() load,
  ) async {
    bool current() => mounted && identical(_pending?.result, result);
    state = state.copyWith(isLoading: true, error: null);
    try {
      final status = await load();
      if (!current()) return false;
      state = state.copyWith(
        isLoading: false,
        isInitialized: true,
        status: status,
        error: null,
      );
      if (current() && status.accessAllowed) {
        _ref.read(authProvider.notifier).setViewOnly(false);
      }
      return current() && status.isPremiumActive;
    } catch (_) {
      if (!current()) return false;
      // An old "not subscribed" response cannot authorize a new charge.
      final previous = state.status;
      state = state.copyWith(
        isLoading: false,
        isInitialized: true,
        status:
            previous?.isPremiumActive == true || previous?.status == 'blocked'
            ? previous
            : null,
        error: type == _StatusCheck.verifyPurchase
            ? '已完成商店操作，但同步会员状态失败，请稍后重试。'
            : '订阅状态刷新失败，请检查网络后重试。',
      );
      return false;
    } finally {
      if (current()) _pending = null;
    }
  }

  @override
  void dispose() {
    _authSubscription.close();
    _accessSubscription.cancel();
    super.dispose();
  }
}
