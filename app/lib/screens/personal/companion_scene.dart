import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'companion_backdrop.dart';
import 'companion_profile.dart';
import 'outfit_art.dart';
import 'personal_theme.dart';
import 'room_object_art.dart';

const sproutExperience = 8;
const bloomExperience = 24;

String growthProgress(int experience) {
  if (experience >= bloomExperience) return '星花期 · 已积累 $experience 点经验';
  final sprouted = experience >= sproutExperience;
  final remaining =
      (sprouted ? bloomExperience : sproutExperience) - experience;
  return '${sprouted ? "新芽期" : "幼芽期"} · $experience 点经验 · 再做 $remaining 件小事${sprouted ? "开花" : "发芽"}';
}

/// The star dormouse and its wardrobe share one coordinate system.
class CompanionScene extends StatefulWidget {
  const CompanionScene({
    super.key,
    required this.name,
    this.experience = 0,
    this.head = '',
    this.neck = '',
    this.furniture = const {},
    this.away = false,
    this.celebrating = false,
    this.message = '',
    this.showGrowth = false,
    this.interactive = true,
    this.adoptedOn,
    this.onRename,
  });
  final String name, head, neck, message;
  final int experience;
  final DateTime? adoptedOn;
  final Future<void> Function(String)? onRename;
  final Map<String, (String, String)> furniture;
  final bool away, celebrating, showGrowth, interactive;
  @override
  State<CompanionScene> createState() => _SceneState();
}

class _SceneState extends State<CompanionScene>
    with SingleTickerProviderStateMixin {
  late final AnimationController motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );
  Timer? feedback;
  bool touched = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context) ||
        !TickerMode.valuesOf(context).enabled) {
      motion.stop();
    } else if (!motion.isAnimating) {
      motion.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    feedback?.cancel();
    motion.dispose();
    super.dispose();
  }

  void greet() {
    feedback?.cancel();
    setState(() => touched = true);
    feedback = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => touched = false);
    });
  }

  Future<void> showGrowth() {
    // Keep edits attached to the profile the user actually opened during a refresh.
    final profile = CompanionProfile(
      name: widget.name,
      growth: growthProgress(widget.experience),
      portrait: CustomPaint(
        size: const Size(170, 138),
        painter: const _ShadowPainter(),
        foregroundPainter: _Painter(
          widget.experience,
          widget.head,
          widget.neck,
          false,
        ),
      ),
      adoptedOn: widget.adoptedOn,
      onRename: widget.onRename,
    );
    return showDialog<void>(
      useRootNavigator: false,
      barrierDismissible: false,
      context: context,
      builder: (_) => profile,
    );
  }

  Widget placedFurniture(String slot, (String, String) item) {
    // In companionArtboard coordinates. The drawings have a little padding below
    // their feet, so their boxes extend just below the cabinet top or sill.
    final bounds = switch (slot) {
      'desk' => const Rect.fromLTWH(316, 92, 29, 29),
      'window' => const Rect.fromLTWH(65, 103, 37, 37),
      _ => const Rect.fromLTWH(105, 114, 24, 24),
    };
    return Positioned.fromRect(
      rect: bounds,
      child: Semantics(
        label: item.$2,
        child: ExcludeSemantics(
          child: RoomObjectArt(id: item.$1, size: bounds.width),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final happy = touched || widget.celebrating;
    final stage = widget.experience >= bloomExperience
        ? '星花期'
        : widget.experience >= sproutExperience
        ? '新芽期'
        : '幼芽期';
    final speak = touched
        ? (widget.away ? '它在路上朝你挥了挥手。' : '眯起眼睛，轻轻蹭了蹭你的手。')
        : widget.message;
    return Material(
      color: PersonalPalette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: const BorderSide(color: PersonalPalette.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final height = (constraints.maxWidth / 1.95).clamp(144.0, 252.0);
              return SizedBox(
                height: height,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    CompanionBackdrop(away: widget.away),
                    const CustomPaint(painter: _ShadowPainter()),
                    Flow(
                      clipBehavior: Clip.none,
                      delegate: _CompanionMotion(motion, widget.away, happy),
                      children: [
                        CustomPaint(
                          painter: _Painter(
                            widget.experience,
                            widget.head,
                            widget.neck,
                            happy,
                          ),
                        ),
                      ],
                    ),
                    if (!widget.away && widget.furniture.isNotEmpty)
                      FittedBox(
                        fit: BoxFit.cover,
                        clipBehavior: Clip.hardEdge,
                        child: SizedBox(
                          width: companionArtboard.width,
                          height: companionArtboard.height,
                          child: Stack(
                            children: [
                              for (final entry in widget.furniture.entries)
                                placedFurniture(entry.key, entry.value),
                            ],
                          ),
                        ),
                      ),
                    if (widget.interactive)
                      Positioned.fill(
                        child: Material(
                          type: MaterialType.transparency,
                          child: Semantics(
                            container: true,
                            excludeSemantics: true,
                            button: true,
                            onTap: greet,
                            label: widget.away
                                ? '向${widget.name}打招呼'
                                : '摸摸${widget.name}',
                            child: GestureDetector(
                              excludeFromSemantics: true,
                              onHorizontalDragStart: (_) => greet(),
                              child: InkWell(
                                onTap: greet,
                                child: const Align(
                                  alignment: Alignment.bottomRight,
                                  child: Padding(
                                    padding: EdgeInsets.all(10),
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: PersonalPalette.surface,
                                        shape: BoxShape.circle,
                                      ),
                                      child: Padding(
                                        padding: EdgeInsets.all(6),
                                        child: Icon(
                                          Icons.touch_app_outlined,
                                          size: 16,
                                          color: PersonalPalette.pine,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (widget.showGrowth)
                      Positioned(
                        top: 4,
                        left: 8,
                        child: Tooltip(
                          message: '查看伙伴资料与成长',
                          child: TextButton.icon(
                            onPressed: showGrowth,
                            style: TextButton.styleFrom(
                              backgroundColor: PersonalPalette.surface,
                              foregroundColor: PersonalPalette.pine,
                              visualDensity: VisualDensity.compact,
                              minimumSize: const Size(48, 32),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                            ),
                            icon: const Icon(Icons.eco_outlined, size: 16),
                            label: Text(stage),
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
          if (speak.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 11),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 2),
                    child: Icon(
                      Icons.chat_bubble_outline_rounded,
                      size: 17,
                      color: PersonalPalette.pine,
                    ),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Semantics(
                      liveRegion: touched,
                      child: Text(
                        speak,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: PersonalPalette.ink,
                          height: 1.42,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

// Only the position changes each frame. Flow retains the character's paint
// layer, leaving its shadow fixed on the floor.
class _CompanionMotion extends FlowDelegate {
  _CompanionMotion(this.motion, this.away, this.happy) : super(repaint: motion);

  final Animation<double> motion;
  final bool away, happy;

  @override
  void paintChildren(FlowPaintingContext context) {
    final time = motion.value;
    context.paintChild(
      0,
      transform: Matrix4.translationValues(
        away ? 8 * time : 0,
        -(happy ? 7 : 2) * time,
        0,
      ),
    );
  }

  @override
  bool shouldRepaint(_CompanionMotion old) =>
      motion != old.motion || away != old.away || happy != old.happy;
}

double _sceneScale(Size size) => (size.height / 193).clamp(.78, 1.19);

class _ShadowPainter extends CustomPainter {
  const _ShadowPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final scale = _sceneScale(size);
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(size.width * .5, size.height * .87 + 1),
        width: 112 * scale,
        height: 12 * scale,
      ),
      Paint()..color = const Color(0x444d4834),
    );
  }

  @override
  bool shouldRepaint(_ShadowPainter old) => false;
}

class _Painter extends CustomPainter {
  const _Painter(this.xp, this.head, this.neck, this.happy);
  final int xp;
  final String head, neck;
  final bool happy;
  final ink = const Color(0xff52443e);
  void shape(Canvas c, Path path, Color fill) {
    c.drawPath(path, Paint()..color = fill);
    c.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.7
        ..strokeJoin = StrokeJoin.round
        ..color = ink,
    );
  }

  Path star(double x, double y, double r) {
    final p = Path();
    for (int i = 0; i < 10; i++) {
      final a = i * math.pi / 5 - math.pi / 2, d = i.isEven ? r : r * .47;
      if (i == 0) {
        p.moveTo(x + math.cos(a) * d, y + math.sin(a) * d);
      } else {
        p.lineTo(x + math.cos(a) * d, y + math.sin(a) * d);
      }
    }
    return p..close();
  }

  @override
  void paint(Canvas c, Size size) {
    c.translate(size.width * .5, size.height * .87);
    final scale = xp >= bloomExperience
        ? 1.12
        : xp >= sproutExperience
        ? 1.02
        : .93;
    c.scale(scale * _sceneScale(size));
    shape(
      c,
      Path()
        ..moveTo(31, -12)
        ..quadraticBezierTo(58, -14, 65, -42)
        ..quadraticBezierTo(80, -48, 69, -23)
        ..quadraticBezierTo(57, 2, 26, -1)
        ..close(),
      const Color(0xffdcaa75),
    );
    shape(c, star(68, -42, 10), const Color(0xffffd377));
    shape(
      c,
      Path()
        ..moveTo(-42, -29)
        ..quadraticBezierTo(-49, -49, -39, -68)
        ..quadraticBezierTo(-60, -105, -39, -109)
        ..quadraticBezierTo(-26, -110, -20, -83)
        ..quadraticBezierTo(0, -94, 23, -81)
        ..quadraticBezierTo(33, -109, 49, -104)
        ..quadraticBezierTo(60, -99, 44, -70)
        ..quadraticBezierTo(59, -39, 43, -18)
        ..quadraticBezierTo(48, -2, 29, -1)
        ..quadraticBezierTo(20, 3, 14, -4)
        ..quadraticBezierTo(-2, 2, -18, -4)
        ..quadraticBezierTo(-40, 6, -44, -5)
        ..close(),
      const Color(0xffffdbaf),
    );
    c.drawOval(
      Rect.fromCenter(center: const Offset(0, -30), width: 48, height: 35),
      Paint()..color = const Color(0xffffeed8),
    );
    final blush = Paint()..color = const Color(0xfff3bd92);
    c.drawPath(
      Path()
        ..moveTo(-39, -99)
        ..quadraticBezierTo(-46, -101, -40, -85)
        ..lineTo(-34, -76)
        ..quadraticBezierTo(-32, -89, -39, -99),
      blush,
    );
    c.drawPath(
      Path()
        ..moveTo(46, -98)
        ..quadraticBezierTo(52, -100, 44, -82)
        ..lineTo(37, -76)
        ..quadraticBezierTo(38, -91, 46, -98),
      blush,
    );
    final detail = Paint()
      ..color = const Color(0xffad815f)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    c.drawPath(
      Path()
        ..moveTo(-28, -42)
        ..quadraticBezierTo(-20, -40, -23, -34)
        ..moveTo(28, -42)
        ..quadraticBezierTo(20, -40, 23, -34),
      detail,
    );
    for (final x in [-18.0, 18.0]) {
      if (happy) {
        c.drawArc(
          Rect.fromCenter(center: Offset(x, -54), width: 9, height: 7),
          math.pi,
          math.pi,
          false,
          Paint()
            ..color = ink
            ..strokeWidth = 2.5
            ..style = PaintingStyle.stroke,
        );
      } else {
        c.drawOval(
          Rect.fromCenter(center: Offset(x, -57), width: 5, height: 7),
          Paint()..color = ink,
        );
      }
      c.drawOval(
        Rect.fromCenter(center: Offset(x * 1.45, -48), width: 12, height: 6),
        Paint()..color = const Color(0xffeda791),
      );
    }
    c.drawCircle(const Offset(0, -50), 2.6, Paint()..color = ink);
    c.drawPath(
      Path()
        ..moveTo(-.3, -48)
        ..quadraticBezierTo(1, -44, 4, -46),
      detail..color = ink,
    );
    c.drawPath(star(0, -71, 6), Paint()..color = const Color(0xffdb9a4b));
    paintCompanionOutfit(c, head: head, neck: neck);
    if (xp >= sproutExperience) {
      c.save();
      // The sprout emerges from the hat crown. A side clip leaves its base visible.
      if (head.isNotEmpty && head != 'night_head') c.translate(0, -14);
      shape(
        c,
        Path()
          ..moveTo(-2, -86)
          ..quadraticBezierTo(-18, -108, -1, -103)
          ..quadraticBezierTo(6, -102, 1, -86)
          ..close(),
        const Color(0xff91af80),
      );
      if (xp >= bloomExperience) {
        shape(c, star(6, -103, 7), const Color(0xffffd377));
      }
      c.restore();
    }
  }

  @override
  bool shouldRepaint(_Painter old) =>
      old.xp != xp ||
      old.head != head ||
      old.neck != neck ||
      old.happy != happy;
}
