import 'package:flutter/material.dart';

/// Artwork is composed for the 400 by 225 canvas shared by both scene backdrops.
void paintTravelBackdrop(Canvas canvas, Size size) {
  const sky = Color(0xfff8e9cc);
  const mist = Color(0xfff9efda);
  const sunlight = Color(0xffefd49c);
  const farMeadow = Color(0xffc7cdb0);
  const farTrees = Color(0xffb0bd9c);
  const meadow = Color(0xffaab895);
  const grass = Color(0xff8d9f7c);
  const grassLine = Color(0xff758768);
  const trail = Color(0xffead3a6);
  const trailLine = Color(0xffc8ae85);
  const wood = Color(0xffc79e76);
  const woodLight = Color(0xffe0bb8c);
  const woodLine = Color(0xff947c60);
  const leaf = Color(0xff9baf86);
  const leafDark = Color(0xff748e70);
  const bloom = Color(0xffe8c080);
  const berry = Color(0xffd8a38b);
  final paint = Paint();
  void fill(Path path, Color color) {
    canvas.drawPath(path, paint..color = color);
  }

  void stroke(Path path, Color color, double width) {
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  void shape(Path path, Color fillColor, Color edgeColor, double width) {
    fill(path, fillColor);
    stroke(path, edgeColor, width);
  }

  canvas.drawRect(Offset.zero & size, paint..color = sky);
  canvas.drawCircle(const Offset(291, 45), 17, paint..color = sunlight);
  fill(
    Path()
      ..moveTo(77, 52)
      ..quadraticBezierTo(83, 46, 90, 48)
      ..quadraticBezierTo(101, 34, 113, 45)
      ..quadraticBezierTo(123, 42, 130, 49)
      ..quadraticBezierTo(141, 49, 146, 54)
      ..quadraticBezierTo(109, 56, 77, 54)
      ..close(),
    mist,
  );
  fill(
    Path()
      ..moveTo(-2, 96)
      ..quadraticBezierTo(49, 74, 95, 88)
      ..quadraticBezierTo(145, 103, 208, 77)
      ..quadraticBezierTo(271, 49, 324, 73)
      ..quadraticBezierTo(370, 91, 402, 69)
      ..lineTo(402, 225)
      ..lineTo(-2, 225)
      ..close(),
    farMeadow,
  );
  fill(
    Path()
      ..moveTo(-3, 82)
      ..quadraticBezierTo(12, 58, 26, 75)
      ..quadraticBezierTo(36, 56, 49, 73)
      ..quadraticBezierTo(62, 53, 79, 77)
      ..quadraticBezierTo(91, 71, 103, 88)
      ..quadraticBezierTo(119, 85, 128, 99)
      ..lineTo(-3, 111)
      ..close(),
    farTrees,
  );
  fill(
    Path()
      ..moveTo(-2, 98)
      ..cubicTo(64, 85, 112, 104, 166, 99)
      ..cubicTo(245, 93, 292, 75, 402, 91)
      ..lineTo(402, 225)
      ..lineTo(-2, 225)
      ..close(),
    meadow,
  );
  fill(
    Path()
      ..moveTo(-2, 145)
      ..quadraticBezierTo(77, 130, 153, 143)
      ..quadraticBezierTo(259, 162, 402, 117)
      ..lineTo(402, 225)
      ..lineTo(-2, 225)
      ..close(),
    grass,
  );

  // The path broadens below the horizon into a quiet patch beneath the companion.
  final trailLeft = Path()
    ..moveTo(263, 91)
    ..cubicTo(254, 103, 202, 102, 201, 116)
    ..cubicTo(201, 130, 242, 132, 207, 141)
    ..cubicTo(156, 155, 89, 159, 79, 188)
    ..quadraticBezierTo(68, 205, 44, 226);
  final path = Path.from(trailLeft)
    ..lineTo(328, 226)
    ..cubicTo(296, 206, 265, 195, 245, 183)
    ..cubicTo(206, 164, 279, 148, 267, 131)
    ..cubicTo(260, 121, 223, 119, 226, 114)
    ..cubicTo(234, 105, 274, 103, 272, 91)
    ..close();
  fill(path, trail);
  stroke(trailLeft, trailLine, 1.15);
  stroke(
    Path()
      ..moveTo(227, 115)
      ..cubicTo(232, 120, 264, 122, 267, 133)
      ..moveTo(247, 184)
      ..quadraticBezierTo(276, 199, 296, 207),
    trailLine,
    1.15,
  );
  // A few uneven stepping stones follow the bend without running under the pet.
  void stone(double x, double y, double width, double height) {
    shape(
      Path()
        ..moveTo(x, y)
        ..quadraticBezierTo(
          x + width * .24,
          y - height,
          x + width * .65,
          y - height,
        )
        ..quadraticBezierTo(x + width, y - height * .66, x + width, y)
        ..quadraticBezierTo(x + width * .49, y + height * .28, x, y)
        ..close(),
      const Color(0xffd3c5aa),
      trailLine,
      .85,
    );
  }

  stone(223, 110, 8, 2);
  stone(227, 124, 11, 2.5);
  stone(237, 137, 14, 3);
  stone(105, 180, 20, 4);
  stone(91, 196, 24, 4.5);

  // Rough-cut fence tapers into the far verge on the right.
  shape(
    Path()
      ..moveTo(294, 99)
      ..lineTo(396, 107)
      ..lineTo(396, 112)
      ..lineTo(294, 102)
      ..close(),
    wood,
    woodLine,
    1,
  );
  shape(
    Path()
      ..moveTo(294, 107)
      ..lineTo(396, 123)
      ..lineTo(396, 128)
      ..lineTo(294, 110)
      ..close(),
    wood,
    woodLine,
    1,
  );
  void post(double x, double top, double width, double bottom) {
    shape(
      Path()
        ..moveTo(x, top + 3)
        ..lineTo(x + width * .45, top)
        ..lineTo(x + width, top + 2)
        ..lineTo(x + width + .5, bottom)
        ..lineTo(x + 1, bottom + 1)
        ..close(),
      woodLight,
      woodLine,
      1.25,
    );
  }

  post(293, 95, 3.5, 113);
  post(319, 94, 4.5, 121);
  post(352, 94, 6, 130);
  post(389, 93, 7.5, 141);

  // Scalloped shrubs and a few loose stems frame the path from the left.
  shape(
    Path()
      ..moveTo(-4, 165)
      ..quadraticBezierTo(-2, 142, 14, 147)
      ..quadraticBezierTo(17, 126, 34, 135)
      ..quadraticBezierTo(47, 122, 54, 140)
      ..quadraticBezierTo(68, 136, 74, 152)
      ..quadraticBezierTo(88, 151, 92, 163)
      ..quadraticBezierTo(57, 172, -4, 169)
      ..close(),
    leaf,
    grassLine,
    1.4,
  );
  stroke(
    Path()
      ..moveTo(20, 162)
      ..quadraticBezierTo(27, 151, 30, 143)
      ..moveTo(27, 151)
      ..lineTo(35, 149)
      ..moveTo(43, 161)
      ..quadraticBezierTo(51, 155, 52, 149),
    leafDark,
    1.4,
  );
  for (final p in [
    const Offset(14, 147),
    const Offset(47, 139),
    const Offset(68, 148),
  ]) {
    canvas.drawOval(
      Rect.fromCenter(center: p, width: 4.5, height: 3.8),
      paint..color = berry,
    );
  }
  void tuft(double x, double y, double height) {
    stroke(
      Path()
        ..moveTo(x - height * .65, y - height * .44)
        ..quadraticBezierTo(x - 2, y - 3, x, y)
        ..quadraticBezierTo(x + 1, y - height * .7, x + 3, y - height)
        ..moveTo(x + 4, y)
        ..quadraticBezierTo(x + 6, y - height * .4, x + 9, y - height * .48),
      grassLine,
      1.45,
    );
  }

  tuft(52, 187, 8);
  tuft(108, 154, 6);
  tuft(315, 160, 7);
  tuft(363, 182, 8);
  canvas.drawOval(const Rect.fromLTWH(55, 174, 4.7, 3.6), paint..color = bloom);
  canvas.drawOval(
    const Rect.fromLTWH(318, 150, 4.1, 3.1),
    paint..color = bloom,
  );
}
