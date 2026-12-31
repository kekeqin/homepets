import 'package:flutter/material.dart';

import '../../services/personal_service.dart';
import 'companion_day.dart';
import 'personal_theme.dart';

const goalPeriods = {
  'morning': '上午',
  'afternoon': '下午',
  'evening': '晚上',
  'anytime': '随时',
};

List<Json> periodGoals(CompanionDay day, String period) {
  final items = day.goals.where(
    (g) =>
        g['visible'] == true &&
        g['done'] != true &&
        g['backfilled'] != true &&
        (g['period'] ?? 'anytime') == period,
  );
  return [
    ...items.where((g) => g['focus'] == true),
    ...items.where((g) => g['focus'] != true),
  ];
}

class TodayGoals extends StatefulWidget {
  const TodayGoals({
    super.key,
    required this.day,
    required this.onAdd,
    required this.onComplete,
    required this.onDetails,
    required this.onArrange,
    required this.onPractice,
    required this.onResume,
    required this.onExpand,
  });
  final CompanionDay day;
  final void Function(String title, String period) onAdd;
  final ValueChanged<Json> onComplete;
  final void Function(Json goal, String? action) onDetails;
  final void Function(List<Json> items, int oldIndex, int newIndex) onArrange;
  final VoidCallback onPractice, onResume;
  final VoidCallback? onExpand;

  @override
  State<TodayGoals> createState() => _TodayGoalsState();
}

class _TodayGoalsState extends State<TodayGoals> {
  int suggestion = 0;
  bool showCompleted = false;
  bool showMore = false;
  CompanionDay get day => widget.day;
  PersonalSurfaces get tones => PersonalSurfaces.of(context);

  @override
  void didUpdateWidget(TodayGoals oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (day.needsEnergy != oldWidget.day.needsEnergy) showMore = false;
  }

  @override
  Widget build(BuildContext context) {
    final groups = {
      for (final period in goalPeriods.keys) period: periodGoals(day, period),
    }..removeWhere((_, items) => items.isEmpty);
    final done = day.goals
        .where((g) => g['done'] == true && g['backfilled'] != true)
        .toList();
    final backfilled = day.goals.where((g) => g['backfilled'] == true);
    final allDone = groups.isEmpty && done.isNotEmpty;
    final enough = !day.needsEnergy || allDone;
    final compact =
        widget.onExpand == null || MediaQuery.sizeOf(context).height <= 620;
    final firstPeriod =
        compact && groups.isNotEmpty && groups.keys.first != 'anytime'
        ? groups.keys.first
        : null;
    final current = day.goals.map((g) => g['title']).toSet();
    final choices = (day.home['templates'] as List? ?? const [])
        .whereType<String>()
        .where((title) => !current.contains(title))
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.onExpand != null)
          Center(
            child: GestureDetector(
              onTap: widget.onExpand,
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              child: SizedBox(
                width: 122,
                height: compact ? 16 : 24,
                child: Center(
                  child: Container(
                    height: 4,
                    width: 44,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      color: const Color(0x52436960),
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (day.paused) ...[
          const SizedBox(height: 20),
          Icon(Icons.spa_rounded, size: 40, color: tones.pine),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text(
              '今天，和小猪一起慢慢来',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
            ),
          ),
          const Text('小事暂时收起来了。想回来时，随时可以继续。', textAlign: TextAlign.center),
          const SizedBox(height: 18),
          FilledButton.tonal(
            onPressed: widget.onPractice,
            child: const Text('做个放松练习'),
          ),
          if (day.trip != null)
            TextButton(onPressed: widget.onResume, child: const Text('结束暂停')),
        ] else ...[
          _heading(!enough, firstPeriod),
          for (final entry in groups.entries) ...[
            if (entry.key != firstPeriod &&
                (!compact || entry.key != 'anytime' || groups.length > 1))
              _Period(
                title: goalPeriods[entry.key]!,
                onAdd: entry.key == 'anytime' || enough && !showMore
                    ? null
                    : () => widget.onAdd('', entry.key),
              ),
            _group(entry.value),
          ],
          for (final goal in backfilled)
            Padding(
              padding: const EdgeInsets.only(bottom: 11),
              child: Material(
                color: tones.surface,
                borderRadius: BorderRadius.circular(18),
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  enableFeedback: false,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                  leading: Icon(Icons.history_rounded, color: tones.pine),
                  title: Text(goal['title'] as String),
                  subtitle: const Text('已补记 · 只记入历史'),
                  onTap: () => widget.onDetails(goal, null),
                ),
              ),
            ),
          if (allDone)
            const Padding(
              padding: EdgeInsets.fromLTRB(5, 8, 5, 12),
              child: Text(
                '今天就到这里也很好。',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 17),
              ),
            ),
          if (done.isNotEmpty) ...[
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(Icons.check_circle_rounded),
                label: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(child: Text('已完成 ${done.length} 件')),
                    Icon(
                      showCompleted
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                    ),
                  ],
                ),
                onPressed: () => setState(() => showCompleted = !showCompleted),
              ),
            ),
            if (showCompleted)
              for (final g in done)
                _GoalRow(
                  goal: g,
                  earns: false,
                  onDetail: () => widget.onDetails(g, null),
                  onCheck: g['can_undo'] == true
                      ? () => widget.onDetails(g, 'undo')
                      : null,
                ),
          ],
          if (enough)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => setState(() => showMore = !showMore),
                label: Text(showMore ? '收起建议' : '想再做一点'),
                icon: Icon(
                  showMore
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                ),
                style: TextButton.styleFrom(foregroundColor: tones.muted),
              ),
            ),
          if (enough && showMore)
            Align(alignment: Alignment.centerLeft, child: _addButton()),
          if (choices.isNotEmpty &&
              (enough ? showMore : groups.values.expand((g) => g).length < 3))
            _suggestions(
              choices,
              groups.isEmpty && done.isEmpty && backfilled.isEmpty,
            ),
          if (day.gentle && day.needsEnergy)
            const Padding(
              padding: EdgeInsets.all(8),
              child: Text('今天是轻松日，做一件就能出发。'),
            ),
        ],
        const SizedBox(height: 26),
      ],
    );
  }

  Widget _heading(bool allowAdd, String? firstPeriod) => Padding(
    padding: const EdgeInsets.only(left: 5),
    child: LayoutBuilder(
      builder: (context, space) {
        final text = MediaQuery.textScalerOf(context);
        // Five title glyphs, the two-character action and its icon/padding.
        final fullWidth = text.scale(21) * 5 + text.scale(14) * 2 + 54;
        final shortTitle =
            firstPeriod != null &&
            space.maxWidth < fullWidth + text.scale(14) * 2 + 30;
        return Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  shortTitle ? '小事' : '今天的小事',
                  semanticsLabel: '今天的小事',
                  style: const TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                    letterSpacing: .15,
                  ),
                ),
              ),
            ),
            if (firstPeriod != null) ...[
              if (allowAdd || showMore)
                Tooltip(
                  message: '添加${goalPeriods[firstPeriod]}的小事',
                  child: TextButton.icon(
                    onPressed: () => widget.onAdd('', firstPeriod),
                    style: TextButton.styleFrom(
                      backgroundColor: tones.surface.withValues(alpha: .64),
                      padding: const EdgeInsets.symmetric(horizontal: 9),
                      minimumSize: const Size(48, 36),
                    ),
                    iconAlignment: IconAlignment.end,
                    label: Text(goalPeriods[firstPeriod]!),
                    icon: const Icon(Icons.add_rounded, size: 17),
                  ),
                )
              else
                Text(goalPeriods[firstPeriod]!),
              if (allowAdd)
                TextButton(
                  key: const Key('add-goal'),
                  onPressed: () => widget.onAdd('', 'anytime'),
                  child: const Text('添加'),
                ),
            ] else if (allowAdd)
              if (space.maxWidth < fullWidth)
                IconButton(
                  key: const Key('add-goal'),
                  tooltip: '添加',
                  onPressed: () => widget.onAdd('', 'anytime'),
                  color: tones.pine,
                  icon: const Icon(Icons.add_rounded),
                )
              else
                _addButton(),
          ],
        );
      },
    ),
  );

  Widget _addButton() => TextButton.icon(
    key: const Key('add-goal'),
    onPressed: () => widget.onAdd('', 'anytime'),
    icon: const Icon(Icons.add_rounded, size: 21),
    label: const Text('添加'),
    style: TextButton.styleFrom(
      foregroundColor: tones.pine,
      padding: const EdgeInsets.symmetric(horizontal: 10),
    ),
  );

  Widget _suggestions(List<String> choices, bool empty) {
    final roomy =
        MediaQuery.sizeOf(context).height >= 950 &&
        MediaQuery.textScalerOf(context).scale(16) <= 20;
    final visible = choices.length.clamp(1, empty ? 3 : (roomy ? 2 : 1));
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 6, 0, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  empty ? (day.trips.isEmpty ? '先挑件想做的小事吧' : '再选几件') : '今天的小建议',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: tones.muted,
                  ),
                ),
              ),
              if (choices.length > visible)
                IconButton(
                  tooltip: '换条建议',
                  onPressed: () => setState(() => suggestion += visible),
                  icon: Icon(
                    Icons.refresh_rounded,
                    color: tones.muted,
                    size: 22,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          for (var i = 0; i < visible; i++)
            _suggestion(choices[(suggestion + i) % choices.length]),
        ],
      ),
    );
  }

  Widget _suggestion(String title) => Padding(
    padding: const EdgeInsets.only(bottom: 9),
    child: Material(
      color: tones.surface.withAlpha(0xaa),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(17),
        side: const BorderSide(color: Color(0x2014745b)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => widget.onAdd(title, 'anytime'),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Row(
            children: [
              GoalGlyph(title: title),
              const SizedBox(width: 11),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Icon(Icons.add_rounded, color: tones.pine),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _group(List<Json> items) {
    Widget row(int i) {
      final g = items[i];
      return Dismissible(
        key: ValueKey('goal-${g["id"]}'),
        background: const _SlideHint(left: true),
        secondaryBackground: const _SlideHint(left: false),
        confirmDismiss: (direction) async {
          widget.onDetails(
            g,
            direction == DismissDirection.startToEnd ? 'snooze' : 'edit',
          );
          return false;
        },
        child: _GoalRow(
          goal: g,
          earns: day.needsEnergy,
          onDetail: () => widget.onDetails(g, null),
          onCheck: () => widget.onComplete(g),
        ),
      );
    }

    if (!day.supportsProgress || items.length < 2) {
      return Column(children: [for (var i = 0; i < items.length; i++) row(i)]);
    }
    return ReorderableListView.builder(
      padding: EdgeInsets.zero,
      primary: false,
      physics: const NeverScrollableScrollPhysics(),
      shrinkWrap: true,
      itemCount: items.length,
      buildDefaultDragHandles: false,
      proxyDecorator: (child, _, _) =>
          Material(color: Colors.transparent, child: child),
      onReorderItem: (oldIndex, newIndex) =>
          widget.onArrange(items, oldIndex, newIndex),
      itemBuilder: (_, index) => ReorderableDelayedDragStartListener(
        key: ValueKey(items[index]['id']),
        index: index,
        child: row(index),
      ),
    );
  }
}

class _SlideHint extends StatelessWidget {
  const _SlideHint({required this.left});
  final bool left;

  @override
  Widget build(BuildContext context) => Align(
    alignment: left ? Alignment.centerLeft : Alignment.centerRight,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Icon(
        left ? Icons.next_plan_rounded : Icons.edit_rounded,
        color: PersonalSurfaces.of(context).pine,
      ),
    ),
  );
}

class _Period extends StatelessWidget {
  const _Period({required this.title, this.onAdd});
  final String title;
  final VoidCallback? onAdd;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(6, 0, 5, 8),
    child: Row(
      children: [
        Text(
          title,
          style: TextStyle(
            color: PersonalSurfaces.of(context).muted,
            fontWeight: FontWeight.w700,
            fontSize: 14,
          ),
        ),
        const SizedBox(width: 9),
        const Expanded(child: Divider(color: Color(0x38467561), height: 1)),
        if (onAdd != null)
          IconButton(
            tooltip: '添加$title的小事',
            onPressed: onAdd,
            icon: const Icon(Icons.add_rounded, size: 19),
          ),
      ],
    ),
  );
}

class _GoalRow extends StatelessWidget {
  const _GoalRow({
    required this.goal,
    required this.earns,
    required this.onDetail,
    required this.onCheck,
  });
  final Json goal;
  final bool earns;
  final VoidCallback onDetail;
  final VoidCallback? onCheck;

  @override
  Widget build(BuildContext context) {
    final tones = PersonalSurfaces.of(context);
    final completedColor = tones.softNight
        ? tones.sage
        : const Color(0xffecf6ed);
    final checkColor = tones.softNight ? tones.sage : const Color(0xffdff4e8);
    final done = goal['done'] == true;
    final title = goal['title'] as String;
    final count = goal['count'] as int? ?? 0;
    final target = goal['target'] as int? ?? 1;
    final focus = goal['focus'] == true;
    final compact =
        MediaQuery.textScalerOf(context).scale(16) > 21 ||
        MediaQuery.sizeOf(context).width < 345;
    final text = Text(
      title,
      style: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w600,
        color: done ? tones.muted : tones.ink,
        decoration: done ? TextDecoration.lineThrough : null,
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 11),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          boxShadow: const [
            BoxShadow(color: Color(0x190f5939), offset: Offset(0, 3)),
          ],
        ),
        child: Material(
          color: done ? completedColor : tones.surface,
          clipBehavior: Clip.antiAlias,
          borderRadius: BorderRadius.circular(18),
          child: Row(
            crossAxisAlignment: compact
                ? CrossAxisAlignment.start
                : CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Semantics(
                  button: true,
                  excludeSemantics: true,
                  onTap: onDetail,
                  label:
                      '${done ? "已完成" : "查看小事"}，$title${target > 1 ? "，进度 $count / $target" : ""}',
                  child: InkWell(
                    enableFeedback: false,
                    onTap: onDetail,
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 66),
                      padding: compact
                          ? const EdgeInsets.fromLTRB(10, 10, 3, 10)
                          : const EdgeInsets.fromLTRB(12, 10, 5, 10),
                      child: Row(
                        children: [
                          if (!compact) ...[
                            GoalGlyph(title: title),
                            const SizedBox(width: 10),
                          ],
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (focus)
                                  Text(
                                    '今日重点',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: tones.amber,
                                    ),
                                  ),
                                text,
                                if (target > 1)
                                  Text(
                                    '$count / $target 次',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: tones.muted,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (earns && !done && !compact && target - count == 1)
                ExcludeSemantics(
                  child: Row(
                    children: [
                      Text(
                        '+1',
                        style: TextStyle(
                          fontSize: 13,
                          color: tones.amber,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const Icon(
                        Icons.bolt_rounded,
                        color: PersonalPalette.energy,
                        size: 19,
                      ),
                    ],
                  ),
                ),
              Padding(
                padding: EdgeInsets.only(left: compact ? 0 : 2, right: 8),
                child: Semantics(
                  button: true,
                  excludeSemantics: true,
                  enabled: onCheck != null,
                  onTap: onCheck,
                  label: done
                      ? (onCheck == null ? '已完成' : '撤销完成，$title')
                      : target > 1
                      ? '记 1 次，$title，还差 ${target - count} 次'
                      : '完成目标，$title',
                  child: InkWell(
                    key: ValueKey('check-${goal["id"]}'),
                    enableFeedback: false,
                    borderRadius: BorderRadius.circular(16),
                    onTap: onCheck,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Container(
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        alignment: Alignment.center,
                        padding: EdgeInsets.symmetric(
                          horizontal: done
                              ? 0
                              : compact
                              ? 6
                              : 10,
                        ),
                        decoration: BoxDecoration(
                          color: done ? tones.pine : checkColor,
                          borderRadius: BorderRadius.circular(14),
                          boxShadow: [
                            BoxShadow(
                              color: tones.softNight
                                  ? const Color(0xffa6bfae)
                                  : const Color(0xffc4e6d3),
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: done
                            ? Icon(
                                onCheck != null
                                    ? Icons.undo_rounded
                                    : Icons.check_rounded,
                                size: 24,
                                color: Colors.white,
                              )
                            : Text(
                                target > 1 ? '记 1 次' : '打卡',
                                style: TextStyle(
                                  fontSize: 14,
                                  color: tones.pine,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class GoalGlyph extends StatelessWidget {
  const GoalGlyph({super.key, required this.title});
  final String title;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (title) {
      final t when RegExp('水|杯|洗|茶').hasMatch(t) => (
        Icons.water_drop_rounded,
        0xff42a8ee,
      ),
      final t when RegExp('窗|天|树|叶|花|远').hasMatch(t) => (
        Icons.eco_rounded,
        0xff4cb079,
      ),
      final t when RegExp('肩|伸|走|运动|跑|活动').hasMatch(t) => (
        Icons.wb_sunny_rounded,
        0xffffa535,
      ),
      final t when RegExp('读|书|页').hasMatch(t) => (
        Icons.menu_book_rounded,
        0xff8689de,
      ),
      final t when RegExp('自己|朋友|想|谢谢|惦记|问好|招呼').hasMatch(t) => (
        Icons.favorite_rounded,
        0xfff6818a,
      ),
      final t when RegExp('休息|睡|安静|手机').hasMatch(t) => (
        Icons.nightlight_rounded,
        0xff947ad9,
      ),
      final t when RegExp('音乐|听|歌').hasMatch(t) => (
        Icons.headphones_rounded,
        0xffea8063,
      ),
      final t when RegExp('收|整|叠|放回|擦|挂').hasMatch(t) => (
        Icons.auto_awesome_rounded,
        0xfff2a148,
      ),
      _ => (Icons.local_florist_rounded, 0xffe98b78),
    };
    return ExcludeSemantics(
      child: CircleAvatar(
        radius: 19,
        backgroundColor: Color(color).withValues(alpha: .13),
        child: Icon(icon, color: Color(color), size: 24),
      ),
    );
  }
}
