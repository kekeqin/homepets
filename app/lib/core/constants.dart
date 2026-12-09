class ApiConstants {
  static const bool isProductionBuild = bool.fromEnvironment('dart.vm.product');
  static const String _configuredBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
  );
  static const String _developmentBaseUrl = 'http://10.0.2.2:8000';
  static const String productionBaseUrl = 'https://pickstarpet.kkqin.com';

  static String get baseUrl => resolveBaseUrl(
    isProductionBuild: isProductionBuild,
    configuredBaseUrl: _configuredBaseUrl,
  );

  static String resolveBaseUrl({
    required bool isProductionBuild,
    required String configuredBaseUrl,
  }) {
    final trimmedConfiguredBaseUrl = configuredBaseUrl.trim();
    if (trimmedConfiguredBaseUrl.isNotEmpty) {
      if (isProductionBuild) {
        final uri = Uri.tryParse(trimmedConfiguredBaseUrl);
        if (uri == null ||
            uri.scheme != 'https' ||
            uri.host.isEmpty ||
            uri.userInfo.isNotEmpty ||
            uri.hasQuery ||
            uri.hasFragment ||
            uri.port < 1 ||
            uri.port > 65535 ||
            RegExp(r'\s').hasMatch(trimmedConfiguredBaseUrl)) {
          throw StateError('发布版的 API_BASE_URL 需要有效的 HTTPS 服务地址');
        }
      }
      return trimmedConfiguredBaseUrl;
    }
    return isProductionBuild ? productionBaseUrl : _developmentBaseUrl;
  }

  static const String tokenKey = 'access_token';

  /// ISO-8601 UTC timestamp when the stored access token expires.
  static const String tokenExpiresAtKey = 'access_token_expires_at';
}

class RevenueCatConstants {
  static const String testStorePublicSdkKey =
      'test_NFtgmTDZrduESWajnYMSIvXsQeR';
  static const String productionIosPublicSdkKey =
      'appl_uyBVQtCCjYuTiMMjfzAHKHZGcoD';
  static const String _iosPublicSdkKey = String.fromEnvironment(
    'REVENUECAT_IOS_API_KEY',
  );
  static const String _androidPublicSdkKey = String.fromEnvironment(
    'REVENUECAT_ANDROID_API_KEY',
  );
  static const String entitlementId = String.fromEnvironment(
    'REVENUECAT_ENTITLEMENT_ID',
    defaultValue: 'premium',
  );

  static const bool _useTestStoreKey = bool.fromEnvironment(
    'REVENUECAT_USE_TEST_STORE',
    defaultValue: !bool.fromEnvironment('dart.vm.product'),
  );

  static String get iosPublicSdkKey => _publicSdkKeyFor(
    _iosPublicSdkKey,
    productionDefaultKey: productionIosPublicSdkKey,
  );

  static String get androidPublicSdkKey =>
      _publicSdkKeyFor(_androidPublicSdkKey);

  static String _publicSdkKeyFor(
    String configuredKey, {
    String productionDefaultKey = '',
  }) {
    final trimmed = configuredKey.trim();
    if (trimmed.isNotEmpty) {
      return trimmed;
    }
    return _useTestStoreKey ? testStorePublicSdkKey : productionDefaultKey;
  }
}
