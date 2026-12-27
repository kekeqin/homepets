import 'package:flutter/material.dart';

import 'companion_day.dart';
import 'personal_theme.dart';

/// A single spot for counting, departure, walking, a story and today's memory.
class TodayJourney extends StatelessWidget {
  const TodayJourney({
    super.key,
    required this.day,
    required this.onDepart,
    required this.onRead,
    required this.onResume,
  });

  final CompanionDay day;
  final VoidCallback onDepart, onRead, onResume;

  @override
  Widget build(BuildContext context) {
    final trip = day.trip;
    final large = MediaQuery.textScalerOf(context).scale(15) > 20;
    if (trip != null && trip['ready'] == true) {
      final answered = trip['answer'] != null;
      return _Action(
        icon: answered ? Icons.auto_stories_rounded : Icons.chat_bubble_rounded,
        title: answered
            ? '重温今天的故事'
            : (large || day.name.characters.length > 6
                  ? '听听今天的发现'
                  : '听听${day.name}的发现'),
        onTap: onRead,
      );
    }
    if (trip != null) {
      final end = DateTime.parse(trip['returns_at']);
      final seconds = end.difference(DateTime.now()).inSeconds;
      final minutes = (seconds / 60).ceil();
      return _Meter(
        label: '正在去${trip["place"]}',
        count: minutes > 0 ? '还有 $minutes 分钟' : '快到家啦',
        value: 1 - seconds / (30 * 60),
        icon: Icons.directions_walk_rounded,
        semantics:
            '前往${trip["place"]}，${TimeOfDay.fromDateTime(end.toLocal()).format(context)} 归来',
      );
    }
    if (day.paused) {
      return _Action(
        icon: Icons.free_breakfast_rounded,
        title: '结束暂停',
        onTap: onResume,
      );
    }
    if (!day.needsEnergy) {
      return _Action(
        icon: Icons.explore_rounded,
        title: '一起出发',
        onTap: onDepart,
      );
    }
    final left = day.needed - day.energy;
    return _Meter(
      label: large
          ? '出发能量'
          : day.gentle
          ? '轻松日，做一件就能出发'
          : '再做 $left 件小事就能出发',
      count: '${day.energy} / ${day.needed}',
      value: day.energy / day.needed,
      icon: Icons.bolt_rounded,
      semantics: '出发能量，已完成 ${day.energy} 件，需要 ${day.needed} 件',
    );
  }
}

class _Meter extends StatelessWidget {
  const _Meter({
    required this.label,
    required this.count,
    required this.value,
    required this.icon,
    required this.semantics,
  });

  final String label, count, semantics;
  final double value;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label: semantics,
    liveRegion: true,
    excludeSemantics: true,
    child: Container(
      constraints: const BoxConstraints(minHeight: 68),
      padding: const EdgeInsets.fromLTRB(12, 12, 17, 12),
      decoration: BoxDecoration(
        color: const Color(0xfffcfff6),
        borderRadius: BorderRadius.circular(20),
        boxShadow: const [
          BoxShadow(color: Color(0x180c463c), offset: Offset(0, 3)),
        ],
      ),
      child: Row(
        children: [
          SizedBox.square(
            dimension: 42,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Transform.translate(
                  offset: const Offset(0, 2),
                  child: Icon(icon, size: 42, color: const Color(0xffe9882f)),
                ),
                Icon(icon, size: 42, color: PersonalPalette.energy),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 5,
                  children: [
                    Text(
                      label,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      count,
                      style: const TextStyle(
                        fontSize: 15,
                        color: PersonalPalette.pine,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 7),
                TweenAnimationBuilder<double>(
                  tween: Tween(end: value.clamp(0, 1)),
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 450),
                  curve: Curves.easeOutCubic,
                  builder: (context, amount, _) => ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: LinearProgressIndicator(
                      value: amount,
                      minHeight: 11,
                      color: PersonalPalette.energy,
                      borderRadius: BorderRadius.circular(8),
                      backgroundColor: const Color(0xffdfebdf),
                      stopIndicatorRadius: 0,
                      trackGap: 0,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _Action extends StatelessWidget {
  const _Action({required this.title, required this.icon, required this.onTap});
  final String title;
  final IconData icon;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(20),
      boxShadow: const [
        BoxShadow(color: Color(0x290b503a), offset: Offset(0, 3)),
      ],
    ),
    child: FilledButton(
      style: FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        minimumSize: const Size(double.infinity, 68),
        backgroundColor: const Color(0xfffffbea),
        foregroundColor: PersonalPalette.pine,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      onPressed: onTap,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 26),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    ),
  );
}
