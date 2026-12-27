import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'outfit_art.dart';

const sproutExperience = 8;
const bloomExperience = 24;

String growthStage(int experience) => switch (experience) {
  >= bloomExperience => '成年期',
  >= sproutExperience => '成长期',
  _ => '幼年期',
};

/// Full-body companion, or a close-up for navigation and small avatars.
class Piglet extends StatefulWidget {
  const Piglet({
    super.key,
    this.size = 144,
    this.experience = 0,
    this.head = '',
    this.neck = '',
    this.coat = 'rose',
    this.happy = false,
    this.petted = false,
    this.away = false,
    this.sleeping = false,
    this.animate = true,
    this.faceOnly = false,
  });

  final double size;
  final int experience;
  final String head, neck, coat;
  final bool happy, petted, away, sleeping, animate, faceOnly;

  @override
  State<Piglet> createState() => _PigletState();
}

class _PigletState extends State<Piglet> with SingleTickerProviderStateMixin {
  late final motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 4800),
  )..addListener(blink);
  bool blinking = false;

  void blink() {
    final closed = motion.value >= .69 && motion.value < .725;
    if (blinking != closed) setState(() => blinking = closed);
  }

  void syncMotion() {
    if (widget.animate &&
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled) {
      if (!motion.isAnimating) motion.repeat();
    } else {
      motion.reset();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    syncMotion();
  }

  @override
  void didUpdateWidget(Piglet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animate != widget.animate) syncMotion();
  }

  @override
  void dispose() {
    motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mood = widget.happy
        ? '开心'
        : widget.sleeping
        ? '睡觉'
        : widget.away
        ? '旅行'
        : '微笑';
    return Semantics(
      image: true,
      textDirection: Directionality.maybeOf(context) ?? TextDirection.ltr,
      label: '小猪，$mood',
      child: SizedBox.square(
        dimension: widget.size,
        child: Stack(
          alignment: Alignment.center,
          fit: StackFit.expand,
          children: [
            if (!widget.faceOnly) const CustomPaint(painter: _Shadow()),
            Flow(
              clipBehavior: Clip.none,
              delegate: _Breath(
                motion,
                widget.happy && !widget.petted,
                widget.away && !widget.sleeping,
                widget.faceOnly,
              ),
              children: [
                CustomPaint(painter: _PigletPainter(widget, motion, blinking)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// Moving the cached drawing keeps the shadow still. Only a blink, outfit
// change or walking stride needs fresh paths.
class _Breath extends FlowDelegate {
  _Breath(this.motion, this.happy, this.walking, this.faceOnly)
    : super(repaint: motion);
  final Animation<double> motion;
  final bool happy, walking, faceOnly;
  @override
  void paintChildren(FlowPaintingContext context) {
    final phase = motion.value * 2 * math.pi;
    final inhale = 1 - math.cos(phase);
    final lift = happy
        ? 3.5 * (1 - math.cos(phase * 5))
        : walking
        ? 2.2 * (1 - math.cos(phase * 10))
        : 0;
    final scale = context.size.shortestSide / 200;
    final stretch = inhale * .007;
    final matrix = Matrix4.diagonal3Values(1, 1 + stretch, 1)
      ..setTranslationRaw(
        0,
        -(stretch * (faceOnly ? 100 : 186) + lift) * scale,
        0,
      );
    context.paintChild(0, transform: matrix);
  }

  @override
  bool shouldRepaint(_Breath old) =>
      motion != old.motion ||
      happy != old.happy ||
      walking != old.walking ||
      faceOnly != old.faceOnly;
}

class _Shadow extends CustomPainter {
  const _Shadow();
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(size.width * .495, size.height * .94),
        width: size.width * .66,
        height: size.height * .085,
      ),
      Paint()..color = const Color(0x36504a35),
    );
  }

  @override
  bool shouldRepaint(_Shadow old) => false;
}

class _PigletPainter extends CustomPainter {
  _PigletPainter(this.pig, this.motion, this.blinking)
    : super(repaint: pig.away && !pig.sleeping ? motion : null);
  final Piglet pig;
  final Animation<double> motion;
  final bool blinking;

  @override
  bool shouldRepaint(_PigletPainter old) =>
      old.blinking != blinking ||
      old.pig.experience != pig.experience ||
      old.pig.coat != pig.coat ||
      old.pig.head != pig.head ||
      old.pig.neck != pig.neck ||
      old.pig.happy != pig.happy ||
      old.pig.petted != pig.petted ||
      old.pig.sleeping != pig.sleeping ||
      old.pig.away != pig.away ||
      old.pig.faceOnly != pig.faceOnly ||
      old.pig.animate != pig.animate;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(size.shortestSide / (pig.faceOnly ? 166 : 200));
    canvas.translate(pig.faceOnly ? -94 : -100, pig.faceOnly ? -73 : -95);
    final stride = math.sin(motion.value * 10 * math.pi);
    _PigArt(canvas, pig, blinking, stride).draw();
    canvas.restore();
  }
}

class _PigArt {
  _PigArt(this.c, this.pig, this.blinking, this.stride);
  final Canvas c;
  final Piglet pig;
  final bool blinking;
  final double stride;
  static const ink = 0xffa4524f;
  late final age = pig.experience >= bloomExperience
      ? 2
      : pig.experience >= sproutExperience
      ? 1
      : 0;
  late final sleeping = pig.sleeping && !pig.happy;
  late final walking = pig.away && !pig.sleeping;
  late final coat = switch (pig.coat) {
    'cream' => (light: 0xfffffbee, main: 0xffffebcb, shade: 0xffffc08b),
    'peach' => (light: 0xffffead8, main: 0xffffba8b, shade: 0xfffb8c6c),
    _ => (light: 0xffffebe6, main: 0xffffc1bc, shade: 0xfffa9695),
  };
  Path oval(double x, double y, double w, double h) =>
      Path()
        ..addOval(Rect.fromCenter(center: Offset(x, y), width: w, height: h));
  void line(Path p, int color, [double width = 2.8]) {
    c.drawPath(
      p,
      Paint()
        ..color = Color(color)
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
  }

  void fill(Path p, int color, [int? edge, double width = 3]) {
    c.drawPath(p, Paint()..color = Color(color));
    if (edge != null) line(p, edge, width);
  }

  void glow(
    Path p,
    int light,
    int mid,
    int dark, [
    int? edge,
    double width = 3,
  ]) {
    final bounds = p.getBounds();
    final paint = Paint()
      ..shader = ui.Gradient.radial(
        Offset(
          bounds.left + bounds.width * .39,
          bounds.top + bounds.height * .28,
        ),
        bounds.longestSide * .77,
        [Color(light), Color(mid), Color(dark)],
        const [0, .64, 1],
      );
    c.drawPath(p, paint);
    if (edge != null) line(p, edge, width);
  }

  void eye(double x, double y, double w, double h) {
    fill(oval(x, y, w, h), 0xff482629);
    fill(oval(x + .8, y + h * .24, w * .72, h * .34), 0xff804238);
    fill(oval(x - w * .12, y - h * .19, w * .4, w * .4), 0xfffffbed);
    fill(oval(x + w * .19, y + h * .2, w * .17, w * .17), 0xffffcfac);
  }

  void tail(Path curl) {
    line(curl, ink, 9);
    line(curl, 0xffff958f, 4);
  }

  void draw() {
    if (pig.faceOnly) {
      face();
      return;
    }
    if (sleeping) {
      c.translate(0, 47);
      c.scale(1, .75);
    }
    tail(
      Path()
        ..moveTo(141, 158)
        ..cubicTo(173, 162, 191, 135, 175, 133)
        ..cubicTo(158, 130, 172, 159, 192, 137),
    );
    if (walking) backpack();
    for (final side in [-1.0, 1.0]) {
      final step = walking ? stride * side : 0.0;
      c.save();
      c.translate(
        94 + side * (29 + age * 3) + step * 9,
        171 - math.max(step, 0) * 9,
      );
      c.rotate(.11 * side + step * .4);
      glow(oval(0, 0, 31, 32), coat.main, coat.shade, 0xffe77777, ink);
      hoof(14, 6);
      c.restore();
    }
    glow(
      oval(94, 133 - age * 3, 114 + age * 7, 90 + age * 3),
      coat.light,
      coat.main,
      coat.shade,
      ink,
    );
    fill(oval(94, 151 - age * 2, 70 + age * 4, 46 + age * 2), 0x90fff4df);
    for (final side in [-1.0, 1.0]) {
      c.save();
      c.translate(94 + side * (44 + age * 3), 135);
      c.rotate(
        pig.happy && !pig.petted
            ? -side * 1.45
            : side * .43 + (walking ? .66 * stride : 0),
      );
      glow(oval(0, 0, 26, 42), coat.light, coat.main, coat.shade, ink);
      hoof(11, 9);
      c.restore();
    }
    c.save();
    c.translate(94, 172 - age * 4);
    c.scale(1.3 + age * .07, 1.12);
    paintCompanionOutfit(c, neck: pig.neck);
    c.restore();
    face();
    if (sleeping) snore();
    if (pig.happy || pig.petted) heart();
  }

  void hoof(double width, double y) {
    c.save();
    c.translate(0, y);
    c.scale(width / 14);
    fill(
      Path()
        ..moveTo(-14, 0)
        ..quadraticBezierTo(-4, -3, 0, 2)
        ..quadraticBezierTo(4, -3, 14, 0)
        ..cubicTo(11, 14, -10, 14, -14, 0),
      0xffbe7166,
      ink,
      2,
    );
    c.restore();
  }

  void backpack() {
    c.save();
    c.translate(155, 89);
    c.rotate(.19);
    fill(
      Path()..addRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(-21, -19, 56, 56),
          const Radius.circular(14),
        ),
      ),
      0xff3d9b92,
      0xff46685b,
    );
    fill(
      Path()..addRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(-24, -21, 61, 30),
          const Radius.circular(13),
        ),
      ),
      0xff75cbb8,
      0xff46685b,
    );
    fill(
      Path()..addRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(19, 3, 11, 17),
          const Radius.circular(4),
        ),
      ),
      0xffffcb5e,
      0xff88593c,
      2,
    );
    c.restore();
  }

  void heart() {
    c.save();
    c.translate(176, 24);
    c.rotate(.28);
    fill(
      Path()
        ..moveTo(0, 14)
        ..cubicTo(-28, -2, -9, -19, 0, -7)
        ..cubicTo(8, -19, 28, -2, 0, 14),
      0xffff6479,
      0xfffff8e6,
      3,
    );
    c.restore();
  }

  void snore() {
    for (final i in [0.0, 1.0]) {
      c.save();
      c.translate(134 + 22 * i, -12 - 28 * i);
      c.rotate(.18);
      final z = Path()
        ..moveTo(-7, -9)
        ..lineTo(7, -9)
        ..lineTo(-7, 9)
        ..lineTo(7, 9);
      line(z, 0xff696185, 8);
      line(z, 0xfffff7d8, 4);
      c.restore();
    }
  }

  void face() {
    c.save();
    c.translate(94, 78 - (pig.faceOnly ? 0 : age * 2));
    c.rotate(
      pig.petted
          ? .13
          : pig.happy
          ? -.074
          : sleeping
          ? .095
          : -.033,
    );
    if (!pig.faceOnly) c.scale(1 - age * .035, 1 - age * .034);
    c.translate(-94, -78);
    final head = Path()
      ..moveTo(94, 22)
      ..cubicTo(138, 22, 162, 42, 168, 76)
      ..cubicTo(187, 118, 139, 134, 94, 134)
      ..cubicTo(49, 134, 1, 118, 20, 76)
      ..cubicTo(26, 42, 50, 22, 94, 22);
    glow(head, coat.light, coat.main, coat.shade, ink, pig.faceOnly ? 4 : 2.9);
    if (age > 0) {
      c.save();
      c.clipPath(head);
      if (age == 2) {
        fill(oval(150, 43, 57, 54), 0x88f78972);
        fill(oval(111, 41, 13, 12), 0x99f78972);
      }
      fill(oval(133, 48, 21, 17), 0xaff78972);
      c.restore();
    }
    for (final side in [-1.0, 1.0]) {
      ear(side);
    }
    for (final side in [-1.0, 1.0]) {
      final x = 94 + side * 52;
      glow(oval(x, 97, 35, 21), 0xbaff9791, 0x99ff7e80, 0x38ff7779);
      if (!pig.faceOnly) {
        fill(oval(x - 4, 95, 5, 4), 0xffffddcb);
        fill(oval(x + 3, 94, 3, 3), 0xffffddcb);
      }
      expression(94 + side * 35);
      if (!pig.faceOnly && !sleeping) {
        line(
          Path()
            ..moveTo(94 + side * 29, 58)
            ..quadraticBezierTo(94 + side * 34, 55, 94 + side * 37, 57),
          0xffc47462,
          2.7,
        );
      }
    }
    snout();
    c.save();
    c.translate(70, 38);
    c.rotate(-.39);
    fill(oval(0, 0, 18, 8), 0x90fff9e9);
    c.restore();
    if (pig.head.isNotEmpty) {
      c.translate(94, 133);
      c.scale(1.09, 1.17);
      paintCompanionOutfit(c, head: pig.head);
    }
    c.restore();
  }

  void ear(double side) {
    c.save();
    c.translate(94 + side * 30, 27);
    c.scale(side, 1);
    c.rotate((side < 0 ? .08 : -.08) - age * .095);
    c.translate(-30, -27);
    glow(
      Path()
        ..moveTo(29, 27)
        ..cubicTo(42, 13, 66, 6, 77, 18)
        ..cubicTo(87, 28, 86, 62, 74, 62)
        ..cubicTo(63, 60, 48, 35, 29, 27),
      0xffffd4bf,
      0xffffa292,
      0xffe97574,
      ink,
      2.6,
    );
    fill(
      Path()
        ..moveTo(43, 26)
        ..cubicTo(57, 19, 78, 16, 76, 48)
        ..quadraticBezierTo(59, 30, 43, 26),
      0xffe77171,
    );
    glow(
      Path()
        ..moveTo(29, 26)
        ..cubicTo(41, 10, 72, 10, 77, 18)
        ..cubicTo(63, 14, 54, 45, 42, 49)
        ..cubicTo(36, 51, 36, 33, 29, 26),
      0xffffc5bc,
      0xffffa194,
      0xffff807f,
      ink,
      2.4,
    );
    c.restore();
  }

  void expression(double x) {
    if (sleeping || pig.petted || blinking && !pig.happy) {
      line(
        Path()
          ..moveTo(x - 8, 80)
          ..quadraticBezierTo(x, 87, x + 8, 80),
        0xff733633,
        3.8,
      );
    } else if (pig.happy) {
      line(
        Path()
          ..moveTo(x - 8, 82)
          ..quadraticBezierTo(x, 68, x + 8, 82),
        0xff592c2c,
        4.7,
      );
    } else {
      eye(x, 79, pig.faceOnly ? 18 : 15, pig.faceOnly ? 23 : 20);
    }
  }

  void snout() {
    if (pig.happy && !pig.petted) {
      fill(oval(94, 111, 23, 23), 0xff8a3b40);
      fill(oval(94, 117, 16, 8), 0xfffa716b);
    } else if (!sleeping) {
      line(
        Path()
          ..moveTo(86, 115)
          ..quadraticBezierTo(94, 124, 102, 115),
        0xff7f3935,
        3,
      );
    }
    fill(oval(94, 100, 56, 30), 0x44d75f58);
    final nose = Path()
      ..moveTo(94, 79)
      ..cubicTo(112, 79, 122, 88, 122, 98)
      ..cubicTo(122, 116, 66, 116, 66, 98)
      ..cubicTo(66, 88, 76, 79, 94, 79);
    glow(nose, 0xffffc9b3, 0xffff8f87, 0xffef6e72, 0xffb75452, 2.6);
    for (final x in [84.0, 104.0]) {
      fill(oval(x, 95, pig.faceOnly ? 10 : 8.5, 13), 0xff8a3b40);
    }
    fill(oval(90, 85, 9, 3), 0xffffeddb);
  }
}
