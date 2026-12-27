import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'companion_backdrop.dart';
import 'personal_theme.dart';
import 'piglet.dart';

/// A first meeting is a preview. Only the confirmation creates a companion.
class CompanionWelcome extends StatelessWidget {
  const CompanionWelcome({
    super.key,
    required this.coat,
    required this.available,
    required this.onAdopt,
    required this.onColor,
    required this.onSkip,
  });
  final String coat;
  final bool available;
  final VoidCallback onAdopt, onSkip;
  final ValueChanged<String> onColor;

  @override
  Widget build(BuildContext context) {
    final large = MediaQuery.textScalerOf(context).scale(15) > 20;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: LayoutBuilder(
        builder: (context, box) {
          final height = math.max(
            172.0,
            math.min(
              math.min(
                box.maxHeight * (large ? .41 : .64),
                box.maxWidth * 1.45,
              ),
              box.maxHeight - (large ? 442 : 330),
            ),
          );
          final size = math.min(height * .63, box.maxWidth * .6);
          return ColoredBox(
            color: PersonalPalette.meadow,
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              child: Column(
                children: [
                  SizedBox(
                    height: height,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        const CompanionBackdrop(away: false),
                        Align(
                          alignment: const Alignment(0, .52),
                          child: Piglet(
                            size: size,
                            coat: coat,
                            happy: true,
                            animate: available,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    width: double.infinity,
                    alignment: Alignment.topCenter,
                    constraints: BoxConstraints(
                      minHeight: math.max(box.maxHeight - height, 0),
                    ),
                    padding: const EdgeInsets.fromLTRB(22, 26, 22, 16),
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(28),
                      ),
                    ),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 460),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            available ? '你好呀，我是星芽！' : '个人伙伴暂缓开放领养。',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 25,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            available
                                ? '给小猪起个名字，再选一件小事。\n做完就能听到第一个故事。'
                                : '可以先去「我的」看看。',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              height: 1.5,
                              fontSize: 16,
                              color: PersonalPalette.muted,
                            ),
                          ),
                          if (available) ...[
                            const SizedBox(height: 15),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                for (final (color, label, swatch) in const [
                                  ('rose', '奶莓粉', 0xffffbdb8),
                                  ('cream', '奶油白', 0xffffe8c2),
                                  ('peach', '蜜桃橘', 0xffffae7a),
                                ])
                                  Semantics(
                                    button: true,
                                    selected: coat == color,
                                    label: label,
                                    excludeSemantics: true,
                                    onTap: () => onColor(color),
                                    child: Tooltip(
                                      message: label,
                                      child: IconButton(
                                        onPressed: () => onColor(color),
                                        icon: CircleAvatar(
                                          radius: 18,
                                          backgroundColor: Color(swatch),
                                          child: coat == color
                                              ? const Icon(
                                                  Icons.check_rounded,
                                                  color: PersonalPalette.ink,
                                                  size: 23,
                                                )
                                              : null,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 16),
                            FilledButton(
                              onPressed: onAdopt,
                              child: const Text('领养伙伴'),
                            ),
                            const SizedBox(height: 4),
                            TextButton(
                              onPressed: onSkip,
                              child: const Text('稍后再说'),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
