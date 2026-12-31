import 'dart:math' as math;
import 'package:flutter/material.dart';

import 'scenery.dart';

/// The sky can grow above the garden, but the horizon, grass and the pig's
/// feet stay aligned. Keep the middle third free of dark foreground objects.
void paintTravelBackdrop(
  Canvas canvas,
  Size size, {
  required bool night,
  required bool away,
  required Color ground,
  double toolbarBottom = 0,
}) {
  final a = Scenery(canvas, night);
  final s = a.shade;
  final width = size.width;
  final height = size.height;
  a.wash(
    Offset.zero & size,
    s(0xff8edcff, 0xff303c76),
    s(0xffe6fbff, 0xff8e98d0),
  );
  final unit = math.min(width / 400, height / 242);
  final y = height * .59;
  // On the home screen keep the sun clear of the roof and balance buttons.
  // A narrow landscape pane has no gap between them, so use the sky below.
  final radius = unit * 24;
  final toolsCoverSky =
      toolbarBottom > 0 &&
      height * .28 - radius < toolbarBottom &&
      width * .34 - radius < (away ? 125 : 173);
  final x = width * (toolsCoverSky ? .38 : .66);
  final orbY = !toolsCoverSky
      ? height * .28
      : width < 300
      ? math.min(toolbarBottom + radius * 1.15, height * .39 - radius)
      : height * .225;
  a.orb(x, orbY, radius);
  a.cloud(width * (toolsCoverSky ? .675 : .305), height * .32, unit * .72);
  a.cloud(width * .54, height * .164, unit * .37);
  a.cloud(width * .83, height * .41, unit * .55);
  if (night) {
    for (final (x, y, size) in const [
      (.34, .22, 3.6),
      (.48, .29, 4.3),
      (.56, .36, 2.7),
      (.71, .11, 2.8),
      (.42, .1, 2.3),
      (.8, .23, 4.8),
    ]) {
      a.sparkle(x * width, y * height, size * unit, const Color(0xfffff7db));
    }
  }

  canvas.save();
  canvas.translate(0, y);
  canvas.scale(width / 400, height / 300);
  a.path(
    Path()
      ..moveTo(0, 0)
      ..lineTo(0, -78)
      ..quadraticBezierTo(90, -91, 171, -51)
      ..quadraticBezierTo(216, -29, 251, -54)
      ..quadraticBezierTo(327, -110, 400, -70)
      ..lineTo(400, 30)
      ..lineTo(0, 30)
      ..close(),
    s(0xff8ed9c5, 0xff566e9d),
  );
  a.path(
    Path()
      ..moveTo(0, 0)
      ..quadraticBezierTo(91, -88, 171, -35)
      ..quadraticBezierTo(224, -8, 286, -33)
      ..quadraticBezierTo(356, -66, 400, -51)
      ..lineTo(400, 37)
      ..lineTo(0, 37)
      ..close(),
    s(0xff76c696, 0xff446b85),
  );
  for (final (x, y, r) in const [
    (0.0, -24.0, 26.0),
    (67.0, -22.0, 28.0),
    (107.0, -12.0, 28.0),
    (135.0, -16.0, 14.0),
    (151.0, -9.0, 10.0),
    (269.0, -5.0, 10.0),
    (293.0, -4.0, 20.0),
    (307.0, -16.0, 22.0),
    (359.0, -25.0, 32.0),
  ]) {
    a.oval(x, y, r, r * 1.37, s(0xff57b588, 0xff326477));
  }
  a.path(
    Path()
      ..moveTo(0, 12)
      ..quadraticBezierTo(141, -18, 298, -6)
      ..quadraticBezierTo(380, 0, 400, -6)
      ..lineTo(400, 124)
      ..lineTo(0, 124)
      ..close(),
    ground,
  );
  a.path(
    Path()
      ..moveTo(0, 6)
      ..quadraticBezierTo(130, -24, 227, -4)
      ..quadraticBezierTo(314, 0, 400, -6)
      ..lineTo(400, 25)
      ..quadraticBezierTo(321, 36, 205, 17)
      ..quadraticBezierTo(93, 6, 0, 37)
      ..close(),
    s(0xff93d584, 0xff437374),
  );
  if (away) {
    a.path(
      Path()
        ..moveTo(240, -7)
        ..cubicTo(385, 17, 131, 34, 293, 124)
        ..lineTo(392, 124)
        ..cubicTo(142, 36, 413, 15, 255, -7)
        ..close(),
      s(0xffffe2ad, 0xff899a91),
    );
  } else {
    // A little pool of sunlight and a winding stream after the rain.
    a.oval(202, 71, 126, 23, s(0xffb5e895, 0xff487973));
    a.oval(201, 79, 93, 14, s(0xffbdeb99, 0xff507e74));
    a.path(
      Path()
        ..moveTo(301, 66)
        ..cubicTo(331, 55, 335, 65, 353, 63)
        ..cubicTo(401, 62, 381, 79, 354, 77)
        ..cubicTo(341, 76, 336, 84, 312, 80)
        ..cubicTo(288, 79, 282, 73, 301, 66)
        ..close(),
      s(0xff7fcbb6, 0xff34637a),
    );
    a.oval(332, 71, 36, 6, s(0xffa1e5ef, 0xff58889c));
    a.line(310, 70, 323, 70, 2.7, s(0xffe1fbfc, 0xff96c1ca));
    a.line(336, 74, 342, 74, 2, s(0xffd2faf7, 0xff96c1ca));
    a.sparkle(349, 66, 5, const Color(0xfffff9e9));
  }
  canvas.restore();

  // Foreground objects keep their proportions on short and tall screens.
  _fence(a, width * .07, height * .602, unit);
  if (!away) _birdhouse(a, width * .781, height * .578, unit);
  _tree(a, 0, y + 13 * unit, unit, false, height);
  _tree(a, width, y + 9 * unit, unit * .85, true, height);
  for (final (x0, y0, scale) in const [
    (0.0, .69, 1.02),
    (1.0, .685, .94),
    (.087, .701, .57),
    (.962, .723, .51),
  ]) {
    _bush(a, width * x0, height * y0, unit * scale);
  }
  for (final (x0, y0, radius) in const [
    (.067, .81, 1.2),
    (.298, .858, .73),
    (.89, .9, .85),
    (.731, .72, .68),
    (.194, .734, .67),
    (.76, .91, .9),
    (.175, .924, .56),
    (.9, .773, .61),
  ]) {
    final x = width * x0, yy = height * y0, r = radius * unit;
    final blade = s(0xff7fc878, 0xff518578);
    a.line(x - 4 * r, yy - 3 * r, x, yy, 2.7 * r, blade);
    a.line(x, yy, x + r, yy - 5 * r, 2.7 * r, blade);
    a.line(x + 4 * r, yy - 1 * r, x + 6 * r, yy - 3 * r, 2.7 * r, blade);
  }
  final white = s(0xfffffff5, 0xfff4e7b3);
  final gold = s(0xffffdf69, 0xffe6be71);
  final rose = s(0xffff9e9b, 0xffdf94a6);
  for (final (x0, y0, scale, color) in [
    (.16, .777, 1.02, white),
    (.123, .807, .76, gold),
    (.218, .835, .54, rose),
    (.829, .725, .74, white),
    (.861, .713, .64, rose),
    (.95, .873, .94, white),
    (.066, .907, .68, white),
    (.086, .893, .78, rose),
    (.038, .873, .97, gold),
  ]) {
    a.flower(x0 * width, y0 * height, unit * scale, color);
  }
  if (!away) {
    _mushroom(a, width * .047, height * .733, unit * .95);
    _mushroom(a, width * .091, height * .743, unit * .57);
  }
}

void _tree(
  Scenery a,
  double x,
  double y,
  double unit,
  bool flip,
  double height,
) {
  final c = a.c, s = a.shade;
  c.save();
  c.translate(x, y);
  c.scale((flip ? -1 : 1) * unit, unit);
  final bark = s(0xffb77751, 0xff544f6a);
  final heart = s(0xffd4935f, 0xff625776);
  final leaf = s(0xff44b483, 0xff255668);
  final shadow = s(0xff319273, 0xff204960);
  final light = s(0xff79cf85, 0xff336e78);
  final top = -math.max(174.0, height * .65 / unit);
  a.oval(18, 1, 56, 9, s(0xff75bd79, 0xff295d5b));
  a.path(
    Path()
      ..moveTo(-10, 2)
      ..lineTo(-10, top)
      ..lineTo(46, top)
      ..quadraticBezierTo(27, -73, 34, -32)
      ..quadraticBezierTo(35, -11, 58, 2)
      ..quadraticBezierTo(51, 5, 37, 1)
      ..quadraticBezierTo(10, 7, -10, 2)
      ..close(),
    bark,
  );
  a.path(
    Path()
      ..moveTo(19, -6)
      ..quadraticBezierTo(45, 4, 33, -11)
      ..cubicTo(9, -58, 51, -62, 64, -78)
      ..quadraticBezierTo(85, -119, 69, -112)
      ..quadraticBezierTo(56, -77, 26, -79)
      ..quadraticBezierTo(19, -28, 19, -6)
      ..close(),
    heart,
  );
  a.stroke(
    Path()
      ..moveTo(12, -16)
      ..quadraticBezierTo(5, -46, 15, -63),
    s(0xff995b47, 0xff484668),
    4,
  );
  a.dot(12, -72, 2.3, s(0xff995b47, 0xff484668));
  for (final (cx, cy, r) in const [
    (4.0, -94.0, 44.0),
    (36.0, -101.0, 36.0),
    (67.0, -114.0, 32.0),
    (88.0, -127.0, 26.0),
    (50.0, -142.0, 43.0),
  ]) {
    a.dot(cx, cy, r, shadow);
    a.dot(cx - 4, cy - 9, r, leaf);
  }
  // A tall welcome screen shows the upper crown too. Grow it in clumps
  // instead of vertically stretching one strip of foliage.
  for (var y = -174.0, i = 0; y > top + 10; y -= 45, i++) {
    final dx = (i.isEven ? 34.0 : 16.0) + (flip ? 8 : 0);
    a.dot(dx, y, 55, shadow);
    a.dot(dx - 4, y - 9, 54, leaf);
    a.dot(dx + 18, y - 30, 31, light);
    a.at(dx + 14, y + 20, 1, () => a.oval(0, 0, 4, 8, light), turn: .75);
    a.at(dx + 4, y + 22, 1, () => a.oval(0, 0, 3, 6, light), turn: -.7);
  }
  a.dot(24, top + 25, 58, leaf);
  a.dot(19, top + 12, 54, light);
  a.dot(75, top + 8, 36, light);
  a.dot(99, top - 4, 29, light);
  for (final (cx, cy, angle) in const [
    (22.0, -93.0, -.8),
    (50.0, -89.0, .6),
    (85.0, -121.0, -.7),
    (39.0, -141.0, -.6),
    (73.0, -132.0, .6),
  ]) {
    a.at(cx, cy, 1, () => a.oval(0, 0, 4, 8, light), turn: angle);
  }
  c.restore();
}

void _bush(Scenery a, double x, double y, double scale) {
  a.at(x, y, scale, () {
    final s = a.shade;
    a.oval(0, 0, 82, 10, s(0xff78c17b, 0xff295f5a));
    a.path(
      Path()
        ..moveTo(-72, -1)
        ..cubicTo(-75, -22, -59, -35, -43, -33)
        ..cubicTo(-38, -62, -13, -55, -4, -51)
        ..cubicTo(10, -80, 46, -65, 41, -42)
        ..cubicTo(61, -42, 68, -20, 63, -13)
        ..quadraticBezierTo(75, -4, 58, 2)
        ..quadraticBezierTo(0, 9, -72, -1)
        ..close(),
      s(0xff2e9e77, 0xff254e60),
    );
    for (final (xx, yy, angle) in const [
      (-19.0, -35.0, .8),
      (26.0, -21.0, -.65),
      (36.0, -24.0, .6),
      (-34.0, -17.0, -.8),
      (11.0, -41.0, -.4),
    ]) {
      a.at(
        xx,
        yy,
        1,
        () => a.oval(0, 0, 4, 8, s(0xff60bb7e, 0xff34726d)),
        turn: angle,
      );
    }
    a.dot(-10, -20, 3.2, s(0xffffbd83, 0xffcc8993));
    a.dot(-5, -14, 2.6, s(0xffff996e, 0xffae7889));
    a.dot(44, -13, 2.4, s(0xffffdf77, 0xfff9ce7b));
  });
}

void _fence(Scenery a, double x, double y, double scale) {
  a.at(x, y, scale, () {
    final rail = a.shade(0xfff9cf90, 0xff847380);
    final post = a.shade(0xffffeab0, 0xffa19496);
    a.box(0, -15, 105, 5, 2, rail);
    a.box(0, -5, 105, 4, 2, rail);
    for (var i = 0; i < 5; i++) {
      a.box(i * 22 + 10, -22, 9, 27, 4.5, post);
      a.dot(i * 22 + 14, -12, 1.4, rail);
    }
  }, turn: -.04);
}

void _birdhouse(Scenery a, double x, double y, double scale) {
  a.at(x, y, scale, () {
    final s = a.shade;
    a.box(-3, -25, 6, 30, 2, s(0xffbf8c5b, 0xff796977));
    a.path(
      Path()
        ..moveTo(-16, -18)
        ..lineTo(-16, -38)
        ..lineTo(0, -55)
        ..lineTo(16, -38)
        ..lineTo(16, -18)
        ..close(),
      s(0xffffe2a0, 0xffd4a778),
    );
    a.stroke(
      Path()
        ..moveTo(-21, -36)
        ..lineTo(0, -54)
        ..lineTo(21, -36),
      s(0xfff37f62, 0xffbe7077),
      7,
    );
    a.dot(0, -33, 6, s(0xff9e674d, 0xffffe089));
    a.line(-5, -22, 5, -22, 3.6, s(0xffdc9672, 0xffa56a76));
  }, turn: .07);
}

void _mushroom(Scenery a, double x, double y, double scale) {
  a.at(x, y, scale, () {
    final s = a.shade;
    final cream = s(0xfffff8e0, 0xffffdbb6);
    a.oval(0, 0, 13, 3, s(0xff73bb73, 0xff33625f));
    a.box(-6, -14, 12, 15, 5, cream);
    a.path(
      Path()
        ..moveTo(-16, -9)
        ..cubicTo(-23, -14, -10, -31, 0, -30)
        ..cubicTo(14, -29, 22, -9, 13, -9)
        ..quadraticBezierTo(0, -6, -16, -9)
        ..close(),
      s(0xffff7a64, 0xffd47477),
    );
    a.dot(-6, -21, 3.6, cream);
    a.dot(7, -16, 3, cream);
    a.dot(-12, -13, 1.8, cream);
  }, turn: -.14);
}
