part of 'companion_reminders.dart';

// Only the account and numeric goal ID identify the alarm on the device.
// Scope the preference to this adoption as well, even if an ID is reused.
String _goalKey(int uid, int id, String space) => 'goal_${uid}_$id.$space';
String _alarmId(String key) => key.split('.').first;
Iterable<String> _goalKeys(SharedPreferences prefs, int uid) =>
    prefs.getKeys().where((key) => key.startsWith('goal_${uid}_'));

/// Local draft kept outside the goal API body, including on network retries.
class GoalReminderDraft {
  GoalReminderDraft(this.uid, this.companionId, this.existingId);

  final int uid;
  final String companionId;
  final int? existingId;
  bool _changed = false;
  int? _minutes;
  int? get minutes => _minutes;
  set minutes(int? value) {
    _changed = true;
    _minutes = value;
  }

  Future<int?> load() async {
    final id = existingId;
    if (id != null && !_changed) {
      final prefs = await SharedPreferences.getInstance();
      if (!_changed) _minutes = prefs.getInt(_goalKey(uid, id, companionId));
    }
    return minutes;
  }

  /// Called only once the API has accepted the goal. The next home snapshot
  /// schedules it, so a failed refresh cannot resurrect a completed goal.
  Future<bool> commit(int savedId, bool Function() stillOwner) async {
    if (!_changed) return true;
    final value = minutes;
    if (!CompanionReminders.supported ||
        companionId.isEmpty ||
        savedId <= 0 ||
        (existingId != null && existingId != savedId) ||
        (value != null && (value < 0 || value >= 1440))) {
      return false;
    }
    try {
      return await CompanionReminders._ordered(
        CompanionReminders._accountQueue,
        () async {
          final prefs = await SharedPreferences.getInstance();
          if (!stillOwner()) return false;
          final key = _goalKey(uid, savedId, companionId);
          if (prefs.containsKey(key)) {
            await CompanionReminders.cancel(_alarmId(key));
          }
          if (!stillOwner()) return false;
          return value == null ? prefs.remove(key) : prefs.setInt(key, value);
        },
      );
    } catch (error) {
      debugPrint('本机目标提醒保存失败 ${error.runtimeType}');
      return false;
    }
  }
}

Future<void> _syncGoals(
  int uid,
  Map<String, dynamic> home,
  bool Function() stillOwner,
) async {
  final prefs = await SharedPreferences.getInstance();
  final keys = _goalKeys(prefs, uid).toList();
  if (keys.isEmpty || !stillOwner()) return;
  // Cancel both pending and delivered notices before installing new ones.
  // A permission check or failed alarm must not leave another old goal active.
  await Future.wait(keys.map(_alarmId).toSet().map(CompanionReminders.cancel));
  if (!stillOwner()) return;
  if (home['adopted'] == false) {
    await Future.wait(keys.map(prefs.remove));
    return;
  }
  final space = home['companion_id'];
  final day = DateTime.tryParse(home['day'] as String? ?? '');
  final rows = home['goals'];
  if (home['paused'] == true ||
      prefs.getBool('paused_$uid') == true ||
      space is! String ||
      space.isEmpty ||
      day == null ||
      rows is! List) {
    return;
  }
  final goals = <String, Map<String, dynamic>>{
    for (final goal in rows.whereType<Map<String, dynamic>>())
      if (goal['id'] case final int id) _goalKey(uid, id, space): goal,
  };
  bool? allowed;
  for (final key in keys) {
    if (!stillOwner()) return;
    final id = _alarmId(key);
    final goal = goals[key];
    if (goal == null || goal['finished'] == true && goal['can_undo'] != true) {
      await prefs.remove(key);
      continue;
    }
    final minutes = prefs.getInt(key);
    if (minutes == null || minutes < 0 || minutes >= 1440) continue;
    final arrival = _nextGoalAlarm(day, goal, minutes);
    if (arrival == null) continue;
    allowed ??= await CompanionReminders.authorized();
    if (!allowed || !stillOwner()) continue;
    await CompanionReminders.schedule(id, arrival: arrival);
    if (!stillOwner()) await CompanionReminders.cancel(id);
  }
}

DateTime? _nextGoalAlarm(DateTime day, Map<String, dynamic> goal, int minutes) {
  if (goal['paused'] == true || goal['finished'] == true) return null;
  final now = DateTime.now();
  final weekdays = goal['weekdays'] as String? ?? '';
  final deferred = DateTime.tryParse(goal['deferred_until'] as String? ?? '');
  final start = DateTime.tryParse(goal['start_day'] as String? ?? '');
  for (var offset = 0; offset <= 7; offset++) {
    final due = DateTime(
      day.year,
      day.month,
      day.day + offset,
      minutes ~/ 60,
      minutes % 60,
    );
    if (!due.isAfter(now) || (start != null && due.isBefore(start))) continue;
    final moved =
        deferred != null &&
        due.year == deferred.year &&
        due.month == deferred.month &&
        due.day == deferred.day;
    if (offset == 0 &&
        (goal['done'] == true ||
            goal['skipped'] == true ||
            goal['visible'] == false ||
            (deferred != null && deferred.isAfter(day)))) {
      continue;
    }
    if (moved ||
        (weekdays.isEmpty
            ? offset == 0
            : weekdays.contains('${due.weekday}'))) {
      return due;
    }
  }
  return null;
}
