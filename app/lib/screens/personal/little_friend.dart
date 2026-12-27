import 'package:flutter/material.dart';

class LittleFriend extends StatelessWidget {
  const LittleFriend({super.key, required this.name, this.size = 50});
  final String name;
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label: name,
    child: CustomPaint(size: Size.square(size), painter: _FriendPainter(name)),
  );
}

class _FriendPainter extends CustomPainter {
  const _FriendPainter(this.name);
  final String name;

  @override
  bool shouldRepaint(_FriendPainter old) => old.name != name;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.save();
    canvas.translate(size.width * .5, size.height * .5);
    canvas.scale(size.shortestSide / 100);
    final chick = name == '团子鸡', cat = name == '团子猫', egg = name == '伙伴蛋';
    final ink = Color(chick || cat ? 0xff9f5936 : 0xff815a60);
    final fill = Color(
      chick
          ? 0xffffda67
          : cat
          ? 0xffffaf69
          : 0xfffff6df,
    );
    final line = Paint()
      ..color = ink
      ..strokeWidth = 3.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    void draw(Path path, Color color, {bool edge = true}) {
      canvas.drawPath(path, Paint()..color = color);
      if (edge) canvas.drawPath(path, line);
    }

    void oval(
      double x,
      double y,
      double w,
      double h,
      Color color, {
      bool edge = false,
    }) => draw(
      Path()
        ..addOval(Rect.fromCenter(center: Offset(x, y), width: w, height: h)),
      color,
      edge: edge,
    );
    oval(0, 40, 78, 13, const Color(0x33544c38));
    if (egg) {
      final shape = Path()
        ..moveTo(0, -41)
        ..cubicTo(34, -41, 58, 42, 0, 42)
        ..cubicTo(-58, 42, -34, -41, 0, -41);
      draw(shape, const Color(0xfffff5dc));
      canvas.clipPath(shape);
      const orange = Color(0xffffb56a);
      oval(0, -22, 14, 16, orange);
      oval(-27, 4, 21, 25, orange);
      oval(15, 10, 22, 20, orange);
      oval(-8, 29, 13, 11, orange);
      canvas.restore();
      return;
    }
    if (chick) {
      draw(
        Path()
          ..moveTo(-7, -17)
          ..cubicTo(-28, -47, -3, -49, 0, -33)
          ..cubicTo(14, -49, 28, -31, 5, -15),
        const Color(0xffff9b53),
      );
    }
    for (final side in [-1.0, 1.0]) {
      canvas.save();
      canvas.scale(side, 1);
      if (cat) {
        draw(
          Path()
            ..moveTo(7, -18)
            ..quadraticBezierTo(31, -44, 34, -32)
            ..lineTo(38, 0),
          fill,
        );
        oval(27, -17, 9, 12, const Color(0xffff8274));
      } else if (!chick) {
        canvas.translate(17, -24);
        canvas.rotate(.32);
        oval(0, 0, 20, 45, fill, edge: true);
        oval(0, -1, 9, 30, const Color(0xffffa5a4));
      }
      canvas.restore();
      oval(
        21 * side,
        36,
        24,
        14,
        chick ? const Color(0xffffa559) : fill,
        edge: true,
      );
    }
    final body = Path()
      ..moveTo(0, -22)
      ..cubicTo(51, -22, 63, 39, 0, 39)
      ..cubicTo(-63, 39, -51, -22, 0, -22);
    draw(body, fill);
    if (cat) {
      oval(0, 21, 38, 26, const Color(0xffffe4ba));
      for (final x in [-9.0, 0.0, 9.0]) {
        oval(x, -15, 5, 10, const Color(0xffe67745));
      }
    }
    for (final side in [-1.0, 1.0]) {
      oval(side * 15, 5, 8, 11, const Color(0xff552f2e));
      oval(side * 15 - 1, 3, 3, 3, Colors.white);
      oval(side * 25, 15, 14, 8, const Color(0xffff9990));
      if (cat) {
        canvas.drawLine(Offset(side * 30, 10), Offset(side * 45, 6), line);
      }
    }
    if (chick) {
      draw(
        Path()
          ..moveTo(-8, 12)
          ..quadraticBezierTo(0, 2, 8, 12)
          ..quadraticBezierTo(0, 22, -8, 12),
        const Color(0xffff9558),
      );
    } else {
      canvas.drawPath(
        Path()
          ..moveTo(-8, 15)
          ..quadraticBezierTo(-5, 19, 0, 13)
          ..quadraticBezierTo(5, 19, 8, 15),
        line,
      );
      oval(0, 11, 7, 5, ink);
    }
    canvas.restore();
  }
}
