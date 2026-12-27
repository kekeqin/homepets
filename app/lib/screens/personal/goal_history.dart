import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/auth_provider.dart';
import '../../services/personal_service.dart';
import 'companion_day.dart';
import 'journey_tile.dart';
import 'personal_dialogs.dart';
import 'personal_theme.dart';

const _practiceNames = {
  'pet': '陪伴小猪',
  'breathing': '呼吸练习',
  'focus': '专注计时',
  'note': '随手记录',
  'gratitude': '感谢练习',
  'stretch': '舒展练习',
};

// Use UTC for date-only arithmetic so a clock change never skips a local day.
DateTime _date(String day) => DateTime.parse('${day}T00:00:00Z');
String _key(DateTime date) => date.toIso8601String().split('T').first;
DateTime _monday(DateTime date) =>
    date.subtract(Duration(days: date.weekday - 1));
List<Json> _goals(Json day) => (day['goals'] as List? ?? const []).cast<Json>();

class GoalHistory extends ConsumerStatefulWidget {
  const GoalHistory({
    super.key,
    required this.day,
    required this.onRefresh,
    required this.onStory,
    this.areasOnly = false,
  });

  final CompanionDay day;
  final Future<void> Function() onRefresh;
  final Future<void> Function(Json) onStory;
  final bool areasOnly;

  @override
  ConsumerState<GoalHistory> createState() => _GoalHistoryState();
}

class _GoalHistoryState extends ConsumerState<GoalHistory> {
  late final account = ref.read(authProvider).user?.id;
  late final day = widget.day;
  late final today = _date(day.date);
  late DateTime selected = today;
  late Future<List<Json>> page;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    page = _load();
  }

  bool get current =>
      mounted &&
      account == ref.read(authProvider).user?.id &&
      widget.day.id == day.id &&
      widget.day.date == day.date;

  Future<List<Json>> _load() async {
    if (!current || day.id == null) return [];
    final api = ref.read(personalServiceProvider);
    final first = widget.areasOnly ? _monday(selected) : selected;
    final length = widget.areasOnly ? 7 : 1;
    final dates = List.generate(length, (i) => first.add(Duration(days: i)));
    return Future.wait([
      for (final date in dates)
        if (!date.isAfter(today))
          api.readInSpace(
            day.id!,
            '/history',
            day: day.date,
            query: {'day': _key(date)},
          ),
    ]);
  }

  void _select(DateTime value) {
    if (!current || busy || value.isAfter(today)) return;
    final sameWeek = _monday(value) == _monday(selected);
    setState(() {
      selected = value;
      if (!widget.areasOnly || !sameWeek) page = _load();
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    if (!current || busy) return;
    final route = ModalRoute.of(context);
    bool visible() => current && route?.isCurrent != false;
    setState(() => busy = true);
    bool conflict = false;
    bool changed = false;
    try {
      await action();
      changed = true;
    } catch (error) {
      debugPrint('历史记录更新失败：${error.runtimeType}');
      if (!mounted || !visible()) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(personalError(error))));
      conflict = isPersonalConflict(error);
    } finally {
      if ((changed || conflict) && visible()) {
        try {
          await widget.onRefresh();
        } catch (error) {
          debugPrint('历史记录更新后刷新首页失败：${error.runtimeType}');
        }
      }
      if (mounted && visible() && conflict && Navigator.canPop(context)) {
        Navigator.pop(context);
      } else if (visible()) {
        setState(() {
          busy = false;
          page = _load();
        });
      }
    }
  }

  Future<void> _backfill(Json goal) async {
    final date = _key(selected);
    if (busy || !current || !selected.isBefore(today)) return;
    final yes = await confirm(
      context,
      '补记为已完成？',
      '${journalDate(date)}的「${goal['title']}」会记为已完成。补记只更新历史，不发星星，也不会触发旅行。',
    );
    if (!yes || !current || date != _key(selected)) return;
    await _run(() async {
      await day.post(
        ref.read(personalServiceProvider),
        '/goals/${goal['id']}/backfill',
        {'day': date},
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final owner = ref.watch(authProvider.select((state) => state.user?.id));
    return Scaffold(
      backgroundColor: PersonalPalette.paper,
      appBar: AppBar(title: Text(widget.areasOnly ? '照顾领域' : '历史与回顾')),
      body: SafeArea(
        top: false,
        child: owner != account || !current || day.id == null
            ? const Center(child: Text('请返回今天，重新打开记录。'))
            : SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 600),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _navigation(),
                        if (busy) const LinearProgressIndicator(),
                        FutureBuilder<List<Json>>(
                          future: page,
                          builder: (context, snapshot) {
                            if (snapshot.connectionState !=
                                ConnectionState.done) {
                              return const Padding(
                                padding: EdgeInsets.all(32),
                                child: Center(
                                  child: CircularProgressIndicator(),
                                ),
                              );
                            }
                            if (snapshot.hasError) {
                              return Column(
                                children: [
                                  Text(personalError(snapshot.error!)),
                                  TextButton(
                                    onPressed: () =>
                                        setState(() => page = _load()),
                                    child: const Text('重试'),
                                  ),
                                ],
                              );
                            }
                            final rows = snapshot.requireData;
                            final data = rows
                                .where((d) => d['day'] == _key(selected))
                                .firstOrNull;
                            if (data == null) return const Text('这里还没有记录。');
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (widget.areasOnly) _week(rows),
                                ..._detail(data),
                              ],
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ),
      ),
    );
  }

  Widget _navigation() {
    final weekly = widget.areasOnly;
    final step = Duration(days: weekly ? 7 : 1);
    final next = selected.add(step);
    final label = !weekly
        ? journalDate(_key(selected))
        : _monday(selected) == _monday(today)
        ? '本周'
        : '${journalDate(_key(_monday(selected)))}起';
    return Column(
      children: [
        Text(
          label,
          style: Theme.of(context).textTheme.titleLarge,
          textAlign: TextAlign.center,
        ),
        Wrap(
          alignment: WrapAlignment.center,
          children: [
            TextButton(
              onPressed: busy ? null : () => _select(selected.subtract(step)),
              child: Text(weekly ? '上一周' : '前一天'),
            ),
            TextButton(
              onPressed: busy || selected == today
                  ? null
                  : () => _select(today),
              child: const Text('今天'),
            ),
            TextButton(
              onPressed: busy || (weekly ? _monday(next) : next).isAfter(today)
                  ? null
                  : () => _select(next.isAfter(today) ? today : next),
              child: Text(weekly ? '下一周' : '后一天'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _week(List<Json> rows) {
    final totals = <String, int>{};
    for (final row in rows) {
      for (final goal in _goals(row)) {
        if (goal['done'] != true) continue;
        final area = goal['area'] as String? ?? '日常';
        totals[area] = (totals[area] ?? 0) + 1;
      }
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('这周做过的小事', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 10),
            if (totals.isEmpty) const Text('这一周还没有完成记录。'),
            for (final entry in totals.entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text('${entry.key}  ·  ${entry.value} 件'),
              ),
            const Divider(),
            Wrap(
              spacing: 6,
              children: [
                for (final date in rows.map((row) => _date(row['day'])))
                  ChoiceChip(
                    label: Text('周${'一二三四五六日'[date.weekday - 1]} ${date.day}日'),
                    selected: date == selected,
                    onSelected: busy ? null : (_) => _select(date),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _detail(Json data) {
    final goals = _goals(data);
    final practices = (data['practices'] as List? ?? const []).cast<String>();
    final trips = (data['journeys'] as List? ?? const []).cast<Json>();
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 8),
      child: Text(
        text,
        style: Theme.of(
          context,
        ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
      ),
    );
    return [
      heading(widget.areasOnly ? journalDate(data['day']) : '小事'),
      if (goals.isEmpty) const Text('这天还没有小事记录。'),
      for (final goal in goals) _item(goal),
      if (!widget.areasOnly && practices.isNotEmpty) ...[
        heading('练习'),
        for (final kind in practices)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Text(_practiceNames[kind] ?? '照顾练习'),
            ),
          ),
      ],
      if (!widget.areasOnly && trips.isNotEmpty) ...[
        heading('旅行'),
        for (final trip in trips)
          if (trip['ready'] == true)
            JourneyTile(
              trip: trip,
              onTap: busy ? null : () => _run(() => widget.onStory(trip)),
            )
          else
            Text('${day.name}正在${trip['place']}旅行。'),
      ],
    ];
  }

  Widget _item(Json goal) {
    final done = goal['done'] == true || goal['backfilled'] == true;
    final status = goal['backfilled'] == true
        ? '已补记'
        : done
        ? '已完成'
        : goal['skipped'] == true
        ? '已跳过'
        : '${goal['count'] ?? 0} / ${goal['target'] ?? 1} 次';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(goal['title'], style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Wrap(
              spacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '${goal['area'] ?? '日常'} · $status',
                  style: TextStyle(
                    color: done ? PersonalPalette.pine : PersonalPalette.muted,
                  ),
                ),
                if (!done && selected.isBefore(today))
                  TextButton(
                    onPressed: busy ? null : () => _backfill(goal),
                    child: const Text('补记'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
