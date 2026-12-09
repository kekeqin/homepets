import 'package:flutter/material.dart';

import 'travel_backdrop.dart';

/// The room illustration and the placeable furniture share this artboard.
const companionArtboard = Size(400, 225);

class CompanionBackdrop extends StatelessWidget {
  const CompanionBackdrop({super.key, required this.away});
  final bool away;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: FittedBox(
      fit: BoxFit.cover,
      clipBehavior: Clip.hardEdge,
      child: CustomPaint(
        size: companionArtboard,
        painter: _BackdropPainter(away),
      ),
    ),
  );
}

class _BackdropPainter extends CustomPainter {
  const _BackdropPainter(this.away);
  final bool away;

  @override
  void paint(Canvas canvas, Size size) {
    if (away) {
      paintTravelBackdrop(canvas, size);
    } else {
      _paintRoom(canvas);
    }
  }

  @override
  bool shouldRepaint(_BackdropPainter old) => away != old.away;
}

void _paintRoom(Canvas c) {
  const walnut = Color(0xff81644f);
  const honeywood = Color(0xffcaa17c);
  const daylight = Color(0xfff6eac8);
  const sage = Color(0xffa7ba9b);
  const clay = Color(0xffd7a58b);
  const linen = Color(0xfff3dfbf);
  final line = Paint()
    ..color = walnut
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.65
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  void fill(Path p, Color color) => c.drawPath(p, Paint()..color = color);
  void piece(Path p, Color color) {
    fill(p, color);
    c.drawPath(p, line);
  }

  void board(double x, double y, double w, double h, double r, Color color) {
    piece(
      Path()..addRRect(RRect.fromLTRBR(x, y, x + w, y + h, Radius.circular(r))),
      color,
    );
  }

  c.drawColor(linen, BlendMode.src);

  // A band of morning light connects the arched window to the pet's rug.
  fill(
    Path()
      ..moveTo(39, 129)
      ..lineTo(128, 129)
      ..lineTo(193, 162)
      ..lineTo(77, 162)
      ..close(),
    const Color(0xfffaeaca),
  );
  c.drawRect(
    const Rect.fromLTWH(0, 161, 400, 64),
    Paint()..color = const Color(0xffdfbd94),
  );
  board(-3, 155, 406, 7, 1.5, const Color(0xffd0ab84));
  fill(
    Path()
      ..moveTo(64, 163)
      ..lineTo(170, 163)
      ..lineTo(239, 218)
      ..lineTo(65, 218)
      ..close(),
    const Color(0xffebcfa3),
  );
  final grain = Paint()
    ..color = const Color(0xffc5a17d)
    ..strokeWidth = 1.05
    ..strokeCap = StrokeCap.round;
  for (final y in [176.0, 199.0, 223.0]) {
    c.drawLine(Offset(0, y), Offset(400, y), grain);
  }
  for (final (start, end) in const [
    (Offset(67, 163), Offset(60, 176)),
    (Offset(306, 176), Offset(319, 199)),
    (Offset(89, 199), Offset(69, 223)),
  ]) {
    c.drawLine(start, end, grain);
  }

  Path arch(
    double left,
    double right,
    double base,
    double shoulder,
    double top,
  ) => Path()
    ..moveTo(left, base)
    ..lineTo(left, shoulder)
    ..cubicTo(
      left,
      (shoulder + top) / 2,
      left + (right - left) * .22,
      top,
      (left + right) / 2,
      top,
    )
    ..cubicTo(
      right - (right - left) * .22,
      top,
      right,
      (shoulder + top) / 2,
      right,
      shoulder,
    )
    ..lineTo(right, base)
    ..close();
  final opening = arch(39, 157, 133, 66, 20);
  piece(arch(33, 163, 136, 66, 14), honeywood);
  c.save();
  c.clipPath(opening);
  c.drawColor(const Color(0xffc9dddd), BlendMode.srcOver);
  c.drawCircle(const Offset(135, 60), 12, Paint()..color = daylight);
  fill(
    Path()
      ..moveTo(35, 102)
      ..quadraticBezierTo(60, 66, 88, 85)
      ..quadraticBezierTo(112, 99, 141, 77)
      ..lineTo(164, 64)
      ..lineTo(164, 139)
      ..lineTo(35, 139)
      ..close(),
    const Color(0xffa0bcac),
  );
  fill(
    Path()
      ..moveTo(34, 98)
      ..quadraticBezierTo(70, 111, 100, 95)
      ..quadraticBezierTo(142, 73, 165, 91)
      ..lineTo(165, 138)
      ..lineTo(34, 138)
      ..close(),
    const Color(0xff8da486),
  );
  fill(
    Path()
      ..moveTo(128, 89)
      ..quadraticBezierTo(103, 102, 119, 102)
      ..quadraticBezierTo(151, 106, 102, 132)
      ..lineTo(79, 134)
      ..quadraticBezierTo(132, 109, 110, 106)
      ..quadraticBezierTo(92, 102, 128, 89)
      ..close(),
    const Color(0xffe1ce99),
  );
  c.restore();
  c.drawPath(opening, line);
  board(96, 21, 4, 111, 1.5, honeywood);
  board(39, 76, 118, 4, 1.5, honeywood);
  board(28, 134, 141, 5, 2.3, honeywood);
  // A gathered linen curtain gives the left edge a softer silhouette.
  piece(
    Path()
      ..moveTo(19, 2)
      ..lineTo(56, 2)
      ..quadraticBezierTo(58, 36, 35, 75)
      ..quadraticBezierTo(30, 92, 38, 122)
      ..quadraticBezierTo(31, 128, 27, 124)
      ..quadraticBezierTo(20, 130, 13, 126)
      ..quadraticBezierTo(21, 99, 19, 82)
      ..quadraticBezierTo(13, 38, 19, 2)
      ..close(),
    const Color(0xffe8c89e),
  );
  final folds = Paint()
    ..color = const Color(0xffbf9974)
    ..strokeWidth = 1.15
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;
  c.drawPath(
    Path()
      ..moveTo(34, 6)
      ..quadraticBezierTo(38, 37, 27, 73)
      ..moveTo(48, 7)
      ..quadraticBezierTo(46, 38, 31, 73)
      ..moveTo(25, 83)
      ..quadraticBezierTo(28, 100, 22, 121),
    folds,
  );
  board(19, 75, 16, 5, 2, sage);

  // A pressed sprig on the wall echoes the shapes of the room's small objects.
  c.drawPath(
    Path()
      ..moveTo(297, 57)
      ..lineTo(309, 48)
      ..lineTo(321, 57),
    folds,
  );
  board(295, 57, 29, 34, 2.5, honeywood);
  board(298, 60, 23, 28, 1.3, daylight);
  c.drawPath(
    Path()
      ..moveTo(306, 84)
      ..quadraticBezierTo(310, 76, 314, 65),
    folds,
  );
  piece(
    Path()
      ..moveTo(309, 77)
      ..quadraticBezierTo(303, 78, 302, 70)
      ..quadraticBezierTo(309, 70, 309, 77)
      ..close(),
    sage,
  );
  piece(
    Path()
      ..moveTo(311, 73)
      ..quadraticBezierTo(312, 66, 318, 66)
      ..quadraticBezierTo(318, 72, 311, 73)
      ..close(),
    const Color(0xffbac59e),
  );

  // Keep the cabinet's left half clear for the player's desk item.
  board(305, 118, 84, 48, 3.5, honeywood);
  board(310, 124, 74, 32, 1.8, const Color(0xff97765c));
  board(313, 129, 7, 23, 1, sage);
  board(321, 127, 6, 25, 1, clay);
  c.save();
  c.translate(329, 130);
  c.rotate(-.13);
  board(0, 0, 7, 22, 1, daylight);
  c.restore();
  board(350, 146, 27, 5, 1.8, sage);
  board(354, 141, 22, 4.5, 1.4, daylight);
  board(302, 116.5, 90, 5, 2.4, const Color(0xffd7b48d));
  // A small scalloped reading lamp stays behind the display area.
  c.drawLine(const Offset(369, 96), const Offset(369, 113), line);
  board(362, 112, 14, 3.5, 1.6, honeywood);
  piece(
    Path()
      ..moveTo(358, 99)
      ..quadraticBezierTo(359, 88, 365, 85)
      ..quadraticBezierTo(369, 82, 373, 85)
      ..quadraticBezierTo(380, 89, 381, 99)
      ..quadraticBezierTo(378, 102, 375, 100)
      ..quadraticBezierTo(371, 103, 368, 100)
      ..quadraticBezierTo(364, 103, 362, 100)
      ..quadraticBezierTo(360, 102, 358, 99)
      ..close(),
    daylight,
  );

  final rug = Path()..addOval(const Rect.fromLTWH(102, 171, 199, 34));
  piece(rug, const Color(0xffb4bf9e));
  c.drawOval(
    const Rect.fromLTWH(108, 174, 187, 28),
    Paint()
      ..color = const Color(0xffe4e1bb)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4,
  );
}
