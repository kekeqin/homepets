import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/screens/personal/companion_backdrop.dart';
import 'package:pickstarpet/screens/personal/companion_scene.dart';
import 'package:pickstarpet/screens/personal/piglet.dart';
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
    final breath = tester.getTopLeft(art) - origin;
    expect(breath.dx, 0);
    expect(breath.dy, inExclusiveRange(-3, 0));
    final feet =
        tester.getBottomLeft(art) - tester.getBottomLeft(find.byType(Flow));
    expect(feet.dy.abs(), lessThan(.2));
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
      // The furniture drawings touch their support at about 7/8 of their boxes.
      Offset footInArtwork(Rect item) => Offset(
        (item.center.dx - scene.left) * original.width / scene.width,
        (item.top + item.height * .875 - scene.top) *
            original.height /
            scene.height,
      );
      const cabinetTop = Rect.fromLTRB(317, 115, 347, 122);
      const windowsill = Rect.fromLTRB(31, 133, 163, 139);
      expect(cabinetTop.contains(footInArtwork(cup)), isTrue);
      expect(windowsill.contains(footInArtwork(plant)), isTrue);
      expect(windowsill.contains(footInArtwork(keepsake)), isTrue);
      expect(plant.overlaps(keepsake), isFalse);
      expect(keepsake.overlaps(tester.getRect(find.byType(Piglet))), isFalse);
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

  testWidgets('超矮屏大字将气泡移到身旁，读屏仍能读到完整句子', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
            textScaler: TextScaler.linear(2),
            disableAnimations: true,
          ),
          child: Scaffold(
            body: SizedBox(
              width: 320,
              height: 160,
              child: CompanionScene(name: '桃桃', edgeToEdge: true),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(Piglet));
    await tester.pumpAndSettle();
    final text = find.text('哼哼');
    expect(
      tester.getRect(text).left,
      greaterThan(tester.getRect(find.byType(Piglet)).right),
    );
    expect(tester.widget<Text>(text).semanticsLabel, '眯起眼睛，轻轻蹭了蹭你的手。');
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('全屏场景只在室内摆放家具，纪念品和小猪可分别触碰', (tester) async {
    var pets = 0, memories = 0;
    Future<void> show(String place, {bool interactive = true}) =>
        tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 390,
                height: 305,
                child: CompanionScene(
                  name: '桃桃',
                  edgeToEdge: true,
                  place: place,
                  message: '不固定显示',
                  showGrowth: true,
                  interactive: interactive,
                  onPet: () => pets++,
                  onKeepsake: () => memories++,
                  furniture: const {'keepsake': ('find_0', '透明的叶子')},
                ),
              ),
            ),
          ),
        );
    await show('courtyard');
    expect(find.byType(RoomObjectArt), findsNothing);
    expect(find.byType(Text), findsNothing);
    expect(find.byIcon(Icons.touch_app_outlined), findsNothing);
    await show('room');
    final pig = find.byType(Piglet);
    final bounds = tester.getRect(pig);
    expect(bounds.center.dx, 195);
    expect(bounds.center.dy, closeTo(305 * .63, 8));
    expect(bounds.bottom, lessThanOrEqualTo(305 * .9));
    expect(bounds.top, greaterThan(72));
    await tester.tap(find.bySemanticsLabel('透明的叶子'));
    expect(memories, 1);
    expect(pets, 0);
    await tester.tap(find.bySemanticsLabel('摸摸桃桃'));
    await tester.pump();
    expect(pets, 1);
    expect(tester.widget<Piglet>(pig).happy, isTrue);
    final speech = tester.getRect(find.text('眯起眼睛，轻轻蹭了蹭你的手。'));
    expect(speech.bottom, lessThanOrEqualTo(bounds.top));
    expect(speech.left, greaterThanOrEqualTo(70));
    expect(speech.right, lessThanOrEqualTo(320));
    await tester.pump(const Duration(seconds: 2));
    expect(find.byType(Text), findsNothing);
    await tester.drag(pig, const Offset(48, 0));
    await tester.pump();
    expect(pets, 2);
    expect(tester.widget<Piglet>(pig).petted, isTrue);
    await tester.pump(const Duration(seconds: 2));
    await show('room', interactive: false);
    await tester.tap(pig, warnIfMissed: false);
    await tester.tap(find.byType(RoomObjectArt), warnIfMissed: false);
    expect((pets, memories), (2, 1));
  });
}
