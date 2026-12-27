import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/services/companion_widget.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('pickstarpet/companion_widget');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('只发送约定的毛色和状态，退出时不传参数', () async {
    for (final coat in ['rose', 'cream', 'peach']) {
      for (final state in ['home', 'away', 'story', 'rest']) {
        await CompanionWidget.update(coat: coat, state: state);
        expect(calls.last.method, 'update');
        expect(calls.last.arguments, {'coat': coat, 'state': state});
      }
    }
    await CompanionWidget.clear();
    expect(calls, hasLength(13));
    expect(calls.last.method, 'clear');
    expect(calls.last.arguments, isNull);
  });

  test('只有散步状态会传归来时间，和归来提醒使用同一毫秒时间戳', () async {
    final arrival = DateTime.parse('2027-03-02T15:10:20.123+08:00');
    await CompanionWidget.update(
      coat: 'peach',
      state: 'away',
      returnsAt: arrival,
    );
    expect(calls.single.arguments, {
      'coat': 'peach',
      'state': 'away',
      'returnsAtMillis': DateTime.utc(
        2027,
        3,
        2,
        7,
        10,
        20,
        123,
      ).millisecondsSinceEpoch,
    });
    for (final state in ['home', 'story', 'rest']) {
      await CompanionWidget.update(
        coat: 'rose',
        state: state,
        returnsAt: arrival,
      );
      expect(calls.last.arguments, {'coat': 'rose', 'state': state});
    }
  });

  test('拒绝把自定义名称或任务内容发到桌面，同时清除旧状态', () async {
    await CompanionWidget.update(
      coat: '我的小猪',
      state: 'away',
      returnsAt: DateTime.utc(2027),
    );
    await CompanionWidget.update(coat: 'rose', state: '今天读书');
    expect(calls.map((call) => call.method), ['clear', 'clear']);
    expect(calls.map((call) => call.arguments), everyElement(isNull));
  });

  test('切换账号时先等待旧更新结束，即使失败也会清理再更新', () async {
    final pending = Completer<void>();
    final started = Completer<void>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (calls.length == 1) {
        started.complete();
        await pending.future;
        throw PlatformException(code: 'unavailable');
      }
      return null;
    });
    final old = CompanionWidget.update(
      coat: 'rose',
      state: 'away',
      returnsAt: DateTime.utc(2027),
    );
    await started.future;
    final clear = CompanionWidget.clear();
    final next = CompanionWidget.update(coat: 'cream', state: 'home');
    await Future<void>.delayed(Duration.zero);
    expect(calls, hasLength(1));
    pending.complete();
    await Future.wait([old, clear, next]);
    expect(calls.map((call) => call.method), ['update', 'clear', 'update']);
    expect(calls[1].arguments, isNull);
    expect(calls.last.arguments, {'coat': 'cream', 'state': 'home'});
  });

  test('没有插件也能正常更新、退出', () async {
    messenger.setMockMethodCallHandler(channel, null);
    await CompanionWidget.update(coat: 'peach', state: 'rest');
    await CompanionWidget.clear();
  });

  test('非安卓设备不调用原生通道', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await CompanionWidget.update(coat: 'cream', state: 'story');
    await CompanionWidget.clear();
    expect(calls, isEmpty);
  });
}
