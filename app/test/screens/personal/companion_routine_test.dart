import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/services/companion_routine.dart';
import 'package:pickstarpet/screens/personal/routine_settings.dart';
import 'package:pickstarpet/screens/personal/personal_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

// The platform cache changes before the write has been acknowledged.
class _FailedWrite extends Fake implements SharedPreferences {
  _FailedWrite(this.throws);

  final bool throws;
  bool disconnected = false;
  Completer<bool>? writing;
  bool keepsRejectedValue = false;
  String? cached;
  @override
  String? getString(String key) => cached;
  @override
  Future<bool> setString(String key, String value) async {
    cached = value;
    if (writing != null) return writing!.future;
    if (throws) throw StateError('write');
    return false;
  }

  @override
  Future<bool> remove(String key) async => false;

  @override
  Future<void> reload() async {
    if (disconnected) throw StateError('read');
    if (keepsRejectedValue) return;
    cached = '{"wake":480,"bed":1380,"music":false,"reducedMotion":true}';
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final throws in [true, false]) {
    test('偏好写入失败后不使用内存中的未保存开关，抛出异常 $throws', () async {
      final storage = _FailedWrite(throws)..disconnected = true;
      const changed = CompanionRoutine(music: true, sound: true);
      expect(await changed.save(42, storage: storage), isFalse);
      final offline = await CompanionRoutine.load(42, storage: storage);
      expect(offline.music, isFalse);
      expect(offline.sound, isFalse);
      storage.disconnected = false;
      final prior = await CompanionRoutine.load(42, storage: storage);
      expect(prior.music, isFalse);
      expect(prior.sound, isFalse);
      expect(prior.reducedMotion, isTrue);
      expect(prior.wake, 480);
    });
  }

  test('不改开关再次保存时，本机已有的有效偏好仍可使用', () async {
    const prior = CompanionRoutine(
      wake: 485,
      softNight: true,
      reducedMotion: true,
    );
    expect(await prior.save(41), isTrue);
    final device = await SharedPreferences.getInstance();
    final offline = _FailedWrite(false)
      ..cached = device.getString('companion_routine_41')
      ..keepsRejectedValue = true;
    expect(await prior.save(41, storage: offline), isTrue);
    final reloaded = await CompanionRoutine.load(41, storage: offline);
    expect(reloaded.wake, 485);
    expect(reloaded.softNight, isTrue);
    expect(reloaded.reducedMotion, isTrue);
  });

  test('先前被拒绝的相同内容仍须重新写入成功', () async {
    const draft = CompanionRoutine(sound: true, music: true);
    final device = _FailedWrite(false)..keepsRejectedValue = true;
    expect(await draft.save(45, storage: device), isFalse);
    expect(await draft.save(45, storage: device), isFalse);
    expect((await CompanionRoutine.load(45, storage: device)).sound, isFalse);
    device.writing = Completer<bool>()..complete(true);
    expect(await draft.save(45, storage: device), isTrue);
    expect((await CompanionRoutine.load(45, storage: device)).music, isTrue);
  });

  test('偏好尚未写完时，重新进入页面不能抢先读到草稿', () async {
    final storage = _FailedWrite(false)
      ..writing = Completer<bool>()
      ..keepsRejectedValue = true;
    final save = const CompanionRoutine(sound: true).save(44, storage: storage);
    final reading = CompanionRoutine.load(44, storage: storage);
    await Future<void>.delayed(Duration.zero);
    storage.writing!.complete(false);
    expect(await save, isFalse);
    expect((await reading).sound, isFalse);
  });

  test('原生缓存仍含写入失败的记录时，不会在下次登录意外出声', () async {
    for (final previous in [null, '{"wake":420,"bed":1320,"sound":false}']) {
      final storage = _FailedWrite(false)
        ..cached = previous
        ..keepsRejectedValue = true;
      const change = CompanionRoutine(music: true, sound: true, haptics: true);
      expect(await change.save(43, storage: storage), isFalse);
      for (var signIn = 0; signIn < 2; signIn++) {
        final settings = await CompanionRoutine.load(43, storage: storage);
        expect(settings.music, isFalse);
        expect(settings.sound, isFalse);
        expect(settings.haptics, isFalse);
      }
    }
  });

  testWidgets('夜间柔光默认关闭，选择时能预览再保存', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: const RoutineSettings(initial: CompanionRoutine())),
    );
    final tiles = tester.widgetList<SwitchListTile>(
      find.byType(SwitchListTile),
    );
    expect(tiles, isNotEmpty);
    expect(tiles.every((tile) => tile.enableFeedback == false), isTrue);
    final label = find.text('夜间柔光');
    expect(label, findsOneWidget);
    expect(find.text('夜间预览'), findsNothing);
    await tester.ensureVisible(label);
    await tester.tap(label);
    await tester.pumpAndSettle();
    expect(find.text('夜间预览'), findsOneWidget);
  });

  testWidgets('偏好保存中不重复提交，失败保留开关并允许重试', (tester) async {
    final attempts = <CompanionRoutine>[];
    final firstWrite = Completer<bool>();
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push<CompanionRoutine>(
              MaterialPageRoute(
                builder: (_) => RoutineSettings(
                  initial: const CompanionRoutine(music: true),
                  onSave: (draft) async {
                    attempts.add(draft);
                    if (attempts.length == 1) return firstWrite.future;
                    return true;
                  },
                ),
              ),
            ),
            child: const Text('打开'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('今天的背景音乐'));
    await tester.tap(find.text('今天的背景音乐'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.tap(find.text('保存'));
    await tester.pump();
    expect(find.text('保存中'), findsOneWidget);
    expect(attempts.single.music, isFalse);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('保存中'), findsOneWidget);
    firstWrite.complete(false);
    await tester.pumpAndSettle();
    expect(find.textContaining('偏好没有保存成功'), findsOneWidget);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('打开'), findsOneWidget);
    expect(attempts.map((draft) => draft.music), [false, false]);
  });

  test('跨午夜、白天补觉和分界时刻都按设备时区计算', () {
    const normal = CompanionRoutine();
    bool resting(int hour, [int minute = 0]) =>
        normal.restingAt(DateTime(2026, 12, 28, hour, minute));
    expect(resting(21, 59), isFalse);
    expect(resting(22), isTrue);
    expect(resting(0), isTrue);
    expect(resting(6, 59), isTrue);
    expect(resting(7), isFalse);
    expect(normal.softNightAt(DateTime(2026, 12, 28, 23)), isFalse);
    const warm = CompanionRoutine(softNight: true);
    expect(warm.softNightAt(DateTime(2026, 12, 28, 22)), isTrue);
    expect(warm.softNightAt(DateTime(2026, 12, 29, 7)), isFalse);
    const late = CompanionRoutine(wake: 14 * 60, bed: 7 * 60 + 30);
    expect(late.restingAt(DateTime(2026, 12, 28, 7, 29)), isFalse);
    expect(late.restingAt(DateTime(2026, 12, 28, 7, 30)), isTrue);
    expect(late.restingAt(DateTime(2026, 12, 28, 14)), isFalse);
  });

  test('换账号不带走本机偏好，损坏的时间不会让小猪一直休息', () async {
    const personal = CompanionRoutine(
      wake: 13,
      bed: 1195,
      softNight: true,
      sound: true,
      interactions: true,
      music: true,
      reducedMotion: true,
      showStreak: false,
    );
    expect(await personal.save(4), isTrue);
    final saved = await CompanionRoutine.load(4);
    expect(saved.wake, 13);
    expect(saved.bed, 1195);
    expect(saved.softNight, isTrue);
    expect((await CompanionRoutine.load(5)).softNight, isFalse);
    expect(saved.reducedMotion, isTrue);
    expect(saved.sound, isTrue);
    expect(saved.interactions, isTrue);
    expect(saved.music, isTrue);
    expect((await CompanionRoutine.load(5)).interactions, isFalse);
    expect((await CompanionRoutine.load(5)).music, isFalse);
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
    for (final label in ['夜间柔光', '互动触感', '互动音效', '今天的背景音乐', '显示连续到访', '保存']) {
      await tester.ensureVisible(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    expect(result?.haptics, isTrue);
    expect(result?.softNight, isTrue);
    expect(result?.showStreak, isFalse);
    expect(result?.sound, isFalse);
    expect(result?.interactions, isTrue);
    expect(result?.music, isTrue);
    expect(tester.takeException(), isNull);
  });
}
