typedef CompletionTarget = ({
  int accountId,
  int familyId,
  int taskId,
  int memberId,
});

class FamilyTask {
  const FamilyTask({
    required this.id,
    required this.title,
    required this.points,
    required this.recent,
    required this.legacyFamilyCompletion,
  });

  factory FamilyTask.fromJson(Map json) {
    final recent = json['recent_completions'];
    final items = recent is List
        ? recent.whereType<Map>().map(RecentTaskCompletion.fromJson)
        : const <RecentTaskCompletion>[];
    return FamilyTask(
      id: int.parse('${json['id']}'),
      title: json['title']?.toString() ?? '未命名任务',
      points: int.parse('${json['points']}'),
      recent: {for (final item in items) item.memberId: item},
      legacyFamilyCompletion:
          recent == null &&
          (json['is_completed'] == true ||
              json['completed'] == true ||
              json['done'] == true ||
              json['completed_today'] == true ||
              json['status'] == 'completed'),
    );
  }

  final int id;
  final String title;
  final int points;
  final Map<int, RecentTaskCompletion> recent;
  final bool legacyFamilyCompletion;

  /// Re-read the server's rolling window just after its earliest boundary.
  static Duration? nextRefresh(
    Iterable<FamilyTask> tasks, {
    bool onOpen = false,
  }) {
    final now = DateTime.now();
    DateTime? next;
    for (final task in tasks) {
      for (final item in task.recent.values) {
        if (item.expiresAt.isBefore(now) && !onOpen) continue;
        if (next == null || next.isAfter(item.expiresAt)) next = item.expiresAt;
      }
    }
    return next == null
        ? null
        : next.difference(now) + const Duration(seconds: 1);
  }
}

class TaskCompletionReceipt {
  const TaskCompletionReceipt({
    required this.id,
    required this.memberId,
    required this.title,
    required this.points,
    required this.createdAt,
    required this.isReplay,
    this.taskIsActive = true,
    this.memberNickname,
  });

  factory TaskCompletionReceipt.fromPayload(
    Object? data,
    CompletionTarget target, {
    required bool isReplay,
  }) {
    if (data is! Map ||
        data['id'] is! int ||
        data['task_id'] != target.taskId ||
        data['member_id'] != target.memberId ||
        data['status'] != 'approved' ||
        data['task_title'] is! String ||
        data['task_points'] is! int ||
        data['created_at'] is! String) {
      throw const FormatException('打卡回执不完整，请核对上次结果');
    }
    return TaskCompletionReceipt(
      id: data['id'] as int,
      memberId: target.memberId,
      title: data['task_title'] as String,
      points: data['task_points'] as int,
      createdAt: DateTime.parse(data['created_at'] as String),
      isReplay: isReplay,
      taskIsActive: data['task_is_active'] != false,
      memberNickname: data['member_nickname'] as String?,
    );
  }

  final int id;
  final int memberId;
  final String title;
  final int points;
  final DateTime createdAt;
  final bool isReplay;
  final bool taskIsActive;
  final String? memberNickname;

  bool get shouldCelebrate => !isReplay && points > 0;
}

class RecentTaskCompletion {
  const RecentTaskCompletion({
    required this.memberId,
    required this.count,
    required this.latestId,
    required this.expiresAt,
  });

  factory RecentTaskCompletion.fromJson(Map data) => RecentTaskCompletion(
    memberId: data['member_id'] as int,
    count: data['count'] as int,
    latestId: data['latest_id'] as int,
    expiresAt: DateTime.parse(data['expires_at'] as String),
  );

  final int memberId;
  final int count;
  final int latestId;
  final DateTime expiresAt;
}
