import 'package:flutter/material.dart';

import '../../services/companion_audio.dart';
import '../../services/companion_routine.dart';
import 'personal_settings_section.dart';
import 'personal_theme.dart';

class RoutineSettings extends StatefulWidget {
  const RoutineSettings({super.key, required this.initial, this.onSave});
  final CompanionRoutine initial;
  final Future<bool> Function(CompanionRoutine)? onSave;

  @override
  State<RoutineSettings> createState() => _RoutineSettingsState();
}

class _RoutineSettingsState extends State<RoutineSettings> {
  late int wake = widget.initial.wake;
  late int bed = widget.initial.bed;
  late bool sound = widget.initial.sound;
  late bool interactions = widget.initial.interactions;
  late bool music = widget.initial.music;
  late bool haptics = widget.initial.haptics;
  late bool reducedMotion = widget.initial.reducedMotion;
  late bool softNight = widget.initial.softNight;
  late bool showStreak = widget.initial.showStreak;

  bool saving = false;

  Future<void> save(CompanionRoutine draft) async {
    if (saving || !draft.valid) return;
    final route = ModalRoute.of(context);
    final persist = widget.onSave;
    if (persist != null) {
      setState(() => saving = true);
      var saved = false;
      try {
        saved = await persist(draft);
      } catch (error) {
        debugPrint('保存作息偏好失败 ${error.runtimeType}');
      }
      if (!mounted) return;
      setState(() => saving = false);
      if (!saved) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('偏好没有保存成功，请再试一次。')));
        return;
      }
    }
    if (route?.isCurrent == true) {
      Navigator.of(context).pop(draft);
    } else if (route != null && route.isActive) {
      Navigator.of(context).removeRoute(route, draft);
    }
  }

  TimeOfDay at(int value) => TimeOfDay(hour: value ~/ 60, minute: value % 60);

  Future<void> pick({required bool waking}) async {
    final value = await showTimePicker(
      useRootNavigator: false,
      context: context,
      initialTime: at(waking ? wake : bed),
      helpText: waking ? '小猪几点起床？' : '小猪几点休息？',
      hourLabelText: '时',
      minuteLabelText: '分',
      errorInvalidText: '请输入有效的时间',
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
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
    enableFeedback: false,
    leading: Icon(waking ? Icons.wb_sunny_outlined : Icons.bedtime_outlined),
    title: Text(waking ? '起床' : '休息'),
    subtitle: Text(
      MaterialLocalizations.of(
        context,
      ).formatTimeOfDay(at(waking ? wake : bed), alwaysUse24HourFormat: true),
    ),
    trailing: const Icon(Icons.chevron_right_rounded),
    onTap: () => pick(waking: waking),
  );

  @override
  Widget build(BuildContext context) {
    final draft = CompanionRoutine(
      wake: wake,
      bed: bed,
      sound: sound,
      interactions: interactions,
      music: music,
      haptics: haptics,
      reducedMotion: reducedMotion,
      softNight: softNight,
      showStreak: showStreak,
    );
    return PopScope(
      canPop: !saving,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('作息与偏好'),
          actions: [
            TextButton(
              onPressed: !draft.valid || saving ? null : () => save(draft),
              child: Text(saving ? '保存中' : '保存'),
            ),
          ],
        ),
        body: AbsorbPointer(absorbing: saving, child: contents(draft)),
      ),
    );
  }

  Widget contents(CompanionRoutine draft) {
    final tones = PersonalSurfaces.of(context);
    return SafeArea(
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
                    SwitchListTile(
                      enableFeedback: false,
                      value: softNight,
                      title: const Text('夜间柔光'),
                      subtitle: const Text('小猪休息时，纸页换成暖灰色。'),
                      onChanged: (value) => setState(() => softNight = value),
                    ),
                    if (softNight) const _NightPreview(),
                    Padding(
                      padding: const EdgeInsets.all(14),
                      child: Text(
                        draft.valid
                            ? '休息时小屋换上夜景。小事和奖励仍在本地时间午夜换新。'
                            : '请把起床和休息设为不同时间。',
                        style: TextStyle(
                          color: draft.valid
                              ? tones.muted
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
                      enableFeedback: false,
                      value: showStreak,
                      title: const Text('显示连续到访'),
                      subtitle: const Text('关闭后仍会保留到访记录。'),
                      onChanged: (value) => setState(() => showStreak = value),
                    ),
                    SwitchListTile(
                      enableFeedback: false,
                      value: reducedMotion,
                      title: const Text('减少动态效果'),
                      subtitle: const Text('小猪和家庭客厅减少动画，进度直接更新。'),
                      onChanged: (value) =>
                          setState(() => reducedMotion = value),
                    ),
                  ],
                ),
                PersonalSettingsSection(
                  title: '声音与触感',
                  children: [
                    SwitchListTile(
                      enableFeedback: false,
                      value: haptics,
                      title: const Text('互动触感'),
                      subtitle: const Text('打卡成功或点开家庭客厅的物件时轻振。'),
                      onChanged: (value) => setState(() => haptics = value),
                    ),
                    SwitchListTile(
                      enableFeedback: false,
                      value: sound,
                      title: const Text('打卡音效'),
                      subtitle: const Text('个人和家庭打卡有新进度时响一声。'),
                      onChanged: (value) => setState(() => sound = value),
                    ),
                    if (CompanionAudio.supported) ...[
                      SwitchListTile(
                        enableFeedback: false,
                        value: interactions,
                        title: const Text('互动音效'),
                        subtitle: const Text('摸摸醒着的小猪、穿戴或摆放物品时发声。'),
                        onChanged: (value) =>
                            setState(() => interactions = value),
                      ),
                      SwitchListTile(
                        enableFeedback: false,
                        value: music,
                        title: const Text('今天的背景音乐'),
                        subtitle: const Text('只在「今天」播放。读故事、做练习时暂停。'),
                        onChanged: (value) => setState(() => music = value),
                      ),
                    ],
                  ],
                ),
                Text('这里的偏好仅对本机当前账号生效。', style: TextStyle(color: tones.muted)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NightPreview extends StatelessWidget {
  const _NightPreview();

  @override
  Widget build(BuildContext context) {
    const night = PersonalSurfaces(softNight: true);
    return Container(
      margin: const EdgeInsets.all(12),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: night.paper,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          CircleAvatar(
            backgroundColor: night.honey,
            foregroundColor: night.amber,
            child: const Icon(Icons.nights_stay_outlined),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: night.surface,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Text('夜间预览', style: TextStyle(color: night.ink)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
