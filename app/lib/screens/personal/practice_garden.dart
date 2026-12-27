import 'package:flutter/material.dart';

import 'companion_day.dart';
import 'piglet.dart';

/// Soft ripples expand with the prompt. The static illustration is repainted
/// only when the page size changes.
class PracticeGarden extends StatelessWidget {
  const PracticeGarden({
    super.key,
    required this.day,
    this.inhale,
    this.finished = false,
  });

  final CompanionDay day;
  final bool? inhale;
  final bool finished;

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    return LayoutBuilder(
      builder: (context, box) {
        final height = (box.maxWidth * .55).clamp(154.0, 218.0);
        return ClipRRect(
          borderRadius: BorderRadius.circular(28),
          child: SizedBox(
            height: height,
            child: Stack(
              alignment: Alignment.center,
              children: [
                const Positioned.fill(
                  child: RepaintBoundary(child: CustomPaint(painter: _Pond())),
                ),
                AnimatedScale(
                  scale: reduce || inhale == null
                      ? 1
                      : inhale!
                      ? 1.3
                      : .82,
                  duration: reduce || inhale == null
                      ? Duration.zero
                      : const Duration(seconds: 4),
                  curve: Curves.easeInOut,
                  child: Container(
                    width: height,
                    height: height,
                    decoration: BoxDecoration(
                      color: const Color(0x42ffffff),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: const Color(0x88ffffff),
                        width: 2,
                      ),
                    ),
                  ),
                ),
                Positioned(
                  bottom: height * .083,
                  child: Piglet(
                    size: height * .76,
                    head: day.slot('head'),
                    neck: day.slot('neck'),
                    experience: day.experience,
                    coat: day.coat,
                    happy: finished,
                    sleeping: inhale != null,
                    animate: false,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Pond extends CustomPainter {
  const _Pond();
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final fill = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xffade7fa), Color(0xffedfcdf)],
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

    canvas.drawCircle(
      Offset(w * .8, h * .2),
      h * .108,
      fill..color = const Color(0xffffe59a),
    );
    oval(.12, .23, .22, .06, 0xccffffff);
    oval(.13, .21, .11, .1, 0xeeffffff);
    oval(.06, .77, .84, .78, 0xff8fdaac);
    oval(.98, .8, .8, .86, 0xff6cc5a5);
    oval(.48, .99, 1.62, .84, 0xff8edbd5);
    oval(.15, .7, .25, .018, 0xacffffff);
    oval(.83, .85, .27, .021, 0xaaedfaff);
    oval(.84, .9, .12, .017, 0xbbffffff);
    oval(.5, .87, .56, .17, 0xff63b4a6);
    oval(.5, .84, .56, .17, 0xffa6dd84);
    for (final (x, y) in [(.08, .91), (.92, .66), (.79, .76)]) {
      oval(x, y, .14, .064, 0xff52b29a);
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
  bool shouldRepaint(_Pond oldDelegate) => false;
}
