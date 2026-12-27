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
    required this.onRelax,
    required this.onPractice,
    required this.onResume,
    required this.onExpand,
  });
  final CompanionDay day;
  final void Function(String title, String period) onAdd;
  final ValueChanged<Json> onComplete;
  final void Function(Json goal, String? action) onDetails;
  final void Function(List<Json> items, int oldIndex, int newIndex) onArrange;
  final VoidCallback onRelax, onPractice, onResume, onExpand;

  @override
  State<TodayGoals> createState() => _TodayGoalsState();
}

class _TodayGoalsState extends State<TodayGoals> {
  int suggestion = 0;
  bool showCompleted = false;
  CompanionDay get day => widget.day;

  @override
  Widget build(BuildContext context) {
    final groups = {
      for (final period in goalPeriods.keys) period: periodGoals(day, period),
    }..removeWhere((_, items) => items.isEmpty);
    final done = day.goals.where((goal) => goal['done'] == true).toList();
    final allDone = groups.isEmpty && done.isNotEmpty;
    final current = day.goals.map((g) => g['title']).toSet();
    final choices = (day.home['templates'] as List? ?? const [])
        .whereType<String>()
        .where((title) => !current.contains(title))
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: GestureDetector(
            onTap: widget.onExpand,
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            child: SizedBox(
              width: 122,
              height: 24,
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
          const Icon(Icons.spa_rounded, size: 40, color: PersonalPalette.pine),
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
          Padding(
            padding: const EdgeInsets.only(left: 5),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Semantics(
                  header: true,
                  child: const Text(
                    '今天的小事',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      letterSpacing: .15,
                    ),
                  ),
                ),
                TextButton.icon(
                  key: const Key('add-goal'),
                  onPressed: () => widget.onAdd('', 'anytime'),
                  icon: const Icon(Icons.add_rounded, size: 21),
                  label: const Text('添加'),
                  style: TextButton.styleFrom(
                    foregroundColor: PersonalPalette.pine,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                ),
              ],
            ),
          ),
          for (final entry in groups.entries) ...[
            _Period(
              title: goalPeriods[entry.key]!,
              onAdd: entry.key == 'anytime'
                  ? null
                  : () => widget.onAdd('', entry.key),
            ),
            _group(entry.value),
          ],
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
                icon: Icon(
                  showCompleted
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                ),
                label: Text('已完成 ${done.length} 件'),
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
          if (choices.isNotEmpty &&
              (groups.isEmpty ||
                  groups.values.expand((g) => g).length < 3)) ...[
            _suggestions(choices, groups.isEmpty && done.isEmpty),
          ] else if (groups.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => widget.onAdd('', 'anytime'),
                label: const Text('再加一件小事'),
                icon: const Icon(Icons.add_circle_outline_rounded),
              ),
            ),
          if (day.canRelax)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: widget.onRelax,
                icon: const Icon(Icons.spa_rounded, size: 20),
                label: const Text('今天轻松一点'),
              ),
            ),
          if (day.gentle && !day.departed)
            const Padding(
              padding: EdgeInsets.all(8),
              child: Text('今天是轻松日，做一件就能出发。'),
            ),
        ],
        const SizedBox(height: 26),
      ],
    );
  }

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
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: PersonalPalette.muted,
                  ),
                ),
              ),
              if (choices.length > visible)
                IconButton(
                  tooltip: '换条建议',
                  onPressed: () => setState(() => suggestion += visible),
                  icon: const Icon(
                    Icons.refresh_rounded,
                    color: PersonalPalette.muted,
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
      color: const Color(0xaaffffff),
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
              const Icon(Icons.add_rounded, color: PersonalPalette.pine),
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
        color: PersonalPalette.pine,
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
          style: const TextStyle(
            color: PersonalPalette.muted,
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
        color: done ? PersonalPalette.muted : PersonalPalette.ink,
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
          color: done ? const Color(0xffecf6ed) : Colors.white,
          clipBehavior: Clip.antiAlias,
          borderRadius: BorderRadius.circular(18),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  button: true,
                  excludeSemantics: true,
                  onTap: onDetail,
                  label:
                      '${done ? "已完成" : "查看小事"}，$title${target > 1 ? "，进度 $count / $target" : ""}',
                  child: InkWell(
                    onTap: onDetail,
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 66),
                      padding: const EdgeInsets.fromLTRB(12, 10, 5, 10),
                      child: Row(
                        children: [
                          GoalGlyph(title: title),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (focus)
                                  const Text(
                                    '今日重点',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: PersonalPalette.amber,
                                    ),
                                  ),
                                text,
                                if (target > 1)
                                  Text(
                                    '$count / $target 次',
                                    style: const TextStyle(
                                      fontSize: 13,
                                      color: PersonalPalette.muted,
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
                const ExcludeSemantics(
                  child: Row(
                    children: [
                      Text(
                        '+1',
                        style: TextStyle(
                          fontSize: 13,
                          color: PersonalPalette.amber,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Icon(
                        Icons.bolt_rounded,
                        color: PersonalPalette.energy,
                        size: 19,
                      ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(left: 2, right: 8),
                child: Semantics(
                  button: true,
                  excludeSemantics: true,
                  enabled: onCheck != null,
                  onTap: onCheck,
                  label: done
                      ? (onCheck == null ? '已完成' : '撤销完成，$title')
                      : '完成目标，$title',
                  child: InkWell(
                    key: ValueKey('check-${goal["id"]}'),
                    borderRadius: BorderRadius.circular(16),
                    onTap: onCheck,
                    child: SizedBox.square(
                      dimension: 48,
                      child: Center(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: done
                                ? PersonalPalette.pine
                                : const Color(0xffdff4e8),
                            borderRadius: BorderRadius.circular(14),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0xffc4e6d3),
                                offset: Offset(0, 2),
                              ),
                            ],
                          ),
                          child: SizedBox.square(
                            dimension: 41,
                            child: Icon(
                              done && onCheck != null
                                  ? Icons.undo_rounded
                                  : Icons.check_rounded,
                              size: 26,
                              color: done ? Colors.white : PersonalPalette.pine,
                            ),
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
