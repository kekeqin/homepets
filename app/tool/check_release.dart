import 'dart:io';

import 'package:pickstarpet/core/constants.dart';

/// Check the exact settings supplied to the build. Never print store keys.
String checkRelease(String platform, Map<String, String> env) {
  if (platform != 'ios' && platform != 'android') {
    throw StateError('请指定发布平台 ios 或 android');
  }
  final ios = platform == 'ios';
  final mode = ios ? env['PERSONAL_TESTFLIGHT'] ?? 'false' : 'false';
  if (mode != 'false' && mode != 'true') {
    throw StateError('PERSONAL_TESTFLIGHT 必须为 true 或 false');
  }
  final beta = mode == 'true';
  final address = beta ? 'PERSONAL_BETA_API_URL' : 'API_BASE_URL';
  // The beta workflow deliberately clears API_BASE_URL. A missing switch
  // must not silently send the test build to the production fallback.
  if (ios && (env[address]?.trim().isEmpty ?? beta)) {
    throw StateError('请配置 $address');
  }
  final url = ApiConstants.resolveBaseUrl(
    isProductionBuild: true,
    configuredBaseUrl: env[address] ?? '',
  ).replaceFirst(RegExp(r'/+$'), '');
  final host = Uri.parse(url).host.replaceFirst(RegExp(r'\.+$'), '');
  if (host.isEmpty || host == 'pickstarpet.example.com') {
    throw StateError('请设置可用的 $address');
  }
  if (beta && host == Uri.parse(ApiConstants.productionBaseUrl).host) {
    throw StateError('请设置独立于正式环境的 PERSONAL_BETA_API_URL');
  }
  final keyName = ios ? 'REVENUECAT_IOS_API_KEY' : 'REVENUECAT_ANDROID_API_KEY';
  final key = (env[keyName] ?? '').trim();
  final useTestStore = (env['REVENUECAT_USE_TEST_STORE'] ?? '').trim();
  if (useTestStore.isNotEmpty && useTestStore != 'false') {
    throw StateError('发布版 REVENUECAT_USE_TEST_STORE 必须为 false');
  }
  if ((beta && key.isEmpty) ||
      (key.isNotEmpty &&
          RevenueCatConstants.resolvePublicSdkKey(
            key,
            ios: ios,
            production: true,
            useTestStore: false,
          ).isEmpty)) {
    throw StateError('请提供本平台的商店公钥 $keyName');
  }
  final entitlement = env['REVENUECAT_ENTITLEMENT_ID'] ?? 'premium';
  if (entitlement.isEmpty ||
      entitlement.trim() != entitlement ||
      entitlement.runes.length > 100) {
    throw StateError('REVENUECAT_ENTITLEMENT_ID 应有 1 到 100 个字符，首尾不要留空格');
  }
  return url;
}

/// Keep the Android wrappers' existing -D and --dart-define arguments usable.
/// A conflicting environment variable must never silently choose the server.
Map<String, String> androidSettings(
  Map<String, String> env,
  Iterable<String> flags,
) {
  final values = {...env};
  final define = RegExp(
    r'^(?:--dart-define=|--DartDefines=|-D=?)?'
    r'(API_BASE_URL|REVENUECAT_(?:ANDROID_API_KEY|ENTITLEMENT_ID|USE_TEST_STORE))=(.*)$',
  );
  for (final flag in flags) {
    final match = define.firstMatch(flag);
    if (match == null) continue;
    final name = match[1]!;
    final value = match[2]!;
    final previous = values[name] ?? '';
    // Some CI jobs expand an unset key to an explicit empty argument.
    if (name == 'REVENUECAT_ANDROID_API_KEY' &&
        value.isEmpty &&
        previous.isEmpty) {
      continue;
    }
    if (value.trim().isEmpty || (previous.isNotEmpty && previous != value)) {
      throw StateError('$name 为空或与其他构建参数冲突，请只设置一次');
    }
    values[name] = value;
  }
  return values;
}

void main(List<String> args) {
  try {
    final platform = args.firstOrNull ?? '';
    final env = platform == 'android'
        ? androidSettings(Platform.environment, args.skip(1))
        : Platform.environment;
    if (platform == 'ios' && args.length != 1) {
      throw StateError('iOS 构建设置请使用环境变量');
    }
    stdout.writeln(checkRelease(platform, env));
    if (platform == 'android' &&
        (env['REVENUECAT_ANDROID_API_KEY'] ?? '').trim().isEmpty) {
      stderr.writeln('未设置 Android 商店公钥，本次构建只能验收免费功能。');
    }
  } on StateError catch (error) {
    stderr.writeln(error.message);
    exitCode = 1;
  }
}
