import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/screens/personal/piglet.dart';

const _frame = ValueKey('piglet-action');

Future<void> _show(
  WidgetTester tester, {
  PigletAction? action,
  int? id,
  bool reduce = false,
  bool animate = true,
  bool away = false,
}) async {
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(disableAnimations: reduce),
      child: Center(
        child: RepaintBoundary(
          key: _frame,
          child: Piglet(
            size: 200,
            happy: action != null,
            action: action,
            actionId: id,
            animate: animate,
            away: away,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<Uint8List> _pixels(WidgetTester tester) async {
  final layer = tester.renderObject<RenderRepaintBoundary>(find.byKey(_frame));
  return (await tester.runAsync(() async {
    final image = await layer.toImage();
    final result = await image.toByteData();
    image.dispose();
    return result!.buffer.asUint8List();
  }))!;
}

int _changed(Uint8List a, Uint8List b, Rect area) {
  var count = 0;
  for (int y = area.top.toInt(); y < area.bottom; y++) {
    for (int x = area.left.toInt(); x < area.right; x++) {
      final offset = (y * 200 + x) * 4;
      if ((a[offset + 1] - b[offset + 1]).abs() > 10) count++;
    }
  }
  return count;
}

void main() {
  testWidgets('首次显示也从起点开始，抬蹄结束后脚底和影子不跳动', (tester) async {
    await _show(tester, action: PigletAction.celebrate, id: 1);
    final first = await _pixels(tester);
    await tester.pump(const Duration(milliseconds: 590));
    final peak = await _pixels(tester);
    expect(
      _changed(first, peak, const Rect.fromLTWH(5, 105, 190, 60)),
      greaterThan(250),
    );
    await tester.pump(const Duration(milliseconds: 610));
    final settled = await _pixels(tester);
    await tester.pump(const Duration(milliseconds: 480));
    final resting = await _pixels(tester);
    const feet = Rect.fromLTWH(10, 184, 180, 16);
    expect(_changed(first, peak, feet), 0);
    expect(_changed(settled, resting, feet), lessThan(8));
    await _show(tester, action: PigletAction.celebrate, id: 2);
    expect(listEquals(first, await _pixels(tester)), isTrue);
  });

  testWidgets('交替摸摸、打卡和重逢，起点与动作只受本次事件影响', (tester) async {
    final frames = <PigletAction, (Uint8List, Uint8List)>{};
    await _show(tester);
    for (var i = 0; i < 10; i++) {
      final action = PigletAction.values[i % 3];
      await tester.pump(Duration(milliseconds: 530 + i * 47));
      await _show(
        tester,
        action: action,
        id: i,
        away: action == PigletAction.pet,
      );
      final start = await _pixels(tester);
      await tester.pump(const Duration(milliseconds: 590));
      final middle = await _pixels(tester);
      final baseline = frames.putIfAbsent(action, () => (start, middle));
      expect(listEquals(start, baseline.$1), isTrue, reason: '$action 的起点');
      expect(listEquals(middle, baseline.$2), isTrue, reason: '$action 的动作');
      expect(
        _changed(start, middle, const Rect.fromLTWH(0, 0, 200, 200)),
        greaterThan(250),
      );
      await _show(
        tester,
        action: action,
        id: i,
        away: action == PigletAction.pet,
      );
      expect(
        listEquals(middle, await _pixels(tester)),
        isTrue,
        reason: '父级重建不重新开始',
      );
      await tester.pump(const Duration(milliseconds: 900));
    }
    final pet = frames[PigletAction.pet]!;
    expect(
      _changed(pet.$1, pet.$2, const Rect.fromLTWH(7, 7, 62, 62)),
      greaterThan(100),
    );
    final party = frames[PigletAction.celebrate]!.$2;
    final hello = frames[PigletAction.reunion]!.$2;
    expect(
      _changed(party, hello, const Rect.fromLTWH(5, 105, 190, 60)),
      greaterThan(250),
    );
  });

  testWidgets('关闭动态保留可辨认的动作静帧，重开不会重播旧动作', (tester) async {
    final frames = <Uint8List>[];
    for (final action in PigletAction.values) {
      await _show(tester, action: action, id: action.index, reduce: true);
      final frame = await _pixels(tester);
      await tester.pump(const Duration(seconds: 2));
      expect(listEquals(frame, await _pixels(tester)), isTrue);
      expect(tester.binding.hasScheduledFrame, isFalse);
      for (final previous in frames) {
        expect(
          _changed(frame, previous, const Rect.fromLTWH(0, 0, 200, 200)),
          greaterThan(500),
        );
      }
      frames.add(frame);
    }
    await _show(tester, action: PigletAction.reunion, id: 2);
    final reopened = await _pixels(tester);
    await _show(tester, action: PigletAction.reunion, id: 3);
    final first = await _pixels(tester);
    expect(listEquals(reopened, first), isFalse);
    await _show(tester, action: PigletAction.reunion, id: 3, animate: false);
    expect(listEquals(frames.last, await _pixels(tester)), isTrue);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}
