import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/providers/auth_provider.dart';
import 'package:pickstarpet/screens/personal/companion_day.dart';
import 'package:pickstarpet/screens/personal/personal_theme.dart';
import 'package:pickstarpet/screens/personal/piglet.dart';
import 'package:pickstarpet/screens/personal/practice_garden.dart';
import 'package:pickstarpet/screens/personal/practice_session.dart';
import 'package:pickstarpet/services/auth_service.dart';
import 'package:pickstarpet/services/personal_service.dart';

class _Account extends Fake implements AuthService {
  @override
  Future<String?> getSavedToken() async => null;
}

class _Api extends Fake implements PersonalService {
  final attempts = <Json>[];

  @override
  Future<Json> postInSpace(
    String companionId,
    String path, {
    String? day,
    Json? data,
  }) async {
    attempts.add({...data!});
    throw TimeoutException('连接超时');
  }
}

class _Practice {
  _Practice(this.tester);

  final WidgetTester tester;
  final api = _Api();
  var time = DateTime(2026, 12, 31, 12);
  final ring = find.byKey(const ValueKey('practice-breath-ring'));

  Future<void> start({
    PracticeKind kind = PracticeKind.breathing,
    bool reduce = true,
    bool offline = false,
    Size size = const Size(390, 844),
    double scale = 1,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authServiceProvider.overrideWithValue(_Account()),
          personalServiceProvider.overrideWithValue(api),
        ],
        child: MaterialApp(
          theme: personalTheme(ThemeData()),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              disableAnimations: reduce,
              textScaler: TextScaler.linear(scale),
            ),
            child: child!,
          ),
          home: PracticeSession(
            day: offline
                ? CompanionDay.practicePreview()
                : const CompanionDay({
                    'day': '2026-12-31',
                    'companion_id': 'p',
                    'coat': 'rose',
                    'name': '团团',
                    'goals': [
                      {'id': 2, 'title': '深呼吸', 'visible': true},
                    ],
                  }),
            kind: kind,
            owner: null,
            credited: const {},
            onReload: (_) {},
            now: () => time,
          ),
        ),
      ),
    );
    await tester.pump();
    await tap('开始练习');
  }

  Future<void> tap(String text) async {
    final target = find.text(text);
    await tester.ensureVisible(target);
    await tester.pump();
    await tester.tap(target);
    await tester.pump();
    await tester.pump();
  }

  Future<void> elapse(int milliseconds) async {
    final delta = Duration(milliseconds: milliseconds);
    time = time.add(delta);
    await tester.pump(delta);
    await tester.pump();
  }

  double ringSize() {
    final bounds = tester.getRect(find.byType(PracticeGarden));
    final band = tester.getRect(ring);
    expect(band.width, closeTo(band.height, .001));
    expect(bounds.deflate(2).contains(band.topLeft), isTrue);
    expect(bounds.deflate(2).contains(band.bottomRight), isTrue);
    expect(tester.widget<Piglet>(find.byType(Piglet)).sleeping, isFalse);
    return band.width;
  }
}

void main() {
  testWidgets('提前结束按触摸时刻计时，继续会保留毫秒且不带入旧关联', (tester) async {
    final session = _Practice(tester);
    await session.start();
    session.time = session.time.add(const Duration(milliseconds: 1830));
    await session.tap('结束练习');
    expect(find.textContaining('陪你练了 1 秒'), findsOneWidget);
    expect(find.textContaining('做完了'), findsNothing);
    expect(find.text('不记录，返回'), findsOneWidget);
    await session.tap('深呼吸');
    await session.elapse(10000);
    await session.tap('继续练习');
    expect(find.text('00:31'), findsOneWidget);
    await session.elapse(400);
    await session.tap('暂停');
    await session.elapse(12000);
    await session.tap('结束练习');
    expect(find.textContaining('陪你练了 2 秒'), findsOneWidget);
    expect(
      tester.getSemantics(find.text('不关联')),
      isSemantics(isSelected: true),
    );
    expect(session.api.attempts, isEmpty);
    await session.tap('记录这次练习');
    expect(find.text('重试记录'), findsOneWidget);
    expect(find.text('继续练习'), findsNothing);
    expect(
      session.api.attempts.single.keys,
      unorderedEquals(['kind', 'submission_id']),
    );
  });

  testWidgets('到点后再回前台仅记录设定时长，不多算也不自动提交', (tester) async {
    final session = _Practice(tester);
    await session.start(kind: PracticeKind.focus);
    await session.elapse(71000);
    await session.tap('结束练习');
    expect(find.textContaining('陪你练了 1 分 11 秒'), findsOneWidget);
    await session.tap('继续练习');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await session.elapse(300000);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.textContaining('陪你练了 5 分钟'), findsOneWidget);
    expect(find.text('继续练习'), findsNothing);
    expect(find.text('记录这次练习'), findsOneWidget);
    expect(session.api.attempts, isEmpty);
  });

  testWidgets('离线刚点开始就结束，说明不到一秒，可继续也可离开', (tester) async {
    final session = _Practice(tester);
    await session.start(offline: true, size: const Size(320, 568), scale: 1.8);
    await session.tap('结束练习');
    expect(find.textContaining('不到 1 秒'), findsOneWidget);
    expect(find.text('继续练习'), findsOneWidget);
    expect(find.text('返回练习库'), findsOneWidget);
    expect(find.text('记录这次练习'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('呼吸跟随节拍，圆环两端完整可见，暂停冻结，继续保留节拍', (tester) async {
    final session = _Practice(tester);
    await session.start(reduce: false);
    final low = session.ringSize();
    await session.elapse(2000);
    final middle = session.ringSize();
    expect(middle, greaterThan(low));
    await session.tap('暂停');
    await session.elapse(6000);
    expect(session.ringSize(), closeTo(middle, 1));
    await session.tap('继续');
    await session.elapse(2000);
    expect(find.text('慢慢呼气'), findsOneWidget);
    expect(session.ringSize(), greaterThan(middle));
    await session.elapse(4000);
    expect(find.text('轻轻吸气'), findsOneWidget);
    expect(session.ringSize(), closeTo(low, 1));
  });

  testWidgets('减弱动态时圆环不放大，每一轮都有文字，第四轮结束收起节拍', (tester) async {
    final session = _Practice(tester);
    await session.start(size: const Size(320, 568), scale: 1.6);
    final size = session.ringSize();
    for (var round = 1; round <= 4; round++) {
      expect(find.text('第 $round / 4 轮'), findsOneWidget);
      expect(find.text('轻轻吸气'), findsOneWidget);
      await session.elapse(4000);
      expect(find.text('慢慢呼气'), findsOneWidget);
      expect(session.ringSize(), size);
      await session.elapse(4000);
    }
    expect(find.textContaining('陪你练了 32 秒'), findsOneWidget);
    expect(find.text('继续练习'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('横屏舒展看到小猪与暂停按钮，三步姿势与提示同步', (tester) async {
    final session = _Practice(tester);
    await session.start(kind: PracticeKind.stretch, size: const Size(844, 390));
    for (final (i, label) in ['让肩膀自然垂下', '轻轻张开手指', '松开双手，放在腿上'].indexed) {
      expect(find.text(label), findsOneWidget);
      expect(find.text('第 ${i + 1} / 3 步'), findsOneWidget);
      final pose = tester.widget<Piglet>(find.byType(Piglet));
      expect(
        pose.exercise,
        [PigletExercise.shoulders, PigletExercise.open, PigletExercise.rest][i],
      );
      expect(find.text('暂停').hitTestable(), findsOneWidget);
      expect(tester.getTopLeft(find.byType(Piglet)).dy, greaterThan(0));
      await session.elapse(10000);
    }
    expect(find.textContaining('陪你练了 30 秒'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final (size, scale) in [
    (const Size(320, 568), 1.6),
    (const Size(844, 390), 1.0),
  ]) {
    testWidgets('$size 提前结束，可直接继续、保存或退出本次练习', (tester) async {
      tester.view.padding = const FakeViewPadding(top: 30, bottom: 20);
      tester.view.viewPadding = tester.view.padding;
      final session = _Practice(tester);
      await session.start(size: size, scale: scale);
      await session.elapse(12000);
      await session.tap('结束练习');
      expect(find.textContaining('陪你练了 12 秒').hitTestable(), findsOneWidget);
      expect(find.text('继续练习').hitTestable(), findsOneWidget);
      expect(find.text('记录这次练习').hitTestable(), findsOneWidget);
      expect(find.text('不记录，返回').hitTestable(), findsOneWidget);
      for (final label in ['继续练习', '记录这次练习', '不记录，返回']) {
        expect(
          tester.getBottomRight(find.text(label)).dy,
          lessThanOrEqualTo(size.height - 20),
        );
      }
    });
  }
}
