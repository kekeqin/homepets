import 'dart:async';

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
bool _dateConflict(Object error) =>
    isPersonalConflict(error) && personalError(error) == '日期已更新，请查看今天的安排后再试';

enum _DayCheck { calendar, conflict, afterAction }

class GoalHistory extends ConsumerStatefulWidget {
  const GoalHistory({
    super.key,
    required this.day,
    required this.onRefresh,
    required this.onStory,
    this.areasOnly = false,
    this.now = DateTime.now,
  });

  final CompanionDay day;
  final Future<void> Function() onRefresh;
  final Future<void> Function(
    Json trip,
    VoidCallback changed,
    bool Function() stillHere,
  )
  onStory;
  final bool areasOnly;
  final DateTime Function() now;

  @override
  ConsumerState<GoalHistory> createState() => _GoalHistoryState();
}

class _GoalHistoryState extends ConsumerState<GoalHistory>
    with WidgetsBindingObserver {
  late final account = ref.read(authProvider).user?.id;
  late final companionId = widget.day.id;
  late final home = personalHomeProvider(account);
  late DateTime localToday = _watchToday();
  late DateTime today = localToday;
  late DateTime selected = today;
  Timer? midnight;
  late Future<List<Json>> page;
  bool busy = false;
  bool checkingDay = false;
  _DayCheck? pendingCheck;
  int revision = 0;
  Future<List<Json>>? reading;

  bool get locked => busy || checkingDay;
  bool get processing => locked || identical(reading, page);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _startLoad(
      check: widget.day.home['day'] == _key(localToday)
          ? null
          : _DayCheck.calendar,
      goToday: true,
    );
  }

  @override
  void dispose() {
    midnight?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _showDate();
    } else {
      midnight?.cancel();
    }
  }

  DateTime _watchToday() {
    midnight?.cancel();
    final now = widget.now().toLocal();
    final state = WidgetsBinding.instance.lifecycleState;
    if (state == null || state == AppLifecycleState.resumed) {
      final next = DateTime(now.year, now.month, now.day + 1);
      midnight = Timer(next.difference(now), _showDate);
    }
    // The API validates the local calendar date using the device's UTC offset.
    return DateTime.utc(now.year, now.month, now.day);
  }

  bool get current {
    if (!mounted ||
        account != ref.read(authProvider).user?.id ||
        companionId == null ||
        widget.day.id != companionId) {
      return false;
    }
    final latest = ref.exists(home) ? ref.read(home).valueOrNull : null;
    return latest == null ||
        (latest['companion_id'] == companionId && latest['adopted'] != false);
  }

  DateTime? _homeDate() {
    if (!ref.exists(home)) return null;
    final snapshot = ref.read(home);
    final data = snapshot.valueOrNull;
    if (snapshot.hasError ||
        snapshot.isLoading ||
        data == null ||
        data['adopted'] != true ||
        data['companion_id'] != companionId) {
      return null;
    }
    final raw = data['day'];
    final date = DateTime.tryParse('${raw}T00:00:00Z');
    return date != null && _key(date) == raw ? date : null;
  }

  void _startLoad({_DayCheck? check, bool goToday = false}) {
    checkingDay = check != null;
    page = _load(++revision, check, goToday);
    // A fast failure may arrive before FutureBuilder subscribes next frame.
    // Keep the original future so the page still renders its retry action.
    unawaited(
      page.then<void>(
        (_) {},
        onError: (Object error) {
          debugPrint('读取历史记录失败：${error.runtimeType}');
        },
      ),
    );
  }

  // Return whether we already requested a fresh home for this page. A read
  // started elsewhere may have captured yesterday just before midnight.
  Future<bool> _confirmDay(_DayCheck check, bool goToday) async {
    var refreshed = check == _DayCheck.afterAction;
    pendingCheck = refreshed ? _DayCheck.calendar : check;
    try {
      // On entry the parent's provider must not be invalidated during build.
      await Future<void>.value();
      if (!current) return false;
      final shared = ref.exists(home);
      if (shared && ref.read(home).isLoading) {
        await ref.read(home.future);
      } else if (!refreshed &&
          (check == _DayCheck.conflict || _homeDate() != localToday)) {
        await widget.onRefresh();
        refreshed = true;
      }
      if (!current) return false;
      // Only a successful read for the original companion may override the
      // device date. A failed refresh can still carry yesterday's cached data.
      final date = shared || ref.exists(home) ? _homeDate() : localToday;
      if (date == null) throw StateError('未能核对今天的日期');
      today = date;
      if (goToday || selected.isAfter(today)) selected = today;
      pendingCheck = null;
      return refreshed;
    } finally {
      if (mounted) setState(() => checkingDay = false);
    }
  }

  Future<List<Json>> _load(int request, _DayCheck? check, bool goToday) async {
    bool active() => current && request == revision;
    final refreshed = check != null && await _confirmDay(check, goToday);
    if (!active()) return [];
    final sent = today;
    try {
      return await _readHistory();
    } catch (error) {
      if (!active() || !_dateConflict(error)) rethrow;
      pendingCheck = _DayCheck.conflict;
      if (refreshed) rethrow;
      // A week is one read for recovery purposes. Never retry a write or
      // treat a different 409 as permission to use another companion.
      setState(() => checkingDay = true);
      await _confirmDay(_DayCheck.conflict, goToday);
      if (!active()) return [];
      if (today == sent) rethrow;
      return _readHistory();
    }
  }

  Future<List<Json>> _readHistory() {
    final api = ref.read(personalServiceProvider);
    final first = widget.areasOnly ? _monday(selected) : selected;
    final length = widget.areasOnly ? 7 : 1;
    final dates = List.generate(length, (i) => first.add(Duration(days: i)));
    return Future.wait([
      for (final date in dates)
        if (!date.isAfter(today))
          api.readInSpace(
            companionId!,
            '/history',
            day: _key(today),
            query: {'day': _key(date)},
          ),
    ]);
  }

  void _showDate({
    DateTime? date,
    bool goToday = false,
    bool reload = false,
    bool refreshed = false,
  }) {
    if (!current) return;
    final next = _watchToday();
    if (next != localToday) pendingCheck ??= _DayCheck.calendar;
    localToday = next;
    // The write receipt already triggers a fresh home read.
    if (locked) return;
    final check = refreshed
        ? _DayCheck.afterAction
        : pendingCheck ??
              (date == null && today != localToday ? _DayCheck.calendar : null);
    final requested = date ?? selected;
    final value = goToday || requested.isAfter(today) ? today : requested;
    if (!reload && check == null && value == selected) return;
    final sameWeek = _monday(value) == _monday(selected);
    setState(() {
      selected = value;
      if (reload || check != null || !widget.areasOnly || !sameWeek) {
        _startLoad(check: check, goToday: goToday);
      }
    });
  }

  Future<void> _run(
    Future<void> Function(VoidCallback changed, bool Function() stillHere)
    action, {
    bool backfill = false,
  }) async {
    if (!current || processing) return;
    final route = ModalRoute.of(context);
    final refresh = widget.onRefresh;
    final scope = ProviderScope.containerOf(context, listen: false);
    final service = ref.read(personalServiceProvider);
    // Switching away and back creates a new page even for the same date.
    final source = page;
    bool visible() => current && route?.isCurrent != false;
    bool stillHere() => visible() && identical(source, page);
    // A confirmed write may outlive this route. Refresh the surviving home
    // only if both the session and its companion are still the same.
    bool canRefresh() =>
        visible() ||
        (backfill &&
            account != null &&
            scope.exists(authProvider) &&
            scope.read(authProvider).user?.id == account &&
            scope.exists(home) &&
            scope.read(home).valueOrNull?['companion_id'] == companionId &&
            identical(service, scope.read(personalServiceProvider)));
    if (!visible()) return;
    setState(() {
      busy = backfill;
      reading = backfill ? null : source;
    });
    bool conflict = false;
    bool dateChanged = false;
    bool changed = false;
    try {
      await action(() => changed = true, stillHere);
    } catch (error) {
      debugPrint('历史记录更新失败：${error.runtimeType}');
      if (!mounted || !stillHere()) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(personalError(error))));
      conflict = isPersonalConflict(error);
      dateChanged = backfill && _dateConflict(error);
    } finally {
      final refreshed = (backfill || changed || conflict) && canRefresh();
      if (refreshed) {
        try {
          await refresh();
        } catch (error) {
          debugPrint('历史记录更新后刷新首页失败：${error.runtimeType}');
        }
      }
      if (mounted &&
          stillHere() &&
          conflict &&
          !dateChanged &&
          Navigator.canPop(context)) {
        Navigator.pop(context);
      } else if (mounted && identical(source, page)) {
        setState(() {
          busy = false;
          reading = null;
        });
        if ((backfill || changed || conflict) && visible()) {
          _showDate(reload: true, refreshed: refreshed);
        }
      }
    }
  }

  Future<void> _backfill(Json goal, String date) async {
    if (processing || !current || date != _key(selected)) return;
    final source = page;
    _showDate(date: selected);
    if (!identical(source, page) || !selected.isBefore(today)) return;
    final yes = await confirm(
      context,
      '补记为已完成？',
      '${journalDate(date)}的「${goal['title']}」会记为已完成。补记只更新历史，不发星星，也不会触发旅行。',
    );
    if (!yes || !mounted || !current) return;
    _showDate(date: selected);
    if (!identical(source, page) ||
        date != _key(selected) ||
        !selected.isBefore(today)) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('日期已更新，请重新确认补记。')));
      return;
    }
    await _run((changed, _) async {
      final api = ref.read(personalServiceProvider);
      await api.postInSpace(
        companionId!,
        '/goals/${goal['id']}/backfill',
        day: _key(today),
        data: {'day': date},
      );
      changed();
    }, backfill: true);
  }

  @override
  Widget build(BuildContext context) {
    final owner = ref.watch(authProvider.select((state) => state.user?.id));
    if (owner == account && ref.exists(home)) {
      ref.watch(home.select((state) => state.valueOrNull?['companion_id']));
    }
    return Scaffold(
      backgroundColor: PersonalSurfaces.of(context).paper,
      appBar: AppBar(title: Text(widget.areasOnly ? '照顾领域' : '历史与回顾')),
      body: SafeArea(
        top: false,
        child: owner != account || !current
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
                                    onPressed: () => _showDate(reload: true),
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
        if (today != localToday && pendingCheck == null)
          const Text('按服务器日期显示，点“今天”可重新核对。', textAlign: TextAlign.center),
        Wrap(
          alignment: WrapAlignment.center,
          children: [
            TextButton(
              onPressed: locked
                  ? null
                  : () => _showDate(date: selected.subtract(step)),
              child: Text(weekly ? '上一周' : '前一天'),
            ),
            TextButton(
              onPressed: locked || (selected == today && today == localToday)
                  ? null
                  : () => _showDate(goToday: true),
              child: const Text('今天'),
            ),
            TextButton(
              onPressed:
                  locked || (weekly ? _monday(next) : next).isAfter(today)
                  ? null
                  : () => _showDate(date: next),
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
                    onSelected: locked ? null : (_) => _showDate(date: date),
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
      for (final goal in goals) _item(goal, data['day']),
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
              onTap: processing
                  ? null
                  : () => _run(
                      (changed, stillHere) =>
                          widget.onStory(trip, changed, stillHere),
                    ),
            )
          else
            Text('${widget.day.name}正在${trip['place']}旅行。'),
      ],
    ];
  }

  Widget _item(Json goal, String date) {
    final tones = PersonalSurfaces.of(context);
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
                  style: TextStyle(color: done ? tones.pine : tones.muted),
                ),
                if (!done && selected.isBefore(today))
                  TextButton(
                    onPressed: processing ? null : () => _backfill(goal, date),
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
