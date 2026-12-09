import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:purchases_flutter/purchases_flutter.dart';

import '../models/user.dart';
import '../services/revenue_cat_service.dart';
import 'auth_provider.dart';
import 'subscription_provider.dart';

final revenueCatServiceProvider = Provider<RevenueCatService>((ref) {
  final service = RevenueCatService();
  ref.onDispose(service.dispose);
  return service;
});

final revenueCatProvider =
    StateNotifierProvider<RevenueCatNotifier, RevenueCatState>((ref) {
      return RevenueCatNotifier(ref.read(revenueCatServiceProvider), ref);
    });

String revenueCatAppUserIdFor(User user) {
  if (user.purchaseIdentity != null) return user.purchaseIdentity!;
  final familyId = user.familyId;
  if (familyId != null) {
    return 'family_$familyId';
  }
  return 'user_${user.id}';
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

  Package? get selectedPackage {
    final candidates = purchasablePackages;
    if (candidates.isEmpty) {
      return null;
    }
    final selectedIdentifier = selectedPackageIdentifier;
    if (selectedIdentifier != null) {
      for (final package in candidates) {
        if (package.identifier == selectedIdentifier) {
          return package;
        }
      }
    }
    return candidates.first;
  }

  bool get hasPackages => purchasablePackages.isNotEmpty;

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
  int _offerVersion = 0;
  String? _requestedIdentity;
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
    final id = user == null ? null : revenueCatAppUserIdFor(user);
    if (!retry && _requestedIdentity == id) return _storeQueue;
    _requestedIdentity = id;
    final version = ++_identityVersion;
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
      } catch (_) {
        if (mounted && version == _identityVersion) {
          state = state.copyWith(
            isLoadingOfferings: false,
            errorMessage: '购买账号连接失败，可刷新套餐重试。',
          );
        }
      }
    });
  }

  Future<void> initialize() {
    final existingFuture = _initializeFuture;
    if (existingFuture != null) {
      return existingFuture;
    }
    final future = _initialize();
    _initializeFuture = future;
    return future;
  }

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
      if (!mounted) {
        return;
      }
      state = state.copyWith(
        isInitializing: false,
        isInitialized: true,
        isAvailable: false,
        isLoadingOfferings: false,
        errorMessage: '订阅服务初始化失败，请稍后重试。',
      );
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
      await _bind(buyer, retry: true);
      return;
    }
    await _loadOfferings(_identityVersion);
  }

  Future<void> _loadOfferings(int identity) async {
    final request = ++_offerVersion;
    state = state.copyWith(
      isLoadingOfferings: true,
      errorMessage: null,
      purchaseError: null,
      restoreError: null,
    );

    try {
      final offerings = await _service.fetchOfferings();
      if (!mounted ||
          identity != _identityVersion ||
          request != _offerVersion) {
        return;
      }
      state = state.copyWith(
        isLoadingOfferings: false,
        offerings: offerings,
        selectedPackageIdentifier: _selectedPackageIdentifierFor(
          offerings,
          state.selectedPackageIdentifier,
        ),
        errorMessage: null,
      );
    } catch (_) {
      if (!mounted ||
          identity != _identityVersion ||
          request != _offerVersion) {
        return;
      }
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
    return _withBoundAccount(
      (version) => _purchase(version, selected),
      purchase: true,
    );
  }

  Future<bool> restorePurchases() =>
      _withBoundAccount(_restore, purchase: false);

  Future<bool> _withBoundAccount(
    Future<bool> Function(int) operation, {
    required bool purchase,
  }) {
    if (state.isPurchasing || state.isRestoring) return Future.value(false);
    final version = _identityVersion;
    if (_loggedInAppUserId == null ||
        _loggedInAppUserId != _requestedIdentity) {
      state = state.copyWith(errorMessage: '请刷新套餐，连接当前购买账号。');
      return Future.value(false);
    }
    state = state.copyWith(
      isPurchasing: purchase,
      isRestoring: !purchase,
      purchaseError: null,
      restoreError: null,
      errorMessage: null,
    );
    return _inStoreOrder(() async {
      try {
        if (!mounted || version != _identityVersion) return false;
        return await operation(version);
      } finally {
        if (mounted && version == _identityVersion) {
          state = state.copyWith(isPurchasing: false, isRestoring: false);
        }
      }
    });
  }

  Future<bool> _purchase(int version, Package selectedPackage) async {
    if (!state.purchasablePackages.contains(selectedPackage) ||
        state.isPremiumActive) {
      return false;
    }
    try {
      final customerInfo = await _service.purchasePackage(selectedPackage);
      final isPremiumActive = _service.hasActiveEntitlement(customerInfo);
      if (!mounted || version != _identityVersion) {
        return false;
      }
      state = state.copyWith(
        customerInfo: customerInfo,
        isPremiumActive: isPremiumActive,
        purchaseError: isPremiumActive ? null : '购买已完成，但会员状态还未生效，请稍后刷新。',
      );
      return isPremiumActive && await retryMembershipSync();
    } on PlatformException catch (error) {
      if (!mounted || version != _identityVersion) {
        return false;
      }
      state = state.copyWith(purchaseError: _purchaseErrorMessage(error));
      return false;
    } catch (_) {
      if (!mounted || version != _identityVersion) {
        return false;
      }
      state = state.copyWith(purchaseError: '购买失败，请稍后重试。');
      return false;
    }
  }

  Future<bool> _restore(int version) async {
    try {
      final customerInfo = await _service.restorePurchases();
      final isPremiumActive = _service.hasActiveEntitlement(customerInfo);
      if (!mounted || version != _identityVersion) {
        return false;
      }
      state = state.copyWith(
        customerInfo: customerInfo,
        isPremiumActive: isPremiumActive,
        restoreError: isPremiumActive ? null : '没有找到已开通的高级版订阅。',
      );
      return isPremiumActive && await retryMembershipSync();
    } on PlatformException catch (error) {
      if (!mounted || version != _identityVersion) {
        return false;
      }
      state = state.copyWith(restoreError: _restoreErrorMessage(error));
      return false;
    } catch (_) {
      if (!mounted || version != _identityVersion) {
        return false;
      }
      state = state.copyWith(restoreError: '恢复购买失败，请稍后重试。');
      return false;
    }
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
            customerInfo.originalAppUserId) {
      return;
    }
    _applyCustomer(customerInfo);
  }

  void _applyCustomer(CustomerInfo customerInfo) {
    if (!mounted ||
        _loggedInAppUserId == null ||
        _loggedInAppUserId != _requestedIdentity) {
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

  String? _selectedPackageIdentifierFor(
    Offerings offerings,
    String? currentIdentifier,
  ) {
    final packages = (offerings.current?.availablePackages ?? const <Package>[])
        .where((package) => package.packageType != PackageType.lifetime)
        .toList(growable: false);
    if (packages.isEmpty) {
      return null;
    }
    if (currentIdentifier != null &&
        packages.any((package) => package.identifier == currentIdentifier)) {
      return currentIdentifier;
    }
    return packages.first.identifier;
  }

  String _purchaseErrorMessage(PlatformException error) {
    final errorCode = PurchasesErrorHelper.getErrorCode(error);
    return switch (errorCode) {
      PurchasesErrorCode.purchaseCancelledError => '已取消购买。',
      PurchasesErrorCode.productAlreadyPurchasedError => '这个会员套餐已经开通。',
      PurchasesErrorCode.paymentPendingError => '付款正在处理中，请稍后查看会员状态。',
      PurchasesErrorCode.productNotAvailableForPurchaseError =>
        '当前套餐暂时无法购买，请稍后再试。',
      PurchasesErrorCode.networkError ||
      PurchasesErrorCode.offlineConnectionError => '网络连接异常，请稍后重试。',
      PurchasesErrorCode.purchaseNotAllowedError => '当前设备不允许购买。',
      _ => '购买失败，请稍后重试。',
    };
  }

  String _restoreErrorMessage(PlatformException error) {
    final errorCode = PurchasesErrorHelper.getErrorCode(error);
    return switch (errorCode) {
      PurchasesErrorCode.networkError ||
      PurchasesErrorCode.offlineConnectionError => '网络连接异常，请稍后重试。',
      PurchasesErrorCode.storeProblemError => '商店服务暂时不可用，请稍后重试。',
      _ => '恢复购买失败，请稍后重试。',
    };
  }

  @override
  void dispose() {
    _authSubscription.close();
    super.dispose();
  }
}
