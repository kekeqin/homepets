import 'package:flutter/material.dart';

import 'keepsake_canvas.dart';

/// Draws a discovery from the rain-washed courtyard on a 64 × 64 canvas.
void paintCourtyardKeepsake(KeepsakeCanvas art, int index) {
  const cream = KeepsakeCanvas.cream;
  const gold = KeepsakeCanvas.gold;
  const clay = KeepsakeCanvas.clay;
  const green = KeepsakeCanvas.green;
  const teal = KeepsakeCanvas.teal;
  const blue = KeepsakeCanvas.blue;
  const pink = KeepsakeCanvas.pink;
  const lilac = KeepsakeCanvas.lilac;

  switch (index) {
    case 0: // 透明的叶子
      art.piece(
        Path()
          ..moveTo(14, 47)
          ..cubicTo(6, 28, 24, 13, 53, 8)
          ..cubicTo(53, 33, 40, 53, 14, 47)
          ..close(),
        teal.withValues(alpha: .48),
      );
      art.stroke(
        Path()
          ..moveTo(9, 55)
          ..quadraticBezierTo(32, 34, 48, 15),
      );
      art.stroke(
        Path()
          ..moveTo(18, 29)
          ..lineTo(19, 45)
          ..lineTo(33, 43),
      );
      art.stroke(
        Path()
          ..moveTo(28, 22)
          ..lineTo(28, 36)
          ..lineTo(42, 32),
      );
      art.line(38, 17, 37, 26);
    case 1: // 种子的口袋
      art.piece(
        Path()
          ..moveTo(9, 24)
          ..quadraticBezierTo(30, 18, 53, 23)
          ..lineTo(50, 45)
          ..quadraticBezierTo(48, 53, 30, 57)
          ..quadraticBezierTo(14, 53, 12, 46)
          ..close(),
        blue,
      );
      art.piece(
        Path()
          ..moveTo(25, 30)
          ..cubicTo(15, 19, 25, 10, 43, 6)
          ..cubicTo(46, 19, 38, 29, 29, 32)
          ..close(),
        gold,
      );
      art.stroke(
        Path()
          ..moveTo(27, 25)
          ..quadraticBezierTo(30, 19, 37, 14),
      );
      art.piece(
        Path()
          ..moveTo(9, 23)
          ..quadraticBezierTo(28, 32, 54, 22)
          ..lineTo(53, 29)
          ..quadraticBezierTo(30, 39, 10, 30)
          ..close(),
        teal,
      );
      art.line(17, 39, 18, 43);
      art.line(22, 47, 26, 49);
      art.line(42, 45, 45, 42);
    case 2: // 倒着的天空
      art.piece(
        Path()
          ..moveTo(6, 36)
          ..cubicTo(6, 29, 18, 28, 19, 23)
          ..cubicTo(22, 13, 37, 17, 41, 22)
          ..cubicTo(44, 26, 56, 22, 56, 30)
          ..cubicTo(56, 35, 48, 36, 54, 40)
          ..cubicTo(61, 48, 44, 52, 34, 48)
          ..cubicTo(27, 45, 8, 50, 6, 40)
          ..close(),
        blue,
      );
      art.piece(
        Path()
          ..moveTo(18, 32)
          ..quadraticBezierTo(30, 29, 44, 31)
          ..cubicTo(46, 38, 40, 40, 36, 37)
          ..cubicTo(33, 45, 25, 43, 25, 38)
          ..quadraticBezierTo(18, 39, 18, 32)
          ..close(),
        cream,
      );
      art.line(34, 25, 41, 25);
      art.line(13, 42, 19, 42);
    case 3: // 风的铃声
      art.stroke(
        Path()
          ..moveTo(12, 19)
          ..lineTo(31, 7)
          ..lineTo(51, 18),
      );
      art.box(const Rect.fromLTWH(9, 17, 46, 5), 2.5, clay);
      art.line(22, 22, 22, 30);
      art.line(42, 22, 42, 26);
      art.piece(
        Path()
          ..moveTo(16, 29)
          ..lineTo(28, 29)
          ..lineTo(27, 52)
          ..quadraticBezierTo(22, 57, 16, 54)
          ..close(),
        green,
      );
      art.oval(22, 29, 12, 4, cream);
      art.line(18, 41, 25, 40);
      art.piece(
        Path()
          ..moveTo(36, 25)
          ..lineTo(47, 25)
          ..lineTo(45, 44)
          ..quadraticBezierTo(40, 48, 35, 44)
          ..close(),
        gold,
      );
      art.oval(41.5, 25, 11, 4, cream);
      art.line(37, 34, 44, 34);
    case 4: // 蜗牛的小桥
      art.piece(
        Path()
          ..moveTo(5, 52)
          ..lineTo(11, 42)
          ..lineTo(22, 43)
          ..lineTo(18, 53)
          ..close(),
        teal,
      );
      art.piece(
        Path()
          ..moveTo(43, 53)
          ..lineTo(47, 39)
          ..lineTo(55, 41)
          ..lineTo(59, 50)
          ..close(),
        teal,
      );
      art.piece(
        Path()
          ..moveTo(8, 42)
          ..quadraticBezierTo(29, 39, 54, 35)
          ..lineTo(55, 39)
          ..lineTo(10, 47)
          ..close(),
        clay,
      );
      art.piece(
        Path()
          ..moveTo(13, 36)
          ..quadraticBezierTo(23, 34, 33, 32)
          ..quadraticBezierTo(38, 32, 40, 26)
          ..quadraticBezierTo(49, 22, 47, 31)
          ..quadraticBezierTo(45, 38, 31, 39)
          ..quadraticBezierTo(19, 41, 13, 36)
          ..close(),
        cream,
      );
      art.line(41, 26, 40, 20);
      art.line(45, 25, 48, 20);
      art.oval(27, 28, 22, 20, gold);
      art.stroke(
        Path()
          ..moveTo(34, 31)
          ..cubicTo(39, 20, 21, 15, 21, 27)
          ..cubicTo(21, 34, 31, 35, 31, 29)
          ..quadraticBezierTo(30, 25, 26, 27),
      );
    case 5: // 迟到的花
      art.stroke(
        Path()
          ..moveTo(24, 56)
          ..quadraticBezierTo(32, 44, 35, 28),
      );
      art.piece(
        Path()
          ..moveTo(27, 49)
          ..quadraticBezierTo(12, 49, 10, 37)
          ..quadraticBezierTo(23, 35, 27, 49)
          ..close(),
        green,
      );
      art.piece(
        Path()
          ..moveTo(29, 44)
          ..quadraticBezierTo(35, 33, 51, 35)
          ..quadraticBezierTo(46, 47, 29, 44)
          ..close(),
        green,
      );
      art.piece(
        Path()
          ..moveTo(33, 31)
          ..cubicTo(21, 36, 15, 24, 25, 21)
          ..cubicTo(14, 12, 25, 7, 32, 15)
          ..cubicTo(31, 4, 44, 5, 42, 16)
          ..cubicTo(54, 10, 59, 22, 47, 25)
          ..cubicTo(51, 36, 40, 39, 36, 30)
          ..close(),
        pink,
      );
      art.oval(36, 23, 10, 9, gold);
    case 6: // 雨点的信
      art.stroke(
        Path()
          ..moveTo(10, 55)
          ..quadraticBezierTo(16, 41, 29, 26),
      );
      art.piece(
        Path()
          ..moveTo(53, 34)
          ..cubicTo(35, 32, 18, 42, 11, 29)
          ..cubicTo(4, 15, 18, 11, 27, 19)
          ..cubicTo(30, 5, 44, 8, 46, 19)
          ..quadraticBezierTo(47, 27, 53, 34)
          ..close(),
        green,
      );
      art.stroke(
        Path()
          ..moveTo(16, 21)
          ..quadraticBezierTo(32, 27, 48, 32),
      );
      art.line(29, 26, 37, 18);
      art.piece(
        Path()
          ..moveTo(52, 39)
          ..cubicTo(51, 43, 45, 47, 45, 50)
          ..cubicTo(44, 59, 58, 60, 58, 51)
          ..quadraticBezierTo(58, 47, 52, 39)
          ..close(),
        blue,
      );
    case 7: // 青苔坐垫
      art.piece(
        Path()
          ..moveTo(7, 37)
          ..quadraticBezierTo(10, 29, 25, 30)
          ..lineTo(49, 30)
          ..quadraticBezierTo(57, 30, 58, 44)
          ..quadraticBezierTo(55, 52, 33, 52)
          ..quadraticBezierTo(10, 52, 7, 45)
          ..close(),
        lilac,
      );
      art.piece(
        Path()
          ..moveTo(7, 36)
          ..quadraticBezierTo(7, 29, 14, 28)
          ..quadraticBezierTo(14, 21, 23, 22)
          ..quadraticBezierTo(30, 13, 38, 20)
          ..quadraticBezierTo(47, 17, 49, 25)
          ..quadraticBezierTo(59, 26, 56, 35)
          ..quadraticBezierTo(54, 40, 48, 38)
          ..quadraticBezierTo(44, 47, 39, 38)
          ..quadraticBezierTo(30, 42, 25, 37)
          ..quadraticBezierTo(15, 42, 7, 36)
          ..close(),
        green,
      );
      art.stroke(
        Path()
          ..moveTo(17, 29)
          ..lineTo(21, 32)
          ..lineTo(22, 27),
      );
      art.stroke(
        Path()
          ..moveTo(33, 25)
          ..lineTo(36, 29)
          ..lineTo(40, 25),
      );
      art.line(14, 45, 21, 46);
    case 8: // 午后的影子
      for (final x in [15.0, 29.0, 43.0]) {
        art.piece(
          Path()
            ..moveTo(x, 39)
            ..lineTo(x + 6, 38)
            ..lineTo(x - 1, 54)
            ..lineTo(x - 9, 55)
            ..close(),
          lilac,
        );
      }
      art.box(const Rect.fromLTWH(10, 21, 46, 7), 2, cream);
      for (final x in [14.0, 29.0, 44.0]) {
        art.piece(
          Path()
            ..moveTo(x, 41)
            ..lineTo(x, 16)
            ..lineTo(x + 4, 10)
            ..lineTo(x + 9, 15)
            ..lineTo(x + 9, 39)
            ..close(),
          gold,
        );
      }
      art.box(const Rect.fromLTWH(10, 29, 46, 5), 2, clay);
    case 9: // 蒲公英车站
      art.stroke(
        Path()
          ..moveTo(21, 48)
          ..quadraticBezierTo(29, 38, 33, 27),
      );
      art.piece(
        Path()
          ..moveTo(23, 43)
          ..cubicTo(24, 49, 17, 56, 12, 56)
          ..quadraticBezierTo(14, 47, 23, 43)
          ..close(),
        clay,
      );
      for (final tip in const [
        Offset(10, 22),
        Offset(16, 16),
        Offset(22, 12),
        Offset(30, 10),
        Offset(38, 9),
        Offset(46, 12),
        Offset(53, 18),
      ]) {
        art.stroke(
          Path()
            ..moveTo(33, 28)
            ..quadraticBezierTo(tip.dx, tip.dy + 6, tip.dx, tip.dy),
        );
        art.line(tip.dx - 3, tip.dy + 1, tip.dx + 2, tip.dy - 1);
      }
      art.oval(33, 28, 6, 4, gold);
    case 10: // 落花船
      art.piece(
        Path()
          ..moveTo(7, 30)
          ..cubicTo(21, 29, 26, 38, 38, 28)
          ..quadraticBezierTo(48, 24, 57, 19)
          ..cubicTo(57, 34, 41, 45, 26, 43)
          ..quadraticBezierTo(14, 43, 7, 30)
          ..close(),
        pink,
      );
      art.stroke(
        Path()
          ..moveTo(12, 32)
          ..quadraticBezierTo(33, 44, 51, 26),
      );
      art.oval(40, 25, 8, 8, gold);
      art.stroke(
        Path()
          ..moveTo(7, 46)
          ..quadraticBezierTo(13, 50, 20, 47),
      );
      art.stroke(
        Path()
          ..moveTo(30, 49)
          ..quadraticBezierTo(40, 52, 48, 47),
      );
    case 11: // 星形石子
      art.piece(
        Path()
          ..moveTo(34, 8)
          ..quadraticBezierTo(37, 9, 41, 24)
          ..lineTo(54, 26)
          ..quadraticBezierTo(59, 27, 54, 32)
          ..lineTo(44, 41)
          ..lineTo(45, 53)
          ..quadraticBezierTo(46, 59, 40, 55)
          ..lineTo(30, 49)
          ..lineTo(18, 54)
          ..quadraticBezierTo(12, 57, 15, 50)
          ..lineTo(17, 38)
          ..lineTo(8, 29)
          ..quadraticBezierTo(4, 24, 12, 24)
          ..lineTo(25, 23)
          ..quadraticBezierTo(31, 7, 34, 8)
          ..close(),
        cream,
      );
      art.piece(
        Path()
          ..moveTo(41, 25)
          ..lineTo(54, 26)
          ..quadraticBezierTo(59, 27, 54, 32)
          ..lineTo(48, 37)
          ..quadraticBezierTo(45, 32, 41, 25)
          ..close(),
        pink,
      );
      art.stroke(
        Path()
          ..moveTo(21, 43)
          ..lineTo(24, 36)
          ..lineTo(20, 31),
      );
    case 12: // 篱笆上的结
      art.piece(
        Path()
          ..moveTo(26, 56)
          ..lineTo(27, 14)
          ..lineTo(33, 7)
          ..lineTo(39, 14)
          ..lineTo(37, 56)
          ..close(),
        clay,
      );
      final vine = Path()
        ..moveTo(13, 52)
        ..cubicTo(13, 41, 39, 47, 44, 38)
        ..cubicTo(51, 26, 15, 34, 20, 41)
        ..cubicTo(24, 48, 43, 32, 44, 26)
        ..cubicTo(43, 16, 16, 23, 20, 30)
        ..cubicTo(26, 39, 43, 20, 47, 15);
      final vinePaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      art.canvas.drawPath(
        vine,
        vinePaint
          ..color = KeepsakeCanvas.ink
          ..strokeWidth = 6,
      );
      art.canvas.drawPath(
        vine,
        vinePaint
          ..color = green
          ..strokeWidth = 3,
      );
      art.piece(
        Path()
          ..moveTo(45, 18)
          ..quadraticBezierTo(43, 8, 55, 8)
          ..quadraticBezierTo(55, 17, 45, 18)
          ..close(),
        green,
      );
    case 13: // 庭院的晚灯
      art.canvas.drawCircle(
        const Offset(37, 39),
        20,
        Paint()..color = gold.withValues(alpha: .24),
      );
      art.piece(
        Path()
          ..moveTo(31, 31)
          ..cubicTo(20, 31, 8, 22, 11, 16)
          ..cubicTo(17, 8, 29, 17, 32, 28)
          ..close(),
        blue,
      );
      art.piece(
        Path()
          ..moveTo(33, 30)
          ..cubicTo(32, 18, 38, 6, 45, 9)
          ..cubicTo(53, 13, 47, 26, 33, 30)
          ..close(),
        cream,
      );
      art.piece(
        Path()
          ..moveTo(28, 30)
          ..cubicTo(35, 24, 48, 31, 48, 41)
          ..cubicTo(49, 50, 37, 49, 29, 39)
          ..quadraticBezierTo(25, 34, 28, 30)
          ..close(),
        gold,
      );
      art.stroke(
        Path()
          ..moveTo(31, 39)
          ..quadraticBezierTo(39, 38, 42, 31),
      );
      art.oval(28, 32, 10, 10, clay);
      art.line(23, 30, 18, 29);
      art.line(25, 27, 23, 22);
      art.line(47, 50, 49, 54);
      art.line(53, 44, 57, 46);
  }
}
