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
    final url = configuredBaseUrl.trim();
    if (url.isEmpty) {
      return isProductionBuild ? productionBaseUrl : _developmentBaseUrl;
    }
    if (!isProductionBuild) return url;

    final uri = Uri.tryParse(url);
    // Uri normalizes away a trailing colon and empty user information.
    final authority = url.split('/').elementAtOrNull(2) ?? '';
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        authority.isEmpty ||
        authority.endsWith(':') ||
        authority.contains('@') ||
        uri.path.replaceFirst(RegExp(r'/+$'), '').contains('//') ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.port < 1 ||
        uri.port > 65535 ||
        RegExp(r'[\s\\\x00-\x1f\x7f]').hasMatch(url)) {
      throw StateError('发布版的 API_BASE_URL 需要有效的 HTTPS 服务地址');
    }
    return url;
  }

  // Older builds shared unscoped keys across installations. Their original
  // server is unknown, so an upgrade requires one fresh sign-in.
  static Uri serviceUri([String? url]) {
    final address = resolveBaseUrl(
      isProductionBuild: isProductionBuild,
      configuredBaseUrl: url ?? _configuredBaseUrl,
    );
    final uri = Uri.parse(address).normalizePath();
    return uri.replace(path: uri.path.replaceFirst(RegExp(r'/+$'), ''));
  }

  static String tokenKeyFor(Uri service) => 'access_token@$service';
  static String expiryKeyFor(Uri service) => 'access_token_expires_at@$service';
  static String logoutPendingKeyFor(Uri service) => 'logout_pending@$service';

  static final tokenKey = tokenKeyFor(serviceUri());
  static final tokenExpiresAtKey = expiryKeyFor(serviceUri());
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

  static String get iosPublicSdkKey =>
      resolvePublicSdkKey(_iosPublicSdkKey, ios: true);

  static String get androidPublicSdkKey =>
      resolvePublicSdkKey(_androidPublicSdkKey, ios: false);

  static String resolvePublicSdkKey(
    String configuredKey, {
    required bool ios,
    bool production = ApiConstants.isProductionBuild,
    bool useTestStore = _useTestStoreKey,
  }) {
    final key = configuredKey.trim();
    if (key.startsWith('sk_') || (production && useTestStore)) return '';
    if (key.isEmpty) {
      if (useTestStore) return testStorePublicSdkKey;
      return ios ? productionIosPublicSdkKey : '';
    }
    final prefix = ios ? 'appl_' : 'goog_';
    if (production &&
        (!key.startsWith(prefix) ||
            key.length == prefix.length ||
            RegExp(r'\s').hasMatch(key))) {
      return '';
    }
    return key;
  }
}
