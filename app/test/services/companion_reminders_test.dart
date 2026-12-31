import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/services/companion_reminders.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('跳转通知设置不请求权限，老版本没有入口时也能给出说明', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    const channel = MethodChannel('pickstarpet/reminders');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
    });
    final methods = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      methods.add(call.method);
      return true;
    });
    expect(await CompanionReminders.openSettings(), isTrue);
    expect(methods, ['openSettings']);
    messenger.setMockMethodCallHandler(channel, null);
    expect(await CompanionReminders.openSettings(), isFalse);
  });
  test('暂停后登录不会重启提醒，恢复后沿用原来的钟点', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    const channel = MethodChannel('pickstarpet/reminders');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final alarms = <String>{};
    messenger.setMockMethodCallHandler(channel, (call) async {
      final id = call.arguments['id'] as String;
      if (call.method == 'cancel') alarms.remove(id);
      if (call.method == 'schedule') alarms.add(id);
      return true;
    });
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
    });
    SharedPreferences.setMockInitialValues({'daily_4': 540});
    await CompanionReminders.restore(4, () => true);
    expect(alarms, {'daily_4'});
    await CompanionReminders.setPaused(4, true, () => true);
    await CompanionReminders.restore(4, () => true);
    expect(alarms, isEmpty);
    expect((await SharedPreferences.getInstance()).getInt('daily_4'), 540);
    await CompanionReminders.setPaused(4, false, () => true);
    expect(alarms, {'daily_4'});
  });
  test('默认安静，恢复本账号提醒，退出并清理时隔离其他账号', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    const channel = MethodChannel('pickstarpet/reminders');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add('${call.method}/${call.arguments['id']}');
      return call.method == 'schedule' || call.method == 'status' ? true : null;
    });
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
    });
    SharedPreferences.setMockInitialValues({
      'daily_5': 1230,
      'arrival_5': true,
      'return_time_5': DateTime.now()
          .add(const Duration(minutes: 8))
          .toIso8601String(),
      'home_space_5': '/personal',
      'companion_routine_5': 'keep until erased',
      'companion_routine_7': 'other account',
      'daily_7': 540,
    });
    await CompanionReminders.restore(9, () => true);
    expect(calls, isEmpty);
    await CompanionReminders.restore(5, () => true);
    expect(
      calls,
      containsAllInOrder(['schedule/daily_5', 'schedule/arrival_5']),
    );
    await CompanionReminders.suspend(null);
    expect(calls, containsAll(['cancel/daily_5', 'cancel/arrival_5']));
    await CompanionReminders.forget(5, account: true);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('daily_5'), isNull);
    expect(prefs.getString('home_space_5'), isNull);
    expect(prefs.getString('companion_routine_5'), isNull);
    expect(prefs.getString('companion_routine_7'), 'other account');
    expect(prefs.getInt('daily_7'), 540);
  });
  const channel = MethodChannel('pickstarpet/reminders');

  test('热点击只通知当前监听器，取消监听后不再响应', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    Future<void> emit(String method) async {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall(method)),
        null,
      );
    }

    final calls = <String>[];
    addTearDown(() => CompanionReminders.setArrivalListener(null));
    CompanionReminders.setArrivalListener(() => calls.add('first'));
    await emit('arrivalTapped');
    CompanionReminders.setArrivalListener(() => calls.add('second'));
    await emit('other');
    await emit('arrivalTapped');
    CompanionReminders.setArrivalListener(null);
    await emit('arrivalTapped');
    expect(calls, ['first', 'second']);
  });

  test('开启新旅程并重启后仍能查看昨夜到达的提醒，每条只消费一次', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final alarms = <String>[];
    String? tapped;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'takeArrival') return tapped;
      if (call.method == 'schedule') {
        alarms.add(call.arguments['storyLink'] as String);
      }
      return true;
    });
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
    });

    final previous = DateTime.now().subtract(const Duration(minutes: 5));
    final next = DateTime.now().add(const Duration(minutes: 30));
    SharedPreferences.setMockInitialValues({
      'arrival_5': true,
      'arrival_target_5': [
        'overnight',
        'space',
        '10',
        previous.millisecondsSinceEpoch.toString(),
      ],
      'return_time_5': previous.toUtc().toIso8601String(),
    });
    await CompanionReminders.restore(5, () => true);
    expect(alarms, isEmpty);
    Future<bool> schedule(int id, {DateTime? arrival}) =>
        CompanionReminders.setArrival(
          5,
          enabled: true,
          companionId: 'space',
          journeyId: id,
          arrival: arrival ?? next,
          stillOwner: () => true,
        );
    expect(await schedule(11), isTrue);
    final replaced = alarms.last;
    expect(
      await schedule(12, arrival: next.add(const Duration(minutes: 1))),
      isTrue,
    );
    final changedTime = alarms.last;
    expect(await schedule(12), isTrue);
    final current = alarms.last;
    expect(current, isNot(replaced));
    expect(current, isNot(changedTime));
    expect(await schedule(12), isTrue);
    expect(alarms.last, current);
    await CompanionReminders.restore(5, () => true);
    expect(alarms.last, current);

    tapped = replaced;
    expect(await CompanionReminders.takeArrival(5, 'space'), isNull);
    tapped = changedTime;
    expect(await CompanionReminders.takeArrival(5, 'space'), isNull);
    tapped = 'overnight';
    expect(await CompanionReminders.takeArrival(6, 'space'), isNull);
    expect(await CompanionReminders.takeArrival(5, 'space'), (
      id: 10,
      returnsAt: previous.millisecondsSinceEpoch,
    ));
    expect(await CompanionReminders.takeArrival(5, 'space'), isNull);
    tapped = current;
    expect(await CompanionReminders.takeArrival(5, 'space'), (
      id: 12,
      returnsAt: next.millisecondsSinceEpoch,
    ));
    expect(await CompanionReminders.takeArrival(5, 'space'), isNull);
  });

  test('多个已到达的提醒只保留最近几条，关闭或清理账号时全部失效', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    String? tapped;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'takeArrival') return tapped;
      return true;
    });
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
    });
    final now = DateTime.now();
    final history = [
      for (var i = 1; i <= 8; i++) ...[
        'link-$i',
        'space',
        '$i',
        now.subtract(Duration(days: i)).millisecondsSinceEpoch.toString(),
      ],
    ];
    SharedPreferences.setMockInitialValues({
      'arrival_target_5': history,
      'arrival_target_6': history,
    });
    expect(
      await CompanionReminders.setArrival(
        5,
        enabled: true,
        companionId: 'space',
        journeyId: 9,
        arrival: now.add(const Duration(minutes: 30)),
        stillOwner: () => true,
      ),
      isTrue,
    );
    tapped = 'link-8';
    expect(await CompanionReminders.takeArrival(5, 'space'), isNull);
    tapped = 'link-2';
    expect(await CompanionReminders.takeArrival(5, 'other-space'), isNull);
    expect(await CompanionReminders.takeArrival(5, 'space'), isNull);
    tapped = 'link-1';
    final consumed = await Future.wait([
      CompanionReminders.takeArrival(5, 'space'),
      CompanionReminders.takeArrival(5, 'space'),
    ]);
    expect(consumed.nonNulls.single.id, 1);
    expect(
      await CompanionReminders.setArrival(
        5,
        enabled: false,
        stillOwner: () => true,
      ),
      isTrue,
    );
    tapped = 'link-3';
    expect(await CompanionReminders.takeArrival(5, 'space'), isNull);
    expect((await CompanionReminders.takeArrival(6, 'space'))?.id, 3);
    await CompanionReminders.forget(6);
    tapped = 'link-4';
    expect(await CompanionReminders.takeArrival(6, 'space'), isNull);
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    test('归来提醒在重启后仍指向原旅程，换号、重放和关闭提醒不会误开 ($platform)', () async {
      debugDefaultTargetPlatformOverride = platform;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final alarms = <Map>[];
      String? tapped;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'takeArrival') return tapped;
        if (call.method == 'schedule') alarms.add(call.arguments as Map);
        return true;
      });
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        messenger.setMockMethodCallHandler(channel, null);
      });
      SharedPreferences.setMockInitialValues({});
      final arrival = DateTime.now().add(const Duration(minutes: 20));
      Future<bool> set(bool enabled, int journey) =>
          CompanionReminders.setArrival(
            5,
            enabled: enabled,
            companionId: 'same-space',
            journeyId: journey,
            arrival: arrival,
            stillOwner: () => true,
          );
      expect(await set(true, 11), isTrue);
      final original = alarms.single['storyLink'] as String;
      expect(original, isNotEmpty);
      expect(alarms.single, isNot(contains('journeyId')));
      expect(alarms.single, isNot(contains('companionId')));
      await CompanionReminders.restore(5, () => true);
      expect(alarms, hasLength(2));
      expect(alarms.last['storyLink'], original);
      tapped = original;
      expect(await CompanionReminders.takeArrival(6, 'same-space'), isNull);
      expect(await CompanionReminders.takeArrival(5, 'same-space'), (
        id: 11,
        returnsAt: arrival.millisecondsSinceEpoch,
      ));
      expect(await CompanionReminders.takeArrival(5, 'same-space'), isNull);
      expect(await set(true, 12), isTrue);
      expect(await CompanionReminders.takeArrival(5, 'same-space'), isNull);
      tapped = alarms.last['storyLink'] as String;
      expect(await CompanionReminders.takeArrival(5, 'other-space'), isNull);
      expect(await CompanionReminders.takeArrival(5, 'same-space'), isNull);
      expect(await set(true, 13), isTrue);
      tapped = alarms.last['storyLink'] as String;
      expect(await set(false, 13), isTrue);
      expect(await CompanionReminders.takeArrival(5, 'same-space'), isNull);
      expect(await set(true, 14), isTrue);
      tapped = alarms.last['storyLink'] as String;
      await CompanionReminders.forget(5);
      expect(await CompanionReminders.takeArrival(5, 'same-space'), isNull);
    });
  }

  test('退出尚在清理时，同一账号重新登录能恢复归属与每日提醒', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final entered = Completer<void>();
    final finish = Completer<void>();
    final alarms = <String>{};
    messenger.setMockMethodCallHandler(channel, (call) async {
      final id = call.arguments['id'] as String;
      if (call.method == 'cancel') {
        if (id == 'arrival_5' && !entered.isCompleted) {
          entered.complete();
          await finish.future;
        }
        alarms.remove(id);
      } else if (call.method == 'schedule') {
        alarms.add(id);
      }
      return true;
    });
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
    });
    SharedPreferences.setMockInitialValues({
      'active_reminder_uid': 5,
      'daily_5': 540,
    });
    final exit = CompanionReminders.suspend(5);
    await entered.future;
    final login = CompanionReminders.restore(5, () => true);
    await Future<void>.delayed(Duration.zero);
    finish.complete();
    await Future.wait([exit, login]);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('active_reminder_uid'), 5);
    expect(alarms, {'daily_5'});
    await CompanionReminders.suspend(null);
    expect(alarms, isEmpty);
  });

  test('系统已关闭通知时，恢复账号只查询授权并保留提醒偏好', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return false;
    });
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
    });
    SharedPreferences.setMockInitialValues({'daily_5': 540});
    await CompanionReminders.restore(5, () => true);
    expect(calls, ['status']);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('daily_5'), 540);
  });

  test('过时的归来时间不会注册为新的本地提醒', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return true;
    });
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
    });
    expect(
      await CompanionReminders.schedule(
        'arrival_5',
        arrival: DateTime.now().subtract(const Duration(minutes: 2)),
      ),
      isFalse,
    );
    expect(calls, isEmpty);
  });
  test('更改提醒时换号会忽略旧操作，未获授权保留原时间', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <String>[];
    bool allowed = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add('${call.method}/${call.arguments['id']}');
      return allowed;
    });
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
    });
    SharedPreferences.setMockInitialValues({'daily_5': 600});
    final prefs = await SharedPreferences.getInstance();
    expect(await CompanionReminders.setDaily(5, 900, () => true), false);
    expect(prefs.getInt('daily_5'), 600);
    allowed = true;
    expect(await CompanionReminders.setDaily(5, null, () => false), false);
    expect(prefs.getInt('daily_5'), 600);
    final arrival = DateTime.now().add(const Duration(hours: 1));
    expect(
      await CompanionReminders.setArrival(
        5,
        enabled: true,
        arrival: arrival,
        stillOwner: () => false,
      ),
      false,
    );
    expect(prefs.getBool('arrival_5'), isNull);
    expect(calls, ['schedule/daily_5']);
    expect(
      await CompanionReminders.setArrival(
        5,
        enabled: true,
        arrival: arrival,
        stillOwner: () => true,
      ),
      true,
    );
    expect(prefs.getBool('arrival_5'), true);
    expect(prefs.getString('return_time_5'), arrival.toUtc().toIso8601String());
    expect(
      await CompanionReminders.setArrival(
        5,
        enabled: false,
        stillOwner: () => true,
      ),
      true,
    );
    expect(prefs.getBool('arrival_5'), false);
    expect(prefs.getString('return_time_5'), isNull);
    expect(calls.last, 'cancel/arrival_5');
  });
}
