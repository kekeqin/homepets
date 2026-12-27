import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'personal_theme.dart';
import 'piglet.dart';

enum Greeting {
  hug('拥抱', '给你一个软乎乎的拥抱', '今天辛苦啦。抱一抱，歇一歇，我在这里。', Icons.favorite_rounded),
  night('晚安', '把今晚的月亮送给你', '今天就到这里吧。盖好被子，做个软绵绵的好梦。', Icons.bedtime_rounded),
  highfive('击掌', '来，和我击个掌！', '你又往前走了一小步。击个掌，替你开心！', Icons.back_hand_rounded);

  const Greeting(this.label, this.title, this.words, this.icon);
  final String label, title, words;
  final IconData icon;
}

/// An offline postcard. Only these preset phrases ever reach the clipboard.
class FriendBlessing extends StatefulWidget {
  const FriendBlessing({super.key});
  @override
  State<FriendBlessing> createState() => _FriendBlessingState();
}

class _FriendBlessingState extends State<FriendBlessing> {
  Greeting kind = Greeting.hug;
  bool flipped = false;

  Future<void> copy() async {
    try {
      await Clipboard.setData(ClipboardData(text: kind.words));
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('已复制祝福短句')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('没能复制，试试直接翻卡给对方看。')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final night = kind == Greeting.night;
    final ink = night ? Colors.white : PersonalPalette.ink;
    final colors = switch (kind) {
      Greeting.hug => const [Color(0xffffddd4), Color(0xffffeaba)],
      Greeting.night => const [Color(0xff414677), Color(0xff7970ae)],
      Greeting.highfive => const [Color(0xffaee2fe), Color(0xffceedc9)],
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          '送一张祝福卡',
          style: TextStyle(fontSize: 23, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        const Text(
          '挑一句心意，翻给身边的人看。卡片只在本机展示。',
          style: TextStyle(color: PersonalPalette.muted),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final choice in Greeting.values)
              ChoiceChip(
                selected: kind == choice,
                showCheckmark: false,
                avatar: Icon(
                  choice.icon,
                  size: 18,
                  color: kind == choice ? Colors.white : PersonalPalette.pine,
                ),
                selectedColor: PersonalPalette.pine,
                backgroundColor: Colors.white,
                label: Text(
                  choice.label,
                  style: TextStyle(
                    color: kind == choice ? Colors.white : PersonalPalette.ink,
                  ),
                ),
                shape: const StadiumBorder(),
                onSelected: (_) => setState(() {
                  kind = choice;
                  flipped = false;
                }),
              ),
          ],
        ),
        const SizedBox(height: 14),
        Semantics(
          button: true,
          child: GestureDetector(
            onTap: () => setState(() => flipped = !flipped),
            child: AnimatedSwitcher(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 380),
              transitionBuilder: (child, animation) => AnimatedBuilder(
                animation: animation,
                builder: (context, child) => Transform(
                  alignment: Alignment.center,
                  transform: Matrix4.rotationY(
                    (1 - animation.value) * math.pi / 2,
                  ),
                  child: child,
                ),
                child: child,
              ),
              child: Container(
                key: ValueKey((kind, flipped)),
                width: double.infinity,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(28),
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: colors,
                  ),
                  border: Border.all(color: Colors.white, width: 5),
                ),
                child: CustomPaint(
                  painter: _Postcard(kind),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(22, 24, 22, 18),
                    child: Column(
                      children: [
                        ExcludeSemantics(
                          child: Piglet(
                            size: 170,
                            animate: false,
                            happy: kind == Greeting.highfive,
                            petted: kind == Greeting.hug,
                            sleeping: night,
                            head: night ? 'night_head' : '',
                            neck: kind == Greeting.highfive ? 'sea_neck' : '',
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          flipped ? kind.words : kind.title,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: ink,
                            fontWeight: FontWeight.w800,
                            fontSize: flipped ? 19 : 22,
                            height: 1.5,
                          ),
                        ),
                        const SizedBox(height: 18),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.flip_rounded, size: 20, color: ink),
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                flipped ? '翻回正面' : '轻点翻面',
                                style: TextStyle(color: ink, fontSize: 14),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        OutlinedButton.icon(
          onPressed: copy,
          icon: const Icon(Icons.copy_rounded),
          label: const Text('复制短句'),
        ),
      ],
    );
  }
}

class _Postcard extends CustomPainter {
  const _Postcard(this.kind);
  final Greeting kind;
  @override
  bool shouldRepaint(_Postcard old) => kind != old.kind;
  @override
  void paint(Canvas canvas, Size size) {
    final night = kind == Greeting.night;
    final ink = Paint()..color = night ? const Color(0xffffde87) : Colors.white;
    if (night) {
      canvas.drawPath(
        Path()
          ..moveTo(65, 27)
          ..cubicTo(12, 28, 39, 98, 79, 62)
          ..quadraticBezierTo(53, 61, 65, 27),
        ink,
      );
    }
    for (final side in [-1.0, 1.0]) {
      canvas.save();
      if (side == 1) {
        canvas.translate(size.width, 0);
        canvas.scale(-1, 1);
      }
      for (final (x, y, r) in [
        (28.0, 80.0, 4.0),
        (62.0, 107.0, 7.0),
        (26.0, 152.0, 6.0),
        (93.0, 28.0, 4.0),
      ]) {
        canvas.drawPath(
          Path()
            ..moveTo(x - r, y)
            ..quadraticBezierTo(x, y, x, y - r * 1.6)
            ..quadraticBezierTo(x, y, x + r, y)
            ..quadraticBezierTo(x, y, x, y + r * 1.6)
            ..quadraticBezierTo(x, y, x - r, y),
          ink,
        );
      }
      if (!night) {
        canvas.save();
        canvas.translate(45, 46);
        canvas.rotate(-.28);
        if (kind == Greeting.hug) {
          canvas.drawPath(
            Path()
              ..moveTo(0, 14)
              ..cubicTo(-26, -2, -10, -18, 0, -6)
              ..cubicTo(10, -18, 26, -2, 0, 14),
            Paint()..color = const Color(0xffff8597),
          );
        } else {
          canvas.drawCircle(
            Offset.zero,
            13,
            Paint()..color = PersonalPalette.energy,
          );
        }
        canvas.restore();
      }
      canvas.drawPath(
        Path()
          ..moveTo(-8, 207)
          ..quadraticBezierTo(10, 170, 40, 188)
          ..quadraticBezierTo(75, 149, 118, 193)
          ..quadraticBezierTo(140, 179, 171, 198)
          ..lineTo(size.width, 207)
          ..lineTo(size.width, size.height)
          ..lineTo(0, size.height)
          ..close(),
        Paint()..color = Color(night ? 0x147daafa : 0x39ffffff),
      );
      canvas.restore();
    }
  }
}
