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
}) {
  final done = goal['done'] == true;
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
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: PersonalPalette.surface,
    builder: (sheet) {
      final text = Theme.of(sheet).textTheme;
      void select(String action) => Navigator.pop(sheet, action);
      Future<void> retire() async {
        final archive = await confirm(
          sheet,
          '归档目标？',
          '「$title」将不再安排，之前的记录会保留。',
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
              if (extended) ...[
                Text('今天已做 $count / $target 次', style: text.titleMedium),
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: count / target,
                  minHeight: 8,
                  borderRadius: BorderRadius.circular(8),
                ),
                const SizedBox(height: 18),
              ],
              if (pending)
                FilledButton.icon(
                  onPressed: () => select('complete'),
                  icon: const Icon(Icons.check_rounded),
                  label: Text(target == 1 ? '完成目标' : '打卡一次'),
                ),
              if (extended && goal['can_undo'] == true)
                TextButton.icon(
                  onPressed: () => select('undo'),
                  icon: const Icon(Icons.undo_rounded),
                  label: const Text('撤销上一次'),
                ),
              if (active) ...[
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
                      ('pause', '暂停目标', Icons.pause_rounded),
                      if (extended && canMoveUp)
                        ('up', '上移', Icons.arrow_upward_rounded),
                      if (extended && canMoveDown)
                        ('down', '下移', Icons.arrow_downward_rounded),
                    ])
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        onPressed: () => select(action),
                        icon: Icon(icon),
                        label: Text(label),
                      ),
                  ],
                ),
                const Divider(height: 24),
                TextButton(onPressed: retire, child: const Text('归档目标')),
              ],
              TextButton(
                onPressed: () => Navigator.pop(sheet),
                child: const Text('关闭'),
              ),
            ],
          ),
        ),
      );
    },
  );
}
