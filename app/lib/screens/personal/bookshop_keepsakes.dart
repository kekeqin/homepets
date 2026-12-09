import 'package:flutter/material.dart';

import 'keepsake_canvas.dart';

/// Objects discovered at the tidal bookshop, in server story order.
void paintBookshopKeepsake(KeepsakeCanvas art, int index) {
  const cream = KeepsakeCanvas.cream;
  const gold = KeepsakeCanvas.gold;
  const clay = KeepsakeCanvas.clay;
  const green = KeepsakeCanvas.green;
  const teal = KeepsakeCanvas.teal;
  const blue = KeepsakeCanvas.blue;
  const pink = KeepsakeCanvas.pink;
  const lilac = KeepsakeCanvas.lilac;
  const ink = KeepsakeCanvas.ink;
  switch (index) {
    case 14: // 海边的书签 — a piece of seaweed pressed between pages.
      art.piece(
        Path()
          ..moveTo(12, 15)
          ..lineTo(42, 10)
          ..quadraticBezierTo(46, 10, 46, 15)
          ..lineTo(51, 48)
          ..lineTo(18, 54)
          ..quadraticBezierTo(12, 55, 11, 50)
          ..lineTo(7, 22)
          ..quadraticBezierTo(6, 17, 12, 15)
          ..close(),
        teal,
      );
      art.piece(
        Path()
          ..moveTo(15, 47)
          ..lineTo(49, 41)
          ..lineTo(51, 48)
          ..lineTo(18, 54)
          ..quadraticBezierTo(11, 54, 15, 47)
          ..close(),
        cream,
      );
      art.piece(
        Path()
          ..moveTo(38, 46)
          ..quadraticBezierTo(39, 51, 49, 52)
          ..quadraticBezierTo(46, 55, 40, 54)
          ..quadraticBezierTo(41, 58, 39, 59)
          ..quadraticBezierTo(33, 54, 31, 47)
          ..close(),
        green,
      );
      art.line(13, 19, 16, 40);
    case 15: // 贝壳回音 — a pink scallop with a broad, ribbed fan.
      art.piece(
        Path()
          ..moveTo(25, 48)
          ..quadraticBezierTo(10, 38, 7, 29)
          ..quadraticBezierTo(4, 21, 13, 21)
          ..quadraticBezierTo(11, 11, 21, 15)
          ..quadraticBezierTo(25, 5, 32, 13)
          ..quadraticBezierTo(40, 4, 44, 15)
          ..quadraticBezierTo(56, 10, 52, 22)
          ..quadraticBezierTo(63, 21, 56, 32)
          ..quadraticBezierTo(49, 42, 38, 48)
          ..lineTo(40, 53)
          ..quadraticBezierTo(32, 56, 23, 53)
          ..close(),
        pink,
      );
      art.stroke(
        Path()
          ..moveTo(15, 26)
          ..quadraticBezierTo(20, 38, 28, 45)
          ..moveTo(24, 19)
          ..quadraticBezierTo(25, 33, 30, 44)
          ..moveTo(40, 18)
          ..quadraticBezierTo(38, 32, 34, 44)
          ..moveTo(50, 26)
          ..quadraticBezierTo(44, 38, 37, 45),
      );
      art.line(26, 49, 37, 49);
    case 16: // 蓝墨水 — a corked square bottle with a blue tide line.
      art.piece(
        Path()
          ..moveTo(25, 16)
          ..lineTo(39, 16)
          ..lineTo(39, 24)
          ..quadraticBezierTo(52, 26, 52, 34)
          ..lineTo(53, 48)
          ..quadraticBezierTo(53, 55, 47, 55)
          ..lineTo(17, 55)
          ..quadraticBezierTo(11, 55, 11, 49)
          ..lineTo(12, 34)
          ..quadraticBezierTo(12, 27, 25, 24)
          ..close(),
        cream,
      );
      art.piece(
        Path()
          ..moveTo(16, 36)
          ..quadraticBezierTo(22, 31, 32, 35)
          ..quadraticBezierTo(40, 39, 47, 33)
          ..lineTo(48, 49)
          ..quadraticBezierTo(48, 51, 45, 51)
          ..lineTo(19, 51)
          ..quadraticBezierTo(15, 51, 16, 47)
          ..close(),
        blue,
      );
      art.box(const Rect.fromLTWH(26, 8, 12, 10), 2, clay);
      art.box(const Rect.fromLTWH(22, 16, 20, 6), 2, teal);
      art.line(20, 39, 20, 43);
    case 17: // 沙上的字 — paw writing and the wave that erases it.
      art.piece(
        Path()
          ..moveTo(9, 28)
          ..quadraticBezierTo(15, 13, 34, 17)
          ..quadraticBezierTo(45, 17, 53, 28)
          ..quadraticBezierTo(62, 42, 48, 48)
          ..quadraticBezierTo(33, 54, 14, 47)
          ..quadraticBezierTo(3, 42, 9, 28)
          ..close(),
        gold,
      );
      art.piece(
        Path()
          ..moveTo(27, 49)
          ..quadraticBezierTo(35, 48, 40, 38)
          ..quadraticBezierTo(46, 24, 55, 28)
          ..quadraticBezierTo(60, 36, 54, 43)
          ..quadraticBezierTo(48, 52, 27, 49)
          ..close(),
        blue,
      );
      art.box(const Rect.fromLTWH(18, 23, 14, 10), 1.5, cream);
      art.line(19, 28, 31, 28);
      art.line(14, 38, 34, 38);
      art.line(24, 33, 24, 44);
    case 18: // 灯塔值班表 — a curled duty sheet with its lighthouse stamp.
      art.piece(
        Path()
          ..moveTo(15, 8)
          ..lineTo(47, 10)
          ..quadraticBezierTo(51, 10, 51, 15)
          ..lineTo(48, 48)
          ..lineTo(40, 55)
          ..lineTo(12, 53)
          ..quadraticBezierTo(9, 52, 10, 48)
          ..lineTo(12, 12)
          ..quadraticBezierTo(12, 9, 15, 8)
          ..close(),
        cream,
      );
      art.piece(
        Path()
          ..moveTo(17, 26)
          ..lineTo(20, 18)
          ..lineTo(25, 18)
          ..lineTo(27, 26)
          ..close(),
        clay,
      );
      art.line(19, 17, 23, 14);
      art.line(23, 14, 26, 17);
      art.line(31, 22, 42, 23);
      for (final y in [33.0, 43.0]) {
        art.stroke(
          Path()
            ..moveTo(16, y)
            ..lineTo(19, y + 3)
            ..lineTo(24, y - 3),
        );
        art.line(29, y + 1, 40, y + 2);
      }
      art.line(40, 54, 40, 48);
      art.line(40, 48, 47, 48);
    case 19: // 晒书架 — three cloth-bound books propped on a wooden rack.
      art.line(15, 42, 11, 53);
      art.line(49, 42, 54, 53);
      art.box(const Rect.fromLTWH(13, 17, 10, 25), 2, teal);
      art.box(const Rect.fromLTWH(24, 12, 12, 30), 2, clay);
      art.piece(
        Path()
          ..moveTo(36, 20)
          ..lineTo(46, 16)
          ..lineTo(55, 39)
          ..lineTo(44, 43)
          ..close(),
        lilac,
      );
      art.line(15, 23, 20, 23);
      art.line(27, 33, 33, 33);
      art.line(40, 24, 45, 22);
      art.box(const Rect.fromLTWH(7, 41, 50, 6), 2, gold);
    case 20: // 迷路的纽扣 — yellow thread sewn through a blue raincoat button.
      art.oval(32, 32, 46, 45, teal);
      art.oval(32, 31, 35, 34, blue);
      for (final x in [26.0, 38.0]) {
        for (final y in [25.0, 37.0]) {
          art.oval(x, y, 5, 5, ink);
        }
      }
      final thread = Paint()
        ..color = gold
        ..strokeWidth = 3.4
        ..strokeCap = StrokeCap.round;
      art.canvas.drawLine(const Offset(26, 25), const Offset(38, 37), thread);
      art.canvas.drawLine(const Offset(38, 25), const Offset(26, 37), thread);
    case 21: // 沙漏里的岛 — an island of sand below the narrow glass neck.
      art.piece(
        Path()
          ..moveTo(17, 12)
          ..lineTo(47, 12)
          ..quadraticBezierTo(45, 25, 35, 31)
          ..quadraticBezierTo(46, 39, 47, 52)
          ..lineTo(17, 52)
          ..quadraticBezierTo(18, 39, 29, 31)
          ..quadraticBezierTo(18, 24, 17, 12)
          ..close(),
        blue,
      );
      art.piece(
        Path()
          ..moveTo(21, 49)
          ..quadraticBezierTo(26, 45, 32, 39)
          ..quadraticBezierTo(36, 44, 43, 49)
          ..close(),
        gold,
      );
      art.line(32, 31, 32, 35);
      art.box(const Rect.fromLTWH(14, 8, 36, 6), 2.5, clay);
      art.box(const Rect.fromLTWH(14, 50, 36, 6), 2.5, clay);
    case 22: // 纸星星 — folds meet at a raised central ridge.
      art.piece(
        Path()
          ..moveTo(31, 7)
          ..lineTo(40, 23)
          ..lineTo(57, 26)
          ..lineTo(45, 39)
          ..lineTo(47, 55)
          ..lineTo(32, 48)
          ..lineTo(16, 55)
          ..lineTo(18, 38)
          ..lineTo(7, 26)
          ..lineTo(24, 23)
          ..close(),
        gold,
      );
      art.piece(
        Path()
          ..moveTo(31, 7)
          ..lineTo(33, 33)
          ..lineTo(40, 23)
          ..close(),
        cream,
      );
      art.piece(
        Path()
          ..moveTo(33, 33)
          ..lineTo(45, 39)
          ..lineTo(47, 55)
          ..close(),
        clay,
      );
      art.line(16, 55, 33, 33);
      art.line(7, 26, 33, 33);
    case 23: // 风向旗 — a forked roof pennant pointing in the wind.
      art.line(19, 12, 19, 54);
      art.piece(
        Path()
          ..moveTo(20, 14)
          ..quadraticBezierTo(28, 8, 38, 14)
          ..quadraticBezierTo(48, 19, 56, 14)
          ..lineTo(49, 25)
          ..lineTo(55, 30)
          ..quadraticBezierTo(48, 37, 36, 31)
          ..quadraticBezierTo(27, 27, 20, 32)
          ..close(),
        pink,
      );
      art.stroke(
        Path()
          ..moveTo(26, 18)
          ..quadraticBezierTo(31, 15, 37, 19),
      );
      art.oval(19, 10, 6, 6, gold);
      art.piece(
        Path()
          ..moveTo(10, 55)
          ..lineTo(19, 48)
          ..lineTo(29, 55)
          ..close(),
        teal,
      );
    case 24: // 海雾地图 — a route traced on a misted window pane.
      art.box(const Rect.fromLTWH(9, 10, 46, 44), 5, clay);
      art.box(const Rect.fromLTWH(14, 15, 36, 34), 3, blue);
      art.stroke(
        Path()
          ..moveTo(19, 41)
          ..quadraticBezierTo(22, 34, 28, 37)
          ..cubicTo(36, 40, 40, 34, 34, 30)
          ..quadraticBezierTo(28, 26, 38, 23),
      );
      art.oval(40, 23, 6, 6, gold);
      art.line(19, 23, 23, 19);
      art.line(20, 28, 27, 21);
    case 25: // 潮声唱片 — a record with concentric grooves and a sea-blue label.
      art.oval(32, 32, 48, 48, ink);
      final groove = Paint()
        ..color = lilac
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.7
        ..strokeCap = StrokeCap.round;
      for (final radius in [16.0, 20.0]) {
        final ring = Rect.fromCircle(
          center: const Offset(32, 32),
          radius: radius,
        );
        art.canvas.drawArc(ring, 3.32, 1.08, false, groove);
        art.canvas.drawArc(ring, 0.19, 1.05, false, groove);
      }
      art.oval(32, 32, 19, 19, teal);
      art.oval(32, 32, 4, 4, cream);
    case 26: // 月光阅览室 — a crescent lighting an open book.
      art.piece(
        Path()
          ..moveTo(34, 7)
          ..cubicTo(23, 8, 22, 22, 31, 25)
          ..quadraticBezierTo(40, 28, 44, 19)
          ..quadraticBezierTo(29, 24, 34, 7)
          ..close(),
        gold,
      );
      art.piece(
        Path()
          ..moveTo(8, 30)
          ..quadraticBezierTo(21, 25, 32, 33)
          ..quadraticBezierTo(42, 25, 56, 30)
          ..lineTo(54, 51)
          ..quadraticBezierTo(42, 46, 32, 54)
          ..quadraticBezierTo(21, 47, 10, 51)
          ..close(),
        cream,
      );
      art.line(32, 33, 32, 53);
      art.stroke(
        Path()
          ..moveTo(15, 36)
          ..quadraticBezierTo(21, 35, 26, 39)
          ..moveTo(38, 39)
          ..quadraticBezierTo(44, 35, 49, 36),
      );
    case 27: // 最后一封信 — a rolled note in a corked drifting bottle.
      art.canvas.save();
      art.canvas.translate(32, 32);
      art.canvas.rotate(0.47);
      art.canvas.translate(-32, -32);
      art.piece(
        Path()
          ..moveTo(26, 13)
          ..lineTo(38, 13)
          ..lineTo(38, 23)
          ..quadraticBezierTo(45, 28, 45, 35)
          ..lineTo(45, 49)
          ..quadraticBezierTo(45, 57, 37, 57)
          ..lineTo(27, 57)
          ..quadraticBezierTo(19, 57, 19, 49)
          ..lineTo(19, 35)
          ..quadraticBezierTo(19, 28, 26, 23)
          ..close(),
        teal,
      );
      art.box(const Rect.fromLTWH(26, 29, 12, 23), 3, cream);
      art.line(29, 35, 34, 35);
      art.line(29, 39, 33, 39);
      art.box(const Rect.fromLTWH(27, 6, 10, 9), 2, clay);
      art.box(const Rect.fromLTWH(24, 13, 16, 5), 2, blue);
      art.canvas.restore();
  }
}
