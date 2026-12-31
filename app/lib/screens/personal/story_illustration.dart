import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../services/personal_service.dart';
import 'companion_backdrop.dart';
import 'companion_day.dart';
import 'courtyard_keepsakes.dart';
import 'keepsake_canvas.dart';
import 'personal_theme.dart';
import 'piglet.dart';
import 'room_object_art.dart';
import 'scenery.dart';

/// A journal illustration derives its souvenir and answer from the same trip.
/// The reader supplies a one-shot greeting only when a companion returns.
class StoryIllustration extends StatelessWidget {
  const StoryIllustration({
    super.key,
    required this.trip,
    required this.day,
    required this.greeting,
  });

  final Json trip;
  final CompanionDay? day;
  final Object? greeting;

  Widget _piglet(double side) => Piglet(
    size: side,
    coat: day?.coat ?? 'rose',
    experience: day?.experience ?? 0,
    head: day?.slot('head') ?? '',
    neck: day?.slot('neck') ?? '',
    happy: trip['answer'] != null,
    animate: greeting != null,
    action: greeting == null ? null : PigletAction.reunion,
    actionId: greeting,
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      // A journey number changes on every visit. The discovery and destination
      // identify the story, including entries read from the archive.
      for (final scene in _Scene.values) {
        if (trip['keepsake'] == scene.keepsake &&
            trip['place'] == scene.place) {
          return _illustrated(context, box.biggest, scene);
        }
      }
      return _portrait(box.maxHeight);
    },
  );

  Widget _illustrated(BuildContext context, Size frame, _Scene scene) {
    final scale = math.min(frame.height / 100, frame.width / 212);
    if (scale == 0) return const SizedBox.shrink();
    final middle = frame.width / 2;
    final top = frame.height / 2 - 50 * scale;
    final choice = trip['answer'];
    final answer = choice is int && (choice == 0 || choice == 1)
        ? choice
        : null;
    final end = answer == null ? 0.0 : 1.0;
    Widget picture(double progress) {
      final prop = _Prop(scene, answer, progress);
      final item = prop.item;
      return CustomPaint(
        painter: prop,
        child: Stack(
          children: [
            Positioned(
              left: item.left * scale,
              top: item.top * scale,
              child: CustomPaint(
                foregroundPainter: _Highlights(scene),
                child: RoomObjectArt(
                  id: scene.keepsake,
                  size: item.width * scale,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(child: CustomPaint(painter: _View(scene, scale))),
        Positioned(
          left: middle - 98 * scale,
          top: top + 5 * scale,
          child: _piglet(89 * scale),
        ),
        Positioned(
          left: middle,
          top: top,
          width: 106 * scale,
          height: 100 * scale,
          child: MediaQuery.disableAnimationsOf(context)
              ? picture(end)
              : TweenAnimationBuilder<double>(
                  // A saved answer opens directly on the completed illustration.
                  key: ValueKey((scene, trip['id'])),
                  duration: const Duration(milliseconds: 430),
                  curve: Curves.easeInOut,
                  tween: Tween(end: end),
                  builder: (_, t, _) => picture(t),
                ),
        ),
      ],
    );
  }

  Widget _portrait(double height) {
    return Stack(
      fit: StackFit.expand,
      children: [
        CompanionBackdrop(
          away: false,
          place: trip['place'] == '潮汐书屋' ? 'bookshop' : 'courtyard',
        ),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _piglet(height * .87),
              if (trip['keepsake'] case final String id)
                DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: PersonalPalette.surface,
                    border: Border.all(color: PersonalPalette.honey, width: 3),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x25000000),
                        offset: Offset(0, 3),
                        blurRadius: 5,
                      ),
                    ],
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(5),
                    child: RoomObjectArt(id: id, size: height * .36),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

enum _Scene {
  leaf(0, '雨后庭院'),
  cloud(2, '雨后庭院'),
  book(14, '潮汐书屋');

  const _Scene(this.indexInCatalog, this.place);
  final int indexInCatalog;
  final String place;
  String get keepsake => 'find_$indexInCatalog';
}

/// The painting extends to the frame edges. The two subjects stay together
/// in a centred 212 × 100 space, including when the dialog is very narrow.
class _View extends CustomPainter {
  const _View(this.scene, this.scale);

  final _Scene scene;
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    final a = Scenery(canvas, false);
    final w = size.width / scale;
    final overscan = (size.height / scale - 100) / 2;
    final bounds = Rect.fromLTRB(0, -overscan, w, 100 + overscan);
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.scale(scale);
    canvas.translate(0, overscan);
    if (scene == _Scene.book) {
      _bookshop(a, bounds);
    } else {
      _garden(a, bounds);
    }
    canvas.restore();
  }

  void _garden(Scenery a, Rect bounds) {
    final rain = scene == _Scene.cloud;
    final w = bounds.width;
    final mid = w / 2;
    a.wash(
      bounds,
      rain ? const Color(0xff88b5e2) : const Color(0xff8ddacf),
      rain ? const Color(0xffddf6ff) : const Color(0xfffff5b7),
    );
    if (rain) {
      a.cloud(9, 17, .66);
      a.cloud(w - 1, 33, .46);
    } else {
      a.orb(mid + 6, 18, 10);
      a.path(
        Path()
          ..moveTo(mid + 3, bounds.top)
          ..lineTo(mid + 54, bounds.top)
          ..lineTo(mid - 23, 86)
          ..lineTo(mid - 53, 86)
          ..close(),
        const Color(0x40fffad2),
      );
    }
    a.path(
      Path()
        ..moveTo(0, 26)
        ..cubicTo(mid, 24, mid, 70, w, 34)
        ..lineTo(w, 76)
        ..lineTo(0, 76)
        ..close(),
      rain ? const Color(0xff94caca) : const Color(0xff9fd997),
    );
    a.path(
      Path()
        ..moveTo(0, 58)
        ..quadraticBezierTo(mid, 41, w, 55)
        ..lineTo(w, bounds.bottom)
        ..lineTo(0, bounds.bottom)
        ..close(),
      rain ? const Color(0xff80b8a9) : const Color(0xff71bc8b),
    );
    a.wash(
      Rect.fromLTRB(0, 63, w, bounds.bottom),
      rain ? const Color(0xffb9e1db) : const Color(0xffc0e598),
      rain ? const Color(0xff94cfc6) : const Color(0xff94d692),
    );
    if (rain) {
      a.oval(mid - 3, 89, 16, 2, const Color(0x5564b2b7));
      a.line(mid - 7, 88, mid + 4, 88, 1.2, Colors.white70);
      a.line(mid + 66, 92, mid + 84, 92, 1.2, Colors.white70);
    } else {
      a.oval(mid - 11, 82, 54, 8, const Color(0x36fff9af));
      a.flower(mid - 12, 86, .56, Colors.white);
      a.flower(mid - 5, 90, .37, const Color(0xffffa87b));
    }

    // Foliage frames the two corners without obscuring hats or the keepsake.
    for (final left in [true, false]) {
      a.c.save();
      if (!left) {
        a.c.translate(w, 0);
        a.c.scale(-1, 1);
      }
      final moss = rain ? const Color(0xff509d99) : const Color(0xff409b78);
      final fern = rain ? const Color(0xff68b6a5) : const Color(0xff63ba77);
      a.oval(-6, 92, 27, 17, moss);
      a.oval(8, 99, 23, 10, fern);
      if (bounds.bottom > 100) {
        a.oval(-10, bounds.bottom, 52, bounds.bottom - 97, fern);
      }
      a.flower(12, 81, .93, rain ? const Color(0xffdecafb) : Colors.white);
      a.flower(23, 88, .62, const Color(0xffffd15f));
      if (rain) {
        a.line(7, 46, 5, 50, 1.6, Colors.white70);
        a.line(18, 33, 15, 39, 1.6, Colors.white70);
        a.line(15, 69, 23, 69, 1.6, Colors.white70);
      } else {
        a.oval(-2, bounds.top + 1, 23, 30 - bounds.top, moss);
        a.oval(15, bounds.top - 4, 25, 18 - bounds.top, fern);
        for (final (x, y) in [(8.0, 23.0), (17.0, 14.0), (31.0, 13.0)]) {
          a.at(x, y, 1, () {
            a.oval(0, 0, 2.6, 5.4, const Color(0xff99da78));
            a.line(0, -5, 0, 1, .9, const Color(0xff6ab872));
          }, turn: -.65);
        }
      }
      a.c.restore();
    }
  }

  void _bookshop(Scenery a, Rect bounds) {
    final w = bounds.width;
    final mid = w / 2;
    a.wash(bounds, const Color(0xff9edbea), const Color(0xffffe6ba));
    a.orb(mid + 6, 23, 12);
    a.cloud(mid - 9, 29, .37);
    a.wash(
      Rect.fromLTRB(0, 46, w, 75),
      const Color(0xff5bb7c5),
      const Color(0xff9ddcd6),
    );
    for (final (x, y, length) in [
      (-4.0, 49.0, 20.0),
      (2.0, 53.0, 10.0),
      (-9.0, 60.0, 14.0),
      (16.0, 66.0, 9.0),
    ]) {
      a.line(mid + x, y, mid + x + length, y, 1.6, const Color(0xfffff2bf));
    }
    final trim = Path()
      ..moveTo(18, 75)
      ..lineTo(18, 30)
      ..quadraticBezierTo(18, -6, mid, -6)
      ..quadraticBezierTo(w - 18, -6, w - 18, 30)
      ..lineTo(w - 18, 75);
    a.stroke(trim, const Color(0xffffd491), 8);
    final top = math.min(bounds.top, -6.0);
    a.path(
      trim
        ..lineTo(w, 75)
        ..lineTo(w, top)
        ..lineTo(0, top)
        ..lineTo(0, 75)
        ..close(),
      const Color(0xffbc7657),
    );
    for (final left in [true, false]) {
      a.c.save();
      if (!left) {
        a.c.translate(w, 0);
        a.c.scale(-1, 1);
      }
      a.box(-3, 55, 24, 5, 1, const Color(0xffeaa96f));
      a.box(1, 25, 7, 30, 1, const Color(0xff458d88));
      a.box(9, 30, 6, 25, 1, const Color(0xffef9966));
      a.line(3, 31, 6, 31, 1.3, const Color(0xffffebb0));
      a.c.restore();
    }
    a.box(0, 70, w, 4, 0, const Color(0xffd79261));
    a.wash(
      Rect.fromLTRB(0, 74, w, bounds.bottom),
      const Color(0xffffde9f),
      const Color(0xfff1b979),
    );
    a.line(0, 94, w, 94, 1, const Color(0x47c27850));
  }

  @override
  bool shouldRepaint(_View old) => old.scene != scene || old.scale != scale;
}

/// Each answer changes the setting of the real souvenir. Its position and
/// surrounding artwork are driven by the same short, single transition.
class _Prop extends CustomPainter {
  const _Prop(this.scene, this.answer, this.t);
  final _Scene scene;
  final int? answer;
  final double t;

  static const paper = Color(0xfffff8da);
  static const ink = Color(0xff6a5346);
  static const gold = Color(0xffffce69);

  Rect get item {
    Rect square(double x, double y, double side) =>
        Rect.fromCenter(center: Offset(x, y), width: side, height: side);
    final start = switch (scene) {
      _Scene.leaf => square(49, 48, 82),
      _Scene.cloud => square(48, 56, 86),
      _Scene.book => square(45, 48, 79),
    };
    final end = switch ((scene, answer)) {
      (_Scene.leaf, 0) => square(72, 49, 47),
      (_Scene.leaf, 1) => square(48, 47, 74),
      (_Scene.cloud, 0) => square(60, 56, 84),
      (_Scene.cloud, 1) => square(45, 56, 65),
      (_Scene.book, 0) => square(28, 53, 56),
      (_Scene.book, 1) => square(28, 55, 56),
      _ => start,
    };
    return Rect.lerp(start, end, t)!;
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 106);
    final a = Scenery(canvas, false);
    if (scene != _Scene.cloud) {
      final halfWidth = scene == _Scene.leaf ? 22 + 18 * t : 40.0;
      a.oval(51, 84, halfWidth, 3.5, const Color(0x23415a55));
    }
    switch (scene) {
      case _Scene.leaf:
        _leaf(a);
      case _Scene.cloud:
        _cloud(a);
      case _Scene.book:
        _book(a);
    }
    canvas.restore();
  }

  void _reveal(Scenery a, VoidCallback draw) {
    if (t > 0) a.at(51 * (1 - t), 51 * (1 - t), t, draw);
  }

  void _leaf(Scenery a) {
    if (answer == 0) {
      _reveal(a, () {
        a.box(6, 22, 89, 58, 5, const Color(0xff397770));
        a.line(40, 72, 40, 85, 4, const Color(0xffe07f52));
        a.path(
          Path()
            ..moveTo(10, 20)
            ..quadraticBezierTo(31, 12, 51, 21)
            ..quadraticBezierTo(73, 12, 91, 20)
            ..lineTo(91, 74)
            ..quadraticBezierTo(72, 67, 51, 76)
            ..quadraticBezierTo(32, 67, 10, 74)
            ..close(),
          paper,
        );
        a.line(51, 22, 51, 74, 2, const Color(0xffdfc799));
        a.line(18, 29, 32, 29, 3, const Color(0xffe7b575));
        for (var y = 38.0; y <= 62; y += 7) {
          a.line(18, y, 41, y, 1.8, const Color(0xffc7bfa3));
        }
      });
    } else if (answer == 1) {
      _reveal(a, () {
        a.box(15, 6, 69, 78, 34, const Color(0xffce8155));
        a.box(15, 42, 69, 42, 0, const Color(0xffce8155));
        a.box(19, 10, 61, 66, 30, const Color(0xffffe095));
        a.box(19, 43, 61, 35, 0, paper);
        a.line(49, 10, 49, 77, 3, const Color(0xffe2985a));
        a.box(9, 78, 81, 6, 3, const Color(0xffe2985a));
        a.path(
          Path()
            ..moveTo(67, 21)
            ..lineTo(77, 27)
            ..lineTo(5, 84)
            ..lineTo(4, 66)
            ..close(),
          const Color(0x99fff7c5),
        );
      });
    }
    final rect = item;
    a.at(rect.left, rect.top, rect.width / 64, () {
      a.dot(34, 31, 31, const Color(0x54fffacc));

      a.sparkle(13, 15, 4, Colors.white);
      a.sparkle(50, 45, 5, paper);
    });
  }

  void _cloud(Scenery a) {
    final rect = item;
    final sketch = answer == 1 ? t : 0.0;
    if (sketch < 1) {
      a.at(rect.center.dx, 70, 1 - sketch, () {
        a.oval(0, 0, 44, 13, const Color(0x7882c5df));
        a.oval(0, 0, 39, 10, const Color(0x957ab5da));
        a.stroke(
          Path()
            ..moveTo(-38, 1)
            ..quadraticBezierTo(-35, 8, -14, 9)
            ..moveTo(29, 6)
            ..quadraticBezierTo(36, 5, 40, 0),
          Colors.white70,
          1.5,
        );
      });
    }
    if (answer == 1) {
      _reveal(a, () {
        a.box(10, 13, 71, 69, 3, ink);
        a.box(11, 10, 69, 69, 3, paper);
        a.box(28, 7, 35, 7, 1, const Color(0xcff7b95a));
        a.box(17, 19, 57, 52, 2, const Color(0xffbce2f1));
        a.at(96, 31, 1, () {
          a.box(0, 0, 8, 43, 1, gold);
          a.box(0, -5, 8, 6, 2, const Color(0xffed886d));
          a.line(2, 2, 2, 40, 1.3, paper);
          a.path(
            Path()
              ..moveTo(0, 43)
              ..lineTo(8, 43)
              ..lineTo(4, 53)
              ..close(),
            ink,
          );
        }, turn: .25);
      });
    } else if (answer == 0) {
      _reveal(a, () {
        a.stroke(
          Path()
            ..moveTo(5, 21)
            ..lineTo(23, 21)
            ..cubicTo(37, 22, 30, 9, 25, 15),
          Colors.white,
          2,
        );
        a.line(11, 27, 27, 27, 1.6, Colors.white);
        a.line(9, 69, 28, 69, 2, Colors.white);
        a.line(18, 74, 33, 74, 1.4, Colors.white);
      });
    }
    a.cloud(rect.center.dx, rect.top * .68 + 19, rect.width * .0067);
    a.sparkle(
      rect.left + rect.width * .15,
      rect.center.dy - 10,
      4,
      Colors.white,
    );
    a.sparkle(rect.right - 9, rect.center.dy + 14, 5, Colors.white);
  }

  void _book(Scenery a) {
    final opened = answer == 0 ? t : 0.0;
    final given = answer == 1 ? t : 0.0;
    // The lifted page unfurls beside the book, or folds away behind it.
    if (given < 1) {
      a.at(42 * given, 60 * given, 1 - given, () {
        final page = Path()
          ..moveTo(40, 34)
          ..quadraticBezierTo(64, 24, 82 + 12 * opened, 11 + 10 * opened)
          ..quadraticBezierTo(77 + 14 * opened, 36, 93, 56 + 17 * opened)
          ..quadraticBezierTo(70, 63 + 9 * opened, 44, 70 + 7 * opened)
          ..close();
        final under = page.shift(const Offset(-2.5, 3));
        a.path(under, const Color(0xffe6c991));
        a.stroke(under, ink, 1.5);
        a.path(page, paper);
        a.stroke(page, ink, 1.8);
        a.path(
          Path()
            ..moveTo(40, 34)
            ..lineTo(55, 29)
            ..lineTo(56, 68)
            ..lineTo(44, 70)
            ..close(),
          const Color(0x35ca875d),
        );
        for (var y = 39.0; y <= 54; y += 6) {
          a.line(
            58,
            y,
            77 + 5 * opened,
            y - 7 + 6 * opened,
            1.7,
            const Color(0xffd7c69d),
          );
        }
      });
    }
    if (answer == 0) {
      _reveal(a, () {
        a.path(
          Path()
            ..moveTo(79, 24)
            ..lineTo(94, 21)
            ..lineTo(93, 36)
            ..close(),
          gold,
        );
        a.line(79, 24, 93, 36, 1.3, ink);
        _seaweed(a, 67, 69);
      });
    } else if (answer == 1) {
      _reveal(a, () {
        a.oval(73, 74, 25, 9, ink);
        a.oval(73, 73, 24, 8, paper);
        a.oval(73, 70, 25, 6, ink);
        a.oval(73, 70, 23, 4.5, const Color(0xff90d8de));
        _seaweed(a, 71, 72);
        a.sparkle(84, 32, 5, paper);
      });
    }
  }

  void _seaweed(Scenery a, double x, double y) {
    a.at(x, y, 1, () {
      final frond = Path()
        ..moveTo(0, 0)
        ..cubicTo(-14, -12, 13, -20, 4, -34);
      a.stroke(frond, ink, 6);
      a.stroke(frond, const Color(0xff65ac74), 3.7);
      a.at(
        6,
        -14,
        1,
        () => a.oval(0, 0, 3, 7, const Color(0xff439469)),
        turn: .86,
      );
      a.at(
        -2,
        -29,
        1,
        () => a.oval(0, 0, 3, 7, const Color(0xff439469)),
        turn: -.9,
      );
    });
  }

  @override
  bool shouldRepaint(_Prop old) =>
      old.scene != scene || old.answer != answer || old.t != t;
}

/// Paint the reflected light in the same 64-unit space as the room objects.
class _Highlights extends CustomPainter {
  const _Highlights(this.scene);
  final _Scene scene;

  @override
  void paint(Canvas canvas, Size size) {
    final a = Scenery(canvas, false);
    a.at(0, 0, size.width / 64, () {
      if (scene != _Scene.book) {
        paintCourtyardKeepsake(_Daylight(a), scene.indexInCatalog);
      }
      if (scene == _Scene.cloud) {
        a.line(16, 40, 24, 40, 1.1, Colors.white70);
        a.line(35, 43, 47, 43, 1.1, Colors.white70);
        a.line(34, 25, 41, 25, 1, Colors.white);
        a.sparkle(21, 28, 2.8, Colors.white);
        a.sparkle(48, 36, 2.5, Colors.white);
        return;
      }
      if (scene == _Scene.book) {
        a.at(31, 28, 1, () {
          const gilt = Color(0xffffe699);
          a.oval(0, 0, 10, 10, const Color(0xff56908e));
          a.dot(0, -3, 3.6, gilt);
          for (final y in [1.0, 4.5]) {
            a.stroke(
              Path()
                ..moveTo(-7, y)
                ..cubicTo(-3, y - 4, 0, y + 4, 7, y),
              gilt,
              1.5,
            );
          }
          a.line(-6, -7, -4, -7, 1, Colors.white70);
        }, turn: -.16);
        return;
      }
      a.sparkle(37, 26, 4, Colors.white);
      a.dot(42, 15, 1.7, Colors.white);
      a.dot(23, 31, 3, const Color(0x7768bb85));
      a.dot(23, 30, 2.2, const Color(0x99edffff));
      a.dot(22.5, 29.2, .9, Colors.white);
    });
  }

  @override
  bool shouldRepaint(_Highlights old) => old.scene != scene;
}

/// Reuse the souvenir paths for the transparent colour wash. This keeps the
/// outlines and veins aligned if the room illustrator adjusts a leaf or cloud.
class _Daylight extends KeepsakeCanvas {
  _Daylight(this.a) : super(a.c);
  final Scenery a;
  static const light = Color(0xfffff6ae);

  @override
  void piece(Path path, Color color) {
    final wash = switch (color) {
      KeepsakeCanvas.blue => const Color(0xaa6dc6fc),
      KeepsakeCanvas.cream => Colors.white,
      _ => const Color(0x66a6fc72),
    };
    a.path(path, wash);
  }

  @override
  void stroke(Path path) => a.stroke(path, light, 1.22);

  @override
  void line(double x1, double y1, double x2, double y2) =>
      a.line(x1, y1, x2, y2, 1.22, light);
}
