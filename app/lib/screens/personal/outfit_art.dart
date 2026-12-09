import 'package:flutter/material.dart';

/// Draws accessories in the companion's local coordinates so catalog art and
/// the actual outfit have the same silhouette and fabric.
void paintCompanionOutfit(Canvas canvas, {String head = '', String neck = ''}) {
  const ink = Color(0xff52443e);
  void piece(Path path, Color color) {
    canvas.drawPath(path, Paint()..color = color);
    canvas.drawPath(
      path,
      Paint()
        ..color = ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.7
        ..strokeJoin = StrokeJoin.round,
    );
  }

  Color fabric(String id) => switch (id.split('_').first) {
    'sea' => const Color(0xff5c9caa),
    'night' => const Color(0xff8986b4),
    'rain' => const Color(0xff789868),
    _ => const Color(0xffda9864),
  };

  if (neck == 'rain_neck') {
    piece(
      Path()
        ..moveTo(-27, -39)
        ..quadraticBezierTo(0, -28, 26, -39)
        ..quadraticBezierTo(32, -27, 38, -19)
        ..quadraticBezierTo(30, -20, 25, -14)
        ..quadraticBezierTo(17, -16, 12, -10)
        ..quadraticBezierTo(4, -14, -3, -8)
        ..quadraticBezierTo(-10, -16, -18, -13)
        ..quadraticBezierTo(-25, -20, -36, -19)
        ..close(),
      fabric(neck),
    );
    canvas.drawLine(
      const Offset(-3, -29),
      const Offset(14, -20),
      Paint()
        ..color = const Color(0xffc2d29e)
        ..strokeWidth = 2,
    );
  } else if (neck == 'sea_neck') {
    piece(
      Path()
        ..moveTo(-28, -39)
        ..quadraticBezierTo(-3, -30, 28, -39)
        ..lineTo(12, -22)
        ..lineTo(5, -24)
        ..lineTo(10, -10)
        ..lineTo(3, -14)
        ..lineTo(-2, -9)
        ..lineTo(-5, -24)
        ..lineTo(-13, -21)
        ..close(),
      fabric(neck),
    );
    canvas.drawPath(
      Path()
        ..moveTo(-22, -35)
        ..lineTo(-12, -26)
        ..lineTo(-2, -29)
        ..moveTo(4, -29)
        ..lineTo(12, -26)
        ..lineTo(22, -35),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = const Color(0xffeef4e8),
    );
  } else if (neck == 'night_neck') {
    piece(
      Path()
        ..moveTo(-27, -38)
        ..quadraticBezierTo(-3, -27, 27, -38)
        ..quadraticBezierTo(31, -22, 38, -6)
        ..quadraticBezierTo(16, -2, 0, -26)
        ..quadraticBezierTo(-15, -3, -38, -6)
        ..quadraticBezierTo(-33, -23, -27, -38)
        ..close(),
      fabric(neck),
    );
    piece(
      Path()
        ..moveTo(0, -35)
        ..lineTo(2, -31)
        ..lineTo(6, -29)
        ..lineTo(2, -27)
        ..lineTo(0, -23)
        ..lineTo(-2, -27)
        ..lineTo(-6, -29)
        ..lineTo(-2, -31)
        ..close(),
      const Color(0xffffd377),
    );
  } else if (neck.isNotEmpty) {
    piece(
      Path()
        ..moveTo(-30, -37)
        ..quadraticBezierTo(0, -27, 32, -38)
        ..lineTo(32, -30)
        ..lineTo(17, -25)
        ..lineTo(24, -12)
        ..lineTo(11, -16)
        ..lineTo(6, -26)
        ..quadraticBezierTo(-16, -24, -30, -30)
        ..close(),
      fabric(neck),
    );
  }
  if (head == 'night_head') {
    piece(
      Path()
        ..moveTo(20, -84)
        ..quadraticBezierTo(9, -99, 28, -105)
        ..quadraticBezierTo(20, -96, 35, -92)
        ..quadraticBezierTo(30, -84, 20, -84)
        ..close(),
      const Color(0xffffd377),
    );
  } else if (head == 'sea_head') {
    piece(
      Path()
        ..moveTo(-26, -83)
        ..lineTo(-30, -100)
        ..quadraticBezierTo(-12, -94, 0, -102)
        ..quadraticBezierTo(16, -95, 29, -102)
        ..lineTo(24, -83)
        ..close(),
      const Color(0xffeff6ec),
    );
    canvas.drawLine(
      const Offset(-24, -87),
      const Offset(22, -87),
      Paint()
        ..strokeWidth = 4
        ..color = fabric(head),
    );
  } else if (head == 'rain_head') {
    piece(
      Path()
        ..moveTo(-20, -102)
        ..quadraticBezierTo(-1, -111, 20, -101)
        ..lineTo(25, -88)
        ..lineTo(37, -81)
        ..quadraticBezierTo(2, -73, -36, -81)
        ..lineTo(-24, -88)
        ..close(),
      fabric(head),
    );
    canvas.drawPath(
      Path()
        ..moveTo(-23, -89)
        ..quadraticBezierTo(0, -84, 24, -89),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = const Color(0xffc2d29e),
    );
  } else if (head.isNotEmpty) {
    piece(
      Path()
        ..moveTo(-27, -82)
        ..quadraticBezierTo(-19, -107, 8, -106)
        ..quadraticBezierTo(22, -102, 26, -88)
        ..lineTo(38, -83)
        ..quadraticBezierTo(17, -76, -27, -82)
        ..close(),
      fabric(head),
    );
  }
}

class OutfitSwatch extends CustomPainter {
  const OutfitSwatch(this.item, this.slot);
  final String item;
  final String slot;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    if (slot == 'neck') {
      canvas.translate(0, 25);
      paintCompanionOutfit(canvas, neck: item);
    } else {
      if (item == 'night_head') {
        canvas.scale(1.4);
        canvas.translate(-24, 95);
      } else {
        canvas.translate(0, 94);
      }
      paintCompanionOutfit(canvas, head: item);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(OutfitSwatch oldDelegate) =>
      oldDelegate.item != item || oldDelegate.slot != slot;
}
