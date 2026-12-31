import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/screens/personal/companion_day.dart';
import 'package:pickstarpet/screens/personal/goal_editor.dart';
import 'package:pickstarpet/screens/personal/personal_theme.dart';
import 'package:pickstarpet/services/companion_reminders.dart';
import 'package:pickstarpet/services/personal_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('今日重点和打卡后修改', () {
    Future<void> press(WidgetTester tester, Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    Future<List<Json>> open(
      WidgetTester tester, {
      String weekdays = '2',
      Json? goal,
      bool paused = false,
      bool egg = false,
      String? invalid,
    }) async {
      final saved = <Json>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => GoalEditor(
                    day: CompanionDay({
                      'day': '2026-11-23',
                      'paused': paused,
                      if (egg) 'egg': {'goal_id': 5},
                    }),
                    title: '喝水',
                    weekdays: weekdays,
                    editing: goal != null,
                    existing: goal,
                    supportsRetry: true,
                    extended: true,
                    onSave: (value) async {
                      saved.add(value);
                      if (invalid != null && saved.length == 1) {
                        final options = RequestOptions(path: '/goals');
                        throw DioException(
                          requestOptions: options,
                          response: Response<dynamic>(
                            requestOptions: options,
                            statusCode: 422,
                            data: {
                              'detail': [
                                {
                                  'loc': ['body', invalid],
                                  'type': 'string_too_long',
                                },
                              ],
                            },
                          ),
                        );
                      }
                    },
                  ),
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      );
      await press(tester, find.text('打开'));
      await press(tester, find.text('更多设置'));
      return saved;
    }

    SwitchListTile focus(WidgetTester tester) => tester.widget<SwitchListTile>(
      find.widgetWithText(SwitchListTile, '今日重点'),
    );

    testWidgets('周一不能选只在周二做的小事，改到今天才可选，改回后不会替换重点', (tester) async {
      final saved = await open(tester);
      expect(focus(tester).onChanged, isNull);
      expect(find.textContaining('今天没有安排'), findsOneWidget);
      final today = find.widgetWithText(FilterChip, '一');
      await press(tester, today);
      expect(focus(tester).onChanged, isNotNull);
      await press(tester, find.text('今日重点'));
      expect(focus(tester).value, isTrue);
      await press(tester, today);
      expect(focus(tester).value, isFalse);
      expect(focus(tester).onChanged, isNull);
      await press(tester, find.text('加入目标'));
      expect(saved.single['weekdays'], '2');
      expect(saved.single['focus'], isFalse);
    });

    for (final key in [
      'skipped',
      'paused',
      'done',
      'planPaused',
      'backfilled',
    ]) {
      testWidgets('不可打卡时，不能把这件小事设为重点 $key', (tester) async {
        await open(
          tester,
          weekdays: '1',
          goal: {key: true},
          paused: key == 'planPaused',
        );
        expect(focus(tester).onChanged, isNull);
      });
    }

    testWidgets('组合表情按接口计数，保留草稿，字段错误可以纠正', (tester) async {
      final saved = await open(tester, invalid: 'title');
      final field = find.byType(TextFormField).first;
      final submit = find.widgetWithText(FilledButton, '加入目标');
      const family = '👨‍👩‍👧‍👦';
      await tester.enterText(field, family * 20);
      await tester.pumpAndSettle();
      expect(find.text('140/100'), findsOneWidget);
      expect(tester.widget<FilledButton>(submit).onPressed, isNull);
      await tester.enterText(field, '  ${family * 14}喝水  ');
      await tester.pumpAndSettle();
      expect(find.text('100/100'), findsOneWidget);
      await press(tester, submit);
      expect(saved.single['title'], '${family * 14}喝水');
      expect(find.textContaining('组合表情'), findsOneWidget);
      expect(find.textContaining('网络'), findsNothing);
      await tester.enterText(field, '喝水');
      await tester.pumpAndSettle();
      await press(tester, submit);
      expect(saved.last['title'], '喝水');
      expect(saved, hasLength(2));
    });

    testWidgets('补记后改名和调整次数保留原记录，改成一次提示孵化影响', (tester) async {
      final saved = await open(
        tester,
        weekdays: '1234567',
        egg: true,
        goal: {
          'id': 5,
          'count': 0,
          'target': 2,
          'backfilled': true,
          'recorded_title': '喝茶',
          'recorded_area': '饮食',
        },
      );
      expect(find.textContaining('「喝茶」· 饮食'), findsOneWidget);
      await press(tester, find.byTooltip('增加次数'));
      await press(tester, find.text('做一次'));
      expect(find.textContaining('孵化进度'), findsOneWidget);
      await press(tester, find.text('保存修改'));
      expect(saved.single['target'], 3);
    });

    testWidgets('暂停期间改名不应清掉原来的今日重点', (tester) async {
      final saved = await open(
        tester,
        weekdays: '1',
        goal: {'focus': true},
        paused: true,
      );
      await tester.enterText(find.byType(TextFormField).first, '喝温水');
      await tester.pump();
      await press(tester, find.text('保存修改'));
      expect(saved.single['title'], '喝温水');
      expect(saved.single, isNot(contains('focus')));
    });

    testWidgets('昨天推迟到今天的小事也可以设为重点', (tester) async {
      final saved = await open(
        tester,
        goal: {'deferred_until': '2026-11-23', 'visible': true},
      );
      await press(tester, find.text('今日重点'));
      await press(tester, find.text('保存修改'));
      expect(saved.single['focus'], isTrue);
    });

    testWidgets('打卡后改名或换领域，解释今天的历史和奖励，改回原样不再提示', (tester) async {
      await open(
        tester,
        weekdays: '1',
        goal: {'area': '饮食', 'count': 1, 'target': 2},
      );
      final note = find.textContaining('今天的历史和奖励');
      expect(note, findsNothing);
      await tester.enterText(find.byType(TextFormField).first, '倒一杯水');
      await tester.pump();
      expect(note, findsOneWidget);
      expect(find.textContaining('「喝水」'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).first, '喝水');
      await tester.pump();
      expect(note, findsNothing);
      await press(tester, find.widgetWithText(ChoiceChip, '日常'));
      expect(note, findsOneWidget);
      expect(find.textContaining('「喝水」'), findsOneWidget);
    });
  });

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
