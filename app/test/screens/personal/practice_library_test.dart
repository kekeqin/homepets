import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pickstarpet/services/companion_routine.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/models/user.dart';
import 'package:pickstarpet/providers/auth_provider.dart';
import 'package:pickstarpet/screens/personal/companion_day.dart';
import 'package:pickstarpet/screens/personal/personal_theme.dart';
import 'package:pickstarpet/screens/personal/practice_library.dart';
import 'package:pickstarpet/services/personal_service.dart';
import 'package:pickstarpet/services/auth_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _day = CompanionDay({
  'day': '2026-12-23',
  'companion_id': 'p',
  'coat': 'cream',
  'name': '团团',
  'goals': [
    {'id': 1, 'title': '喝水', 'done': true, 'visible': true},
    {'id': 2, 'title': '放松一下', 'done': false, 'visible': true},
    {'id': 3, 'title': '打扫', 'done': false, 'visible': false},
  ],
});

const _today = <String, dynamic>{
  'adopted': true,
  'day': '2026-12-24',
  'companion_id': 'p',
  'coat': 'cream',
  'name': '团团',
  'goals': [
    {'id': 2, 'title': '放松一下', 'visible': true},
    {'id': 4, 'title': '散步', 'visible': true, 'count': 1, 'target': 2},
    {'id': 5, 'title': '早睡', 'visible': true, 'done': true},
  ],
};

class _Api extends Fake implements PersonalService {
  final writes = <Json>[];
  final dates = <String?>[];
  String serverDay = _day.date;
  Json snapshot = _today;
  Completer<Json>? reading;
  bool alreadySaved = false;
  bool goalUnavailable = false;
  bool fail = false;
  int refreshes = 0;
  int homeReads = 0;
  Completer<Json>? response;
  @override
  Future<Json> home() async {
    homeReads++;
    return reading?.future ?? snapshot;
  }

  @override
  Future<Json> postInSpace(
    String companionId,
    String path, {
    String? day,
    Json? data,
  }) async {
    expect(companionId, 'p');
    expect(path, '/practices');
    dates.add(day);
    writes.add({...data!});
    if (fail) throw TimeoutException('连接超时');
    if (day != serverDay || alreadySaved || goalUnavailable) {
      final request = RequestOptions(path: path);
      throw DioException.badResponse(
        statusCode: 409,
        requestOptions: request,
        response: Response(
          requestOptions: request,
          statusCode: 409,
          headers: Headers.fromMap({
            if (goalUnavailable) 'x-practice-conflict': ['goal-unavailable'],
          }),
        ),
      );
    }
    return response?.future ?? {'ok': true};
  }
}

class _Accounts extends Fake implements AuthService {
  @override
  Future<String?> getSavedToken() async => null;
  @override
  Future<String> login({required String phone, required String code}) async =>
      'token';
  @override
  Future<User> getMe() async =>
      User(id: 2, publicId: 'ABC234', nickname: '换号', role: 'admin');
}

Future<void> _show(
  WidgetTester tester,
  _Api api, {
  DateTime Function()? now,
  Future<void> Function()? onRefresh,
  CompanionDay? Function()? refreshedDay,
  Future<void>? Function()? pendingHome,
  PracticeSync? sync,
  bool feedback = false,
  bool fromHome = false,
  CompanionDay day = _day,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 568);
  addTearDown(tester.view.reset);
  final library = PracticeLibrary(
    day: day,
    onRefresh: () async {
      api.refreshes++;
      await onRefresh?.call();
    },
    refreshedDay: refreshedDay,
    pendingHome: pendingHome,
    sync: sync,
    now: now,
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authServiceProvider.overrideWithValue(_Accounts()),
        companionRoutineProvider(null).overrideWith(
          (_) async => CompanionRoutine(sound: feedback, haptics: feedback),
        ),
        personalServiceProvider.overrideWithValue(api),
      ],
      child: MaterialApp(
        theme: personalTheme(ThemeData()),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: true,
            textScaler: const TextScaler.linear(1.8),
          ),
          child: child!,
        ),
        initialRoute: fromHome ? '/library' : null,
        home: fromHome ? const Scaffold(body: Text('今天')) : library,
        routes: {'/library': (_) => library},
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String text) async {
  final target = find.text(text);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _writeNote(WidgetTester tester) async {
  await _tap(tester, '随手记录');
  await tester.enterText(find.byType(TextField), '只写在这里的文字');
  await _tap(tester, '写好了');
}

Future<void> _reopenLibrary(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
  expect(find.byType(PracticeLibrary, skipOffstage: false), findsNothing);
  final navigator = Navigator.of(tester.element(find.text('今天')));
  unawaited(navigator.pushNamed<void>('/library'));
  await tester.pumpAndSettle();
}

(List<String>, List<String>) _captureFeedback(WidgetTester tester) {
  const audio = MethodChannel('pickstarpet/audio');
  final messenger = tester.binding.defaultBinaryMessenger;
  final sounds = <String>[], haptics = <String>[];
  messenger.setMockMethodCallHandler(audio, (call) async {
    if (call.method == 'play') sounds.add(call.arguments as String);
    return null;
  });
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'SystemSound.play') sounds.add('system');
    if (call.method == 'HapticFeedback.vibrate') {
      haptics.add(call.arguments as String);
    }
    return null;
  });
  addTearDown(() {
    messenger.setMockMethodCallHandler(audio, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });
  return (sounds, haptics);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final (label, receipt, linked, expected) in [
    ('仅练习', {'ok': true}, false, null),
    ('同步旧记录', {'ok': true, 'advanced': false, 'credited': false}, true, null),
    (
      '中途进度',
      {'advanced': true, 'credited': false, 'count': 1, 'target': 3},
      true,
      'progress',
    ),
    (
      '记下目标',
      {'advanced': true, 'credited': true, 'count': 1, 'target': 1},
      true,
      'complete',
    ),
    (
      '破壳与完成同时发生',
      {'advanced': true, 'credited': true, 'hatched': true},
      true,
      'growth',
    ),
    ('旧服务端未说明进度', {'ok': true}, true, null),
  ]) {
    testWidgets('关联练习反馈只跟随服务端新进度 $label', (tester) async {
      final api = _Api()..response = (Completer<Json>()..complete(receipt));
      await _show(tester, api, feedback: true);
      final (sounds, haptics) = _captureFeedback(tester);
      await _writeNote(tester);
      if (linked) await _tap(tester, '放松一下');
      await _tap(tester, '记录这次练习');
      expect(sounds, [?expected]);
      expect(haptics, [if (expected != null) 'HapticFeedbackType.lightImpact']);
      expect(api.writes, hasLength(1));
      expect(api.refreshes, 1);
    });
  }

  testWidgets('切换关联和不关联保持静音，长标题可换行，整块可点且选中状态可朗读', (tester) async {
    const goal = '和家人一起去小区里散步看看今天树叶的颜色';
    final api = _Api()..response = Completer<Json>();
    await _show(
      tester,
      api,
      day: CompanionDay({
        ..._day.home,
        'goals': [
          {'id': 2, 'title': goal, 'visible': true},
        ],
      }),
    );
    await _writeNote(tester);
    final (sounds, haptics) = _captureFeedback(tester);
    await _tap(tester, goal);
    await _tap(tester, '不关联');
    await _tap(tester, goal);
    expect(sounds, isEmpty);
    expect(haptics, isEmpty);
    for (final label in ['不关联', goal]) {
      await tester.ensureVisible(find.text(label));
      await tester.pumpAndSettle();
      final node = tester.getSemantics(find.text(label));
      expect(
        node,
        isSemantics(
          label: label,
          isButton: true,
          isInMutuallyExclusiveGroup: true,
          isSelected: label == goal,
          hasTapAction: true,
        ),
      );
      expect(node.rect.height, greaterThanOrEqualTo(48));
      expect(node.rect.width, greaterThanOrEqualTo(48));
    }
    await _tap(tester, '记录这次练习');
    expect(api.writes.single['goal_id'], 2);
    await tester.ensureVisible(find.text('不关联'));
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.text('不关联')),
      isSemantics(hasTapAction: false),
    );
    api.response!.complete({'advanced': true, 'credited': true});
    await tester.pumpAndSettle();
    expect(sounds, isEmpty);
    expect(haptics, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('连续返回今天，迟到的关联回执只刷新仍在的首页', (tester) async {
    final api = _Api()..response = Completer<Json>();
    var reads = 0;
    await _show(
      tester,
      api,
      fromHome: true,
      feedback: true,
      refreshedDay: () {
        reads++;
        return _day;
      },
    );
    await _writeNote(tester);
    await _tap(tester, '放松一下');
    await _tap(tester, '记录这次练习');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('今天'), findsOneWidget);
    expect(find.byType(PracticeLibrary, skipOffstage: false), findsNothing);
    expect(api.refreshes, 0);
    final (sounds, haptics) = _captureFeedback(tester);
    api.response!.complete({'advanced': true, 'credited': true});
    await tester.pumpAndSettle();
    expect(api.refreshes, 1);
    expect(reads, 0);
    expect(api.writes, hasLength(1));
    expect(sounds, isEmpty);
    expect(haptics, isEmpty);
    expect(tester.takeException(), isNull);
  });

  for (final waitingForWrite in [true, false]) {
    testWidgets('在${waitingForWrite ? '提交' : '读进度'}时连续重开练习库，只等待同一次同步', (
      tester,
    ) async {
      final api = _Api()..response = Completer<Json>();
      final read = Completer<void>();
      var snapshots = 0;
      await _show(
        tester,
        api,
        fromHome: true,
        sync: PracticeSync(),
        onRefresh: () => read.future,
        refreshedDay: () {
          snapshots++;
          return CompanionDay({
            ..._today,
            'day': _day.date,
            'goals': [
              {'id': 2, 'title': '放松一下', 'visible': true, 'done': true},
              {'id': 4, 'title': '散步', 'visible': true},
            ],
          });
        },
      );
      await _writeNote(tester);
      await _tap(tester, '放松一下');
      await _tap(tester, '记录这次练习');
      if (waitingForWrite) {
        await tester.binding.handlePopRoute();
      } else {
        api.response!.complete({'advanced': true, 'credited': true});
      }
      await tester.pumpAndSettle();
      await _reopenLibrary(tester);
      expect(find.text('正在同步小事进度…'), findsOneWidget);
      expect(find.text('随手记录'), findsNothing);
      expect(api.refreshes, waitingForWrite ? 0 : 1);
      if (waitingForWrite) {
        api.response!.complete({'advanced': true, 'credited': true});
        await tester.pumpAndSettle();
      }
      await _reopenLibrary(tester);
      expect(find.text('正在同步小事进度…'), findsOneWidget);
      expect(snapshots, 0);
      expect(api.refreshes, 1);
      read.complete();
      await tester.pumpAndSettle();
      await _writeNote(tester);
      expect(find.text('放松一下'), findsNothing);
      expect(find.text('散步'), findsOneWidget);
      expect(api.writes, hasLength(1));
      expect(api.homeReads, 0);
      expect(api.refreshes, 1);
      expect(snapshots, 1);
    });
  }

  testWidgets('请求在新练习库建好首帧前完成，首次进入使用刷新后的进度', (tester) async {
    final api = _Api()..response = Completer<Json>();
    await _show(
      tester,
      api,
      fromHome: true,
      sync: PracticeSync(),
      refreshedDay: () => CompanionDay({
        ..._today,
        'day': _day.date,
        'goals': [
          {'id': 2, 'title': '放松一下', 'visible': true, 'done': true},
        ],
      }),
    );
    await _writeNote(tester);
    await _tap(tester, '放松一下');
    await _tap(tester, '记录这次练习');
    for (var i = 0; i < 2; i++) {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
    final navigator = Navigator.of(tester.element(find.text('今天')));
    unawaited(navigator.pushNamed<void>('/library'));
    api.response!.complete({'advanced': true, 'credited': true});
    await tester.idle();
    expect(api.refreshes, 1);
    await tester.pumpAndSettle();
    await _writeNote(tester);
    expect(find.text('放松一下'), findsNothing);
    expect(api.writes, hasLength(1));
    expect(api.homeReads, 0);
  });

  for (final failed in [true, false]) {
    testWidgets('首页的慢读取被新读取替代，只使用最新进度，旧请求失败 $failed', (tester) async {
      final api = _Api();
      final first = Completer<void>(), second = Completer<void>();
      var snapshots = 0;
      Future<void>? pending = first.future;
      await _show(
        tester,
        api,
        pendingHome: () => pending,
        refreshedDay: () {
          snapshots++;
          return CompanionDay({..._today, 'day': _day.date});
        },
      );
      expect(find.text('正在同步小事进度…'), findsOneWidget);
      pending = second.future;
      if (failed) {
        first.completeError(TimeoutException('旧请求超时'));
      } else {
        first.complete();
      }
      await tester.pumpAndSettle();
      expect(snapshots, 0);
      expect(find.text('正在同步小事进度…'), findsOneWidget);
      pending = null;
      second.complete();
      await tester.pumpAndSettle();
      await _writeNote(tester);
      expect(find.text('散步'), findsOneWidget);
      expect(snapshots, 1);
      expect(api.refreshes, 0);
      expect(api.homeReads, 0);
    });
  }

  testWidgets('首页读取期间重开，先等关联的练习写入和之后的核对', (tester) async {
    final api = _Api()..response = Completer<Json>();
    final before = Completer<void>(), after = Completer<void>();
    Future<void>? pending;
    var snapshots = 0;
    await _show(
      tester,
      api,
      fromHome: true,
      sync: PracticeSync(),
      pendingHome: () => pending,
      onRefresh: () => after.future,
      refreshedDay: () {
        snapshots++;
        return CompanionDay({
          ..._day.home,
          'adopted': true,
          if (after.isCompleted)
            'goals': [
              {'id': 2, 'title': '放松一下', 'visible': true, 'done': true},
            ],
        });
      },
    );
    await _writeNote(tester);
    await _tap(tester, '放松一下');
    await _tap(tester, '记录这次练习');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    final initialReads = snapshots;
    pending = before.future;
    await _reopenLibrary(tester);
    pending = null;
    before.complete();
    await tester.pumpAndSettle();
    expect(find.text('正在同步小事进度…'), findsOneWidget);
    expect(api.refreshes, 0);
    api.response!.complete({'advanced': true, 'credited': true});
    await tester.pumpAndSettle();
    expect(snapshots, initialReads);
    expect(api.refreshes, 1);
    after.complete();
    await tester.pumpAndSettle();
    await _writeNote(tester);
    expect(find.text('放松一下'), findsNothing);
    expect(api.writes, hasLength(1));
    expect(api.homeReads, 0);
    expect(snapshots, initialReads + 1);
  });

  testWidgets('首次等待首页失败，点击重新加载才请求一次', (tester) async {
    final api = _Api();
    final read = Completer<void>();
    await _show(
      tester,
      api,
      pendingHome: () => read.isCompleted ? null : read.future,
      refreshedDay: () => CompanionDay({..._today, 'day': _day.date}),
    );
    expect(find.text('正在同步小事进度…'), findsOneWidget);
    read.completeError(TimeoutException('刷新超时'));
    await tester.pumpAndSettle();
    expect(api.refreshes, 0);
    await _tap(tester, '重新加载进度');
    await _writeNote(tester);
    expect(find.text('散步'), findsOneWidget);
    expect(api.refreshes, 1);
    expect(api.writes, isEmpty);
  });

  testWidgets('等待已有首页读取时换号，旧练习库不读取新账号内容', (tester) async {
    final api = _Api();
    final read = Completer<void>();
    var snapshots = 0;
    await _show(
      tester,
      api,
      pendingHome: () => read.isCompleted ? null : read.future,
      refreshedDay: () {
        snapshots++;
        return const CompanionDay(_today);
      },
    );
    expect(find.text('正在同步小事进度…'), findsOneWidget);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold)),
    );
    await container.read(authProvider.notifier).login('13800000002', '123456');
    read.complete();
    await tester.pumpAndSettle();
    expect(snapshots, 0);
    expect(find.text('账号已切换，请重新打开练习库。'), findsOneWidget);
    expect(api.refreshes, 0);
  });

  testWidgets('重开等待的同步失败，只读重试后恢复关联', (tester) async {
    final api = _Api();
    final read = Completer<void>();
    var snapshots = 0;
    await _show(
      tester,
      api,
      fromHome: true,
      sync: PracticeSync(),
      onRefresh: () async {
        if (api.refreshes == 1) await read.future;
      },
      refreshedDay: () {
        snapshots++;
        return CompanionDay({..._today, 'day': _day.date});
      },
    );
    await _writeNote(tester);
    await _tap(tester, '放松一下');
    await _tap(tester, '记录这次练习');
    await _reopenLibrary(tester);
    expect(find.text('正在同步小事进度…'), findsOneWidget);
    read.completeError(TimeoutException('首页断线'));
    await tester.pumpAndSettle();
    expect(snapshots, 0);
    await _tap(tester, '重新加载进度');
    await _writeNote(tester);
    expect(find.text('散步'), findsOneWidget);
    expect(api.writes, hasLength(1));
    expect(api.refreshes, 2);
    expect(api.homeReads, 0);
    expect(snapshots, 1);
  });

  testWidgets('超时重试确认已入账，练习库不再提供已完成的小事', (tester) async {
    final api = _Api()
      ..fail = true
      ..snapshot = {
        ..._today,
        'day': _day.date,
        'goals': [
          {'id': 2, 'title': '放松一下', 'visible': true, 'done': true},
          {'id': 4, 'title': '散步', 'visible': true},
        ],
      };
    await _show(tester, api);
    await _writeNote(tester);
    await _tap(tester, '放松一下');
    await _tap(tester, '记录这次练习');
    api
      ..fail = false
      ..response = (Completer<Json>()..complete({'advanced': false}));
    await _tap(tester, '重试记录');
    expect(api.writes.last, api.writes.first);
    expect(api.refreshes, 1);
    await _writeNote(tester);
    expect(find.text('放松一下'), findsNothing);
    expect(find.text('散步'), findsOneWidget);
    expect(api.writes, hasLength(2));
  });

  testWidgets('保存后使用服务器快照，另一台设备撤销后仍能选，部分进度不重复累加', (tester) async {
    final api = _Api()
      ..response = (Completer<Json>()..complete({'advanced': true}));
    final snapshot = CompanionDay({..._today, 'day': _day.date});
    await _show(tester, api, refreshedDay: () => snapshot);
    await _writeNote(tester);
    await _tap(tester, '放松一下');
    await _tap(tester, '记录这次练习');
    await _writeNote(tester);
    expect(find.text('放松一下'), findsOneWidget);
    expect(find.text('散步'), findsOneWidget);
    await _tap(tester, '散步');
    await _tap(tester, '记录这次练习');
    await _writeNote(tester);
    expect(find.text('散步'), findsOneWidget);
    expect(api.refreshes, 2);
  });

  testWidgets('回执已收到但同步失败，先练习时不关联，重试同步只读进度', (tester) async {
    final api = _Api()
      ..response = (Completer<Json>()..complete({'advanced': false}));
    final loading = Completer<void>();
    CompanionDay? snapshot;
    await _show(
      tester,
      api,
      onRefresh: () => loading.future,
      refreshedDay: () => snapshot,
    );
    await _writeNote(tester);
    await _tap(tester, '放松一下');
    await _tap(tester, '记录这次练习');
    expect(find.text('正在同步小事进度…'), findsOneWidget);
    expect(find.text('随手记录'), findsNothing);
    loading.complete();
    await tester.pumpAndSettle();
    expect(find.text('重新加载进度'), findsOneWidget);
    await _writeNote(tester);
    expect(find.text('放松一下'), findsNothing);
    expect(find.text('不关联'), findsNothing);
    await _tap(tester, '不记录，返回');
    snapshot = CompanionDay({..._today, 'day': _day.date});
    await _tap(tester, '重新加载进度');
    expect(api.refreshes, 2);
    expect(api.writes, hasLength(1));
    await _writeNote(tester);
    expect(find.text('散步'), findsOneWidget);
  });

  testWidgets('关联请求未返回时退出，等请求结束再读进度，不晚播声音或触感', (tester) async {
    final api = _Api()..response = Completer<Json>();
    await _show(
      tester,
      api,
      feedback: true,
      refreshedDay: () => CompanionDay({
        ..._today,
        'day': _day.date,
        'goals': [
          {'id': 2, 'title': '放松一下', 'visible': true, 'done': true},
          {'id': 4, 'title': '散步', 'visible': true},
        ],
      }),
    );
    await _writeNote(tester);
    await _tap(tester, '放松一下');
    await _tap(tester, '记录这次练习');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(api.refreshes, 0);
    expect(find.text('正在同步小事进度…'), findsOneWidget);
    final (sounds, haptics) = _captureFeedback(tester);
    api.response!.complete({'advanced': true, 'credited': true});
    await tester.pumpAndSettle();
    expect(api.refreshes, 1);
    expect(sounds, isEmpty);
    expect(haptics, isEmpty);
    await _writeNote(tester);
    expect(find.text('放松一下'), findsNothing);
    expect(find.text('散步'), findsOneWidget);
    expect(api.writes, hasLength(1));
  });

  testWidgets('关联请求超时后退出，刷新失败时只保存练习，成功同步才恢复关联', (tester) async {
    final api = _Api()
      ..fail = true
      ..reading = Completer<Json>();
    await _show(tester, api);
    await _writeNote(tester);
    await _tap(tester, '放松一下');
    await _tap(tester, '记录这次练习');
    await _tap(tester, '返回练习库');
    expect(api.refreshes, 1);
    api.reading!.completeError(TimeoutException('读取超时'));
    await tester.pumpAndSettle();
    expect(find.text('重新加载进度'), findsOneWidget);
    await _writeNote(tester);
    expect(find.text('不关联'), findsNothing);
    api
      ..fail = false
      ..reading = null
      ..snapshot = {..._today, 'day': _day.date};
    await _tap(tester, '记录这次练习');
    expect(api.refreshes, 2);
    expect(api.writes, hasLength(2));
    expect(api.writes.last.containsKey('goal_id'), isFalse);
    await _writeNote(tester);
    expect(find.text('散步'), findsOneWidget);
  });

  testWidgets('进度同步中换账号，不读取新账号的目标', (tester) async {
    final api = _Api();
    final loading = Completer<void>();
    var reads = 0;
    await _show(
      tester,
      api,
      onRefresh: () => loading.future,
      refreshedDay: () {
        reads++;
        return const CompanionDay(_today);
      },
    );
    await _writeNote(tester);
    await _tap(tester, '放松一下');
    await _tap(tester, '记录这次练习');
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold)),
    );
    await container.read(authProvider.notifier).login('13800000002', '123456');
    loading.complete();
    await tester.pumpAndSettle();
    expect(reads, 0);
    expect(find.text('账号已切换，请重新打开练习库。'), findsOneWidget);
    expect(api.writes, hasLength(1));
  });

  for (final (key, value) in [
    ('companion_id', 'other'),
    ('day', '2026-12-25'),
  ]) {
    testWidgets('回执后的 $key 已变更，停止沿用旧目标', (tester) async {
      final api = _Api();
      await _show(
        tester,
        api,
        refreshedDay: () =>
            CompanionDay({..._today, 'day': _day.date, key: value}),
      );
      await _writeNote(tester);
      await _tap(tester, '放松一下');
      await _tap(tester, '记录这次练习');
      expect(find.text('随手记录'), findsNothing);
      expect(find.textContaining('重新打开练习库'), findsOneWidget);
      expect(api.writes, hasLength(1));
    });
  }

  for (final missing in ['coat', 'companion_id']) {
    testWidgets('旧版缺少 $missing，仍能在本机完成练习', (tester) async {
      final api = _Api();
      final legacy = CompanionDay(
        {..._day.home, 'adopted': true}..remove(missing),
      );
      await _show(
        tester,
        api,
        day: legacy,
        pendingHome: () => null,
        refreshedDay: () => legacy,
      );
      await _writeNote(tester);
      expect(find.text('放松一下'), findsNothing);
      expect(find.text('记录这次练习'), findsNothing);
      await _tap(tester, '返回练习库');
      expect(api.writes, isEmpty);
      expect(api.homeReads, 0);
      expect(api.refreshes, 0);
    });
  }

  testWidgets('练习冲突刷新失败只读重试，取消后再进库沿用最新清单', (tester) async {
    final api = _Api()..goalUnavailable = true;
    final reading = Completer<void>();
    await _show(
      tester,
      api,
      fromHome: true,
      sync: PracticeSync(),
      onRefresh: () async {
        if (api.refreshes == 1) await reading.future;
      },
      refreshedDay: () => CompanionDay({
        ..._today,
        'day': _day.date,
        'goals': [
          {'id': 2, 'title': '放松一下', 'visible': true, 'paused': true},
          {'id': 4, 'title': '散步', 'visible': true},
        ],
      }),
    );
    await _writeNote(tester);
    await _tap(tester, '放松一下');
    await _tap(tester, '记录这次练习');
    expect(find.text('正在加载今天…'), findsOneWidget);
    expect(find.text('放松一下'), findsNothing);
    reading.completeError(TimeoutException('断网'));
    await tester.pumpAndSettle();
    expect(find.text('放松一下'), findsNothing);
    expect(find.textContaining('可以重新选择'), findsNothing);
    await _tap(tester, '重新加载今天');
    expect(find.text('放松一下'), findsNothing);
    await _tap(tester, '不记录，返回');
    await _reopenLibrary(tester);
    await _writeNote(tester);
    expect(find.text('放松一下'), findsNothing);
    expect(find.text('散步'), findsOneWidget);
    expect(api.refreshes, 2);
    expect(api.homeReads, 0);
    expect(api.writes, hasLength(1));
  });

  testWidgets('练习跨天后重选目标，原编号保存并读取最新打卡次数', (tester) async {
    final api = _Api()..serverDay = _today['day'];
    await _show(
      tester,
      api,
      sync: PracticeSync(),
      refreshedDay: () => CompanionDay({
        ..._today,
        'goals': [
          {
            'id': 4,
            'title': '散步',
            'visible': true,
            'count': api.refreshes,
            'target': 2,
          },
        ],
      }),
    );
    await _writeNote(tester);
    await _tap(tester, '放松一下');
    await _tap(tester, '记录这次练习');
    expect(api.refreshes, 1);
    expect(find.text('放松一下'), findsNothing);
    await _tap(tester, '散步');
    await _tap(tester, '记录到今天');
    expect(api.dates, [_day.date, _today['day']]);
    expect(api.writes.last, {...api.writes.first, 'goal_id': 4});
    await _writeNote(tester);
    expect(find.text('散步'), findsNothing);
    expect(api.refreshes, 2);
    expect(api.homeReads, 0);
  });

  testWidgets('练习冲突核对中连续退出，重开只等待原来那一次读取', (tester) async {
    final api = _Api()..goalUnavailable = true;
    final reading = Completer<void>();
    await _show(
      tester,
      api,
      fromHome: true,
      sync: PracticeSync(),
      onRefresh: () => reading.future,
      refreshedDay: () => CompanionDay({
        ..._today,
        'day': _day.date,
        'goals': [
          {'id': 2, 'title': '放松一下', 'visible': false, 'paused': true},
          {'id': 4, 'title': '散步', 'visible': true},
        ],
      }),
    );
    await _writeNote(tester);
    await _tap(tester, '放松一下');
    await _tap(tester, '记录这次练习');
    expect(find.text('正在加载今天…'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await _reopenLibrary(tester);
    expect(find.text('正在同步小事进度…'), findsOneWidget);
    reading.complete();
    await tester.pumpAndSettle();
    await _writeNote(tester);
    expect(find.text('放松一下'), findsNothing);
    expect(find.text('散步'), findsOneWidget);
    expect(api.refreshes, 1);
    expect(api.homeReads, 0);
    expect(api.writes, hasLength(1));
  });

  for (final other in [true, false]) {
    testWidgets('练习冲突核对发现${other ? "换了伙伴" : "进度字段失效"}，拒绝旧目标且不重复读', (
      tester,
    ) async {
      final api = _Api()..goalUnavailable = true;
      final snapshot = {..._day.home, 'adopted': true};
      if (other) {
        snapshot['companion_id'] = 'other';
      } else {
        snapshot.remove('coat');
      }
      await _show(tester, api, refreshedDay: () => CompanionDay(snapshot));
      await _writeNote(tester);
      await _tap(tester, '放松一下');
      await _tap(tester, '记录这次练习');
      expect(find.textContaining('小猪已变更'), findsOneWidget);
      expect(find.text('随手记录'), findsNothing);
      expect(api.refreshes, 1);
      expect(api.homeReads, 0);
      expect(api.writes, hasLength(1));
    });
  }

  testWidgets('练习更换已失效的小事后提交超时，隐藏旧提示并沿用编号重试', (tester) async {
    final api = _Api()..goalUnavailable = true;
    final (sounds, haptics) = _captureFeedback(tester);
    await _show(
      tester,
      api,
      feedback: true,
      refreshedDay: () => CompanionDay({
        ..._today,
        'day': _day.date,
        'goals': [
          {'id': 4, 'title': '散步', 'visible': true, 'done': api.refreshes > 1},
        ],
      }),
    );
    await _writeNote(tester);
    await _tap(tester, '放松一下');
    await _tap(tester, '记录这次练习');
    expect(find.textContaining('可以重新选择'), findsOneWidget);
    api
      ..goalUnavailable = false
      ..fail = true;
    await _tap(tester, '散步');
    await _tap(tester, '记录这次练习');
    expect(find.text('重试记录'), findsOneWidget);
    expect(find.textContaining('暂时无法确认是否已记录'), findsOneWidget);
    expect(find.textContaining('还没有记录'), findsNothing);
    expect(find.textContaining('可以重新选择'), findsNothing);
    expect(find.textContaining('顺便给一件小事打卡'), findsNothing);
    expect(
      tester.getSemantics(find.text('散步')),
      isSemantics(isSelected: true, isEnabled: false),
    );
    expect(api.writes.last, {...api.writes.first, 'goal_id': 4});
    api
      ..fail = false
      ..response = (Completer<Json>()..complete({'advanced': false}));
    await _tap(tester, '重试记录');
    expect(api.writes, hasLength(3));
    expect(api.writes.last, api.writes[1]);
    expect(api.refreshes, 2);
    expect(sounds, isEmpty);
    expect(haptics, isEmpty);
    await _writeNote(tester);
    expect(find.text('散步'), findsNothing);
  });

  for (final (stage, lateConflict, changedCompanion) in [
    ('等待提交', true, false),
    ('等待刷新', false, false),
    ('更换伙伴', true, true),
  ]) {
    testWidgets('练习进度核对时重开，旧库退场前收到跨天结果，$stage', (tester) async {
      final api = _Api()..response = Completer<Json>();
      final reading = Completer<void>();
      var snapshots = 0;
      await _show(
        tester,
        api,
        fromHome: true,
        sync: PracticeSync(),
        onRefresh: () => reading.future,
        refreshedDay: () {
          snapshots++;
          return CompanionDay({
            ..._today,
            if (changedCompanion) 'companion_id': 'other',
          });
        },
      );
      final oldLibrary = tester.state(find.byType(PracticeLibrary));
      final navigator = Navigator.of(oldLibrary.context);
      await _writeNote(tester);
      await _tap(tester, '记录这次练习');
      void reject() {
        final request = RequestOptions(path: '/practices');
        api.response!.completeError(
          DioException.badResponse(
            statusCode: 409,
            requestOptions: request,
            response: Response(requestOptions: request, statusCode: 409),
          ),
        );
      }

      if (!lateConflict) {
        reject();
        await tester.pump();
      }
      navigator.pop();
      await tester.pump();
      navigator.pop();
      await tester.pump();
      unawaited(navigator.pushNamed<void>('/library'));
      await tester.pump();
      expect(
        find.byType(PracticeLibrary, skipOffstage: false),
        findsNWidgets(2),
      );
      expect(api.refreshes, lateConflict ? 0 : 1);
      if (lateConflict) {
        reject();
        await tester.pump();
      }
      expect(api.refreshes, 1);
      reading.complete();
      await tester.pump();
      expect(oldLibrary.mounted, isTrue);
      await tester.pumpAndSettle();
      if (changedCompanion) {
        expect(find.textContaining('小猪已变更'), findsOneWidget);
        expect(find.text('随手记录'), findsNothing);
      } else {
        expect(find.textContaining('日期已更新'), findsNothing);
        await _writeNote(tester);
        expect(find.text('散步'), findsOneWidget);
      }
      expect(snapshots, 1);
      expect(api.refreshes, 1);
      expect(api.homeReads, 0);
      expect(api.writes, hasLength(1));
    });
  }

  testWidgets('练习进度核对时退出，新日已确认后切回原时区，普通跨天仍需重开', (tester) async {
    final api = _Api()..serverDay = _today['day'];
    final sync = PracticeSync();
    final read = Completer<void>();
    await _show(
      tester,
      api,
      fromHome: true,
      sync: sync,
      onRefresh: () => read.future,
      refreshedDay: () => const CompanionDay(_today),
    );
    await _writeNote(tester);
    await _tap(tester, '记录这次练习');
    for (var i = 0; i < 2; i++) {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
    read.complete();
    await tester.pumpAndSettle();
    final navigator = Navigator.of(tester.element(find.text('今天')));
    Future<void> open(CompanionDay initial, {Completer<void>? loading}) async {
      unawaited(
        navigator.push(
          MaterialPageRoute<void>(
            builder: (_) => PracticeLibrary(
              day: initial,
              sync: sync,
              onRefresh: () async {},
              pendingHome: () =>
                  loading?.isCompleted == false ? loading?.future : null,
              refreshedDay: () => const CompanionDay(_today),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await open(const CompanionDay(_today));
    expect(find.text('随手记录'), findsOneWidget);
    navigator.pop();
    await tester.pumpAndSettle();
    final passive = Completer<void>();
    await open(_day, loading: passive);
    expect(find.text('正在同步小事进度…'), findsOneWidget);
    passive.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('日期已更新'), findsOneWidget);
    expect(api.writes, hasLength(1));
    expect(api.refreshes, 1);
  });

  for (final reloaded in [false, true]) {
    testWidgets('练习进度核对时排除旧版标为可见、未完成的已补记小事，冲突后读取 $reloaded', (tester) async {
      final api = _Api()..goalUnavailable = reloaded;
      final snapshot = CompanionDay({
        ..._today,
        'day': _day.date,
        'goals': [
          {
            'id': 2,
            'title': '放松一下',
            'visible': true,
            'done': false,
            'backfilled': true,
            'count': 0,
            'target': 3,
          },
          if (!reloaded) {'id': 4, 'title': '散步', 'visible': true},
        ],
      });
      await _show(
        tester,
        api,
        day: reloaded ? _day : snapshot,
        refreshedDay: () => snapshot,
      );
      await _writeNote(tester);
      if (reloaded) {
        await _tap(tester, '放松一下');
        await _tap(tester, '记录这次练习');
        api.goalUnavailable = false;
      }
      expect(find.text('放松一下'), findsNothing);
      if (reloaded) {
        expect(find.text('不关联'), findsNothing);
        expect(find.textContaining('可以重新选择'), findsNothing);
        expect(find.textContaining('只记录这次练习'), findsOneWidget);
      } else {
        await _tap(tester, '散步');
      }
      await _tap(tester, '记录这次练习');
      expect(api.writes.last['goal_id'], reloaded ? null : 4);
      expect(api.writes, hasLength(reloaded ? 2 : 1));
    });
  }

  testWidgets('练习同日冲突已核对，之后的普通跨天仍需重开练习库', (tester) async {
    final api = _Api()..goalUnavailable = true;
    await _show(
      tester,
      api,
      sync: PracticeSync(),
      refreshedDay: () =>
          CompanionDay({..._today, if (api.refreshes == 1) 'day': _day.date}),
    );
    await _writeNote(tester);
    await _tap(tester, '放松一下');
    await _tap(tester, '记录这次练习');
    await _tap(tester, '不记录，返回');
    api.goalUnavailable = false;
    await _writeNote(tester);
    await _tap(tester, '记录这次练习');
    expect(find.textContaining('日期已更新'), findsOneWidget);
    expect(find.text('随手记录'), findsNothing);
    expect(api.writes, hasLength(2));
    expect(api.refreshes, 2);
  });

  for (final beforeFrame in [true, false]) {
    testWidgets('练习库接回跨天核对，${beforeFrame ? "首帧前完成" : "先离线练习再读取"}', (
      tester,
    ) async {
      final api = _Api()..serverDay = _today['day'];
      final reading = Completer<void>();
      await _show(
        tester,
        api,
        fromHome: true,
        sync: PracticeSync(),
        onRefresh: () async {
          if (api.refreshes == 1) await reading.future;
        },
        refreshedDay: () => const CompanionDay(_today),
      );
      await _writeNote(tester);
      await _tap(tester, '记录这次练习');
      expect(find.text('正在加载今天…'), findsOneWidget);
      for (var i = 0; i < 2; i++) {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }
      final navigator = Navigator.of(tester.element(find.text('今天')));
      unawaited(navigator.pushNamed<void>('/library'));
      if (beforeFrame) {
        reading.complete();
        await tester.idle();
        await tester.pumpAndSettle();
      } else {
        await tester.pumpAndSettle();
        expect(find.text('正在同步小事进度…'), findsOneWidget);
        reading.completeError(TimeoutException('断线'));
        await tester.pumpAndSettle();
        await _writeNote(tester);
        expect(find.text('不关联'), findsNothing);
        expect(find.text('散步'), findsNothing);
        await _tap(tester, '不记录，返回');
        await _tap(tester, '重新加载进度');
      }
      expect(find.textContaining('重新打开练习库'), findsNothing);
      await _writeNote(tester);
      expect(find.text('散步'), findsOneWidget);
      expect(api.writes, hasLength(1));
      expect(api.refreshes, beforeFrame ? 1 : 2);
      expect(api.homeReads, 0);
    });
  }

  testWidgets('同一天另一台设备暂停了目标，练习可以不关联重试', (tester) async {
    final api = _Api()
      ..goalUnavailable = true
      ..snapshot = {
        ..._today,
        'day': _day.date,
        'goals': [
          {'id': 2, 'title': '放松一下', 'visible': false, 'paused': true},
        ],
      };
    await _show(tester, api);
    await _writeNote(tester);
    await _tap(tester, '放松一下');
    await _tap(tester, '记录这次练习');
    expect(find.textContaining('关联的小事已更新'), findsOneWidget);
    expect(find.text('放松一下'), findsNothing);
    api.goalUnavailable = false;
    await _tap(tester, '记录这次练习');
    expect(api.writes.last, {
      'kind': 'note',
      'submission_id': api.writes.first['submission_id'],
    });
    expect(find.text('练习已记录'), findsOneWidget);
  });

  testWidgets('午夜前开始专注，跨天后确认新日期、重选小事并更新练习库计数', (tester) async {
    var time = DateTime(2026, 12, 23, 23, 59);
    final api = _Api();
    await _show(tester, api, now: () => time);
    await _tap(tester, '专注计时');
    await _tap(tester, '开始练习');
    time = time.add(const Duration(minutes: 5));
    api.serverDay = _today['day'];
    await tester.pump(const Duration(seconds: 1));
    await _tap(tester, '放松一下');
    await _tap(tester, '记录这次练习');
    expect(api.dates, [_day.date]);
    expect(find.textContaining('2026-12-24'), findsOneWidget);
    expect(
      tester.getSemantics(find.text('不关联')),
      isSemantics(isSelected: true),
    );
    expect(find.text('早睡'), findsNothing);
    await _tap(tester, '散步');
    await _tap(tester, '记录到今天');
    expect(api.dates, [_day.date, _today['day']]);
    expect(api.writes.last, {...api.writes.first, 'goal_id': 4});
    expect(api.refreshes, 1);
    await _writeNote(tester);
    expect(find.text('散步'), findsNothing);
    expect(find.text('放松一下'), findsOneWidget);
    await _tap(tester, '记录这次练习');
    expect(api.dates.last, _today['day']);
    expect(
      api.writes.last['submission_id'],
      isNot(api.writes.first['submission_id']),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('超时后跨天可不关联，原编号若已入账就返回刷新，不再反复提交', (tester) async {
    final api = _Api()..fail = true;
    await _show(tester, api);
    await _writeNote(tester);
    await _tap(tester, '放松一下');
    await _tap(tester, '记录这次练习');
    api
      ..fail = false
      ..serverDay = _today['day']
      ..alreadySaved = true;
    await _tap(tester, '重试记录');
    expect(api.writes.last, api.writes.first);
    await _tap(tester, '记录到今天');
    expect(api.dates, [_day.date, _day.date, _today['day']]);
    expect(api.writes.last, {
      'kind': 'note',
      'submission_id': api.writes.first['submission_id'],
    });
    expect(find.text('练习库'), findsOneWidget);
    expect(find.textContaining('可能已记录'), findsOneWidget);
    expect(find.text('重试记录'), findsNothing);
    expect(api.refreshes, 1);
  });

  testWidgets('读取今天失败只重试读取，清除昨天的打卡计数，取消后练习库保留今天', (tester) async {
    final api = _Api();
    await _show(tester, api);
    await _writeNote(tester);
    await _tap(tester, '放松一下');
    await _tap(tester, '记录这次练习');
    await _writeNote(tester);
    expect(find.text('放松一下'), findsNothing);
    api
      ..serverDay = _today['day']
      ..reading = Completer<Json>();
    await _tap(tester, '记录这次练习');
    api.reading!.completeError(TimeoutException('读取超时'));
    await tester.pumpAndSettle();
    api.reading = null;
    await _tap(tester, '重新加载今天');
    expect(find.text('放松一下'), findsOneWidget);
    expect(find.text('记录到今天'), findsOneWidget);
    await _tap(tester, '不记录，返回');
    expect(api.dates, [_day.date, _day.date]);
    expect(api.refreshes, 1);
    await _writeNote(tester);
    expect(find.text('散步'), findsOneWidget);
    await _tap(tester, '记录这次练习');
    expect(api.dates.last, _today['day']);
    expect(api.writes.last.keys, unorderedEquals(['kind', 'submission_id']));
  });

  for (final adopted in [true, false]) {
    testWidgets('刷新时${adopted ? "小猪已更换" : "未领养"}，不能把练习记入另一个空间', (tester) async {
      final api = _Api()
        ..serverDay = _today['day']
        ..snapshot = adopted
            ? {..._today, 'companion_id': 'other'}
            : {'adopted': false};
      await _show(tester, api);
      await _writeNote(tester);
      await _tap(tester, '记录这次练习');
      expect(find.text('记录到今天'), findsNothing);
      expect(find.text('重试记录'), findsNothing);
      expect(find.text('专注计时'), findsNothing);
      expect(api.dates, [_day.date]);
      expect(api.refreshes, 1);
    });
  }

  testWidgets('跨日读取今天期间换号，旧练习不可再提交', (tester) async {
    final api = _Api()
      ..serverDay = _today['day']
      ..reading = Completer<Json>();
    await _show(tester, api);
    await _writeNote(tester);
    await _tap(tester, '记录这次练习');
    expect(find.text('正在加载今天…'), findsOneWidget);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold)),
    );
    await container.read(authProvider.notifier).login('13800000002', '123456');
    api.reading!.complete(_today);
    await tester.pumpAndSettle();
    expect(find.text('账号已切换，请重新打开练习库。'), findsOneWidget);
    expect(find.text('记录到今天'), findsNothing);
    expect(api.dates, [_day.date]);
    expect(api.refreshes, 0);
  });

  testWidgets('账号更换后旧练习内容不可见，也不能提交', (tester) async {
    final api = _Api();
    await _show(tester, api);
    await _tap(tester, '感谢练习');
    await tester.enterText(find.byType(TextField), '旧账号的感谢内容');
    final container = ProviderScope.containerOf(
      tester.element(find.byType(TextField)),
    );
    await container.read(authProvider.notifier).login('13800000002', '123456');
    await tester.pumpAndSettle();
    expect(find.text('旧账号的感谢内容'), findsNothing);
    expect(find.text('写好了'), findsNothing);
    expect(find.text('账号已切换，请重新打开练习库。'), findsOneWidget);
    expect(api.writes, isEmpty);
  });
  testWidgets('随手记录切后台遮住正文。重试保留关联目标和本次编号，不发正文', (tester) async {
    final api = _Api()..fail = true;
    await _show(tester, api);
    await _tap(tester, '随手记录');
    await tester.enterText(find.byType(TextField), '仅此刻可见的私密文字');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(find.text('仅此刻可见的私密文字'), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('仅此刻可见的私密文字'), findsOneWidget);
    await _tap(tester, '写好了');
    expect(api.writes, isEmpty);
    expect(find.text('喝水'), findsNothing);
    expect(find.text('打扫'), findsNothing);
    await _tap(tester, '放松一下');
    await _tap(tester, '记录这次练习');
    expect(
      api.writes.single.keys,
      unorderedEquals(['kind', 'submission_id', 'goal_id']),
    );
    expect(api.writes.single['goal_id'], 2);
    expect(api.writes.single['kind'], 'note');
    expect(
      api.writes.single['submission_id'],
      matches(RegExp('^[a-f0-9]{32}\$')),
    );
    expect(api.refreshes, 0);
    api.fail = false;
    await _tap(tester, '重试记录');
    expect(api.writes, hasLength(2));
    expect(api.writes.last, api.writes.first);
    expect(api.refreshes, 1);
    expect(find.text('记录这次练习'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('计时包含经过的后台时间，排除暂停，不自动提交', (tester) async {
    var time = DateTime.utc(2026, 12, 23, 11);
    final api = _Api();
    await _show(tester, api, now: () => time);
    await _tap(tester, '专注计时');
    await _tap(tester, '1 分钟');
    await _tap(tester, '开始练习');
    time = time.add(const Duration(seconds: 7));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('00:53'), findsOneWidget);
    await _tap(tester, '暂停');
    time = time.add(const Duration(minutes: 2));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('00:53'), findsOneWidget);
    await _tap(tester, '继续');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    time = time.add(const Duration(seconds: 30));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.text('00:23'), findsOneWidget);
    time = time.add(const Duration(seconds: 23));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('记录这次练习'), findsOneWidget);
    expect(api.writes, isEmpty);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(api.refreshes, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('呼吸、舒展和感谢可以随时退出，提交中连点或离开不重复写入', (tester) async {
    final api = _Api()..response = Completer<Json>();
    await _show(tester, api);
    for (final label in ['呼吸练习', '舒展练习']) {
      await _tap(tester, label);
      await _tap(tester, '开始练习');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
    expect(api.writes, isEmpty);
    await _tap(tester, '感谢练习');
    await tester.enterText(find.byType(TextField), '谢谢你');
    await _tap(tester, '写好了');
    final button = find.text('记录这次练习');
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.tap(button);
    await tester.pump();
    expect(api.writes, hasLength(1));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    api.response!.complete({'ok': true});
    await tester.pumpAndSettle();
    expect(find.text('练习库'), findsOneWidget);
    expect(api.refreshes, 0);
    expect(tester.takeException(), isNull);
  });
}
