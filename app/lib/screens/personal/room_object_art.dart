import 'package:flutter/material.dart';

import 'bookshop_keepsakes.dart';
import 'courtyard_keepsakes.dart';
import 'keepsake_canvas.dart';

/// Room objects share a single drawing between the shelf and the furnished room.
class RoomObjectArt extends StatelessWidget {
  const RoomObjectArt({super.key, required this.id, required this.size});
  final String id;
  final double size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _RoomObjectPainter(id));
}

class _RoomObjectPainter extends CustomPainter {
  const _RoomObjectPainter(this.id);
  final String id;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 64, size.height / 64);
    final art = KeepsakeCanvas(canvas);
    final index = id.startsWith('find_') ? int.tryParse(id.substring(5)) : null;
    if (index != null && index >= 0 && index < 28) {
      if (index < 14) {
        paintCourtyardKeepsake(art, index);
      } else {
        paintBookshopKeepsake(art, index);
      }
    } else {
      _paintFurniture(art);
    }
    canvas.restore();
  }

  void _paintFurniture(KeepsakeCanvas art) {
    final canvas = art.canvas;
    const clay = KeepsakeCanvas.clay,
        cream = KeepsakeCanvas.cream,
        gold = KeepsakeCanvas.gold,
        green = KeepsakeCanvas.green,
        teal = KeepsakeCanvas.teal,
        blue = KeepsakeCanvas.blue,
        pink = KeepsakeCanvas.pink;
    final piece = art.piece;
    final oval = art.oval;
    final stroke = art.stroke;
    final line = art.line;
    void vase(Color color) => piece(
      Path()
        ..moveTo(24, 31)
        ..lineTo(40, 31)
        ..quadraticBezierTo(36, 37, 42, 41)
        ..quadraticBezierTo(50, 54, 36, 57)
        ..quadraticBezierTo(17, 59, 19, 46)
        ..quadraticBezierTo(20, 41, 26, 36)
        ..close(),
      color,
    );

    switch (id) {
      case 'cup':
        piece(
          Path()
            ..moveTo(45, 27)
            ..cubicTo(63, 20, 64, 42, 45, 44)
            ..lineTo(45, 39)
            ..cubicTo(55, 38, 55, 29, 46, 32)
            ..close(),
          clay,
        );
        piece(
          Path()
            ..moveTo(10, 24)
            ..lineTo(48, 24)
            ..lineTo(45, 43)
            ..quadraticBezierTo(43, 55, 29, 55)
            ..quadraticBezierTo(16, 55, 14, 47)
            ..close(),
          clay,
        );
        oval(29, 24, 38, 9, cream);
        canvas.drawOval(
          const Rect.fromLTWH(15, 23, 28, 5),
          Paint()..color = const Color(0xffa9784c),
        );
      case 'plant':
        piece(
          Path()
            ..moveTo(31, 32)
            ..quadraticBezierTo(13, 29, 12, 15)
            ..quadraticBezierTo(27, 13, 31, 32)
            ..close(),
          green,
        );
        piece(
          Path()
            ..moveTo(31, 30)
            ..quadraticBezierTo(29, 12, 46, 8)
            ..quadraticBezierTo(50, 23, 31, 30)
            ..close(),
          const Color(0xff9fb488),
        );
        line(31, 29, 31, 39);
        piece(
          Path()
            ..moveTo(17, 35)
            ..lineTo(46, 35)
            ..lineTo(41, 55)
            ..quadraticBezierTo(31, 59, 22, 55)
            ..close(),
          clay,
        );
        piece(
          Path()..addRRect(
            RRect.fromRectAndRadius(
              const Rect.fromLTWH(15, 31, 33, 8),
              const Radius.circular(3),
            ),
          ),
          cream,
        );
      case 'rain_window':
      case 'sea_window':
      case 'vase':
        if (id == 'rain_window') {
          line(31, 32, 28, 20);
          line(34, 33, 41, 16);
          oval(27, 16, 12, 12, pink);
          oval(42, 13, 10, 11, gold);
        } else if (id == 'sea_window') {
          stroke(
            Path()
              ..moveTo(31, 33)
              ..lineTo(30, 14)
              ..moveTo(31, 25)
              ..quadraticBezierTo(19, 24, 20, 15)
              ..moveTo(30, 21)
              ..quadraticBezierTo(39, 20, 40, 9),
          );
        }
        vase(
          id == 'sea_window'
              ? teal
              : id == 'rain_window'
              ? blue
              : cream,
        );
      case 'night_window':
        piece(
          Path()
            ..moveTo(26, 14)
            ..lineTo(38, 14)
            ..lineTo(38, 24)
            ..quadraticBezierTo(48, 32, 47, 48)
            ..quadraticBezierTo(47, 55, 42, 56)
            ..lineTo(23, 56)
            ..quadraticBezierTo(18, 55, 18, 49)
            ..quadraticBezierTo(17, 31, 26, 24)
            ..close(),
          const Color(0xffc0b8ce),
        );
        for (final point in const [
          Offset(26, 44),
          Offset(36, 39),
          Offset(33, 48),
        ]) {
          canvas.drawCircle(point, 2.4, Paint()..color = cream);
        }
        line(25, 14, 39, 14);
      case 'rain_desk':
      case 'sea_desk':
      case 'night_desk':
        line(32, 35, 32, 54);
        oval(32, 54, 29, 6, clay);
        if (id == 'night_desk') {
          piece(
            Path()
              ..moveTo(38, 10)
              ..cubicTo(13, 4, 11, 40, 34, 41)
              ..quadraticBezierTo(46, 41, 50, 30)
              ..cubicTo(34, 37, 23, 22, 38, 10)
              ..close(),
            gold,
          );
        } else if (id == 'sea_desk') {
          piece(
            Path()
              ..moveTo(32, 40)
              ..quadraticBezierTo(4, 24, 14, 19)
              ..quadraticBezierTo(14, 10, 24, 13)
              ..quadraticBezierTo(32, 3, 39, 13)
              ..quadraticBezierTo(50, 9, 50, 19)
              ..quadraticBezierTo(64, 25, 32, 40)
              ..close(),
            blue,
          );
          line(24, 17, 31, 35);
          line(40, 17, 33, 35);
        } else {
          piece(
            Path()
              ..moveTo(32, 9)
              ..quadraticBezierTo(16, 26, 18, 32)
              ..quadraticBezierTo(20, 45, 33, 43)
              ..quadraticBezierTo(58, 41, 32, 9)
              ..close(),
            gold,
          );
        }
      case 'book':
        piece(
          Path()
            ..moveTo(7, 18)
            ..quadraticBezierTo(20, 13, 32, 21)
            ..quadraticBezierTo(45, 13, 57, 18)
            ..lineTo(56, 48)
            ..quadraticBezierTo(43, 44, 32, 51)
            ..quadraticBezierTo(21, 44, 8, 48)
            ..close(),
          cream,
        );
        line(32, 22, 32, 49);
        stroke(
          Path()
            ..moveTo(13, 26)
            ..quadraticBezierTo(20, 24, 26, 29)
            ..moveTo(39, 28)
            ..quadraticBezierTo(43, 25, 51, 25),
        );
      case 'clock':
        piece(
          Path()
            ..moveTo(18, 12)
            ..lineTo(46, 12)
            ..cubicTo(46, 27, 37, 29, 35, 32)
            ..cubicTo(38, 37, 47, 40, 45, 53)
            ..lineTo(18, 53)
            ..cubicTo(17, 42, 24, 37, 28, 32)
            ..cubicTo(23, 27, 18, 24, 18, 12)
            ..close(),
          cream,
        );
        canvas.drawPath(
          Path()
            ..moveTo(22, 49)
            ..lineTo(32, 38)
            ..lineTo(41, 49)
            ..close(),
          Paint()..color = gold,
        );
        line(15, 12, 48, 12);
        line(15, 53, 48, 53);
      case 'shell':
        line(32, 8, 32, 14);
        piece(
          Path()
            ..moveTo(16, 32)
            ..quadraticBezierTo(18, 10, 32, 13)
            ..quadraticBezierTo(46, 11, 48, 32)
            ..quadraticBezierTo(32, 37, 16, 32)
            ..close(),
          teal,
        );
        line(32, 35, 32, 43);
        piece(
          Path()
            ..moveTo(30, 42)
            ..lineTo(38, 44)
            ..lineTo(34, 59)
            ..lineTo(27, 55)
            ..close(),
          cream,
        );
      default:
        oval(32, 32, 28, 28, gold);
    }
  }

  @override
  bool shouldRepaint(_RoomObjectPainter oldDelegate) => oldDelegate.id != id;
}
