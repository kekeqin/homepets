import 'package:flutter/material.dart';

import '../../services/personal_service.dart';
import 'personal_theme.dart';

class TodayJourney extends StatelessWidget {
  const TodayJourney({
    super.key,
    required this.energy,
    required this.needed,
    required this.gentle,
    required this.trip,
    required this.onGentle,
    required this.onDepart,
    required this.onRead,
  });
  final int energy, needed;
  final bool gentle;
  final Json? trip;
  final VoidCallback? onGentle;
  final VoidCallback onDepart, onRead;

  @override
  Widget build(BuildContext context) {
    final journey = trip;
    final ready = energy >= needed;
    final String title;
    final IconData icon;
    if (journey == null) {
      title = gentle ? '轻松日 · 出发能量' : '出发能量';
      icon = Icons.explore_outlined;
    } else if (journey['ready'] == true) {
      title = '${journey["place"]}的来信';
      icon = Icons.mark_email_read_outlined;
    } else {
      final arrival = DateTime.parse(journey['returns_at']).toLocal();
      title =
          '${journey["place"]} · ${TimeOfDay.fromDateTime(arrival).format(context)} 归来';
      icon = Icons.hiking_outlined;
    }
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 8, 12, 12),
      decoration: BoxDecoration(
        color: const Color(0xffeaf0e3),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 21, color: PersonalPalette.pine),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        title,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: PersonalPalette.pine,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (onGentle != null && !gentle)
                Tooltip(
                  message: '已做的小事也算。轻松日做一件就能出发，故事完整，奖励星星较少。',
                  child: TextButton(
                    onPressed: onGentle,
                    child: const Text('今天轻松一点'),
                  ),
                ),
            ],
          ),
          if (journey == null) ...[
            Semantics(
              container: true,
              label: '出发能量，已完成 $energy 件，需要 $needed 件',
              excludeSemantics: true,
              child: Row(
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(5),
                      child: LinearProgressIndicator(
                        minHeight: 7,
                        value: (energy / needed).clamp(0, 1),
                        color: PersonalPalette.pine,
                        backgroundColor: const Color(0xffccd9c8),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    '${energy.clamp(0, needed)} / $needed',
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: PersonalPalette.pine,
                    ),
                  ),
                ],
              ),
            ),
            if (ready) ...[
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: onDepart,
                icon: const Icon(Icons.explore_outlined),
                label: const Text('准备好了，出发'),
              ),
            ] else
              Text(
                '再做 ${needed - energy} 件小事就能出发',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: PersonalPalette.muted,
                ),
              ),
          ] else if (journey['ready'] != true && onGentle != null)
            Text(
              ready
                  ? '今天的能量已攒好，伙伴归来就能再出发。'
                  : '${gentle ? "今天是轻松日，" : ""}再做 ${needed - energy} 件小事就能备好下一趟的能量。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: PersonalPalette.muted,
              ),
            )
          else if (journey['ready'] == true)
            FilledButton.tonalIcon(
              onPressed: onRead,
              icon: const Icon(Icons.auto_stories_outlined),
              label: Text(
                journey['answer'] == null ? '伙伴回来了 · 听故事' : '重温今天的故事',
              ),
            ),
        ],
      ),
    );
  }
}
