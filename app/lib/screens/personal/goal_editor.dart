import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../../services/companion_reminders.dart';
import '../../services/personal_service.dart';
import 'companion_day.dart';
import 'personal_dialogs.dart';
import 'personal_theme.dart';
import 'today_goals.dart' show goalPeriods;

class GoalEditor extends StatefulWidget {
  const GoalEditor({
    super.key,
    required this.title,
    required this.weekdays,
    required this.editing,
    required this.supportsRetry,
    required this.onSave,
    this.reminder,
    this.existing,
    this.day,
    this.initialPeriod = 'anytime',
    this.extended = false,
    this.areas = const [],
  });

  final String title, weekdays;
  final bool editing, supportsRetry;
  final Future<void> Function(Json data) onSave;
  final GoalReminderDraft? reminder;
  final Json? existing;
  final CompanionDay? day;
  final String initialPeriod;
  final bool extended;
  final List<String> areas;

  @override
  State<GoalEditor> createState() => _GoalEditorState();
}

class _GoalEditorState extends State<GoalEditor> {
  late String name = widget.title;
  late String days = widget.weekdays.isEmpty || widget.weekdays == '1234567'
      ? widget.weekdays
      : 'custom';
  late final Set<int> selected =
      widget.weekdays.isNotEmpty && widget.weekdays != '1234567'
      ? widget.weekdays.split('').map(int.parse).toSet()
      : {1, 2, 3, 4, 5};
  bool saving = false;
  bool awaitingReceipt = false;
  bool needsRefresh = false;
  String? failure;
  String? titleError;
  String? areaError;
  final _titleField = GlobalKey();
  final _areaField = GlobalKey();
  final _settingsHeading = GlobalKey();
  String? get invalidTitle => titleError ?? PersonalInput.title.error(name);

  void changeArea(String value) {
    areaError = null;
    area = value;
  }

  void _revealError() {
    if (titleError == null && areaError == null) return;
    final heading = _settingsHeading.currentContext;
    if (titleError == null && heading != null) {
      ExpansibleController.of(heading).expand();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final field =
          (titleError != null ? _titleField : _areaField).currentContext;
      if (field != null) Scrollable.ensureVisible(field, alignment: 0.3);
    });
  }

  late String period =
      widget.existing?['period'] as String? ?? widget.initialPeriod;
  late String area = widget.existing?['area'] as String? ?? '日常';
  late final areas = {'日常', '休息', '活动', '饮食', ...widget.areas, area};
  late bool focus = widget.existing?['focus'] == true;
  late int target = widget.existing?['target'] as int? ?? 1;
  late final order = widget.existing?['sort_order'] as int? ?? 0;
  // Keep the editor on the same date as the home snapshot used for the save.
  late final String? today = widget.day?.home['day'] as String?;
  late final int weekday =
      (DateTime.tryParse(today ?? '') ?? DateTime.now()).weekday;

  String? get focusLocked {
    final goal = widget.existing;
    if (widget.day?.paused == true || goal?['paused'] == true) {
      return '暂停期间不能设置今日重点。';
    }
    if (goal?['backfilled'] == true) return '这件事已补记，请选另一件小事。';
    if (goal?['done'] == true || goal?['finished'] == true) {
      return '这件事已经完成了。';
    }
    if (goal?['skipped'] == true ||
        (today != null && goal?['skipped_day'] == today)) {
      return '今天已跳过或推迟，请选另一件小事。';
    }
    return null;
  }

  String? get focusUnavailable {
    final reason = focusLocked;
    if (reason != null) return reason;
    final goal = widget.existing;
    final dueToday =
        today != null &&
        goal?['deferred_until'] == today &&
        goal?['visible'] == true;
    if (days == 'custom' && !selected.contains(weekday) && !dueToday) {
      return '今天没有安排这件事，不能选为今日重点。';
    }
    return null;
  }

  String? get recordNote {
    final goal = widget.existing;
    if (goal == null) return null;
    final recorded = goal['backfilled'] == true;
    if (!recorded && (goal['count'] as int? ?? 0) == 0) return null;
    final title = goal['recorded_title'] ?? widget.title;
    final category = goal['recorded_area'] ?? goal['area'] ?? '日常';
    if (title == PersonalInput.title.normalize(name) && category == area) {
      return null;
    }
    if (recorded) return '补记保留了「$title」· $category。新设置用于以后的打卡。';
    return '今天的历史和奖励仍按「$title」· $category 记录。新设置从下一个打卡日算起。';
  }

  bool pickingTime = false;
  String? reminderNotice;
  GoalReminderDraft? get reminder =>
      CompanionReminders.supported &&
          widget.reminder?.companionId.isNotEmpty == true
      ? widget.reminder
      : null;

  @override
  void initState() {
    super.initState();
    final draft = reminder;
    if (draft != null && draft.existingId != null) _loadTime(draft);
  }

  Future<void> _loadTime(GoalReminderDraft draft) async {
    try {
      final time = await draft.load();
      if (!mounted || time == null) return;
      setState(() {});
      final allowed = await CompanionReminders.authorized();
      if (mounted && !allowed && draft.minutes == time && !pickingTime) {
        setState(() => reminderNotice = '通知权限已关闭，请在系统设置中开启。');
      }
    } catch (error) {
      debugPrint('读取本机提醒失败 ${error.runtimeType}');
      if (mounted) setState(() => reminderNotice = '暂时无法读取提醒设置。');
    }
  }

  Future<void> _pickTime(GoalReminderDraft draft) async {
    if (pickingTime) return;
    FocusScope.of(context).unfocus();
    setState(() => pickingTime = true);
    try {
      final initial = draft.minutes ?? 9 * 60;
      final value = await showTimePicker(
        context: context,
        useRootNavigator: false,
        helpText: '提醒时间',
        confirmText: '确定',
        cancelText: '取消',
        initialTime: TimeOfDay(hour: initial ~/ 60, minute: initial % 60),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
          child: child!,
        ),
      );
      if (value == null || !mounted) return;
      final allowed = await CompanionReminders.authorize();
      if (!mounted) return;
      if (allowed) {
        draft.minutes = value.hour * 60 + value.minute;
        reminderNotice = null;
      } else {
        reminderNotice = '没有通知权限，请在系统设置中开启。';
      }
    } catch (error) {
      debugPrint('设置本机提醒失败 ${error.runtimeType}');
      reminderNotice = '暂时无法设置提醒，稍后再试。';
    } finally {
      if (mounted) setState(() => pickingTime = false);
    }
  }

  Widget _alarm(GoalReminderDraft draft, bool editable) {
    final time = draft.minutes;
    final now = TimeOfDay.now();
    final passed = time != null && time <= now.hour * 60 + now.minute;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('本机提醒'),
          subtitle: const Text('每次同步清单只安排下一次，通知不显示目标名。'),
          value: time != null,
          onChanged: !editable
              ? null
              : (enabled) {
                  if (enabled) {
                    _pickTime(draft);
                  } else {
                    setState(() {
                      draft.minutes = null;
                      reminderNotice = null;
                    });
                  }
                },
        ),
        if (time != null)
          ActionChip(
            avatar: const Icon(Icons.alarm_rounded),
            label: Text(
              '${(time ~/ 60).toString().padLeft(2, '0')}:${(time % 60).toString().padLeft(2, '0')}  更改时间',
            ),
            onPressed: editable ? () => _pickTime(draft) : null,
          ),
        if (reminderNotice case final message?)
          Semantics(liveRegion: true, child: Text(message))
        else if (passed && days.isEmpty)
          const Text('今天这个时间已过。想今天收到提醒，请选稍后的时间。'),
      ],
    );
  }

  Future<void> save() async {
    if (saving || needsRefresh || invalidTitle != null || areaError != null) {
      return;
    }
    setState(() => saving = true);
    try {
      await widget.onSave({
        'title': PersonalInput.title.normalize(name),
        'weekdays': days == 'custom'
            ? (selected.toList()..sort()).join()
            : days,
        if (widget.extended) ...{
          'area': area,
          'period': period,
          'target': target,
          // An unavailable switch must not erase an existing focus while
          // the personal plan or the goal is temporarily paused.
          if (widget.existing == null || focusLocked == null)
            'focus': focus && focusUnavailable == null,
          'sort_order': order,
        },
      });
      if (mounted) Navigator.pop(context);
    } catch (error) {
      debugPrint('Goal save failed: ${error.runtimeType}');
      if (!mounted) return;
      final status = error is DioException ? error.response?.statusCode : null;
      final uncertain = status == null || status >= 500 || status == 408;
      setState(() {
        saving = false;
        awaitingReceipt = uncertain;
        needsRefresh =
            status == 404 ||
            status == 409 ||
            (uncertain && !widget.supportsRetry);
        titleError = personalFieldError(error, PersonalInput.title);
        areaError = widget.extended
            ? personalFieldError(error, PersonalInput.area)
            : null;
        failure = titleError != null || areaError != null
            ? null
            : uncertain
            ? (widget.supportsRetry
                  ? '还没收到保存结果。连接恢复后可以重试。'
                  : '还没收到保存结果。请先返回首页核对目标。')
            : personalError(error);
      });
      _revealError();
    }
  }

  Future<void> _newArea() async {
    final value = await askText(
      context,
      '自建领域',
      hint: '例如，阅读',
      field: PersonalInput.area,
    );
    if (!mounted || value == null) return;
    setState(() {
      areas.add(value);
      changeArea(value);
    });
  }

  Widget _settings(bool editable) {
    final hasProgress =
        widget.existing?['backfilled'] != true &&
        (widget.existing?['count'] as int? ?? 0) > 0;
    final unavailable = focusUnavailable;
    final selectedFocus = focus && unavailable == null;
    final heading = Theme.of(context).textTheme.titleSmall?.copyWith(
      color: PersonalSurfaces.of(context).pine,
      fontWeight: FontWeight.bold,
    );
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      shape: const Border(),
      title: Text('更多设置', key: _settingsHeading),
      subtitle: Text(
        '${goalPeriods[period]} · $area · $target 次${selectedFocus ? ' · 今日重点' : ''}',
      ),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('时段', style: heading),
        Wrap(
          spacing: 8,
          children: [
            for (final item in goalPeriods.entries)
              ChoiceChip(
                label: Text(item.value),
                selected: item.key == period,
                onSelected: editable
                    ? (_) => setState(() => period = item.key)
                    : null,
              ),
          ],
        ),
        const SizedBox(height: 12),
        Text('照顾领域', key: _areaField, style: heading),
        if (areaError case final error?)
          Text(
            error,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        Wrap(
          spacing: 8,
          children: [
            for (final item in areas)
              ChoiceChip(
                label: Text(item, maxLines: 1, overflow: TextOverflow.ellipsis),
                selected: item == area,
                onSelected: editable
                    ? (_) => setState(() => changeArea(item))
                    : null,
              ),
            ActionChip(
              avatar: const Icon(Icons.add_rounded),
              label: const Text('自建领域'),
              onPressed: editable ? _newArea : null,
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text('每天做几次', style: heading),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          children: [
            IconButton.filledTonal(
              tooltip: '减少次数',
              onPressed: editable && !hasProgress && target > 1
                  ? () => setState(() => target--)
                  : null,
              icon: const Icon(Icons.remove),
            ),
            Text('$target 次'),
            IconButton.filledTonal(
              tooltip: '增加次数',
              onPressed: editable && !hasProgress && target < 20
                  ? () => setState(() => target++)
                  : null,
              icon: const Icon(Icons.add),
            ),
          ],
        ),
        if (hasProgress) const Text('今天已经打卡，明天可以调整次数。'),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('今日重点'),
          subtitle: Text(unavailable ?? '每天只选一件，会替换原来的重点。'),
          value: selectedFocus,
          onChanged: editable && unavailable == null
              ? (value) => setState(() => focus = value)
              : null,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final tones = PersonalSurfaces.of(context);
    final editable =
        !saving && !awaitingReceipt && !needsRefresh && !pickingTime;
    final text = Theme.of(context).textTheme;
    return PopScope(
      canPop: !saving,
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        backgroundColor: tones.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Semantics(
                  header: true,
                  namesRoute: true,
                  child: Text(
                    widget.editing ? '编辑目标' : '选一件小事',
                    style: text.headlineSmall?.copyWith(
                      color: PersonalPalette.ink,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                TextFormField(
                  initialValue: widget.title,
                  readOnly: !editable,
                  key: _titleField,
                  minLines: 1,
                  maxLines: 3,
                  decoration:
                      personalFieldDecoration(
                        context,
                        labelText: '我想为自己做什么？',
                      ).copyWith(
                        floatingLabelBehavior: FloatingLabelBehavior.always,
                        counterText: PersonalInput.title.counter(name),
                        errorText: name.isEmpty ? null : invalidTitle,
                        errorMaxLines: 8,
                      ),
                  onChanged: (v) => setState(() {
                    name = v;
                    titleError = null;
                  }),
                ),
                if (recordNote case final note? when widget.extended)
                  Text(
                    note,
                    style: text.bodyMedium?.copyWith(color: tones.pine),
                  ),
                const SizedBox(height: 12),
                Text(
                  '重复频率',
                  style: text.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: tones.pine,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 2,
                  children: [
                    for (final (value, label) in const [
                      ('', '做一次'),
                      ('1234567', '每天'),
                      ('custom', '选择星期'),
                    ])
                      ChoiceChip(
                        label: Text(label),
                        selected: days == value,
                        backgroundColor: tones.surface,
                        selectedColor: tones.sage,
                        checkmarkColor: tones.pine,
                        labelStyle: days == value && editable
                            ? TextStyle(color: tones.pine)
                            : null,
                        onSelected: editable
                            ? (_) => setState(() => days = value)
                            : null,
                      ),
                  ],
                ),
                if (widget.weekdays.isNotEmpty &&
                    days.isEmpty &&
                    widget.day?.isEggGoal(widget.existing) == true)
                  const Text('改成一次后，这件小事不再孵蛋。孵化进度会保留，可以到奖励页换一件。'),
                if (days == 'custom')
                  Wrap(
                    spacing: 6,
                    runSpacing: 2,
                    children: [
                      for (int i = 1; i <= 7; i++)
                        FilterChip(
                          label: Text('一二三四五六日'[i - 1]),
                          selected: selected.contains(i),
                          backgroundColor: tones.surface,
                          selectedColor: tones.sage,
                          checkmarkColor: tones.pine,
                          labelStyle: selected.contains(i) && editable
                              ? TextStyle(color: tones.pine)
                              : null,
                          onSelected: editable
                              ? (v) => setState(() {
                                  if (v) {
                                    selected.add(i);
                                  } else {
                                    selected.remove(i);
                                  }
                                })
                              : null,
                        ),
                    ],
                  ),
                if (reminder case final draft?) _alarm(draft, editable),
                if (widget.extended) _settings(editable),
                if (failure case final message?)
                  Semantics(
                    liveRegion: true,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(message),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Divider(height: 1, color: tones.line),
                ),
                OverflowBar(
                  alignment: MainAxisAlignment.end,
                  overflowAlignment: OverflowBarAlignment.end,
                  spacing: 8,
                  children: [
                    TextButton(
                      onPressed: saving ? null : () => Navigator.pop(context),
                      child: Text(
                        needsRefresh || awaitingReceipt ? '返回首页' : '取消',
                      ),
                    ),
                    if (!needsRefresh)
                      FilledButton(
                        onPressed:
                            saving ||
                                pickingTime ||
                                invalidTitle != null ||
                                areaError != null ||
                                (days == 'custom' && selected.isEmpty)
                            ? null
                            : save,
                        child: Text(
                          saving
                              ? '保存中…'
                              : awaitingReceipt
                              ? '重试保存'
                              : widget.editing
                              ? '保存修改'
                              : '加入目标',
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
