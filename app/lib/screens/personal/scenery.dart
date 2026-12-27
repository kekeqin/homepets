import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Small filled shapes shared by the garden and the two window views.
class Scenery {
  Scenery(this.c, this.night);

  final Canvas c;
  final bool night;
  final Paint _fill = Paint();
  final Paint _line = Paint()
    ..style = PaintingStyle.stroke
    ..strokeJoin = StrokeJoin.round
    ..strokeCap = StrokeCap.round;

  Color shade(int sun, int moon) => Color(night ? moon : sun);

  void path(Path path, Color color) => c.drawPath(path, _fill..color = color);

  void oval(double x, double y, double rx, double ry, Color color) =>
      c.drawOval(
        Rect.fromCenter(center: Offset(x, y), width: rx * 2, height: ry * 2),
        _fill..color = color,
      );

  void dot(double x, double y, double r, Color color) =>
      c.drawCircle(Offset(x, y), r, _fill..color = color);

  void box(
    double x,
    double y,
    double w,
    double h,
    double radius,
    Color color,
  ) => c.drawRRect(
    RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(radius)),
    _fill..color = color,
  );

  void stroke(Path path, Color color, double width) => c.drawPath(
    path,
    _line
      ..color = color
      ..strokeWidth = width,
  );

  void line(
    double x,
    double y,
    double x1,
    double y1,
    double width,
    Color color,
  ) => c.drawLine(
    Offset(x, y),
    Offset(x1, y1),
    _line
      ..color = color
      ..strokeWidth = width,
  );

  void wash(Rect rect, Color top, Color bottom) => c.drawRect(
    rect,
    Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [top, bottom],
      ).createShader(rect),
  );

  void at(
    double x,
    double y,
    double scale,
    void Function() draw, {
    double turn = 0,
  }) {
    c.save();
    c.translate(x, y);
    c.scale(scale);
    if (turn != 0) c.rotate(turn);
    draw();
    c.restore();
  }

  void sparkle(double x, double y, double r, Color color) {
    at(x, y, r, () {
      path(
        Path()
          ..moveTo(0, -1.2)
          ..quadraticBezierTo(.1, -.2, .88, 0)
          ..quadraticBezierTo(.1, .12, 0, 1)
          ..quadraticBezierTo(-.11, .14, -.88, 0)
          ..quadraticBezierTo(-.08, -.15, 0, -1.2)
          ..close(),
        color,
      );
    });
  }

  void cloud(double x, double y, double scale) {
    final color = shade(0xeaffffff, 0x337d97d6);
    at(x, y, scale, () {
      path(
        Path()
          ..moveTo(-44, 0)
          ..cubicTo(-47, -8, -37, -13, -29, -12)
          ..cubicTo(-26, -35, 1, -38, 9, -19)
          ..cubicTo(16, -27, 31, -21, 32, -12)
          ..cubicTo(46, -13, 50, -1, 43, 0)
          ..close(),
        color,
      );
      line(-20, 6, 20, 6, 3.4, color.withValues(alpha: .48));
      line(27, 6, 33, 6, 3.4, color.withValues(alpha: .48));
    });
  }

  void orb(double x, double y, double radius) {
    final light = shade(0xffffdf71, 0xfffff1bd);
    if (!night) {
      at(x, y, radius, () {
        for (var i = 0; i < 12; i++) {
          c.rotate(math.pi / 6);
          line(1.16, 0, 1.32, 0, .11, const Color(0xfffff3b3));
        }
      });
    }
    dot(x, y, radius * 1.58, light.withValues(alpha: .11));
    dot(x, y, radius * 1.23, light.withValues(alpha: .13));
    dot(x, y, radius, light);
    if (night) {
      final mark = shade(0xffffe39d, 0xffffe3a5);
      dot(x + radius * .53, y - radius * .18, radius * .16, mark);
      dot(x - radius * .35, y + radius * .45, radius * .19, mark);
    }
  }

  void flower(double x, double y, double size, Color petal) {
    at(x, y, size, () {
      final stem = shade(0xff55a56f, 0xff4a9482);
      line(0, 0, 1, 10, 1.9, stem);
      oval(-2.5, 7, 3.1, 1.7, stem);
      oval(3.1, 5, 2.8, 1.6, stem);
      for (var i = 0; i < 5; i++) {
        dot(0, -3.1, 2.65, petal);
        c.rotate(2 * math.pi / 5);
      }
      dot(0, 0, 2.35, const Color(0xffffb440));
    });
  }
}
