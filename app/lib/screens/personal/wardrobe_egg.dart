import 'package:flutter/material.dart';

import '../../services/personal_service.dart';
import 'companion_day.dart';
import 'little_friend.dart';
import 'personal_theme.dart';

/// The server owns the count and hatching result. Binding a new routine
/// preserves progress even if the previous goal is no longer in the list.
class WardrobeEgg extends StatelessWidget {
  const WardrobeEgg({super.key, required this.home, required this.onSave});
  final Json home;
  final ValueChanged<Json>? onSave;

  @override
  Widget build(BuildContext context) {
    final day = CompanionDay(home);
    final egg = day.egg;
    if (egg == null) return const Text('暂时读不到孵化进度，请下拉刷新。');
    final target = egg['target'] as int? ?? 7;
    final count = egg['count'] as int? ?? 0;
    final pet = egg['pet'] as String?;
    final following = egg['following'] == true;
    final eligible = day.goals
        .where(
          (g) =>
              (g['weekdays'] as String? ?? '').isNotEmpty &&
              g['paused'] != true &&
              g['finished'] != true &&
              g['id'] is int,
        )
        .toList();
    final bound = eligible.where((g) => g['id'] == egg['goal_id']).firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: PersonalPalette.honey,
            borderRadius: BorderRadius.circular(24),
          ),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              children: [
                ExcludeSemantics(
                  child: LittleFriend(name: pet ?? '伙伴蛋', size: 114),
                ),
                const SizedBox(height: 8),
                Text(
                  pet ?? '小伙伴的蛋',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 6),
                if (pet == null) ...[
                  Text(
                    '孵化进度  $count / $target',
                    style: const TextStyle(
                      color: PersonalPalette.amber,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      for (var i = 0; i < target; i++)
                        Expanded(
                          child: Container(
                            height: 10,
                            margin: const EdgeInsets.symmetric(horizontal: 2),
                            decoration: BoxDecoration(
                              color: i < count
                                  ? PersonalPalette.energy
                                  : Colors.white,
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '选一件重复的小事，完成 $target 次就能见到新朋友，不用连续打卡。',
                    textAlign: TextAlign.center,
                  ),
                ] else
                  Text(
                    following ? '正在陪小猪一起旅行。' : '让小伙伴跟小猪一起出发吧。',
                    textAlign: TextAlign.center,
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        if (pet != null)
          FilledButton(
            onPressed: onSave == null
                ? null
                : () => onSave!({'following': !following}),
            child: Text(following ? '收起' : '一起出发'),
          )
        else ...[
          if (egg['goal_id'] != null)
            Text(
              bound == null
                  ? '原来的小事已停止，换一件也能保留进度。'
                  : '正在孵化 · ${bound['title']}\n换一件小事也会保留进度。',
              style: const TextStyle(
                color: PersonalPalette.pine,
                fontWeight: FontWeight.w700,
              ),
            ),
          if (eligible.isEmpty)
            const Text('去「今天」添加或恢复一件重复的小事，再来绑定吧。')
          else ...[
            const SizedBox(height: 8),
            for (final goal in eligible)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Material(
                  borderRadius: BorderRadius.circular(16),
                  color: goal == bound
                      ? PersonalPalette.sage
                      : PersonalPalette.surface,
                  child: ListTile(
                    title: Text(goal['title'] as String),
                    trailing: Icon(
                      goal == bound
                          ? Icons.check_circle_rounded
                          : Icons.add_circle_outline_rounded,
                      color: PersonalPalette.pine,
                    ),
                    onTap: onSave == null || goal == bound
                        ? null
                        : () => onSave!({'goal_id': goal['id']}),
                  ),
                ),
              ),
          ],
        ],
      ],
    );
  }
}
