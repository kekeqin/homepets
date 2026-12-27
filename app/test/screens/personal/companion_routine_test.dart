import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/services/companion_routine.dart';
import 'package:pickstarpet/screens/personal/routine_settings.dart';
import 'package:pickstarpet/screens/personal/personal_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('跨午夜、白天补觉和分界时刻都按设备时区计算', () {
    const normal = CompanionRoutine();
    bool resting(int hour, [int minute = 0]) =>
        normal.restingAt(DateTime(2026, 12, 28, hour, minute));
    expect(resting(21, 59), isFalse);
    expect(resting(22), isTrue);
    expect(resting(0), isTrue);
    expect(resting(6, 59), isTrue);
    expect(resting(7), isFalse);
    const late = CompanionRoutine(wake: 14 * 60, bed: 7 * 60 + 30);
    expect(late.restingAt(DateTime(2026, 12, 28, 7, 29)), isFalse);
    expect(late.restingAt(DateTime(2026, 12, 28, 7, 30)), isTrue);
    expect(late.restingAt(DateTime(2026, 12, 28, 14)), isFalse);
  });

  test('换账号不带走本机偏好，损坏的时间不会让小猪一直休息', () async {
    const personal = CompanionRoutine(
      wake: 13,
      bed: 1195,
      sound: true,
      reducedMotion: true,
      showStreak: false,
    );
    expect(await personal.save(4), isTrue);
    final saved = await CompanionRoutine.load(4);
    expect(saved.wake, 13);
    expect(saved.bed, 1195);
    expect(saved.reducedMotion, isTrue);
    expect(saved.sound, isTrue);
    expect(saved.showStreak, isFalse);
    expect((await CompanionRoutine.load(5)).showStreak, isTrue);
    expect((await CompanionRoutine.load(5)).sound, isFalse);
    expect(await const CompanionRoutine(wake: 3, bed: 3).save(4), isFalse);
    expect((await CompanionRoutine.load(4)).wake, 13);
    SharedPreferences.setMockInitialValues({
      'companion_routine_4': '{"bed":3030}',
    });
    expect((await CompanionRoutine.load(4)).bed, 22 * 60);
  });

  testWidgets('小屏大字下调整触感和连续到访显示，返回时得到选择', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    CompanionRoutine? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: personalTheme(ThemeData()),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.7)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              child: const Text('打开'),
              onPressed: () async {
                result = await Navigator.of(context).push<CompanionRoutine>(
                  MaterialPageRoute(
                    builder: (_) =>
                        const RoutineSettings(initial: CompanionRoutine()),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    for (final label in ['打卡触感', '显示连续到访', '保存']) {
      await tester.ensureVisible(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    expect(result?.haptics, isTrue);
    expect(result?.showStreak, isFalse);
    expect(result?.sound, isFalse);
    expect(tester.takeException(), isNull);
  });
}
