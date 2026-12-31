import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'companion_day.dart';
import 'personal_theme.dart';
import 'piglet.dart';

/// Soft ripples expand with the prompt. The static illustration is repainted
/// only when the page size or time of day changes.
class PracticeGarden extends StatelessWidget {
  const PracticeGarden({
    super.key,
    required this.day,
    this.elapsed,
    this.paused = false,
    this.stretch = false,
    this.finished = false,
  });

  final CompanionDay day;
  final Duration? elapsed;
  final bool paused, stretch, finished;

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final night = PersonalSurfaces.of(context).softNight;
    final milliseconds = elapsed?.inMilliseconds ?? 0;
    final interval = stretch ? 10000 : 4000;
    final phase = milliseconds ~/ interval;
    final exercise = switch ((elapsed, stretch, phase)) {
      (null, _, _) => null,
      (_, false, _) => PigletExercise.breathe,
      (_, true, 0) => PigletExercise.shoulders,
      (_, true, 1) => PigletExercise.open,
      _ => PigletExercise.rest,
    };
    // Keep the pose, ripple and prompt on one clock. A pause freezes the
    // current frame. Resuming interpolates only the rest of this beat.
    final duration = stretch ? 800 : interval;
    final spent = math.min(milliseconds % interval, duration);
    final start = spent / duration;
    final moving = !reduce && !paused && exercise != null;
    return LayoutBuilder(
      builder: (context, box) {
        final height = box.constrainHeight(
          (box.maxWidth * .55).clamp(154.0, 218.0),
        );
        final side = math.min(height, box.maxWidth);
        return ClipRRect(
          borderRadius: BorderRadius.circular(28),
          child: SizedBox(
            height: height,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned.fill(
                  child: RepaintBoundary(
                    child: CustomPaint(painter: _Pond(night)),
                  ),
                ),
                TweenAnimationBuilder<double>(
                  key: ValueKey((exercise, phase, moving)),
                  tween: Tween(begin: start, end: moving ? 1 : start),
                  duration: Duration(
                    milliseconds: moving ? duration - spent : 0,
                  ),
                  builder: (context, value, _) {
                    final eased = Curves.easeInOut.transform(value);
                    final breathing = exercise == PigletExercise.breathe;
                    final amount = reduce
                        ? (breathing ? .5 : 1.0)
                        : breathing && phase.isOdd
                        ? 1 - eased
                        : eased;
                    return SizedBox.expand(
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          if (breathing)
                            _ring(side * (.79 + .14 * amount), night),
                          Transform.translate(
                            offset: Offset(0, height * .017),
                            child: Piglet(
                              size: side * (breathing ? .66 : .74),
                              head: day.slot('head'),
                              neck: day.slot('neck'),
                              experience: day.experience,
                              coat: day.coat,
                              happy: finished,
                              exercise: exercise,
                              exerciseProgress: amount,
                              animate: false,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _ring(double diameter, bool night) => SizedBox.square(
    key: const ValueKey('practice-breath-ring'),
    dimension: diameter,
    child: DecoratedBox(
      decoration: ShapeDecoration(
        shape: CircleBorder(
          side: BorderSide(
            color: night ? const Color(0xff355661) : const Color(0xff3d8679),
            width: 1.25,
          ),
        ),
        gradient: RadialGradient(
          colors: night
              ? const [Color(0x05fce9bf), Color(0x29fff1c5), Color(0xfff5dfab)]
              : const [Color(0x18ffffff), Color(0x50ffffed), Color(0xfffffff5)],
          stops: const [0, .93, .965],
        ),
      ),
    ),
  );
}

class _Pond extends CustomPainter {
  const _Pond(this.night);
  final bool night;

  void _moonlight(Canvas canvas, Size size, Paint paint) {
    final w = size.width, h = size.height;
    final moon = Offset(.84 * w, .22 * h);
    final radius = math.min(h * .092, w * .09);
    for (final (x, y, r) in [
      (.07, .14, .008),
      (.18, .09, .005),
      (.24, .29, .011),
      (.33, .18, .006),
      (.68, .09, .008),
      (.71, .30, .006),
      (.95, .16, .005),
    ]) {
      final center = Offset(x * w, y * h);
      canvas.drawCircle(center, r * h, paint..color = const Color(0xffffedbf));
      if (r < .008) continue;
      for (final spread in [const Offset(.016, 0), const Offset(0, .022)]) {
        final delta = spread * h;
        canvas.drawLine(
          center - delta,
          center + delta,
          paint..strokeWidth = 1.1,
        );
      }
    }
    paint.shader = const RadialGradient(
      colors: [Color(0x88ffda88), Color(0x00ffda88)],
    ).createShader(Rect.fromCircle(center: moon, radius: radius * 2));
    canvas.drawCircle(moon, radius * 2, paint);
    paint.shader = null;
    canvas.drawCircle(moon, radius, paint..color = const Color(0xffffe8ab));
    for (final (x, y, r) in [
      (-.48, -.2, .18),
      (.12, .57, .11),
      (.46, .28, .19),
    ]) {
      canvas.drawCircle(
        moon + Offset(x, y) * radius,
        radius * r,
        paint..color = const Color(0xffffd48d),
      );
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final fill = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: night
            ? const [Color(0xff252c56), Color(0xff806e91), Color(0xffd79b94)]
            : const [Color(0xffade7fa), Color(0xffedfcdf)],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, fill);
    fill.shader = null;
    void oval(double x, double y, double width, double height, int color) {
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(w * x, h * y),
          width: w * width,
          height: h * height,
        ),
        fill..color = Color(color),
      );
    }

    if (night) {
      _moonlight(canvas, size, fill);
    } else {
      final sun = Offset(w * .84, h * .22);
      for (final (radius, tone) in [
        (.16, 0x52fff5af),
        (.12, 0xfffef4bf),
        (.1, 0xffffdf83),
      ]) {
        canvas.drawCircle(sun, h * radius, fill..color = Color(tone));
      }
    }
    oval(.12, .23, .22, .06, night ? 0x32dccfee : 0xccffffff);
    oval(.13, .21, .11, .1, night ? 0x33e9dfef : 0xeeffffff);
    oval(.06, .77, .84, .78, night ? 0xff3d6272 : 0xff8fdaac);
    oval(.98, .8, .8, .86, night ? 0xff284b61 : 0xff6cc5a5);
    oval(.48, .99, 1.62, .84, night ? 0xff346177 : 0xff8edbd5);
    oval(.15, .7, .25, .018, night ? 0x729dd0d1 : 0xacffffff);
    oval(.83, .85, .27, .021, night ? 0x9dffdd98 : 0xaaedfaff);
    oval(.84, .9, .12, .017, night ? 0x77ffdd98 : 0xbbffffff);
    oval(.5, .88, .51, .17, night ? 0xff24495a : 0xff63b4a6);
    oval(.5, .85, .51, .17, night ? 0xff488e79 : 0xffa6dd84);
    oval(.5, .84, .46, .14, night ? 0xff7eb08b : 0xffbde886);
    for (final (x, y) in [(.10, .88), (.92, .66), (.81, .76)]) {
      oval(x, y, .14, .064, night ? 0xff287268 : 0xff52b29a);
      for (final angle in [-.7, .7, 0.0]) {
        canvas.save();
        canvas.translate(x * w, y * h);
        canvas.rotate(angle);
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(0, -h * .055),
            width: h * .064,
            height: h * .112,
          ),
          fill
            ..color = angle == 0
                ? const Color(0xfffff1f4)
                : const Color(0xffffb7c7),
        );
        canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(_Pond oldDelegate) => oldDelegate.night != night;
}
