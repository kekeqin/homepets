import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/screens/home/delete_account_dialog.dart';
import 'package:pickstarpet/screens/personal/personal_dialogs.dart';
import 'package:pickstarpet/screens/personal/companion_day.dart';
import 'package:pickstarpet/screens/personal/practice_garden.dart';
import 'package:pickstarpet/screens/personal/personal_appearance.dart';
import 'package:pickstarpet/screens/personal/personal_theme.dart';
import 'package:pickstarpet/services/companion_routine.dart';

void main() {
  const enabled = CompanionRoutine(softNight: true);

  testWidgets('休息和起床时自动换纸色，已打开的页面和输入不丢失', (tester) async {
    var now = DateTime(2026, 12, 31, 21, 59, 59);
    await tester.pumpWidget(
      MaterialApp(
        home: PersonalAppearance(
          routine: enabled,
          now: () => now,
          child: const Scaffold(body: TextField()),
        ),
      ),
    );
    final field = find.byType(TextField);
    Color color() => Theme.of(tester.element(field)).scaffoldBackgroundColor;
    expect(color(), PersonalPalette.paper);
    await tester.enterText(field, '明早散步');
    now = DateTime(2026, 12, 31, 22);
    await tester.pump(const Duration(seconds: 1));
    expect(color(), const PersonalSurfaces(softNight: true).paper);
    now = DateTime(2027, 1, 1, 7);
    await tester.pump(const Duration(hours: 9));
    expect(color(), PersonalPalette.paper);
    expect(find.text('明早散步'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  for (final verify in [false, true]) {
    testWidgets('根导航上已打开的${verify ? '验证码' : '注销确认'}跟随作息且保留输入', (tester) async {
      var now = DateTime(2026, 12, 31, 21, 59, 50);
      await tester.pumpWidget(
        MaterialApp(
          home: PersonalAppearance(
            routine: enabled,
            now: () => now,
            child: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () {
                    if (verify) {
                      askText(context, '短信验证码', oneTimeCode: true);
                    } else {
                      showDeleteAccountDialog(
                        context,
                        expectedPublicId: 'DEMO91',
                        personal: true,
                      );
                    }
                  },
                  child: const Text('打开'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      final input = find.byType(TextFormField);
      await tester.enterText(input, '123');
      bool night() => PersonalSurfaces.of(tester.element(input)).softNight;
      expect(night(), isFalse);
      now = DateTime(2026, 12, 31, 22);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(night(), isTrue);
      expect(find.text('123'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      now = DateTime(2027, 1, 1, 7);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(night(), isFalse);
      expect(find.text('123'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(input, findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('换作息、从后台回到日间和关闭柔光时按当前时间重算', (tester) async {
    var now = DateTime(2026, 12, 31, 13);
    Widget home(CompanionRoutine? settings) => MaterialApp(
      home: PersonalAppearance(
        routine: settings,
        now: () => now,
        child: const Scaffold(body: Text('今天')),
      ),
    );
    bool soft() =>
        PersonalSurfaces.of(tester.element(find.text('今天'))).softNight;
    await tester.pumpWidget(home(enabled));
    expect(soft(), isFalse);
    const nap = CompanionRoutine(softNight: true, bed: 720, wake: 840);
    await tester.pumpWidget(home(nap));
    expect(soft(), isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    now = DateTime(2026, 12, 31, 15);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(soft(), isFalse);
    now = DateTime(2026, 12, 31, 23);
    await tester.pumpWidget(home(enabled));
    expect(soft(), isTrue);
    await tester.pumpWidget(home(const CompanionRoutine()));
    expect(soft(), isFalse);
    await tester.pumpWidget(home(null));
    expect(soft(), isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('练习中跨入柔光时间只重绘荷塘，节拍位置和动作保持不变', (tester) async {
    var now = DateTime(2026, 12, 31, 21, 59, 59);
    await tester.pumpWidget(
      MaterialApp(
        home: PersonalAppearance(
          routine: enabled,
          now: () => now,
          child: Center(
            child: SizedBox(
              width: 300,
              height: 180,
              child: PracticeGarden(
                day: CompanionDay.practicePreview(),
                elapsed: const Duration(seconds: 2),
                paused: true,
              ),
            ),
          ),
        ),
      ),
    );
    final canvas = find
        .descendant(
          of: find.byType(PracticeGarden),
          matching: find.byType(CustomPaint),
        )
        .first;
    final daytime = tester.widget<CustomPaint>(canvas).painter!;
    final ring = find.byKey(const ValueKey('practice-breath-ring'));
    final before = tester.getRect(ring);
    now = DateTime(2026, 12, 31, 22);
    await tester.pump(const Duration(seconds: 1));
    final night = tester.widget<CustomPaint>(canvas).painter!;
    expect(night.shouldRepaint(daytime), isTrue);
    expect(night.shouldRepaint(night), isFalse);
    expect(tester.getRect(ring), before);
    await tester.pumpWidget(const SizedBox());
  });

  test('暖灰卡片的相对亮度下降，文字、主要操作和边界仍可辨认', () {
    const night = PersonalSurfaces(softNight: true);
    double ratio(Color dark, Color light) =>
        (light.computeLuminance() + 0.05) / (dark.computeLuminance() + 0.05);
    expect(night.surface.computeLuminance(), lessThan(0.78));
    expect(night.paper.computeLuminance(), lessThan(0.68));
    for (final background in [
      night.paper,
      night.surface,
      night.sage,
      night.honey,
    ]) {
      for (final foreground in [
        night.ink,
        night.muted,
        night.pine,
        night.amber,
      ]) {
        expect(ratio(foreground, background), greaterThanOrEqualTo(4.5));
      }
    }
    expect(ratio(night.fieldOutline, night.paper), greaterThanOrEqualTo(3));
    expect(ratio(night.pine, Colors.white), greaterThanOrEqualTo(4.5));
  });
}
