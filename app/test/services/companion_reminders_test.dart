import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/services/companion_reminders.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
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
