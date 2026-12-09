import 'package:flutter/material.dart';

/// Flat fills and rounded outlines in the room objects' 64-unit drawing space.
class KeepsakeCanvas {
  KeepsakeCanvas(this.canvas);

  final Canvas canvas;
  static const ink = Color(0xff55473e);
  static const cream = Color(0xfff7e7c9);
  static const gold = Color(0xffe2b967);
  static const clay = Color(0xffcc9775);
  static const green = Color(0xff829d76);
  static const teal = Color(0xff8aaba8);
  static const blue = Color(0xffa2c1c6);
  static const pink = Color(0xffd6a299);
  static const lilac = Color(0xffb7aac6);

  final _outline = Paint()
    ..color = ink
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2.3
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  void stroke(Path path) => canvas.drawPath(path, _outline);

  void piece(Path path, Color color) {
    canvas.drawPath(path, Paint()..color = color);
    stroke(path);
  }

  void line(double x1, double y1, double x2, double y2) =>
      canvas.drawLine(Offset(x1, y1), Offset(x2, y2), _outline);

  void oval(double cx, double cy, double width, double height, Color color) =>
      piece(
        Path()..addOval(
          Rect.fromCenter(center: Offset(cx, cy), width: width, height: height),
        ),
        color,
      );

  void box(Rect rect, double radius, Color color) => piece(
    Path()..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(radius))),
    color,
  );
}
