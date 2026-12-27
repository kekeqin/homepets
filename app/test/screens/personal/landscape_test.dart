import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/screens/personal/companion_backdrop.dart';

void main() {
  testWidgets('庭院、旅途、书屋和房间各有日夜版本，角落没有露出底色', (tester) async {
    final scenes = <String>{};
    final key = GlobalKey();
    for (final place in ['courtyard', 'room', 'bookshop', 'trail']) {
      for (final night in [false, true]) {
        await tester.pumpWidget(
          Center(
            child: RepaintBoundary(
              key: key,
              child: SizedBox(
                width: 320,
                height: 280,
                child: CompanionBackdrop(
                  away: place == 'trail',
                  place: place,
                  night: night,
                ),
              ),
            ),
          ),
        );
        final view =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final signature = await tester.runAsync(() async {
          final image = await view.toImage(pixelRatio: .25);
          final data = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          image.dispose();
          for (var i = 3; i < data.lengthInBytes; i += 4) {
            expect(data.getUint8(i), 255);
          }
          return data.buffer.asUint8List().toString();
        });
        expect(scenes.add(signature!), isTrue);
      }
    }
    expect(scenes, hasLength(8));
  });
}
