// Rebuild the existing launcher PNGs with flutter test --no-pub tool/render_launcher.dart.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/screens/personal/piglet.dart';

void main() {
  testWidgets('render launcher artwork', (tester) async {
    final key = GlobalKey();
    await tester.pumpWidget(
      Center(
        child: RepaintBoundary(
          key: key,
          child: const CustomPaint(
            painter: _Backdrop(),
            foregroundPainter: _Starlight(),
            child: SizedBox.square(
              dimension: 256,
              child: Padding(
                padding: EdgeInsets.only(top: 12),
                child: Center(
                  child: Piglet(
                    size: 201,
                    faceOnly: true,
                    coat: 'rose',
                    animate: false,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 4);
      await _exportIcons(image);
      image.dispose();
    });
  });
}

Future<void> _exportIcons(ui.Image image) async {
  const android = 'android/app/src/main/res';
  const ios = 'ios/Runner/Assets.xcassets/AppIcon.appiconset';
  final files = [
    for (final dpi in ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi'])
      File('$android/mipmap-$dpi/ic_launcher.png'),
    ...Directory(ios).listSync().whereType<File>().where(
      (file) => RegExp(
        r'^Icon-App-[0-9.]+x[0-9.]+@[123]x\.png$',
      ).hasMatch(file.uri.pathSegments.last),
    ),
  ];
  for (final file in files) {
    final header = ByteData.sublistView(file.readAsBytesSync());
    final size = header.getUint32(16);
    expect(header.getUint32(20), size);
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawImageRect(
      image,
      const Rect.fromLTWH(0, 0, 1024, 1024),
      Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
      Paint()..filterQuality = FilterQuality.medium,
    );
    final picture = recorder.endRecording();
    final resized = await picture.toImage(size, size);
    picture.dispose();
    final png = await _opaquePng(resized);
    resized.dispose();
    final codec = await ui.instantiateImageCodec(png);
    final frame = await codec.getNextFrame();
    expect(frame.image.width, size);
    expect(frame.image.height, size);
    frame.image.dispose();
    codec.dispose();
    file.writeAsBytesSync(png);
  }
}

// Flutter's PNG export keeps an alpha channel, which AppIcon does not accept.
// Encode opaque 8-bit RGB scanlines using only the Dart standard library.
Future<Uint8List> _opaquePng(ui.Image image) async {
  final rgba = (await image.toByteData())!.buffer.asUint8List();
  final rows = Uint8List((image.width * 3 + 1) * image.height);
  var read = 0, write = 0;
  for (var y = 0; y < image.height; y++) {
    write++; // No filter.
    for (var x = 0; x < image.width; x++) {
      rows[write++] = rgba[read++];
      rows[write++] = rgba[read++];
      rows[write++] = rgba[read++];
      if (rgba[read++] != 255) throw StateError('Transparent app icon');
    }
  }
  final png = BytesBuilder()..add([137, 80, 78, 71, 13, 10, 26, 10]);
  Uint8List word(int n) => (ByteData(4)..setUint32(0, n)).buffer.asUint8List();
  void chunk(String name, List<int> data) {
    final payload = Uint8List.fromList([...name.codeUnits, ...data]);
    var crc = 0xffffffff;
    for (final byte in payload) {
      crc ^= byte;
      for (var bit = 0; bit < 8; bit++) {
        crc = (crc >> 1) ^ (crc.isOdd ? 0xedb88320 : 0);
      }
    }
    png
      ..add(word(data.length))
      ..add(payload)
      ..add(word(crc ^ 0xffffffff));
  }

  chunk('IHDR', [...word(image.width), ...word(image.height), 8, 2, 0, 0, 0]);
  chunk('IDAT', zlib.encode(rows));
  chunk('IEND', []);
  return png.takeBytes();
}

class _Backdrop extends CustomPainter {
  const _Backdrop();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPaint(
      Paint()
        ..shader = ui.Gradient.linear(
          const Offset(92, 0),
          const Offset(164, 256),
          const [Color(0xffd6ffed), Color(0xff9eead4), Color(0xff62cabc)],
          const [0, .5, 1],
        ),
    );
    canvas.drawOval(
      const Rect.fromLTWH(55, 194, 146, 24),
      Paint()
        ..color = const Color(0x392e887b)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
    );
  }

  @override
  bool shouldRepaint(_Backdrop old) => false;
}

class _Starlight extends CustomPainter {
  const _Starlight();

  @override
  void paint(Canvas canvas, Size size) {
    final sparkle = Path()
      ..moveTo(0, -13)
      ..quadraticBezierTo(1, -2, 10, 0)
      ..quadraticBezierTo(1, 2, 0, 13)
      ..quadraticBezierTo(-1, 2, -10, 0)
      ..quadraticBezierTo(-1, -2, 0, -13);
    final light = Paint()..color = const Color(0xfffffff6);
    canvas.drawPath(sparkle.shift(const Offset(48, 197)), light);
    canvas.drawPath(sparkle.shift(const Offset(210, 191)), light);
    canvas.drawCircle(const Offset(200, 205), 3.7, light);
    canvas.translate(137, 55);
    canvas.rotate(.14);
    final star = Path();
    for (int i = 0; i < 10; i++) {
      final p = Offset.fromDirection(
        (i * .2 - .5) * math.pi,
        i.isEven ? 22 : 13,
      );
      if (i == 0) {
        star.moveTo(p.dx, p.dy);
      } else {
        star.lineTo(p.dx, p.dy);
      }
    }
    star.close();
    final rim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 14
      ..color = const Color(0xffbb7139);
    canvas.drawPath(star, rim);
    final fill = ui.Gradient.linear(
      const Offset(0, -20),
      const Offset(0, 24),
      const [Color(0xfffff8a2), Color(0xffffc239)],
    );
    canvas.drawPath(
      star,
      rim
        ..strokeWidth = 6
        ..shader = fill,
    );
    canvas.drawPath(star, Paint()..shader = fill);
    canvas.drawCircle(const Offset(-8, -5), 3.5, light);
  }

  @override
  bool shouldRepaint(_Starlight old) => false;
}
