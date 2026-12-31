import 'package:flutter/material.dart';

import 'personal_theme.dart';
import 'piglet.dart';
import 'scenery.dart';

enum PersonalTab {
  today('今天'),
  rewards('奖励'),
  shop('商店'),
  friends('好友'),
  bag('背包'),
  me('我的');

  const PersonalTab(this.label);
  final String label;
}

class PersonalNavigation extends StatelessWidget {
  const PersonalNavigation({
    super.key,
    required this.active,
    required this.adopted,
    this.hasFriends = false,
    required this.onChanged,
    required this.avatar,
  });
  final PersonalTab active;
  final bool adopted, hasFriends;
  final ValueChanged<PersonalTab>? onChanged;
  final Piglet avatar;

  @override
  Widget build(BuildContext context) {
    final tones = PersonalSurfaces.of(context);
    final tabs = adopted
        ? [
            for (final item in PersonalTab.values)
              if (item != PersonalTab.friends || hasFriends) item,
          ]
        : const [PersonalTab.today, PersonalTab.me];
    final motion = !MediaQuery.disableAnimationsOf(context);
    final landscape = MediaQuery.sizeOf(context).height <= 440;
    return Material(
      color: tones.softNight ? tones.surface : const Color(0xfffcfffd),
      child: DecoratedBox(
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: Color(0x120b5748))),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 5, 4, 5),
            child: Row(
              children: [
                for (final tab in tabs)
                  Expanded(
                    child: Semantics(
                      selected: tab == active,
                      button: true,
                      label: tab.label,
                      enabled: onChanged != null,
                      onTap: onChanged == null ? null : () => onChanged!(tab),
                      excludeSemantics: true,
                      child: InkWell(
                        enableFeedback: false,
                        key: ValueKey('tab-${tab.name}'),
                        onTap: onChanged == null ? null : () => onChanged!(tab),
                        borderRadius: BorderRadius.circular(16),
                        child: AnimatedContainer(
                          duration: Duration(milliseconds: motion ? 185 : 0),
                          constraints: BoxConstraints(
                            minHeight: landscape ? 48 : 56,
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          margin: const EdgeInsets.symmetric(horizontal: 1),
                          decoration: BoxDecoration(
                            color: tab == active
                                ? tones.sage
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Flex(
                            direction: landscape
                                ? Axis.horizontal
                                : Axis.vertical,
                            mainAxisSize: MainAxisSize.min,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              AnimatedScale(
                                scale: tab == active ? 1.08 : 1,
                                duration: Duration(
                                  milliseconds: motion ? 200 : 0,
                                ),
                                curve: Curves.easeOutBack,
                                child: tab == PersonalTab.me
                                    ? avatar
                                    : CustomPaint(
                                        size: const Size.square(30),
                                        painter: _TabArt(tab),
                                      ),
                              ),
                              Flexible(
                                child: Padding(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: landscape ? 5 : 1,
                                  ),
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      tab.label,
                                      maxLines: 1,
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: tab == active
                                            ? tones.pine
                                            : tones.muted,
                                        fontWeight: tab == active
                                            ? FontWeight.w800
                                            : FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TabArt extends CustomPainter {
  const _TabArt(this.tab);
  final PersonalTab tab;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 32, size.height / 32);
    final a = Scenery(canvas, false);
    const gold = Color(0xffffb333);
    const orange = Color(0xffe78036);
    const red = Color(0xfff36f58);
    const green = Color(0xff299e81);
    const cream = Color(0xfffff3cb);
    const purple = Color(0xff8261bd);
    const lilac = Color(0xffb28ee9);
    switch (tab) {
      case PersonalTab.today:
        a.box(20, 5, 5, 9, 1.5, orange);
        a.box(5, 12, 22, 16, 3, const Color(0xffffc76a));
        a.stroke(
          Path()
            ..moveTo(4, 15)
            ..lineTo(16, 5)
            ..lineTo(28, 15),
          red,
          4.3,
        );
        a.box(12, 17, 8, 11, 4, cream);
        a.box(12, 23, 8, 5, 0, cream);
        a.dot(17.7, 23.5, 1, orange);
        a.line(5, 28, 27, 28, 2.3, orange);
      case PersonalTab.rewards:
        a.stroke(
          Path()
            ..moveTo(8, 8)
            ..lineTo(3, 8)
            ..quadraticBezierTo(3, 18, 11, 17)
            ..moveTo(24, 8)
            ..lineTo(29, 8)
            ..quadraticBezierTo(29, 18, 21, 17),
          orange,
          2.6,
        );
        a.box(14, 17, 4, 9, 1, gold);
        a.path(
          Path()
            ..moveTo(7, 6)
            ..lineTo(25, 6)
            ..quadraticBezierTo(25, 21, 16, 21)
            ..quadraticBezierTo(7, 21, 7, 6)
            ..close(),
          gold,
        );
        a.line(7, 6, 25, 6, 3.2, const Color(0xffffce59));
        a.box(9, 24, 14, 4, 2, orange);
        a.sparkle(16, 13, 4.7, cream);
      case PersonalTab.shop:
        a.box(5, 12, 22, 16, 3, green);
        a.box(9, 18, 6, 6, 1.4, const Color(0xffb6f1df));
        a.box(18, 18, 6, 10, 1.3, cream);
        for (var i = 0; i < 5; i++) {
          final x = 3.5 + i * 5;
          final offset = 1.4 - .56 * i;
          a.path(
            Path()
              ..moveTo(x, 12)
              ..lineTo(x + offset, 5)
              ..lineTo(x + offset + 4.55, 5)
              ..lineTo(x + 5, 12)
              ..cubicTo(x + 5, 17, x, 17, x, 12)
              ..close(),
            i.isOdd ? cream : red,
          );
        }
      case PersonalTab.friends:
        a.dot(11, 11, 5.5, green);
        a.dot(22.5, 14.5, 4.7, const Color(0xffffab65));
        a.box(3, 18, 16, 9, 4.4, green);
        a.box(17, 20, 12, 7, 3.5, const Color(0xffffab65));
        a.path(
          Path()
            ..moveTo(22, 8)
            ..cubicTo(13, 2, 21, 0, 22, 3)
            ..cubicTo(24, 0, 30, 3, 22, 8)
            ..close(),
          red,
        );
      case PersonalTab.bag:
        a.box(11, 2, 10, 8, 4, purple);
        a.box(13.5, 4, 5, 5, 2, cream);
        a.box(3.5, 17, 25, 10, 4, purple);
        a.box(6, 6, 20, 23, 6, lilac);
        a.box(9, 17, 14, 10, 4, purple);
        a.line(11, 20, 21, 20, 1.5, cream);
        a.dot(19, 21.8, 1, gold);
        a.box(13, 10, 6, 4, 1.5, cream);
      case PersonalTab.me:
        break;
    }
  }

  @override
  bool shouldRepaint(_TabArt oldDelegate) => tab != oldDelegate.tab;
}
