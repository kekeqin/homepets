import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/subscription_access_bus.dart';
import '../models/subscription_status.dart';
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
  return ref.watch(authProvider).viewOnly;
});

bool homeGuideBlockedByEntitlement(AuthState authState) {
  return authState.viewOnly;
}

class SubscriptionState {
  static const _unset = Object();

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

class SubscriptionNotifier extends StateNotifier<SubscriptionState> {
  SubscriptionNotifier(this._service, this._ref)
    : super(const SubscriptionState()) {
    _authSubscription = _ref.listen<AuthState>(authProvider, (previous, next) {
      if (!next.isInitialized) return;
      if (previous?.isInitialized == true &&
          previous?.user?.id == next.user?.id &&
          previous?.isAuthenticated == next.isAuthenticated) {
        return;
      }
      _requestVersion++;
      _refreshing = null;
      _syncing = null;
      state = SubscriptionState(isInitialized: !next.isAuthenticated);
      // A restored token may still need renewal before the profile arrives.
      if (next.isAuthenticated && next.user != null) unawaited(refresh());
    }, fireImmediately: true);
    _accessSubscription = _ref
        .read(subscriptionAccessBusProvider)
        .stream
        .listen((event) {
          state = state.copyWith(lastEntitlementReason: event.reason);
          refresh(forceBlockingFallback: true);
        });
  }

  final SubscriptionService _service;
  final Ref _ref;
  late final ProviderSubscription<AuthState> _authSubscription;
  late final StreamSubscription<SubscriptionAccessEvent> _accessSubscription;
  int _requestVersion = 0;
  Future<bool>? _syncing;
  Future<void>? _refreshing;

  Future<void> refresh({bool forceBlockingFallback = false}) {
    final auth = _ref.read(authProvider);
    if (!auth.isAuthenticated || auth.user == null) return Future.value();
    final syncing = _syncing;
    if (syncing != null) return syncing.then<void>((_) {});
    final pending = _refreshing;
    if (pending != null && !forceBlockingFallback) return pending;
    final next = _fetchStatus();
    _refreshing = next;
    return next.whenComplete(() {
      if (identical(_refreshing, next)) _refreshing = null;
    });
  }

  Future<void> _fetchStatus() async {
    final requestVersion = ++_requestVersion;
    state = state.copyWith(isLoading: true, error: null);

    try {
      final status = await _service.fetchStatus();
      if (!mounted || requestVersion != _requestVersion) {
        return;
      }
      state = state.copyWith(
        isLoading: false,
        isInitialized: true,
        status: status,
        error: null,
      );
      if (status.accessAllowed) {
        _ref.read(authProvider.notifier).setViewOnly(false);
      }
    } catch (_) {
      if (!mounted || requestVersion != _requestVersion) {
        return;
      }
      state = state.copyWith(
        isLoading: false,
        isInitialized: true,
        error: '订阅状态刷新失败，请检查网络后重试。',
      );
    }
  }

  Future<bool> syncAfterStorePurchase({
    required int accountId,
    required String revenueCatAppUserId,
  }) {
    if (_ref.read(authProvider).user?.id != accountId) {
      return Future.value(false);
    }
    final pending = _syncing;
    if (pending != null) return pending;
    _refreshing = null;
    final next = _verifyPurchase(accountId, revenueCatAppUserId);
    _syncing = next;
    return next.whenComplete(() {
      if (identical(_syncing, next)) _syncing = null;
    });
  }

  Future<bool> _verifyPurchase(
    int accountId,
    String revenueCatAppUserId,
  ) async {
    final requestVersion = ++_requestVersion;
    state = state.copyWith(isLoading: true, error: null);

    try {
      final status = await _service.syncStatus(
        revenueCatAppUserId: revenueCatAppUserId,
        accountId: accountId,
      );
      if (!mounted || requestVersion != _requestVersion) {
        return false;
      }
      state = state.copyWith(
        isLoading: false,
        isInitialized: true,
        status: status,
        error: null,
      );
      if (status.accessAllowed) {
        _ref.read(authProvider.notifier).setViewOnly(false);
      }
      return status.isPremiumActive;
    } catch (_) {
      if (!mounted || requestVersion != _requestVersion) {
        return false;
      }
      state = state.copyWith(
        isLoading: false,
        isInitialized: true,
        error: '已完成商店操作，但同步会员状态失败，请稍后重试。',
      );
      return false;
    }
  }

  @override
  void dispose() {
    _authSubscription.close();
    _accessSubscription.cancel();
    super.dispose();
  }
}
