import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/screens/personal/goal_editor.dart';
import 'package:pickstarpet/screens/personal/personal_theme.dart';
import 'package:pickstarpet/services/companion_reminders.dart';
import 'package:pickstarpet/services/personal_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('新目标可自建领域、沿用时段，网络异常后重试保留完整选择', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final saved = <Json>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: personalTheme(ThemeData()),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.8)),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => GoalEditor(
                  title: '读故事',
                  weekdays: '',
                  editing: false,
                  supportsRetry: true,
                  extended: true,
                  initialPeriod: 'evening',
                  areas: const ['探索'],
                  onSave: (value) async {
                    saved.add(value);
                    if (saved.length == 1) throw Exception('网络中断');
                  },
                ),
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    Future<void> press(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await press(find.text('打开'));
    expect(find.text('本机提醒'), findsNothing);
    await press(find.text('更多设置'));
    expect(
      tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '晚上')).selected,
      isTrue,
    );
    expect(find.text('探索'), findsOneWidget);
    await press(find.text('自建领域'));
    await tester.enterText(find.byType(TextFormField).last, '阅读');
    await press(find.text('确定'));
    await press(find.byTooltip('增加次数'));
    await press(find.text('今日重点'));
    await press(find.text('加入目标'));
    expect(saved.single, {
      'title': '读故事',
      'weekdays': '',
      'period': 'evening',
      'target': 2,
      'focus': true,
      'area': '阅读',
      'sort_order': 0,
    });
    await press(find.text('重试保存'));
    expect(saved, hasLength(2));
    expect(saved.last, saved.first);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    '提醒只写入本机，关闭时间选择不授权，拒绝权限不启用，重试成功后才记住时间',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      const channel = MethodChannel('pickstarpet/reminders');
      final messenger = tester.binding.defaultBinaryMessenger;
      final calls = <String>[];
      bool allowed = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return allowed;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final saved = <Json>[];
      final draft = GoalReminderDraft(5, 'space', null);
      await tester.pumpWidget(
        MaterialApp(
          theme: personalTheme(ThemeData()),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => GoalEditor(
                    title: '读一段诗',
                    weekdays: '1234567',
                    editing: false,
                    supportsRetry: true,
                    reminder: draft,
                    onSave: (data) async {
                      saved.add(data);
                      if (saved.length == 1) throw Exception('超时');
                      await draft.commit(17, () => true);
                    },
                  ),
                ),
                child: const Text('添加'),
              ),
            ),
          ),
        ),
      );
      Future<void> press(String label) async {
        final target = find.text(label).last;
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await press('添加');
      await press('本机提醒');
      expect(find.byType(TimePickerDialog), findsOneWidget);
      await press('取消');
      expect(calls, isEmpty);
      await press('本机提醒');
      await press('确定');
      expect(calls, contains('authorize'));
      expect(draft.minutes, isNull);
      expect(find.textContaining('通知权限'), findsOneWidget);
      allowed = true;
      await press('本机提醒');
      await press('确定');
      expect(draft.minutes, isNotNull);
      await press('加入目标');
      expect(await GoalReminderDraft(5, 'space', 17).load(), isNull);
      await press('重试保存');
      expect(saved.last, {'title': '读一段诗', 'weekdays': '1234567'});
      expect(saved.last, saved.first);
      expect(await GoalReminderDraft(5, 'space', 17).load(), draft.minutes);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    '编辑时读取已选时刻，取消保留原时间，保存才能关闭',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      const channel = MethodChannel('pickstarpet/reminders');
      final messenger = tester.binding.defaultBinaryMessenger;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      GoalReminderDraft edit() => GoalReminderDraft(8, 'my-space', 17);
      final draft = edit()..minutes = 385;
      await draft.commit(17, () => true);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                child: const Text('编辑'),
                onPressed: () {
                  final next = edit();
                  showDialog<void>(
                    context: context,
                    builder: (_) => GoalEditor(
                      title: '看看天空',
                      weekdays: '1234567',
                      editing: true,
                      supportsRetry: true,
                      reminder: next,
                      onSave: (data) async {
                        await next.commit(17, () => true);
                      },
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );
      Future<void> press(String label) async {
        final target = find.text(label);
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await press('编辑');
      expect(find.textContaining('06:25'), findsOneWidget);
      await press('本机提醒');
      await press('取消');
      expect(await edit().load(), 385);
      await press('编辑');
      await press('本机提醒');
      await press('保存修改');
      expect(await edit().load(), isNull);
      expect(calls, ['status', 'status', 'cancel']);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets('窄屏大字下直接切换重复频率，选择星期后保存', (tester) async {
    tester.view.physicalSize = const Size(320, 528);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Json? saved;
    await tester.pumpWidget(
      MaterialApp(
        theme: personalTheme(ThemeData(useMaterial3: true)),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(1.6)),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => GoalEditor(
                  title: '喝几口水',
                  weekdays: '2',
                  editing: true,
                  supportsRetry: true,
                  onSave: (value) async => saved = value,
                ),
              ),
              child: const Text('打开目标'),
            ),
          ),
        ),
      ),
    );
    Future<void> press(Finder target) async {
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await press(find.text('打开目标'));
    final once = find.widgetWithText(ChoiceChip, '做一次');
    final daily = find.widgetWithText(ChoiceChip, '每天');
    final weekly = find.widgetWithText(ChoiceChip, '选择星期');
    expect(once, findsOneWidget);
    expect(daily, findsOneWidget);
    expect(tester.widget<ChoiceChip>(weekly).selected, isTrue);
    await press(daily);
    expect(find.byType(FilterChip), findsNothing);
    await press(weekly);
    await press(find.widgetWithText(FilterChip, '四'));
    await press(find.text('保存修改'));
    expect(saved, {'title': '喝几口水', 'weekdays': '24'});
    expect(tester.takeException(), isNull);
  });
}
