import 'package:flutter/material.dart';

import '../../services/companion_routine.dart';
import 'personal_settings_section.dart';
import 'personal_theme.dart';

class RoutineSettings extends StatefulWidget {
  const RoutineSettings({super.key, required this.initial});
  final CompanionRoutine initial;

  @override
  State<RoutineSettings> createState() => _RoutineSettingsState();
}

class _RoutineSettingsState extends State<RoutineSettings> {
  late int wake = widget.initial.wake;
  late int bed = widget.initial.bed;
  late bool sound = widget.initial.sound;
  late bool haptics = widget.initial.haptics;
  late bool reducedMotion = widget.initial.reducedMotion;
  late bool showStreak = widget.initial.showStreak;

  TimeOfDay at(int value) => TimeOfDay(hour: value ~/ 60, minute: value % 60);

  Future<void> pick({required bool waking}) async {
    final value = await showTimePicker(
      useRootNavigator: false,
      context: context,
      initialTime: at(waking ? wake : bed),
      helpText: waking ? '小猪几点起床？' : '小猪几点休息？',
      cancelText: '取消',
      confirmText: '确定',
    );
    if (value == null || !mounted) return;
    final minutes = value.hour * 60 + value.minute;
    setState(() {
      if (waking) {
        wake = minutes;
      } else {
        bed = minutes;
      }
    });
  }

  Widget time(bool waking) => ListTile(
    leading: Icon(waking ? Icons.wb_sunny_outlined : Icons.bedtime_outlined),
    title: Text(waking ? '起床' : '休息'),
    subtitle: Text(at(waking ? wake : bed).format(context)),
    trailing: const Icon(Icons.chevron_right_rounded),
    onTap: () => pick(waking: waking),
  );

  @override
  Widget build(BuildContext context) {
    final draft = CompanionRoutine(
      wake: wake,
      bed: bed,
      sound: sound,
      haptics: haptics,
      reducedMotion: reducedMotion,
      showStreak: showStreak,
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text('作息与偏好'),
        actions: [
          TextButton(
            onPressed: !draft.valid
                ? null
                : () => Navigator.of(context).pop(draft),
            child: const Text('保存'),
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 26),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PersonalSettingsSection(
                    title: '小猪的作息',
                    children: [
                      time(true),
                      time(false),
                      Padding(
                        padding: const EdgeInsets.all(14),
                        child: Text(
                          draft.valid
                              ? '休息时会换上夜景。小事和奖励仍在本地时间午夜换新。'
                              : '请把起床和休息设为不同时间。',
                          style: TextStyle(
                            color: draft.valid
                                ? PersonalPalette.muted
                                : Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    ],
                  ),
                  PersonalSettingsSection(
                    title: '陪伴方式',
                    children: [
                      SwitchListTile(
                        value: showStreak,
                        title: const Text('显示连续到访'),
                        subtitle: const Text('关闭后仍会保留到访记录。'),
                        onChanged: (value) =>
                            setState(() => showStreak = value),
                      ),
                      SwitchListTile(
                        value: reducedMotion,
                        title: const Text('减少动态效果'),
                        subtitle: const Text('小猪保持静止，能量条直接更新。'),
                        onChanged: (value) =>
                            setState(() => reducedMotion = value),
                      ),
                      SwitchListTile(
                        value: haptics,
                        title: const Text('打卡触感'),
                        onChanged: (value) => setState(() => haptics = value),
                      ),
                      SwitchListTile(
                        value: sound,
                        title: const Text('打卡音效'),
                        onChanged: (value) => setState(() => sound = value),
                      ),
                    ],
                  ),
                  const Text(
                    '这里的偏好仅对本机当前账号生效。',
                    style: TextStyle(color: PersonalPalette.muted),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
