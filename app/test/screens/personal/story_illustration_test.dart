import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/screens/personal/companion_backdrop.dart';
import 'package:pickstarpet/screens/personal/companion_day.dart';
import 'package:pickstarpet/screens/personal/piglet.dart';
import 'package:pickstarpet/screens/personal/room_object_art.dart';
import 'package:pickstarpet/screens/personal/story_illustration.dart';

const _day = CompanionDay({
  'name': '星芽',
  'coat': 'peach',
  'experience': 24,
  'shop': [
    {'id': 'cap', 'slot': 'head'},
    {'id': 'scarf', 'slot': 'neck'},
  ],
  'equipped': ['cap', 'scarf'],
});

const _names = {0: '透明的叶子', 2: '倒着的天空', 14: '海边的书签'};
const _image = ValueKey('story-portrait');

Future<void> _show(
  WidgetTester tester,
  int discovery, {
  int? answer,
  String? place,
  String? title,
  bool noItem = false,
  bool reduce = false,
  Object? greeting,
  Size size = const Size(358, 148),
}) async {
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(disableAnimations: reduce),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: RepaintBoundary(
            key: _image,
            child: SizedBox.fromSize(
              size: size,
              child: StoryIllustration(
                trip: {
                  // Journey id is unrelated to the discovery id.
                  'id': 2, 'day': '2026-12-31',
                  'place': place ?? (discovery < 14 ? '雨后庭院' : '潮汐书屋'),
                  'title': title ?? _names[discovery] ?? '另一篇发现',
                  if (!noItem) 'keepsake': 'find_$discovery',
                  'answer': answer,
                },
                day: _day,
                greeting: greeting,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<Uint8List> _pixels(WidgetTester tester) async {
  final frame = tester.renderObject<RenderRepaintBoundary>(find.byKey(_image));
  return (await tester.runAsync(() async {
    final image = await frame.toImage();
    final bytes = await image.toByteData();
    image.dispose();
    return bytes!.buffer.asUint8List();
  }))!;
}

int _changed(Uint8List a, Uint8List b, {required bool right}) {
  var count = 0;
  for (var y = 0; y < 148; y++) {
    for (var x = right ? 179 : 0; x < (right ? 358 : 179); x++) {
      final i = (y * 358 + x) * 4;
      if ((a[i] - b[i]).abs() +
              (a[i + 1] - b[i + 1]).abs() +
              (a[i + 2] - b[i + 2]).abs() >
          45) {
        count++;
      }
    }
  }
  return count;
}

void main() {
  testWidgets('28 个发现只展示本篇的纪念品，小猪沿用当前衣物和成长阶段', (tester) async {
    for (var id = 0; id < 28; id++) {
      await _show(tester, id, size: const Size(288, 112));
      final pig = tester.widget<Piglet>(find.byType(Piglet));
      expect(
        (pig.coat, pig.experience, pig.head, pig.neck, pig.animate),
        ('peach', 24, 'cap', 'scarf', false),
      );
      expect(
        tester.widget<RoomObjectArt>(find.byType(RoomObjectArt)).id,
        'find_$id',
      );
      if (!_names.containsKey(id)) {
        expect(
          tester
              .widget<CompanionBackdrop>(find.byType(CompanionBackdrop))
              .place,
          id < 14 ? 'courtyard' : 'bookshop',
        );
      }
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('即使旅行编号和标题相同，也不把其他纪念品或错误地点画成示例', (tester) async {
    await _show(tester, 1, title: '倒着的天空');
    expect(find.byType(CompanionBackdrop), findsOneWidget);
    await _show(tester, 0, place: '潮汐书屋');
    expect(
      tester.widget<CompanionBackdrop>(find.byType(CompanionBackdrop)).place,
      'bookshop',
    );
    await _show(tester, 14, noItem: true);
    expect(find.byType(RoomObjectArt), findsNothing);
    expect(find.byType(CompanionBackdrop), findsOneWidget);
  });

  testWidgets('窄屏与横屏中，纪念品、伙伴和重逢手势都在画框内', (tester) async {
    final event = Object();
    for (final frame in [
      const Size(96, 112),
      const Size(240, 148),
      const Size(440, 112),
    ]) {
      for (final id in [..._names.keys, 15]) {
        await _show(tester, id, size: frame, greeting: event);
        final pig = tester.widget<Piglet>(find.byType(Piglet));
        expect(pig.action, PigletAction.reunion);
        expect(pig.actionId, same(event));
        final window = tester.getRect(find.byKey(_image)).inflate(.01);
        for (final type in [Piglet, RoomObjectArt]) {
          final rect = tester.getRect(find.byType(type));
          expect(
            window.contains(rect.topLeft) && window.contains(rect.bottomRight),
            isTrue,
            reason: '$id $type $rect $window',
          );
        }
        expect(tester.takeException(), isNull);
      }
    }
  });

  for (final id in _names.keys) {
    testWidgets('${_names[id]}的两种回答只改变画面右侧，减弱动态直接显示结果', (tester) async {
      await _show(tester, id, reduce: true);
      final initial = await _pixels(tester);
      await _show(tester, id, answer: 0, reduce: true);
      final first = await _pixels(tester);
      await _show(tester, id, answer: 1, reduce: true);
      final second = await _pixels(tester);
      expect(_changed(initial, first, right: true), greaterThan(550));
      expect(_changed(initial, second, right: true), greaterThan(550));
      expect(_changed(first, second, right: true), greaterThan(800));
      expect(_changed(first, second, right: false), lessThan(20));
      expect(tester.binding.hasScheduledFrame, isFalse);
      await tester.pump(const Duration(seconds: 2));
      expect(listEquals(second, await _pixels(tester)), isTrue);
    });
  }

  testWidgets('现在回应只过渡一次，旧故事直接展示相同结果且没有持续动画', (tester) async {
    await _show(tester, 14);
    await _show(tester, 14, answer: 0);
    await tester.pump(const Duration(milliseconds: 120));
    final turning = await _pixels(tester);
    await tester.pumpAndSettle();
    final settled = await _pixels(tester);
    expect(_changed(turning, settled, right: true), greaterThan(140));
    await tester.pumpWidget(const SizedBox.shrink());
    await _show(tester, 14, answer: 0);
    expect(listEquals(settled, await _pixels(tester)), isTrue);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('减少动态仍显示静止的重逢手势，问候结束后恢复读故事的姿态', (tester) async {
    final event = Object();
    await _show(tester, 2, greeting: event, reduce: true);
    final greeting = await _pixels(tester);
    await tester.pump(const Duration(milliseconds: 700));
    expect(listEquals(greeting, await _pixels(tester)), isTrue);
    expect(tester.binding.hasScheduledFrame, isFalse);

    await _show(tester, 2, reduce: true);
    final resting = await _pixels(tester);
    expect(_changed(greeting, resting, right: false), greaterThan(100));
    expect(_changed(greeting, resting, right: true), lessThan(20));
    expect(tester.widget<Piglet>(find.byType(Piglet)).animate, isFalse);
  });
}
