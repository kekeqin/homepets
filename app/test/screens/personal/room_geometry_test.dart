import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/screens/personal/companion_backdrop.dart';
import 'package:pickstarpet/screens/personal/companion_scene.dart';
import 'package:pickstarpet/screens/personal/piglet.dart';
import 'package:pickstarpet/screens/personal/room_object_art.dart';

void main() {
  for (final size in const [
    Size(844, 160),
    Size(320, 160),
    Size(390, 305),
    Size(880, 430),
    Size(236, 144),
    Size(355, 310),
  ]) {
    testWidgets('$size 房间和书屋的太阳保持圆形，摆件落在可见的窗台和书桌上', (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = size;
      addTearDown(tester.view.reset);
      final key = GlobalKey();
      for (final place in ['room', 'bookshop']) {
        await tester.pumpWidget(
          RepaintBoundary(
            key: key,
            child: CompanionBackdrop(away: false, place: place),
          ),
        );
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(key),
        );
        final pixels = (await tester.runAsync(() async {
          final ui.Image image = await boundary.toImage();
          try {
            return await image.toByteData(format: ui.ImageByteFormat.rawRgba);
          } finally {
            image.dispose();
          }
        }))!;
        // Compare the actual disc, excluding its surrounding translucent halo.
        final xs = <int>{}, ys = <int>{};
        final width = size.width.toInt();
        int sample(int x, int y) => pixels.getUint32(4 * (y * width + x));
        for (var y = 0; y < size.height; y++) {
          for (var x = 0; x < width; x++) {
            if (sample(x, y) == 0xffdf71ff) {
              xs.add(x);
              ys.add(y);
            }
          }
        }
        expect(xs.length, greaterThan(10), reason: place);
        expect(xs.length, closeTo(ys.length, 1), reason: place);
        if (place != 'room') continue;

        var memories = 0, pets = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: CompanionScene(
                name: '星芽',
                place: place,
                edgeToEdge: true,
                furniture: const {
                  'window': ('plant', '小盆栽'),
                  'keepsake': ('find_0', '透明的叶子'),
                  'desk': ('cup', '陶土杯'),
                },
                onKeepsake: () => memories++,
                onPet: () => pets++,
              ),
            ),
          ),
        );
        final pig = tester.getRect(find.byType(Piglet));
        for (final id in ['plant', 'find_0', 'cup']) {
          final object = find.byWidgetPredicate(
            (w) => w is RoomObjectArt && w.id == id,
          );
          final item = tester.getRect(object);
          expect(item.overlaps(pig), isFalse);
          final x = item.center.dx.floor();
          final y = (item.top + item.height * .875).floor();
          expect(
            sample(x, y),
            id == 'cup' ? 0xf7b97cff : 0xfff5d7ff,
            reason: '$id 台面落点 ($x, $y)',
          );
          if (id == 'find_0') await tester.tapAt(item.center);
        }
        expect((memories, pets), (1, 0));
        await tester.tapAt(pig.center);
        expect((memories, pets), (1, 1));
        await tester.pump(const Duration(seconds: 2));
      }
    });
  }
}
