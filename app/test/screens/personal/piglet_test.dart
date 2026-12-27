import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/screens/personal/companion_scene.dart';
import 'package:pickstarpet/screens/personal/piglet.dart';

void main() {
  test('刚达到 8、24 点经验时长大', () {
    expect([0, 7, 8, 23, 24, 32].map(growthStage), [
      '幼年期',
      '幼年期',
      '成长期',
      '成长期',
      '成年期',
      '成年期',
    ]);
    expect(growthProgress(7), contains('再做 1 件小事'));
    expect(growthProgress(8), contains('再做 16 件小事'));
    expect(growthProgress(24), '成年期 · 已积累 24 点经验');
  });

  testWidgets('小猪会眨眼，关闭动画时恢复睁眼并停止刷新', (tester) async {
    Future<void> show({bool animate = true, bool reduce = false}) =>
        tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData(disableAnimations: reduce),
            child: Center(
              child: Piglet(animate: animate, size: 32, faceOnly: true),
            ),
          ),
        );
    CustomPainter face() =>
        tester.widget<CustomPaint>(find.byType(CustomPaint)).painter!;
    await show();
    await tester.pump();
    final open = face();
    expect(tester.getSize(find.byType(Flow)), const Size.square(32));
    await tester.pump(const Duration(milliseconds: 3400));
    final blink = face();
    expect(blink.shouldRepaint(open), isTrue);
    await show(reduce: true);
    await tester.pumpAndSettle();
    expect(face().shouldRepaint(open), isFalse);
    expect(tester.binding.hasScheduledFrame, isFalse);
    await show(animate: false);
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
    await show();
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isTrue);
  });

  testWidgets('三个成长阶段与毛色分别改变画面，戴帽围巾保留完整的眼睛和猪鼻', (tester) async {
    Future<List<int>> pixels(
      int experience,
      String coat, {
      String head = '',
      String neck = '',
    }) async {
      await tester.pumpWidget(
        Center(
          child: Piglet(
            size: 200,
            experience: experience,
            coat: coat,
            head: head,
            neck: neck,
            animate: false,
          ),
        ),
      );
      final painter = tester
          .widget<CustomPaint>(
            find.descendant(
              of: find.byType(Flow),
              matching: find.byType(CustomPaint),
            ),
          )
          .painter!;
      final data = await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        painter.paint(Canvas(recorder), const Size.square(200));
        final picture = recorder.endRecording();
        final img = await picture.toImage(200, 200);
        final bytes = (await img.toByteData())!;
        img.dispose();
        picture.dispose();
        return List<int>.generate(40000, (index) => bytes.getUint32(index * 4));
      });
      return data!;
    }

    List<int> eyesAndSnout(List<int> pixels) => [
      for (var y = 66; y < 120; y++)
        ...pixels.getRange(200 * y + 42, 200 * y + 145),
    ];
    final colors = <String>{};
    for (final xp in [0, 8, 24]) {
      final base = await pixels(xp, 'rose');
      final face = eyesAndSnout(base);
      expect(
        face.where((pixel) => pixel == 0x8a3b40ff).length,
        greaterThan(85),
      );
      for (final coat in ['rose', 'cream', 'peach']) {
        final data = coat == 'rose' ? base : await pixels(xp, coat);
        expect(
          colors.add(String.fromCharCodes(data.map((v) => v >> 16))),
          isTrue,
        );
      }
      for (final (head, neck) in [
        ('cap', 'scarf'),
        ('sea_head', 'sea_neck'),
        ('rain_head', 'rain_neck'),
        ('night_head', 'night_neck'),
      ]) {
        final dressed = await pixels(xp, 'rose', head: head, neck: neck);
        expect(eyesAndSnout(dressed), face, reason: '$head $neck $xp');
        expect(dressed.take(200 * 58), isNot(equals(base.take(200 * 58))));
        expect(dressed.skip(200 * 133), isNot(equals(base.skip(200 * 133))));
      }
    }
  });
}
