import 'package:flutter/material.dart';

import 'room_layout.dart';
import 'scenery.dart';

/// Decorations stay clear of the two surfaces reserved for the collection.
void paintRoom(
  Canvas c, {
  required RoomLayout room,
  required bool night,
  required bool seaside,
  required Color floor,
}) {
  final a = Scenery(c, night);
  final s = a.shade;
  final trim = s(0xfffff5d7, 0xffd8a282);
  final wall = seaside ? s(0xffb9e8d8, 0xff5f7794) : s(0xffffe2b2, 0xff776482);
  final edge = s(0xffdb8e62, 0xff955e66);
  final wood = s(0xfff7b97c, 0xffbc786b);
  final width = room.width, height = room.height, y = room.floorY;
  a.box(0, 0, width, height, 0, wall);
  for (var x = 8.0; x < width; x += 34) {
    a.box(x, 0, 14, y, 0, const Color(0x12ffffff));
  }
  a.box(0, y + 5, width, height - y - 5, 0, floor);
  a.box(0, y, width, 6, 0, trim);
  a.box(0, y + 6, width, 4, 0, wood);
  for (var row = y + 26; row < height - 8; row += 22) {
    a.line(0, row, width, row, 1.7, edge.withValues(alpha: .23));
  }
  final sill = room.window + const Offset(38, 135);
  a.path(
    Path()
      ..moveTo(sill.dx, sill.dy)
      ..lineTo(sill.dx + 117, sill.dy)
      ..lineTo(sill.dx + 218, height - 7)
      ..lineTo(sill.dx + 38, height - 7)
      ..close(),
    const Color(0x33fff7d7),
  );
  final desk = room.desk;
  if (seaside) {
    a.at(desk.dx, desk.dy, 1, () => _shelves(a, edge, wood, trim));
  } else {
    a.at(desk.dx, desk.dy, 1, () => _print(a, edge, wood, trim));
    a.at(room.extraWidth / 2, 0, 1, () => _lights(a, edge));
  }
  final window = room.window;
  a.at(window.dx, window.dy, 1, () {
    _window(a, seaside, trim, wood, edge);
    if (window.dy > 1) {
      a.line(0, 0, 172, 0, 5, edge);
      a.dot(172, 0, 5, wood);
    }
  });
  a.at(desk.dx, desk.dy, 1, () => _cabinet(a, edge, wood, trim));
  final rug = room.carpet;
  a.at(rug.dx, rug.dy, 1, () => _carpet(a, seaside, trim));
}

void _print(Scenery a, Color edge, Color wood, Color trim) {
  final s = a.shade;
  a.stroke(
    Path()
      ..moveTo(275, 55)
      ..lineTo(295, 40)
      ..lineTo(315, 55),
    edge,
    2,
  );
  a.dot(295, 40, 3, edge);
  a.box(273, 54, 44, 37, 5, wood);
  a.box(277, 58, 36, 29, 3, trim);
  a.line(290, 82, 300, 65, 2.2, s(0xff579879, 0xff6a797a));
  a.at(
    291,
    74,
    1,
    () => a.oval(0, 0, 4, 7, s(0xff5cb87e, 0xff587875)),
    turn: -.62,
  );
  a.at(
    301,
    73,
    1,
    () => a.oval(0, 0, 4, 8, s(0xff9bd383, 0xff759480)),
    turn: .86,
  );
  a.dot(304, 64, 2.8, s(0xffffa258, 0xffffca8b));
}

void _lights(Scenery a, Color edge) {
  a.stroke(
    Path()
      ..moveTo(185, -6)
      ..quadraticBezierTo(219, 38, 268, -6),
    edge,
    1.6,
  );
  for (final (x, y) in const [
    (196.0, 5.0),
    (215.0, 14.0),
    (235.0, 14.0),
    (254.0, 5.0),
  ]) {
    a.dot(x, y, 7, const Color(0x34fffbb8));
    a.dot(x, y, 4, const Color(0xfffffaaf));
  }
}

void _cabinet(Scenery a, Color edge, Color wood, Color trim) {
  final s = a.shade;
  final glow = s(0xfffff4d4, 0xfff9ca93);
  a.box(307, 147, 10, 21, 4, edge);
  a.box(378, 147, 10, 21, 4, edge);
  a.box(302, 116, 91, 43, 6, wood);
  a.box(309, 126, 77, 27, 3, edge);
  for (final (dx, dy, w, color) in [
    (314.0, 131.0, 8.0, s(0xff64af91, 0xff549089)),
    (323.0, 129.0, 7.0, trim),
    (331.0, 133.0, 6.0, s(0xffeb7969, 0xffbe656b)),
  ]) {
    a.box(dx, dy, w, 153 - dy, 1.8, color);
    a.line(dx + 2, dy + 4, dx + w - 2, dy + 4, 1, glow);
  }
  a.box(350, 145, 29, 7, 3, s(0xff85bdab, 0xff639395));
  a.box(353, 139, 22, 6, 2, glow);
  a.box(298, 116, 99, 7, 3.5, edge);
  a.box(298, 115, 99, 5, 2.5, wood);
  a.line(370, 93, 370, 113, 4, edge);
  a.box(360, 111, 20, 5, 2.5, edge);
  a.dot(370, 93, 24, glow.withValues(alpha: a.night ? .32 : .16));
  a.path(
    Path()
      ..moveTo(354, 99)
      ..lineTo(361, 82)
      ..quadraticBezierTo(370, 77, 379, 82)
      ..lineTo(386, 99)
      ..quadraticBezierTo(383, 104, 378, 100)
      ..quadraticBezierTo(374, 104, 370, 100)
      ..quadraticBezierTo(366, 104, 362, 100)
      ..quadraticBezierTo(358, 104, 354, 99)
      ..close(),
    s(0xfffff2bb, 0xffffdd8e),
  );
}

void _carpet(Scenery a, bool seaside, Color trim) {
  final s = a.shade;
  final carpet = seaside
      ? s(0xff5bc1bf, 0xff457589)
      : s(0xffffa88f, 0xffc4797b);
  a.oval(201, 185, 111, 25, carpet);
  a.oval(201, 184, 103, 21, trim);
  a.oval(201, 184, 99, 19, carpet);
  a.oval(
    201,
    184,
    89,
    16,
    seaside ? s(0xff8adecc, 0xff599296) : s(0xffffc699, 0xffe9977f),
  );
}

void _window(Scenery a, bool seaside, Color trim, Color wood, Color edge) {
  final c = a.c, s = a.shade;
  Path arch(double x, double w, double top) => Path()
    ..moveTo(x, 134)
    ..lineTo(x, 76)
    ..cubicTo(x, top, x + w, top, x + w, 76)
    ..lineTo(x + w, 134)
    ..close();
  a.path(arch(27, 142, -12), wood);
  a.path(arch(31, 134, -6), trim);
  final view = arch(37, 122, 1);
  c.save();
  c.clipPath(view);
  a.wash(
    const Rect.fromLTWH(37, 14, 122, 120),
    s(0xff80d3fa, 0xff3c467a),
    s(0xfff0fffb, 0xff929bd2),
  );
  a.orb(126, 58, 13);
  a.cloud(64, 68, .48);
  if (seaside) {
    a.box(37, 88, 122, 46, 0, s(0xff50c3d2, 0xff34648d));
    final sail = s(0xfffff7d5, 0xffeac6b0);
    a.line(107, 94, 126, 94, 2, sail);
    a.line(46, 114, 60, 114, 2, sail);
    a.line(136, 119, 149, 119, 2, sail);
    a.path(
      Path()
        ..moveTo(61, 100)
        ..lineTo(82, 100)
        ..lineTo(77, 106)
        ..lineTo(65, 106)
        ..close(),
      edge,
    );
    a.path(
      Path()
        ..moveTo(62, 98)
        ..lineTo(74, 82)
        ..lineTo(74, 98)
        ..close(),
      sail,
    );
    a.path(
      Path()
        ..moveTo(77, 98)
        ..lineTo(77, 87)
        ..lineTo(84, 98)
        ..close(),
      s(0xffff8f76, 0xffcd7d84),
    );
  } else {
    a.path(
      Path()
        ..moveTo(30, 93)
        ..quadraticBezierTo(62, 75, 113, 108)
        ..lineTo(160, 124)
        ..lineTo(160, 134)
        ..lineTo(30, 134)
        ..close(),
      s(0xff92da85, 0xff426987),
    );
    a.path(
      Path()
        ..moveTo(31, 126)
        ..quadraticBezierTo(83, 124, 112, 94)
        ..quadraticBezierTo(136, 82, 165, 80)
        ..lineTo(165, 134)
        ..lineTo(31, 134)
        ..close(),
      s(0xff61c391, 0xff367074),
    );
  }
  c.restore();
  a.box(96, 21, 5, 113, 2, trim);
  a.box(35, 74, 126, 5, 2, trim);
  a.box(21, 133, 151, 7, 3, wood);
  a.box(21, 133, 151, 4, 2, trim);
  final curtain = seaside
      ? s(0xff69beb8, 0xff45768b)
      : s(0xffff977c, 0xffbc6e7e);
  a.path(
    Path()
      ..moveTo(0, 0)
      ..lineTo(67, 0)
      ..quadraticBezierTo(65, 37, 31, 81)
      ..quadraticBezierTo(42, 109, 39, 124)
      ..quadraticBezierTo(36, 131, 28, 126)
      ..quadraticBezierTo(20, 134, 13, 127)
      ..quadraticBezierTo(6, 134, 0, 127)
      ..close(),
    curtain,
  );
  a.stroke(
    Path()
      ..moveTo(37, 16)
      ..quadraticBezierTo(37, 43, 19, 78)
      ..quadraticBezierTo(26, 103, 23, 118),
    const Color(0x45fff1d6),
    5,
  );
  a.box(-4, 76, 40, 9, 4, trim);
}

void _shelves(Scenery a, Color edge, Color wood, Color trim) {
  final s = a.shade;
  a.box(264, -10, 145, 106, 6, edge);
  for (final y in const [34.0, 75.0]) {
    for (var i = 0; i < 11; i++) {
      final x = 272 + 12.0 * i;
      final h = 21.0 + (i * (y == 34 ? 7 : 4)) % 11;
      final paint = [
        trim,
        s(0xff589e91, 0xff59928d),
        s(0xffed806b, 0xffd46e78),
        s(0xff83bfc7, 0xff5b889f),
      ][(i + (y == 34 ? 1 : 0)) % 4];
      a.box(x, y - h, 10, h, 1.8, paint);
      a.line(x + 2, y - 5, x + 8, y - 5, 1.5, const Color(0x88fffdd2));
    }
    a.box(259, y, 145, 6, 3, wood);
  }
}
