import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/screens/personal/companion_backdrop.dart';
import 'package:pickstarpet/screens/personal/companion_scene.dart';
import 'package:pickstarpet/screens/personal/room_object_art.dart';

void main() {
  testWidgets('伙伴移动 60 帧复用同一份画稿，摸摸后表情仍会更新', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: CompanionScene(name: '星芽')),
      ),
    );
    await tester.pump();
    final art = find.descendant(
      of: find.byType(Flow),
      matching: find.byType(CustomPaint),
    );
    final layer = tester.renderObject<RenderRepaintBoundary>(
      find.descendant(
        of: find.byType(Flow),
        matching: find.byType(RepaintBoundary),
      ),
    );
    final painter = tester.widget<CustomPaint>(art).painter;
    final picture = layer.debugLayer!.firstChild!;
    for (var frame = 0; frame < 60; frame++) {
      await tester.pump(const Duration(milliseconds: 20));
      expect(tester.widget<CustomPaint>(art).painter, same(painter));
      expect(layer.debugLayer!.firstChild, same(picture));
    }
    final origin = tester.getTopLeft(find.byType(Flow));
    expect(tester.getTopLeft(art) - origin, const Offset(0, -1));
    await tester.tap(find.bySemanticsLabel('摸摸星芽'));
    await tester.pump();
    expect(layer.debugLayer!.firstChild, isNot(same(picture)));
    await tester.pump(const Duration(seconds: 2));
  });

  for (final width in [236.0, 344.0, 560.0]) {
    testWidgets('宽度 $width 时家具在预摆和首页都落在房间的台面上', (tester) async {
      Future<void> showRoom({required bool interactive}) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Align(
                alignment: Alignment.topCenter,
                child: SizedBox(
                  width: width,
                  child: CompanionScene(
                    name: '星芽',
                    interactive: interactive,
                    showGrowth: interactive,
                    furniture: const {
                      'desk': ('cup', '陶土茶杯'),
                      'window': ('plant', '小盆栽'),
                      'keepsake': ('find_0', '透明的叶子'),
                    },
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
      }

      Rect itemBounds(String id) => tester.getRect(
        find.byWidgetPredicate((w) => w is RoomObjectArt && w.id == id),
      );

      await showRoom(interactive: false);
      final previewCup = itemBounds('cup');
      await showRoom(interactive: true);
      final cup = itemBounds('cup');
      expect(cup, previewCup);
      final plant = itemBounds('plant');
      final keepsake = itemBounds('find_0');
      final scene = tester.getRect(find.byType(CompanionBackdrop));
      const original = companionArtboard;
      final fitted = applyBoxFit(BoxFit.cover, original, scene.size);
      final crop = Alignment.center.inscribe(
        fitted.source,
        Offset.zero & original,
      );
      // The furniture drawings touch their support at about 7/8 of their boxes.
      Offset footInArtwork(Rect item) => Offset(
        crop.left + (item.center.dx - scene.left) * crop.width / scene.width,
        crop.top +
            (item.top + item.height * .875 - scene.top) *
                crop.height /
                scene.height,
      );
      const cabinetTop = Rect.fromLTRB(317, 115, 347, 122);
      const windowsill = Rect.fromLTRB(31, 133, 163, 139);
      expect(cabinetTop.contains(footInArtwork(cup)), isTrue);
      expect(windowsill.contains(footInArtwork(plant)), isTrue);
      expect(windowsill.contains(footInArtwork(keepsake)), isTrue);
      expect(plant.overlaps(keepsake), isFalse);
      final touch = find.byIcon(Icons.touch_app_outlined);
      final badge = tester.getRect(touch).inflate(6);
      for (final item in [cup, plant, keepsake]) {
        expect(scene.intersect(item), item);
        expect(item.overlaps(badge), isFalse);
      }
      await tester.tap(touch);
      await tester.pump();
      expect(find.text('眯起眼睛，轻轻蹭了蹭你的手。'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
    });
  }
}
