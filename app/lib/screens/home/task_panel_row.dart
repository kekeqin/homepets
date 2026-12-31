import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../models/task_completion.dart';
import 'task_panel_sprite_catalog.dart';

class TaskPanelRow extends StatelessWidget {
  const TaskPanelRow({
    super.key,
    required this.task,
    required this.background,
    required this.activity,
    this.compactActivity,
    required this.onView,
    required this.onComplete,
    this.onEdit,
    this.reward,
  });

  static const feedbackDuration = Duration(milliseconds: 650);
  static const _ink = Color(0xFF4D3721);
  // Keep the handwritten font on the board heading. The bundled family font
  // maps all weights to one file, so use native body fonts for task details.
  static const _titleStyle = TextStyle(
    inherit: false,
    fontFamily: 'sans-serif',
    color: _ink,
    fontSize: 15,
    fontWeight: FontWeight.w700,
    height: 1.15,
  );
  static const _activityStyle = TextStyle(
    inherit: false,
    fontFamily: 'sans-serif',
    color: Color(0xff604226),
    fontSize: 12,
    fontWeight: FontWeight.w500,
    height: 1.18,
  );
  static double minimumHeight(TextScaler scale) =>
      (scale.scale(15) * 2 * 1.15 + scale.scale(12) * 1.18 + 13).ceilToDouble();

  final FamilyTask task;
  final String background;
  final String activity;
  final String? compactActivity;
  final VoidCallback? onView;
  final VoidCallback? onComplete;
  final VoidCallback? onEdit;
  final int? reward;

  Widget _button(String label, VoidCallback? onTap, Widget child) {
    return Semantics(
      container: true,
      button: true,
      label: label,
      enabled: onTap != null,
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        enableFeedback: false,
        excludeFromSemantics: true,
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: child,
      ),
    );
  }

  // Show both ends when two long names share a prefix. The details screen
  // and the screen reader always get the original, unabridged text.
  String _previewTitle(BuildContext context, double width) {
    final title = task.title;
    final painter = TextPainter(
      maxLines: 2,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      locale: Localizations.maybeLocaleOf(context),
    );
    bool fits(String text) {
      painter.text = TextSpan(text: text, style: _titleStyle);
      painter.layout(maxWidth: width);
      return !painter.didExceedMaxLines;
    }

    try {
      if (fits(title)) return title;
      final letters = title.characters;
      String shorten(int length) =>
          '${letters.take((length + 1) ~/ 2)}…${letters.takeLast(length ~/ 2)}';
      var lower = 0;
      var upper = letters.length;
      while (upper - lower > 1) {
        final mid = (lower + upper) ~/ 2;
        if (fits(shorten(mid))) {
          lower = mid;
        } else {
          upper = mid;
        }
      }
      return shorten(lower);
    } finally {
      painter.dispose();
    }
  }

  Widget _text(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final activityWidth =
          MediaQuery.textScalerOf(context).scale(12) *
          activity.characters.length;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            _previewTitle(context, box.maxWidth),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: _titleStyle,
          ),
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              activityWidth > box.maxWidth
                  ? compactActivity ?? activity
                  : activity,
              maxLines: 1,
              style: _activityStyle,
            ),
          ),
        ],
      );
    },
  );

  Widget _score(int points, double star) => Padding(
    padding: const EdgeInsets.only(top: 5, bottom: 5, right: 6),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (points > 0) ...[
                  Image.asset(
                    TaskBoardReferenceAsset.rewardStar,
                    width: star,
                    height: star,
                  ),
                  const SizedBox(width: 3),
                ],
                Text(
                  '$points 分',
                  style: _titleStyle.copyWith(fontSize: 13, height: 1.2),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 2),
        Expanded(
          flex: 2,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: const Color(0xffFFF9ED),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xff926C49)),
            ),
            child: Center(
              child: reward == null
                  ? const Text('打卡', style: _titleStyle, maxLines: 1)
                  : const Icon(
                      Icons.check_rounded,
                      color: Color(0xff4B6727),
                      size: 24,
                    ),
            ),
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final points = reward ?? task.points;
    final description = '${task.title}，$points 分，$activity';
    final scale = MediaQuery.textScalerOf(context);
    final motion = !MediaQuery.disableAnimationsOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        final actionWidth = math.min(
          width * .4,
          math.max(62.0, scale.scale(13) * 2.8 + 14),
        );
        final star = scale.scale(14).clamp(14.0, 21.0);
        return Stack(
          clipBehavior: Clip.none,
          fit: StackFit.expand,
          children: [
            Image.asset(
              background,
              excludeFromSemantics: true,
              fit: BoxFit.fill,
              filterQuality: FilterQuality.high,
            ),
            Material(
              type: MaterialType.transparency,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (onEdit != null)
                    SizedBox(
                      width: 48,
                      child: _button(
                        '编辑任务，${task.title}',
                        onEdit,
                        const Icon(Icons.edit_outlined, color: _ink, size: 21),
                      ),
                    ),
                  Expanded(
                    child: _button(
                      '查看任务，$description',
                      onView,
                      Padding(
                        padding: EdgeInsets.only(
                          left: onEdit == null ? 14 : 0,
                          right: 4,
                        ),
                        child: _text(context),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: actionWidth,
                    child: _button(
                      '完成任务，$description，选择收分人',
                      onComplete,
                      _score(points, star),
                    ),
                  ),
                ],
              ),
            ),
            if (reward != null && motion)
              TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: feedbackDuration,
                curve: Curves.easeOutCubic,
                builder: (context, t, child) => IgnorePointer(
                  child: Transform.translate(
                    offset: Offset(-width * .35 * t, -height * t),
                    child: Opacity(opacity: 1 - t, child: child),
                  ),
                ),
                child: ExcludeSemantics(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Image.asset(
                        TaskBoardReferenceAsset.rewardStar,
                        width: star,
                        height: star,
                      ),
                      Text(
                        '+$reward',
                        style: _titleStyle.copyWith(
                          color: const Color(0xff994107),
                          fontSize: 19,
                        ),
                      ),
                      SizedBox(width: actionWidth),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
