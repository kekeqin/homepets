import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/services/companion_reminders.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('pickstarpet/reminders');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  final alarms = <String, DateTime>{};
  final now = DateTime.now();
  DateTime onDay(int delta) =>
      DateTime(now.year, now.month, now.day + delta, 8, 5);
  String date(int delta) => onDay(delta).toIso8601String().split('T').first;
  bool active() => true;
  late bool permitted;
  Completer<void>? scheduling, release;
  final goal = {
    'id': 17,
    'title': '我独有的秘密',
    'weekdays': onDay(2).weekday.toString(),
    'visible': false,
    'done': false,
    'paused': false,
    'finished': false,
  };
  Map<String, dynamic> home([Map<String, dynamic> changes = const {}]) => {
    'day': date(0),
    'adopted': true,
    'companion_id': 'test-space',
    'goals': [
      {...goal, ...changes},
    ],
  };
  Future<void> sync([Map<String, dynamic> changes = const {}]) =>
      CompanionReminders.syncGoals(5, home(changes), active);
  Future<void> enable() async {
    final draft = GoalReminderDraft(5, 'test-space', null)..minutes = 485;
    expect(await draft.commit(17, active), isTrue);
  }

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues({'active_reminder_uid': 5});
    calls.clear();
    alarms.clear();
    permitted = true;
    scheduling = release = null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      final id = call.arguments['id'] as String;
      if (call.method == 'schedule') {
        scheduling?.complete();
        await release?.future;
        alarms[id] = DateTime.fromMillisecondsSinceEpoch(
          call.arguments['arrival'],
        );
      }
      if (call.method == 'cancel') alarms.remove(id);
      return permitted;
    });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('默认静默，按清单推算最近的星期，偏好与系统不含目标正文', () async {
    await sync();
    expect(calls, isEmpty);
    await enable();
    await sync();
    expect(alarms.values.single, onDay(2));
    final edit = GoalReminderDraft(5, 'test-space', 17);
    expect(await edit.load(), 485);
    expect(await GoalReminderDraft(5, 'other-space', 17).load(), isNull);
    expect(await GoalReminderDraft(6, 'test-space', 17).load(), isNull);
    expect(calls.any((c) => c.method == 'authorize'), isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(
      [
        for (final k in prefs.getKeys()) [k, prefs.get(k)],
        for (final c in calls) c.arguments,
      ].toString(),
      isNot(contains(goal['title'])),
    );
    edit.minutes = null;
    expect(await edit.commit(17, active), isTrue);
    expect(alarms, isEmpty);
    expect(await GoalReminderDraft(5, 'test-space', 17).load(), isNull);
  });

  test('延后、跳过、完成、暂停、恢复、归档按清单更新，不补发过时通知', () async {
    await enable();
    await sync({'skipped': true, 'deferred_until': date(1)});
    expect(alarms.values.single, onDay(1));
    await sync({'skipped': true, 'weekdays': ''});
    expect(alarms, isEmpty);
    await sync({
      'done': true,
      'visible': true,
      'weekdays': onDay(0).weekday.toString(),
    });
    expect(alarms.values.single, onDay(7));
    await sync({'paused': true});
    expect(alarms, isEmpty);
    await sync();
    expect(alarms.values.single, onDay(2));
    await sync({'finished': true, 'can_undo': true});
    expect(alarms, isEmpty);
    await sync();
    expect(alarms, isNotEmpty);
    await CompanionReminders.syncGoals(5, {...home(), 'goals': []}, active);
    expect(alarms, isEmpty);
    expect(await GoalReminderDraft(5, 'test-space', 17).load(), isNull);
  });

  test('全局暂停与关闭授权停发，换号与删除空间不遗留提醒', () async {
    await enable();
    await sync();
    await CompanionReminders.setPaused(5, true, active);
    await sync();
    expect(alarms, isEmpty);
    await CompanionReminders.setPaused(5, false, active);
    await sync();
    expect(alarms, isNotEmpty);
    permitted = false;
    await sync();
    expect(alarms, isEmpty);
    permitted = true;
    await sync();
    await CompanionReminders.restore(6, active);
    expect(alarms, isEmpty);
    await CompanionReminders.restore(5, active);
    await sync();
    expect(alarms, isNotEmpty);
    await CompanionReminders.forget(5);
    expect(alarms, isEmpty);
    expect(await GoalReminderDraft(5, 'test-space', 17).load(), isNull);
  });

  test('只做一次按清单日期提醒，旧回包不排期，空间重建不沿用旧时刻', () async {
    await enable();
    await CompanionReminders.syncGoals(5, {
      ...home({'weekdays': '', 'visible': true}),
      'day': date(1),
    }, active);
    expect(alarms.values.single, onDay(1));
    await CompanionReminders.syncGoals(5, {
      ...home(),
      'companion_id': null,
    }, active);
    expect(alarms, isEmpty);
    await CompanionReminders.syncGoals(5, {...home(), 'day': null}, active);
    expect(alarms, isEmpty);
    await sync();
    expect(alarms.values.single, onDay(2));
    await CompanionReminders.syncGoals(5, {
      ...home(),
      'companion_id': 'other-space',
    }, active);
    expect(alarms, isEmpty);
    expect(await GoalReminderDraft(5, 'test-space', 17).load(), isNull);
    await enable();
    await sync();
    await CompanionReminders.syncGoals(5, {'adopted': false}, active);
    expect(alarms, isEmpty);
    expect(await GoalReminderDraft(5, 'test-space', 17).load(), isNull);
  });

  test('系统注册期间退出仍能清理，过时账号操作无效', () async {
    await enable();
    scheduling = Completer<void>();
    release = Completer<void>();
    final pending = sync();
    await scheduling!.future.timeout(const Duration(seconds: 4));
    final exit = CompanionReminders.suspend(5);
    release!.complete();
    await Future.wait([pending, exit]);
    expect(alarms, isEmpty);
    final stale = GoalReminderDraft(5, 'test-space', 17)..minutes = 0;
    expect(await stale.commit(17, () => false), isFalse);
    expect(await GoalReminderDraft(5, 'test-space', 17).load(), 485);
  });
}
