import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:purchases_flutter/purchases_flutter.dart';

import '../models/user.dart';
import '../services/revenue_cat_service.dart';
import 'auth_provider.dart';
import 'subscription_provider.dart';

export 'subscription_provider.dart' show revenueCatAppUserIdFor;

final revenueCatServiceProvider = Provider<RevenueCatService>((ref) {
  final service = RevenueCatService();
  ref.onDispose(service.dispose);
  return service;
});

final revenueCatProvider =
    StateNotifierProvider<RevenueCatNotifier, RevenueCatState>((ref) {
      return RevenueCatNotifier(ref.read(revenueCatServiceProvider), ref);
    });

Package? _selectPackage(Offering? offering, String? identifier) {
  Package? first;
  for (final package in offering?.availablePackages ?? const <Package>[]) {
    if (package.packageType == PackageType.lifetime) continue;
    if (package.identifier == identifier) return package;
    first ??= package;
  }
  return first;
}

class RevenueCatState {
  static const _unset = Object();

  const RevenueCatState({
    this.isInitializing = false,
    this.isInitialized = false,
    this.isAvailable = false,
    this.isLoadingOfferings = false,
    this.isPurchasing = false,
    this.isRestoring = false,
    this.isPremiumActive = false,
    this.customerInfo,
    this.offerings,
    this.selectedPackageIdentifier,
    this.errorMessage,
    this.purchaseError,
    this.restoreError,
  });

  final bool isInitializing;
  final bool isInitialized;
  final bool isAvailable;
  final bool isLoadingOfferings;
  final bool isPurchasing;
  final bool isRestoring;
  final bool isPremiumActive;
  final CustomerInfo? customerInfo;
  final Offerings? offerings;
  final String? selectedPackageIdentifier;
  final String? errorMessage;
  final String? purchaseError;
  final String? restoreError;

  Offering? get currentOffering => offerings?.current;

  List<Package> get packages =>
      currentOffering?.availablePackages ?? const <Package>[];

  /// Packages offered on the paywall (recurring only; lifetime is not sold).
  List<Package> get purchasablePackages => packages
      .where((package) => package.packageType != PackageType.lifetime)
      .toList(growable: false);

  Package? get selectedPackage =>
      _selectPackage(currentOffering, selectedPackageIdentifier);

  bool get hasPackages => selectedPackage != null;

  bool get canPurchase =>
      isAvailable &&
      customerInfo != null &&
      !isPurchasing &&
      !isRestoring &&
      !isPremiumActive &&
      selectedPackage != null;

  RevenueCatState copyWith({
    bool? isInitializing,
    bool? isInitialized,
    bool? isAvailable,
    bool? isLoadingOfferings,
    bool? isPurchasing,
    bool? isRestoring,
    bool? isPremiumActive,
    Object? customerInfo = _unset,
    Object? offerings = _unset,
    Object? selectedPackageIdentifier = _unset,
    Object? errorMessage = _unset,
    Object? purchaseError = _unset,
    Object? restoreError = _unset,
  }) {
    return RevenueCatState(
      isInitializing: isInitializing ?? this.isInitializing,
      isInitialized: isInitialized ?? this.isInitialized,
      isAvailable: isAvailable ?? this.isAvailable,
      isLoadingOfferings: isLoadingOfferings ?? this.isLoadingOfferings,
      isPurchasing: isPurchasing ?? this.isPurchasing,
      isRestoring: isRestoring ?? this.isRestoring,
      isPremiumActive: isPremiumActive ?? this.isPremiumActive,
      customerInfo: identical(customerInfo, _unset)
          ? this.customerInfo
          : customerInfo as CustomerInfo?,
      offerings: identical(offerings, _unset)
          ? this.offerings
          : offerings as Offerings?,
      selectedPackageIdentifier: identical(selectedPackageIdentifier, _unset)
          ? this.selectedPackageIdentifier
          : selectedPackageIdentifier as String?,
      errorMessage: identical(errorMessage, _unset)
          ? this.errorMessage
          : errorMessage as String?,
      purchaseError: identical(purchaseError, _unset)
          ? this.purchaseError
          : purchaseError as String?,
      restoreError: identical(restoreError, _unset)
          ? this.restoreError
          : restoreError as String?,
    );
  }
}

class RevenueCatNotifier extends StateNotifier<RevenueCatState> {
  RevenueCatNotifier(this._service, this._ref)
    : super(const RevenueCatState()) {
    _authSubscription = _ref.listen<AuthState>(authProvider, (previous, next) {
      _bind(next.isAuthenticated ? next.user : null);
    });
    initialize();
    _bind(_ref.read(authProvider).user);
  }

  final RevenueCatService _service;
  final Ref _ref;
  late final ProviderSubscription<AuthState> _authSubscription;
  Future<void>? _initializeFuture;
  String? _loggedInAppUserId;

  int _identityVersion = 0;
  Future<void>? _loadingOffers;
  ({int uid, String appUserId})? _requestedIdentity;
  Future<void> _storeQueue = Future.value();

  Future<T> _inStoreOrder<T>(Future<T> Function() work) {
    final result = _storeQueue.then((_) => work());
    _storeQueue = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  Future<void> _bind(User? user, {bool retry = false}) {
    final identity = user == null
        ? null
        : (uid: user.id, appUserId: revenueCatAppUserIdFor(user));
    if (!retry && _requestedIdentity == identity) return _storeQueue;
    _requestedIdentity = identity;
    final id = identity?.appUserId;
    final version = ++_identityVersion;
    _loadingOffers = null;
    _loggedInAppUserId = null;
    state = state.copyWith(
      offerings: null,
      selectedPackageIdentifier: null,
      isLoadingOfferings:
          id != null && (!state.isInitialized || state.isAvailable),
      errorMessage: state.isAvailable ? null : state.errorMessage,
      customerInfo: null,
      isPremiumActive: false,
      isPurchasing: false,
      isRestoring: false,
      purchaseError: null,
      restoreError: null,
    );
    return _inStoreOrder(() async {
      if (!mounted || version != _identityVersion) return;
      await initialize();
      if (!mounted || version != _identityVersion || !state.isAvailable) return;
      try {
        if (id == null) {
          await _service.logout();
          return;
        }
        final result = await _service.logIn(id);
        if (!mounted || version != _identityVersion) return;
        _loggedInAppUserId = id;
        _applyCustomer(result.customerInfo);
        unawaited(_loadOfferings(version));
      } catch (error) {
        if (mounted && version == _identityVersion) {
          state = state.copyWith(
            isLoadingOfferings: false,
            errorMessage: error is RevenueCatConfigurationException
                ? error.message
                : '购买账号连接失败，可刷新套餐重试。',
          );
        }
      }
    });
  }

  Future<void> initialize() => _initializeFuture ??= _initialize();

  Future<void> _initialize() async {
    state = state.copyWith(
      isInitializing: true,
      errorMessage: null,
      purchaseError: null,
      restoreError: null,
    );

    try {
      await _service.initialize(
        onCustomerInfoUpdated: _handleCustomerInfoUpdated,
      );
      if (!mounted) return;
      state = state.copyWith(
        isInitializing: false,
        isInitialized: true,
        isAvailable: true,
        errorMessage: null,
      );
    } on RevenueCatUnavailableException catch (error) {
      _markUnavailable(error.message);
    } on RevenueCatConfigurationException catch (error) {
      _markUnavailable(error.message);
    } catch (_) {
      _markUnavailable('订阅服务初始化失败，请稍后重试。');
    }
  }

  Future<void> refreshOfferings() async {
    if (!state.isAvailable) {
      if (!state.isInitializing) _initializeFuture = null;
      await initialize();
      if (!mounted || !state.isAvailable) return;
    }
    final buyer = _ref.read(authProvider).user;
    if (buyer == null) return;
    if (_loggedInAppUserId != revenueCatAppUserIdFor(buyer)) {
      final binding = state.isLoadingOfferings
          ? _storeQueue
          : _bind(buyer, retry: true);
      final version = _identityVersion;
      await binding;
      if (mounted && version == _identityVersion) await _loadingOffers;
      return;
    }
    await _loadOfferings(_identityVersion);
  }

  Future<void> _loadOfferings(int identity) =>
      _loadingOffers ??= _fetchOfferings(identity).whenComplete(() {
        if (identity == _identityVersion) _loadingOffers = null;
      });

  Future<void> _fetchOfferings(int identity) async {
    state = state.copyWith(
      isLoadingOfferings: true,
      errorMessage: null,
      purchaseError: null,
      restoreError: null,
    );

    try {
      final offerings = await _service.fetchOfferings();
      if (!mounted || identity != _identityVersion) return;
      state = state.copyWith(
        isLoadingOfferings: false,
        offerings: offerings,
        selectedPackageIdentifier: _selectPackage(
          offerings.current,
          state.selectedPackageIdentifier,
        )?.identifier,
        errorMessage: null,
      );
    } catch (_) {
      if (!mounted || identity != _identityVersion) return;
      state = state.copyWith(
        isLoadingOfferings: false,
        errorMessage: '套餐信息加载失败，请稍后再试。',
      );
    }
  }

  void selectPackage(Package package) {
    state = state.copyWith(
      selectedPackageIdentifier: package.identifier,
      purchaseError: null,
      restoreError: null,
    );
  }

  Future<bool> purchaseSelectedPackage() {
    final selected = state.selectedPackage;
    if (!state.canPurchase || selected == null) return Future.value(false);
    return _withBoundAccount(selected);
  }

  Future<bool> restorePurchases() => _withBoundAccount(null);

  Future<bool> _withBoundAccount(Package? package) {
    if (state.isPurchasing || state.isRestoring) return Future.value(false);
    final buyer = _ref.read(authProvider).user;
    if (buyer == null ||
        !buyer.isAdmin ||
        _loggedInAppUserId != revenueCatAppUserIdFor(buyer)) {
      state = state.copyWith(errorMessage: '请刷新套餐，连接当前购买账号。');
      return Future.value(false);
    }
    final purchase = package != null;
    final version = _identityVersion;
    bool current() => mounted && version == _identityVersion;
    state = state.copyWith(
      isPurchasing: purchase,
      isRestoring: !purchase,
      purchaseError: null,
      restoreError: null,
      errorMessage: null,
    );
    return _inStoreOrder(() async {
      try {
        if (!current()) return false;
        // The queue may have waited while the account or available plans changed.
        if (package != null &&
            (state.selectedPackage != package ||
                state.isPremiumActive ||
                !_ref.read(subscriptionProvider).canStartPurchase)) {
          return false;
        }
        final received = package == null
            ? await _service.restorePurchases()
            : await _service.purchasePackage(package);
        if (!current()) return false;
        final info = _latestCustomer(received);
        final active = _service.hasActiveEntitlement(info);
        state = state.copyWith(
          customerInfo: info,
          isPremiumActive: active,
          purchaseError: purchase && !active ? '购买已完成，但会员状态还未生效，请稍后刷新。' : null,
          restoreError: !purchase && !active ? '没有找到已开通的高级版订阅。' : null,
        );
        return active && await retryMembershipSync() && current();
      } catch (error) {
        if (!current()) return false;
        final message = _storeError(error, purchase: purchase);
        state = state.copyWith(
          purchaseError: purchase ? message : null,
          restoreError: purchase ? null : message,
        );
        return false;
      } finally {
        if (current()) {
          state = state.copyWith(isPurchasing: false, isRestoring: false);
        }
      }
    });
  }

  void clearErrors() {
    state = state.copyWith(
      errorMessage: null,
      purchaseError: null,
      restoreError: null,
    );
  }

  void _handleCustomerInfoUpdated(CustomerInfo customerInfo) {
    if (!mounted ||
        state.customerInfo?.originalAppUserId !=
            customerInfo.originalAppUserId ||
        _latestCustomer(customerInfo) == state.customerInfo) {
      return;
    }
    _applyCustomer(customerInfo);
  }

  // An SDK callback can arrive after a newer purchase or restoration receipt.
  CustomerInfo _latestCustomer(CustomerInfo next) {
    final previous = state.customerInfo;
    if (previous == null ||
        previous.originalAppUserId != next.originalAppUserId) {
      return next;
    }
    final last = DateTime.tryParse(previous.requestDate);
    return last != null &&
            DateTime.tryParse(next.requestDate)?.isBefore(last) == true
        ? previous
        : next;
  }

  void _applyCustomer(CustomerInfo customerInfo) {
    if (!mounted ||
        _loggedInAppUserId == null ||
        _loggedInAppUserId != _requestedIdentity?.appUserId) {
      return;
    }
    final previous =
        state.customerInfo?.entitlements.active[_service.entitlementId];
    final current = customerInfo.entitlements.active[_service.entitlementId];
    state = state.copyWith(
      customerInfo: customerInfo,
      isPremiumActive: _service.hasActiveEntitlement(customerInfo),
    );
    if (previous != current && !state.isPurchasing && !state.isRestoring) {
      unawaited(retryMembershipSync());
    }
  }

  Future<bool> retryMembershipSync() async {
    final buyer = _ref.read(authProvider).user;
    if (buyer == null || _loggedInAppUserId != revenueCatAppUserIdFor(buyer)) {
      return false;
    }
    return _ref
        .read(subscriptionProvider.notifier)
        .syncAfterStorePurchase(
          accountId: buyer.id,
          revenueCatAppUserId: revenueCatAppUserIdFor(buyer),
        );
  }

  void _markUnavailable(String message) {
    if (!mounted) {
      return;
    }
    state = state.copyWith(
      isInitializing: false,
      isInitialized: true,
      isAvailable: false,
      isLoadingOfferings: false,
      errorMessage: message,
    );
  }

  String _storeError(Object error, {required bool purchase}) {
    final code = error is PlatformException
        ? PurchasesErrorHelper.getErrorCode(error)
        : null;
    return switch (code) {
      PurchasesErrorCode.networkError ||
      PurchasesErrorCode.offlineConnectionError => '网络连接异常，请稍后重试。',
      PurchasesErrorCode.storeProblemError when !purchase => '商店服务暂时不可用，请稍后重试。',
      _ when !purchase => '恢复购买失败，请稍后重试。',
      PurchasesErrorCode.purchaseCancelledError => '已取消购买。',
      PurchasesErrorCode.productAlreadyPurchasedError => '这个会员套餐已经开通。',
      PurchasesErrorCode.paymentPendingError => '付款正在处理中，请稍后查看会员状态。',
      PurchasesErrorCode.productNotAvailableForPurchaseError =>
        '当前套餐暂时无法购买，请稍后再试。',
      PurchasesErrorCode.purchaseNotAllowedError => '当前设备不允许购买。',
      _ => '购买失败，请稍后重试。',
    };
  }

  @override
  void dispose() {
    _authSubscription.close();
    super.dispose();
  }
}
