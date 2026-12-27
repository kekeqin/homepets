import 'package:flutter/material.dart';

import '../../services/personal_service.dart';
import 'companion_day.dart';
import 'personal_theme.dart';
import 'piglet.dart';
import 'scenery.dart';

/// The server owns event names, dates and eligibility. The month selects
/// only the postcard illustration.
class MonthlyPostcard extends StatelessWidget {
  const MonthlyPostcard({
    super.key,
    required this.month,
    required this.day,
    required this.ready,
    required this.onOpen,
  });
  final Json month;
  final CompanionDay day;
  final int ready;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final number = DateTime.tryParse('${month['month']}-01')?.month ?? 3;
    final prizes = (month['rewards'] as List).cast<Json>();
    final target = prizes.isEmpty ? 28 : prizes.last['target'] as int;
    final count = month['days'] as int;
    final label = ready > 0 ? '$ready 份礼物可领' : '查看活动奖励';
    return Semantics(
      button: true,
      label: '${month['title']}，本月已攒满 $count 天能量。活动至 ${month['end']}。$label。',
      onTap: onOpen,
      excludeSemantics: true,
      child: Material(
        color: PersonalPalette.surface,
        borderRadius: BorderRadius.circular(24),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpen,
          child: LayoutBuilder(
            builder: (context, box) {
              // Keep the title clear of the illustration even with enlarged text.
              final scaler = MediaQuery.textScalerOf(context);
              final stacked =
                  box.maxWidth - 193 < scaler.scale(22) * 6.4 ||
                  scaler.scale(16) > 20;
              final scene = _Season(number, stacked);
              final ink = scene.night && !stacked
                  ? Colors.white
                  : PersonalPalette.ink;
              final progress = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    month['title'],
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: ink,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '本月已攒满 $count 天能量',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                      color: ink,
                    ),
                  ),
                  const SizedBox(height: 12),
                  LinearProgressIndicator(
                    value: (count / target).clamp(0, 1),
                    minHeight: 9,
                    color: scene.night && !stacked
                        ? PersonalPalette.energy
                        : PersonalPalette.pine,
                    backgroundColor: stacked
                        ? PersonalPalette.sage
                        : const Color(0xb3ffffff),
                    borderRadius: BorderRadius.circular(9),
                    stopIndicatorRadius: 0,
                  ),
                ],
              );
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CustomPaint(
                    painter: scene,
                    child: SizedBox(
                      height: 144,
                      child: Stack(
                        children: [
                          if (!stacked)
                            Positioned.fill(
                              right: 175,
                              left: 18,
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: progress,
                              ),
                            ),
                          Positioned(
                            bottom: 8,
                            right: stacked ? (box.maxWidth - 112) / 2 : 18,
                            child: Piglet(
                              size: 112,
                              coat: day.coat,
                              experience: day.experience,
                              head: day.slot('head'),
                              neck: day.slot('neck'),
                              happy: ready > 0,
                              animate: false,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (stacked)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 14, 18, 0),
                      child: progress,
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 6,
                      runSpacing: 8,
                      children: [
                        Text(
                          '活动至 ${month['end']}',
                          style: const TextStyle(
                            color: PersonalPalette.muted,
                            fontSize: 13,
                          ),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (ready > 0) ...[
                              const Icon(
                                Icons.redeem_rounded,
                                color: PersonalPalette.pine,
                                size: 20,
                              ),
                              const SizedBox(width: 5),
                            ],
                            Flexible(
                              child: Text(
                                label,
                                style: const TextStyle(
                                  color: PersonalPalette.pine,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            const Icon(
                              Icons.chevron_right_rounded,
                              color: PersonalPalette.pine,
                              size: 20,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _Season extends CustomPainter {
  const _Season(this.month, this.centered);
  final int month;
  final bool centered;
  bool get night => const {1, 2, 7, 8}.contains(month);
  @override
  bool shouldRepaint(_Season old) =>
      old.month != month || old.centered != centered;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final a = Scenery(canvas, night);
    final w = size.width;
    final x = centered ? w / 2 : w - 74;
    final (sky, floor) = switch (month) {
      1 || 2 => (0xff374d85, 0xffc9eaff),
      7 || 8 => (0xff354375, 0xff437974),
      3 || 4 || 5 => (0xffc8f0f8, 0xffa1df91),
      6 => (0xffa7e9fb, 0xffffdc96),
      12 => (0xffffe0ba, 0xffec9b70),
      _ => (0xffffecb5, 0xffffbd6b),
    };
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    a.wash(
      Offset.zero & size,
      Color(sky),
      night ? const Color(0xff58679c) : const Color(0xfffff7e7),
    );
    a.path(
      Path()
        ..moveTo(0, 117)
        ..quadraticBezierTo(x, 96, w, 108)
        ..lineTo(w, 144)
        ..lineTo(0, 144)
        ..close(),
      Color(floor),
    );
    a.at(x, 0, 1, () {
      if (night) {
        a.orb(38, 28, 13);
        for (final (x, y) in [
          (-83.0, 21.0),
          (-40.0, 39.0),
          (8.0, 15.0),
          (60.0, 61.0),
        ]) {
          a.sparkle(x, y, 5, const Color(0xffffea9e));
        }
      } else if (month != 12) {
        a.orb(40, 30, 16);
        a.cloud(-47, 31, .64);
      }
      switch (month) {
        case 1:
          pine(a, -70, 114, .9);
          pine(a, 68, 120, .73);
          for (var i = 0; i < 14; i++) {
            a.dot(-96 + (i * 43) % 167, 6 + (i * 31) % 84, 2, Colors.white);
          }
          letter(a);
        case 2:
          for (final x in [-72.0, 63.0]) {
            a.line(x, 0, x, 89, 2, const Color(0xfff9bb62));
            a.oval(x, 55, 21, 28, const Color(0x33ffae64));
            a.box(x - 13, 37, 26, 36, 12, const Color(0xffff7e57));
            a.oval(x, 55, 8, 17, const Color(0xffffcf76));
            for (final y in [35.0, 71.0]) {
              a.box(x - 7, y, 14, 4, 2, const Color(0xffffdb83));
            }
          }
        case 3:
          a.box(-77, 71, 8, 49, 3, const Color(0xffae6f4d));
          a.box(-95, 47, 43, 37, 9, const Color(0xfff07960));
          a.box(-89, 56, 30, 6, 3, const Color(0xff94473c));
          letter(a);
          blossoms(a);
        case 4:
          for (var i = 0; i < 16; i++) {
            final x = -90.0 + (i * 59) % 170, y = 7.0 + (i * 19) % 95;
            a.line(x, y, x - 3, y + 6, 2, const Color(0xff61bddf));
          }
          blossoms(a);
        case 5:
          a.box(-98, 113, 157, 22, 8, const Color(0xffffe7d0));
          for (var i = 0; i < 10; i++) {
            a.box(-93 + 15.0 * i, 113, 7, 22, 0, const Color(0x66ff827e));
          }
          a.line(-95, 124, 56, 124, 6, const Color(0x66ff827e));
          blossoms(a);
        case 6:
          a.path(
            Path()
              ..moveTo(-100, 106)
              ..quadraticBezierTo(-92, 90, -101, 72)
              ..lineTo(w, 72)
              ..lineTo(w, 106)
              ..quadraticBezierTo(5, 90, -100, 106),
            const Color(0xff63c6db),
          );
          a.line(-95, 93, 69, 93, 3, const Color(0xffa1edee));
          a.path(
            Path()
              ..moveTo(-94, 71)
              ..lineTo(-54, 71)
              ..lineTo(-63, 81)
              ..lineTo(-88, 81),
            const Color(0xffdc7d54),
          );
          a.path(
            Path()
              ..moveTo(-90, 67)
              ..lineTo(-70, 39)
              ..lineTo(-70, 67),
            Colors.white,
          );
          letter(a);
        case 7:
          for (var i = 0; i < 13; i++) {
            final x = -92.0 + (i * 29) % 168, y = 39.0 + (i * 53) % 94;
            a.dot(x, y, 9, const Color(0x30ffeb6f));
            a.dot(x, y, 3, const Color(0xffffee88));
          }
        case 8:
          a.path(
            Path()
              ..moveTo(-101, 113)
              ..lineTo(-73, 53)
              ..lineTo(-44, 53)
              ..lineTo(-12, 113),
            const Color(0xfff48b57),
          );
          a.path(
            Path()
              ..moveTo(-101, 113)
              ..lineTo(-73, 53)
              ..lineTo(-45, 113),
            const Color(0xffffce64),
          );
          a.path(
            Path()
              ..moveTo(-83, 113)
              ..lineTo(-73, 78)
              ..lineTo(-63, 113),
            const Color(0xff92494b),
          );
          pine(a, 65, 110, .68);
        case 9:
          a.box(-96, 59, 56, 55, 6, const Color(0xffc58c50));
          a.box(-89, 67, 43, 28, 4, const Color(0xffffe8aa));
          for (var i = 0; i < 6; i++) {
            a.box(
              -99.0 + i * 11,
              44,
              11,
              19,
              5,
              i.isEven ? Colors.white : const Color(0xffed7d51),
            );
          }
          blossoms(a);
        case 10:
          a.path(
            Path()
              ..moveTo(-105, 109)
              ..lineTo(-59, 42)
              ..lineTo(-16, 109),
            const Color(0xffc9b679),
          );
          pine(a, -76, 118, .82);
          pine(a, 65, 110, .71);
        case 11:
          a.at(-75, 83, 1, () {
            a.box(-17, -27, 39, 54, 4, const Color(0xff458576));
            a.box(-13, -24, 31, 46, 2, const Color(0xfffffaf2));
            a.box(-17, -20, 33, 47, 3, const Color(0xff67b999));
            a.box(6, -21, 7, 18, 1, const Color(0xffe96341));
          }, turn: -.19);
          for (final (x, y) in [(-80.0, 38.0), (-62.0, 125.0), (55.0, 90.0)]) {
            a.at(x, y, 1, () {
              a.path(
                Path()
                  ..moveTo(-12, -4)
                  ..lineTo(-5, -4)
                  ..lineTo(0, -14)
                  ..lineTo(6, -4)
                  ..lineTo(13, -4)
                  ..lineTo(1, 8),
                const Color(0xffe76d3e),
              );
              a.line(0, -1, 0, 13, 2, const Color(0xffaf503a));
            }, turn: .46);
          }
        case 12:
          hearth(a);
      }
    });
    canvas.restore();
  }

  void pine(Scenery a, double x, double y, double scale) {
    a.at(x, y, scale, () {
      a.box(-5, -29, 10, 29, 3, const Color(0xff97624d));
      for (final i in [0.0, 1.0, 2.0]) {
        final y = -16 - 22 * i, w = 29 - 5 * i;
        a.path(
          Path()
            ..moveTo(-w, y)
            ..lineTo(0, y - 36)
            ..lineTo(w, y),
          Color(i == 1 ? 0xff51b486 : 0xff328977),
        );
        if (month == 1) a.line(-w, y, w, y, 6, Colors.white);
      }
    });
  }

  void blossoms(Scenery a) {
    for (final x in [-84.0, -62.0, 48.0, 67.0]) {
      a.flower(
        x,
        114 + (x.abs() % 18),
        1.35,
        x.isNegative ? Colors.white : const Color(0xffff93ab),
      );
    }
  }

  void letter(Scenery a) {
    a.at(-70, month == 6 ? 115 : 93, 1, () {
      a.box(-17, -12, 34, 24, 3, const Color(0xfffff8db));
      a.stroke(
        Path()
          ..moveTo(-16, -10)
          ..lineTo(0, 2)
          ..lineTo(16, -10),
        const Color(0xffdb9859),
        2,
      );
      a.dot(0, 1, 4, const Color(0xffff6d5a));
    }, turn: -.24);
  }

  void hearth(Scenery a) {
    a.box(-98, 43, 93, 73, 4, const Color(0xffdb7857));
    for (final y in [61.0, 80.0, 99.0]) {
      a.line(-98, y, -5, y, 2, const Color(0xffffab77));
    }
    a.box(-88, 60, 65, 53, 18, const Color(0xff854344));
    a.box(-102, 37, 100, 11, 4, const Color(0xffa45942));
    a.oval(-69, 97, 24, 24, const Color(0x55ffb854));
    a.path(
      Path()
        ..moveTo(-75, 110)
        ..cubicTo(-92, 99, -75, 86, -73, 71)
        ..cubicTo(-67, 88, -47, 97, -62, 110),
      const Color(0xffff923f),
    );
    a.oval(-72, 101, 7, 12, const Color(0xffffea83));
    a.line(-83, 110, -57, 109, 5, const Color(0xff63383d));
    pine(a, 64, 112, .82);
    a.sparkle(64, 31, 10, const Color(0xffffbc30));
    for (final x in [-85.0, -64.0, -43.0]) {
      a.dot(x, 44, 4, const Color(0xffffe78b));
    }
  }
}
