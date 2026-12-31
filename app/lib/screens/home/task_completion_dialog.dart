import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api_error_helper.dart';
import '../../core/support_links.dart';
import '../../models/task_completion.dart';
import '../../models/user.dart';
import '../../providers/auth_provider.dart';
import '../../providers/family_provider.dart';
import '../../providers/subscription_provider.dart';
import '../../widgets/app_modal_shell.dart';
import '../../widgets/user_avatar.dart';
import '../family/models/family_member_view_data.dart';

String taskRecipientName(
  List<FamilyMemberViewData> members,
  int id, {
  String? nickname,
}) {
  final name =
      nickname ?? members.where((m) => m.id == id).firstOrNull?.nickname;
  if (name == null || name.isEmpty) return '成员 #$id';
  return needsMemberId(members, id, name) ? numberedMemberName(name, id) : name;
}

class TaskCompletionDialog extends ConsumerStatefulWidget {
  const TaskCompletionDialog({
    super.key,
    required this.task,
    required this.actor,
    required this.onReconciled,
    required this.onSubmitting,
    required this.tasks,
    required this.reloadTasks,
    required this.onConflict,
  });

  final FamilyTask task;
  final User actor;
  final Future<void> Function(TaskCompletionReceipt receipt) onReconciled;
  final ValueListenable<AsyncValue<List<FamilyTask>>> tasks;
  final Future<void> Function() reloadTasks;
  final ValueChanged<FamilyTask> onConflict;
  final VoidCallback onSubmitting;

  @override
  ConsumerState<TaskCompletionDialog> createState() =>
      _TaskCompletionDialogState();
}

class _TaskCompletionDialogState extends ConsumerState<TaskCompletionDialog> {
  static const _layout = AppModalLayout(
    mobileWidthFactor: 1,
    mobileMaxWidth: 410,
    mobileHeightFactor: .90,
    mobileMaxHeight: 640,
    tabletWidthFactor: .6,
    tabletMaxWidth: 430,
    tabletHeightFactor: .90,
    tabletMaxHeight: 660,
  );
  static const _ink = PickStarPetDialogTheme.primaryText;
  static const _strong = TextStyle(
    color: _ink,
    fontWeight: FontWeight.w800,
    fontSize: 16,
  );

  late FamilyTask _task = widget.task;
  List<FamilyMemberViewData> _members = [];
  final _pending = <int, String>{};
  FamilyMemberViewData? _selected;
  TaskCompletionReceipt? _previous;
  bool _loading = true;
  bool _busy = false;
  bool _retry = false;
  bool _submissionCovered = false;
  bool _removed = false;
  bool _needsReview = false;
  String? _error;

  bool get _canSubmit =>
      !_removed &&
      _previous?.taskIsActive != false &&
      !widget.tasks.value.isLoading &&
      !widget.tasks.value.hasError;

  CompletionTarget _target(int memberId) => (
    accountId: widget.actor.id,
    familyId: widget.actor.familyId!,
    taskId: _task.id,
    memberId: memberId,
  );

  @override
  void initState() {
    super.initState();
    widget.tasks.addListener(_syncTask);
    _syncTask();
    scheduleMicrotask(_loadMembers);
  }

  @override
  void dispose() {
    widget.tasks.removeListener(_syncTask);
    super.dispose();
  }

  void _syncTask() {
    final snapshot = widget.tasks.value;
    setState(() {
      if (snapshot.isLoading || snapshot.hasError) return;
      final next = snapshot.value!.where((t) => t.id == _task.id).firstOrNull;
      _removed = next == null;
      if (next == null) return;
      final member = _selected;
      if (member != null && _previous == null) {
        final before = _task.recent[member.id];
        final after = next.recent[member.id];
        // Never turn a tap on the old conditions into a new confirmation.
        _needsReview |=
            _task.title != next.title ||
            _task.points != next.points ||
            _task.legacyFamilyCompletion != next.legacyFamilyCompletion ||
            before?.latestId != after?.latestId ||
            before?.count != after?.count;
      }
      _task = next;
    });
  }

  Future<void> _loadMembers() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await ref.read(familyProvider.notifier).loadFamily(reusePending: true);
      if (!mounted) return;
      final members = ref.read(familyProvider).members;
      final service = ref.read(familyServiceProvider);
      for (final member in members) {
        final pending = await service.pendingCompletion(_target(member.id));
        if (pending != null) _pending[member.id] = pending;
      }
      if (mounted) setState(() => _members = members);
    } catch (error) {
      _report(error, '暂时无法读取家庭成员，请重试');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _report(Object error, String fallback, {bool lookup = false}) {
    debugPrint('家庭打卡：${error.runtimeType}');
    if (!mounted) return;
    setState(() {
      _error = friendlyApiErrorMessage(
        error,
        fallbackMessage: fallback,
        statusMessages: lookup ? const {404: '暂时无法核对，已保留上次编号，请稍后重试'} : const {},
      );
    });
  }

  void _select(FamilyMemberViewData? member) {
    setState(() {
      _selected = member;
      _previous = null;
      _error = null;
      _retry = false;
      _needsReview = false;
    });
  }

  Future<void> _confirm() async {
    final member = _selected;
    if (member == null || _busy) return;
    final user = ref.read(authProvider).user;
    if (user?.id != widget.actor.id ||
        user?.familyId != widget.actor.familyId) {
      return;
    }
    final target = _target(member.id);
    final pending = _pending[member.id];
    final lookup = pending != null && !_retry;
    if (!lookup && (!_canSubmit || _needsReview)) return;
    _submissionCovered = false;
    if (!lookup) widget.onSubmitting();
    final service = ref.read(familyServiceProvider);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final boundary = _task.recent[member.id]?.expiresAt;
      if (!lookup && boundary != null && !boundary.isAfter(DateTime.now())) {
        // The device clock can run ahead of the server. Refresh once and
        // trust its window if _syncTask found no change to the confirmation.
        final generation = ref.read(familyProvider.notifier).generation;
        await widget.reloadTasks();
        if (!mounted ||
            !_canSubmit ||
            _needsReview ||
            _selected?.id != member.id ||
            ref.read(familyProvider.notifier).generation != generation ||
            !ref.read(familyProvider).members.any((m) => m.id == member.id) ||
            ModalRoute.of(context)?.isCurrent != true) {
          return;
        }
      }
      if (!lookup && ref.read(coreMutationBlockedProvider)) {
        setState(() => _error = '家庭当前为只读状态，暂时无法记分');
        return;
      }
      final receipt = lookup
          ? await service.lookupCompletion(target, pending)
          : await service.submitCompletion(
              target,
              confirmedTask: _task,
              expectedRecentId: _task.recent[member.id]?.latestId ?? 0,
              retrySubmissionId: pending,
            );
      if (!mounted) return;
      if (receipt == null) {
        // The original request might still arrive. Retry only with its ID.
        setState(() => _retry = true);
        return;
      }
      _pending.remove(member.id);
      if (receipt.isReplay ||
          _submissionCovered ||
          ModalRoute.of(context)?.isCurrent != true) {
        setState(() => _previous = receipt);
        await widget.onReconciled(receipt);
      } else {
        Navigator.of(context).pop(receipt);
      }
    } catch (error) {
      if (!mounted) return;
      _retry = false;
      if (!lookup) {
        String? unsettled;
        try {
          unsettled = await service.pendingCompletion(target);
        } catch (readError) {
          _report(readError, '本机记录暂时无法读取，请稍后重试');
          return;
        }
        if (!mounted) return;
        if (unsettled != null) {
          _pending[member.id] = unsettled;
        } else {
          _pending.remove(member.id);
        }
        if (error is DioException && error.response?.statusCode == 409) {
          final body = error.response?.data;
          if (body case {'detail': {'recent': final Map data}}) {
            final recent = RecentTaskCompletion.fromJson(data);
            _task.recent[recent.memberId] = recent;
            widget.onConflict(_task);
          }
          if (body case {
            'detail': {
              'task': {
                'id': final int id,
                'title': final String title,
                'points': final int points,
              },
            },
          } when id == _task.id) {
            _task = FamilyTask(
              id: id,
              title: title,
              points: points,
              recent: _task.recent,
              legacyFamilyCompletion: _task.legacyFamilyCompletion,
            );
            widget.onConflict(_task);
          }
        }
      }
      _report(error, lookup ? '暂时无法核对，请稍后重试' : '暂时无法记录，请重试', lookup: lookup);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.isCurrentOf(context) == false && _busy) {
      _submissionCovered = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(authProvider.select((s) => (s.user?.id, s.user?.familyId)), (
      _,
      next,
    ) {
      if (next != (widget.actor.id, widget.actor.familyId)) {
        final route = ModalRoute.of(context);
        if (route != null && route.isActive) {
          Navigator.of(context).removeRoute(route);
        }
      }
    });
    final selected = _selected;
    final pending = selected != null && _pending.containsKey(selected.id);
    final title = selected == null
        ? '谁完成了任务'
        : _previous != null
        ? '已核对上次记录'
        : pending && !_retry
        ? '上次结果待核对'
        : '确认记分';
    return PopScope(
      canPop: !_busy,
      child: AppModalShell(
        layout: _layout,
        minimumSafeArea: PickStarPetDialogGutter.largeInsets,
        gradient: PickStarPetDialogTheme.shellGradient,
        border: Border.all(
          color: PickStarPetDialogTheme.outerBorderColor,
          width: 2.4,
        ),
        boxShadow: PickStarPetDialogTheme.shellShadow,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 14, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(title, style: _strong.copyWith(fontSize: 21)),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭打卡',
                    onPressed: _busy ? null : () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, color: _ink),
                  ),
                ],
              ),
              Flexible(
                child: SingleChildScrollView(
                  key: ValueKey((selected?.id, _previous?.id)),
                  padding: const EdgeInsets.only(right: 6),
                  child: DefaultTextStyle.merge(
                    style: const TextStyle(
                      color: _ink,
                      fontSize: 14,
                      height: 1.4,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(_task.title, style: _strong),
                        if (_removed || _previous?.taskIsActive == false)
                          const Text('任务已删除，仅可核对原记录。')
                        else if (widget.tasks.value.isLoading)
                          const Text('正在同步任务…')
                        else if (widget.tasks.value.hasError)
                          TextButton(
                            onPressed: _busy ? null : widget.reloadTasks,
                            child: const Text('同步任务失败，点此重试'),
                          )
                        else
                          Text('当前任务分值 ${_task.points} 分'),
                        const SizedBox(height: 12),
                        if (selected == null)
                          ..._memberList()
                        else
                          ..._confirmation(selected, pending),
                      ],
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

  List<Widget> _memberList() {
    if (_loading) return [const Text('正在读取家庭成员…')];
    if (_members.isEmpty) {
      return [
        Text(_error ?? '还没有可选的家庭成员'),
        TextButton(onPressed: _loadMembers, child: const Text('重试')),
      ];
    }
    return [
      for (final member in _members)
        if (_canSubmit || _pending.containsKey(member.id))
          _memberCard(member, choose: true),
    ];
  }

  Widget _memberCard(FamilyMemberViewData member, {bool choose = false}) {
    final name = taskRecipientName(_members, member.id);
    final me = member.id == widget.actor.id ? '（我）' : '';
    final role = switch (member.role) {
      'admin' => '管理员',
      'child' => '孩子',
      _ => '成员',
    };
    final pet = member.pet?.name ?? '还没有宠物';
    final count = _task.recent[member.id]?.count ?? 0;
    final recent = _pending.containsKey(member.id)
        ? '上次结果待核对'
        : _task.legacyFamilyCompletion
        ? '家人近期记过'
        : count == 0
        ? '近 4 小时未记'
        : '近 4 小时已记 $count 次';
    final card = Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        borderRadius: BorderRadius.circular(16),
        color: const Color(0xFFFFFBF1),
        child: InkWell(
          onTap: choose ? () => _select(member) : null,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
            child: Row(
              children: [
                ExcludeSemantics(
                  child: UserAvatar(
                    nickname: member.nickname,
                    avatarValue: member.avatarUrl,
                    size: 38,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('$name$me · $role', style: _strong),
                      Text(
                        '$pet · $recent',
                        style: const TextStyle(color: _ink, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                if (choose)
                  const Icon(Icons.chevron_right_rounded, color: _ink),
              ],
            ),
          ),
        ),
      ),
    );
    if (!choose) return card;
    return Semantics(
      container: true,
      excludeSemantics: true,
      button: true,
      label: '$name$me · $role，$pet，$recent，选为收分人',
      onTap: () => _select(member),
      child: card,
    );
  }

  List<Widget> _confirmation(FamilyMemberViewData member, bool pending) {
    final name = taskRecipientName(_members, member.id);
    final actor = taskRecipientName(
      _members,
      widget.actor.id,
      nickname: widget.actor.nickname,
    );
    final who = member.id == widget.actor.id ? '$actor给自己' : '$actor代$name';
    final previous = _previous;
    final points = _task.points;
    final recent =
        _task.recent.containsKey(member.id) || _task.legacyFamilyCompletion;
    final action = '给$name 记 $points 分';
    final lookup = pending && !_retry;
    final review = _needsReview && previous == null && !lookup;
    final label = _busy
        ? (lookup ? '核对中…' : '记录中…')
        : review
        ? '已核对更新'
        : previous != null
        ? '另记一次'
        : lookup
        ? '核对上次结果'
        : _retry
        ? '用原编号重试 · $action'
        : recent
        ? '再记一次 · $action'
        : action;
    final pet = member.pet;
    return [
      _memberCard(member),
      if (previous != null) ...[
        Text(
          '${previous.createdAt.toLocal().toString().split(".").first} 已记录「${previous.title}」，任务分值 ${previous.points} 分。本次没有重复计分。',
        ),
      ] else if (lookup) ...[
        const Text('上次没有收到明确结果。核对只会查看原记录，不会增加次数。'),
      ] else if (_canSubmit) ...[
        if (review)
          Semantics(
            liveRegion: true,
            child: const Text('任务或近 4 小时记录已更新，请重新核对。', style: _strong),
          ),
        Text('$who打卡。确认即记分，无需审核。'),
        if (pet != null && points > 0) Text('${pet.name} 预计获得 $points 点经验。'),
        if (points < 0)
          Text(
            '积分${pet == null ? "" : "和${pet.name}的经验"}将减少 ${-points}，最低为 0。',
          ),
        if (points == 0) const Text('只记录次数，积分和经验不变。'),
        if (_retry) const Text('暂未查到上次记录。用原编号补记，已入账的不会重复计分。'),
        if (recent) const Text('近期已记过。请确认这是新完成的一次。'),
      ],
      if (_error != null)
        Semantics(
          liveRegion: true,
          child: Text(
            _error!,
            style: const TextStyle(color: Color(0xFF973820)),
          ),
        ),
      const SizedBox(height: 12),
      if (lookup || _canSubmit)
        FilledButton(
          key: ValueKey((member.id, label)),
          style: FilledButton.styleFrom(
            enableFeedback: false,
            backgroundColor: const Color(0xFF725032),
            minimumSize: const Size(0, 48),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          ),
          onPressed: _busy
              ? null
              : review
              ? () => setState(() => _needsReview = false)
              : previous == null
              ? _confirm
              : () => _select(member),
          child: Text(label, textAlign: TextAlign.center),
        ),
      if (previous?.taskIsActive != false)
        TextButton(
          onPressed: _busy ? null : () => _select(null),
          child: const Text('换个人', style: TextStyle(color: _ink)),
        ),
      const Text(
        '记错了？先和家人核对，再联系 ${SupportLinks.supportEmail}。',
        textAlign: TextAlign.center,
      ),
    ];
  }
}
