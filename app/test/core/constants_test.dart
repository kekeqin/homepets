import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/core/constants.dart';

import '../../tool/check_release.dart' as release;

void main() {
  group('ApiConstants', () {
    test('uses configured API_BASE_URL when provided', () {
      expect(
        ApiConstants.resolveBaseUrl(
          isProductionBuild: false,
          configuredBaseUrl: ' https://api.example.com ',
        ),
        'https://api.example.com',
      );
    });

    test('release accepts a usable HTTPS service base URL', () {
      for (final value in [
        'http://example.test',
        'https:/missing-host',
        'local',
        'https://stage.example.test:65536',
        'https://stage.example.test:0',
        'https://stage.example.test:bad',
        'https://stage.example.test:/api',
        'https://stage.example.test/proxy//v1',
        'https://@stage.example.test',
        r'https://stage.example.test\api',
        'https://user:password@stage.example.test',
        'https://stage.example.test/api?debug=true',
        'https://stage.example.test/api#base',
        'https://stage example.test',
      ]) {
        expect(
          () => ApiConstants.resolveBaseUrl(
            isProductionBuild: true,
            configuredBaseUrl: value,
          ),
          throwsStateError,
        );
      }
      expect(
        ApiConstants.resolveBaseUrl(
          isProductionBuild: true,
          configuredBaseUrl: 'https://stage.example.test:8443/api',
        ),
        'https://stage.example.test:8443/api',
      );
      expect(
        ApiConstants.resolveBaseUrl(
          isProductionBuild: false,
          configuredBaseUrl: 'http://localhost:8000',
        ),
        'http://localhost:8000',
      );
    });

    test('uses production backend for production builds without override', () {
      expect(
        ApiConstants.resolveBaseUrl(
          isProductionBuild: true,
          configuredBaseUrl: '',
        ),
        'https://pickstarpet.kkqin.com',
      );
    });

    test('uses local backend for development builds without override', () {
      expect(
        ApiConstants.resolveBaseUrl(
          isProductionBuild: false,
          configuredBaseUrl: '',
        ),
        'http://10.0.2.2:8000',
      );
    });
  });

  test('内测必须指向独立的 HTTPS 后端并显式配置 iOS 商店', () {
    const beta = {
      'PERSONAL_TESTFLIGHT': 'true',
      'PERSONAL_BETA_API_URL': 'https://stage.example.test:8443/api/',
      'REVENUECAT_IOS_API_KEY': 'appl_sample',
    };
    expect(
      release.checkRelease('ios', beta),
      'https://stage.example.test:8443/api',
    );
    for (final url in [
      '',
      'https://PICKSTARPET.KKQIN.COM.:8443/test',
      'https://pickstarpet.kkqin.com/',
      'https://pickstarpet%2Ekkqin.com',
      'http://stage.example.test',
    ]) {
      expect(
        () => release.checkRelease('ios', {
          ...beta,
          'PERSONAL_BETA_API_URL': url,
        }),
        throwsStateError,
      );
    }
    for (final key in [
      '',
      'appl_',
      'test_sample',
      'goog_sample',
      'sk_sample',
    ]) {
      expect(
        () => release.checkRelease('ios', {
          ...beta,
          'REVENUECAT_IOS_API_KEY': key,
        }),
        throwsStateError,
      );
    }
    for (final switchValue in ['False', '1', 'invalid']) {
      expect(
        () => release.checkRelease('ios', {
          ...beta,
          'PERSONAL_TESTFLIGHT': switchValue,
          'API_BASE_URL': '',
        }),
        throwsStateError,
      );
    }
  });

  test('发布版拒绝测试商店和错平台凭据，仍支持无购买的 Android 构建', () {
    expect(release.checkRelease('android', {}), ApiConstants.productionBaseUrl);
    expect(release.checkRelease('ios', {}), ApiConstants.productionBaseUrl);
    for (final config in [
      {'API_BASE_URL': 'https://pickstarpet.example.com'},
      {'REVENUECAT_USE_TEST_STORE': 'true'},
      {'REVENUECAT_ANDROID_API_KEY': 'appl_wrong'},
      {'REVENUECAT_ANDROID_API_KEY': 'test_sample'},
      {'REVENUECAT_ANDROID_API_KEY': 'sk_sample'},
      {'REVENUECAT_ENTITLEMENT_ID': ' '},
      {'REVENUECAT_ENTITLEMENT_ID': ' premium '},
    ]) {
      expect(() => release.checkRelease('android', config), throwsStateError);
    }
    expect(
      release.checkRelease('android', {
        'REVENUECAT_ANDROID_API_KEY': 'goog_sample',
      }),
      ApiConstants.productionBaseUrl,
    );
  });

  test('Android 打包时校验最终传入的地址，不让两种传参方式静默覆盖', () {
    const url = 'https://stage.example.test';
    String address(List<String> args, [Map<String, String> env = const {}]) =>
        release.checkRelease('android', release.androidSettings(env, args));
    expect(address(['--dart-define=API_BASE_URL=$url']), url);
    expect(address(['--dart-define', 'API_BASE_URL=$url']), url);
    expect(address(['-DAPI_BASE_URL=$url']), url);
    expect(address(['--DartDefines=API_BASE_URL=$url']), url);
    expect(
      address(['--dart-define=REVENUECAT_ANDROID_API_KEY=']),
      ApiConstants.productionBaseUrl,
    );
    expect(
      () => address(
        ['-DREVENUECAT_ANDROID_API_KEY='],
        {'REVENUECAT_ANDROID_API_KEY': 'goog_fixture'},
      ),
      throwsStateError,
    );
    expect(
      () => address(
        ['--dart-define=API_BASE_URL=$url'],
        {'API_BASE_URL': ApiConstants.productionBaseUrl},
      ),
      throwsStateError,
    );
    for (final value in [
      'API_BASE_URL=',
      'API_BASE_URL=http://localhost',
      'REVENUECAT_ANDROID_API_KEY=sk_sample',
      'REVENUECAT_USE_TEST_STORE=true',
    ]) {
      expect(() => address(['--dart-define=$value']), throwsStateError);
    }
  });

  test('直接构建也不能在发布版使用测试商店，开发版仍能使用', () {
    String key(String value, {bool testStore = false, bool release = true}) =>
        RevenueCatConstants.resolvePublicSdkKey(
          value,
          ios: true,
          useTestStore: testStore,
          production: release,
        );
    expect(key('test_sample'), isEmpty);
    expect(key('', testStore: true), isEmpty);
    expect(key('goog_sample'), isEmpty);
    expect(key('sk_sample', release: false), isEmpty);
    expect(key('appl_sample'), 'appl_sample');
    expect(key(''), RevenueCatConstants.productionIosPublicSdkKey);
    expect(
      key('', testStore: true, release: false),
      RevenueCatConstants.testStorePublicSdkKey,
    );
  });
}
