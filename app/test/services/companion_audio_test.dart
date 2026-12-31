import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/services/companion_audio.dart';
import 'package:pickstarpet/services/companion_routine.dart';

void main() {
  const channel = MethodChannel('pickstarpet/audio');
  late List<String> events;

  void listen(WidgetTester tester) {
    events = [];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      events.add('${call.method}/${call.arguments}');
      return null;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemSound.play' ||
          call.method == 'HapticFeedback.vibrate') {
        events.add(call.arguments.toString());
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });
  }

  testWidgets('每次只发一声，成长优先，互动和打卡的选择彼此独立', (tester) async {
    listen(tester);
    const results = CompanionRoutine(sound: true);
    CompanionAudio.prepare(true);
    await const CompanionRoutine(interactions: true, music: true).acknowledge();
    await results.acknowledge(partial: true);
    await results.acknowledge();
    await results.acknowledge(growth: true, partial: true);
    await const CompanionRoutine(haptics: true).acknowledge();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await const CompanionRoutine(haptics: true, sound: true).acknowledge();
    await CompanionAudio.play(CompanionCue.pet);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    CompanionAudio.prepare(false);
    await tester.pump();
    expect(events, [
      'prepare/true',
      'play/progress',
      'play/complete',
      'play/growth',
      'HapticFeedbackType.lightImpact',
      'prepare/false',
    ]);
  });

  testWidgets('旧客户端的打卡声仅降级一次，摸摸和摆放不额外响', (tester) async {
    listen(tester);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) async => throw MissingPluginException(),
    );
    await CompanionAudio.play(CompanionCue.pet);
    await CompanionAudio.play(CompanionCue.place);
    await const CompanionRoutine(sound: true).acknowledge();
    expect(events, ['SystemSoundType.click']);
  });

  testWidgets('主页重绘不重放，打开弹窗、路由被覆盖或进入后台时暂停，退出后不补播', (tester) async {
    listen(tester);
    final nav = GlobalKey<NavigatorState>();
    Future<void> render({bool enabled = true, bool visible = true}) async {
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: nav,
          home: TickerMode(
            enabled: visible,
            child: GardenMusic(
              enabled: enabled,
              child: Builder(
                builder: (context) => TextButton(
                  style: TextButton.styleFrom(enableFeedback: false),
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => const AlertDialog(title: Text('故事')),
                  ),
                  child: const Text('读一读'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await render(enabled: false);
    expect(events, isEmpty);
    await render();
    await render();
    expect(events, ['garden/true']);
    await tester.tap(find.text('读一读'));
    await tester.pumpAndSettle();
    expect(events, ['garden/true', 'garden/false']);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(events, hasLength(2));
    nav.currentState!.pop();
    await tester.pumpAndSettle();
    expect(events.last, 'garden/true');
    await render(visible: false);
    expect(events.last, 'garden/false');
    await render();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(events.last, 'garden/false');
    await render(enabled: false);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(events, [
      'garden/true',
      'garden/false',
      'garden/true',
      'garden/false',
      'garden/true',
      'garden/false',
    ]);
    await render();
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(events.skip(6), ['garden/true', 'garden/false']);
  });

  testWidgets('后台退出账号后先恢复生命周期，旧主页也不抢回音乐', (tester) async {
    listen(tester);
    Widget page(bool enabled) => MaterialApp(
      home: GardenMusic(enabled: enabled, child: const SizedBox()),
    );
    await tester.pumpWidget(page(true));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    CompanionAudio.resetGarden();
    // Session expiry can precede the frame that disposes the old navigator.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(page(true));
    expect(events, ['garden/true', 'garden/false', 'resetGarden/true']);
    await tester.pumpWidget(page(false));
    await tester.pumpWidget(page(true));
    expect(events.last, 'garden/true');
    await tester.pumpWidget(const SizedBox());
    expect(events.last, 'garden/false');
  });

  testWidgets('临时离开保留进度，关音乐或换账号清掉原曲位置及播放者', (tester) async {
    listen(tester);
    final previous = Object();
    final current = Object();
    CompanionAudio.garden(previous, true);
    CompanionAudio.garden(previous, false);
    CompanionAudio.garden(previous, true);
    CompanionAudio.resetGarden();
    CompanionAudio.garden(previous, false);
    CompanionAudio.garden(current, true);
    CompanionAudio.garden(previous, false);
    CompanionAudio.garden(current, false);
    CompanionAudio.resetGarden();
    await tester.pump();
    expect(events, [
      'garden/true',
      'garden/false',
      'garden/true',
      'garden/false',
      'resetGarden/true',
      'garden/true',
      'garden/false',
      'resetGarden/true',
    ]);
  });

  testWidgets('换账号后旧页面销毁不会关闭新页面的音乐', (tester) async {
    listen(tester);
    final older = Object();
    final current = Object();
    CompanionAudio.garden(older, true);
    CompanionAudio.garden(current, true);
    CompanionAudio.garden(older, false);
    CompanionAudio.garden(current, false);
    await tester.pump();
    expect(events, ['garden/true', 'garden/true', 'garden/false']);
  });
}
