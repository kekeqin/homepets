import 'package:flutter/material.dart';

import '../../services/personal_service.dart';
import 'personal_dialogs.dart';
import 'personal_theme.dart';
import 'today_goals.dart' show goalPeriods;

/// Let the caller apply the action against the day that opened this sheet.
Future<String?> showGoalDetail(
  BuildContext context,
  Json goal, {
  required bool extended,
  required bool canMoveUp,
  required bool canMoveDown,
  bool linkedEgg = false,
}) {
  final backfilled = goal['backfilled'] == true;
  final done = goal['done'] == true || backfilled;
  final active = goal['finished'] != true && goal['paused'] != true;
  final pending = active && !done && goal['visible'] != false;
  final target = goal['target'] as int? ?? 1;
  final count = goal['count'] as int? ?? (done ? target : 0);
  final title = goal['title'] as String;
  final frequency = switch (goal['weekdays'] as String? ?? '') {
    '' => '做一次',
    '1234567' => '每天',
    final days =>
      '每周${days.split('').map((v) => '一二三四五六日'[int.parse(v) - 1]).join('、')}',
  };
  final navigator = Navigator.of(context);
  final labels = MaterialLocalizations.of(context);
  final route = _GoalDetailRoute(
    capturedThemes: InheritedTheme.capture(
      from: context,
      to: navigator.context,
    ),
    barrierLabel: labels.scrimLabel,
    barrierOnTapHint: labels.scrimOnTapHint(labels.bottomSheetLabel),
    modalBarrierColor: Theme.of(context).bottomSheetTheme.modalBarrierColor,
    builder: (sheet) {
      final text = Theme.of(sheet).textTheme;
      void select(String action) => Navigator.pop(sheet, action);
      Future<void> retire() async {
        final archive = await confirm(
          sheet,
          '归档目标？',
          '「$title」将不再安排，之前的记录会保留。'
              '${linkedEgg ? '孵化进度也会保留，去奖励页换一件小事就能继续。' : ''}',
        );
        if (sheet.mounted && archive) select('retire');
      }

      return SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 0, 22, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Semantics(
                header: true,
                child: Text(
                  title,
                  style: text.headlineSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                [
                  if (extended && goal['focus'] == true) '今日重点',
                  frequency,
                  if (extended) goalPeriods[goal['period']] ?? '随时',
                  if (extended) goal['area'] as String? ?? '日常',
                ].join(' · '),
              ),
              const SizedBox(height: 18),
              if (backfilled) ...[
                const Text('已补记。补记只更新历史，不会增加出发能量或经验。'),
                if (goal['recorded_title'] case final String original)
                  Text('补记保留了「$original」· ${goal['recorded_area']}。'),
                const SizedBox(height: 12),
              ] else if (extended) ...[
                Text('今天已做 $count / $target 次', style: text.titleMedium),
                if (goal['recorded_title'] case final String original)
                  Text('今天的历史和奖励按「$original」· ${goal['recorded_area']} 记录。'),
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: count / target,
                  minHeight: 8,
                  borderRadius: BorderRadius.circular(8),
                ),
                const SizedBox(height: 18),
              ],
              if (linkedEgg) ...[
                Text(
                  active &&
                          goal['can_bind_egg'] != false &&
                          (goal['weekdays'] as String? ?? '').isNotEmpty
                      ? '这件小事正在孵蛋。暂停或归档后，孵化进度会保留。'
                      : '孵化进度已保留。可以在奖励页重新选择重复的小事。',
                ),
                const SizedBox(height: 12),
              ],
              if (pending)
                FilledButton.icon(
                  style: FilledButton.styleFrom(enableFeedback: false),
                  onPressed: () => select('complete'),
                  icon: const Icon(Icons.check_rounded),
                  label: Text(target == 1 ? '完成目标' : '打卡一次'),
                ),
              if (!backfilled && extended && goal['can_undo'] == true)
                TextButton.icon(
                  style: TextButton.styleFrom(enableFeedback: false),
                  onPressed: () => select('undo'),
                  icon: const Icon(Icons.undo_rounded),
                  label: const Text('撤销上一次'),
                ),
              if (goal['finished'] != true) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final (action, label, icon) in [
                      ('edit', '编辑目标', Icons.edit_outlined),
                      if (pending) ('snooze', '推迟到明天', Icons.schedule_rounded),
                      if (pending && extended)
                        ('skip', '跳过今天', Icons.skip_next_rounded),
                      if (goal['paused'] == true)
                        ('resume', '恢复目标', Icons.play_arrow_rounded)
                      else
                        ('pause', '暂停目标', Icons.pause_rounded),
                      if (pending && extended && canMoveUp)
                        ('up', '上移', Icons.arrow_upward_rounded),
                      if (pending && extended && canMoveDown)
                        ('down', '下移', Icons.arrow_downward_rounded),
                    ])
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          enableFeedback: false,
                          minimumSize: const Size(48, 48),
                        ),
                        onPressed: () => select(action),
                        icon: Icon(icon),
                        label: Text(label),
                      ),
                  ],
                ),
                const Divider(height: 24),
                TextButton(
                  style: TextButton.styleFrom(enableFeedback: false),
                  onPressed: retire,
                  child: const Text('归档目标'),
                ),
              ],
              TextButton(
                style: TextButton.styleFrom(enableFeedback: false),
                onPressed: () => Navigator.pop(sheet),
                child: const Text('关闭'),
              ),
            ],
          ),
        ),
      );
    },
  );
  return navigator.push(route);
}

// Goal details use the card surface, including the built-in drag handle.
// Resolve it inside the live route instead of freezing the opening color.
class _GoalDetailRoute extends ModalBottomSheetRoute<String> {
  _GoalDetailRoute({
    required super.builder,
    required super.capturedThemes,
    required super.barrierLabel,
    required super.barrierOnTapHint,
    super.modalBarrierColor,
  }) : super(showDragHandle: true, isScrollControlled: true, useSafeArea: true);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
        bottomSheetTheme: theme.bottomSheetTheme.copyWith(
          modalBackgroundColor: PersonalSurfaces.of(context).surface,
        ),
      ),
      child: super.buildPage(context, animation, secondaryAnimation),
    );
  }
}
