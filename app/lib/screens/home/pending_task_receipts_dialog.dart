import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/task_completion.dart';
import '../../providers/auth_provider.dart';
import '../../providers/family_provider.dart';
import '../../widgets/pickstarpet_dialog.dart';
import 'task_completion_dialog.dart' show taskRecipientName;

/// For submissions whose task no longer has a row on the board. Only the
/// original ID can be queried here, even when the server has no receipt yet.
class PendingTaskReceiptsDialog extends ConsumerStatefulWidget {
  const PendingTaskReceiptsDialog({super.key, required this.targets});

  final List<CompletionTarget> targets;

  @override
  ConsumerState<PendingTaskReceiptsDialog> createState() =>
      _PendingTaskReceiptsDialogState();
}

class _PendingTaskReceiptsDialogState
    extends ConsumerState<PendingTaskReceiptsDialog> {
  final _receipts = <CompletionTarget, TaskCompletionReceipt>{};
  CompletionTarget? _checking;
  CompletionTarget? _failed;

  bool _inFamily(CompletionTarget target) {
    final user = ref.read(authProvider).user;
    return user?.id == target.accountId &&
        user?.familyId == target.familyId &&
        ref.read(familyProvider).members.any((m) => m.id == target.memberId);
  }

  Future<void> _lookup(CompletionTarget target) async {
    if (_checking != null || !_inFamily(target)) return;
    setState(() {
      _checking = target;
      _failed = null;
    });
    try {
      final service = ref.read(familyServiceProvider);
      final id = await service.pendingCompletion(target);
      if (!mounted || !_inFamily(target)) return;
      final receipt = id == null
          ? null
          : await service.lookupCompletion(target, id);
      if (!mounted || !_inFamily(target)) return;
      if (receipt == null) {
        _failed = target;
      } else {
        _receipts[target] = receipt;
      }
    } catch (error) {
      debugPrint('核对旧记录失败：${error.runtimeType}');
      _failed = target;
    } finally {
      if (mounted) setState(() => _checking = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = ref.watch(
      authProvider.select((s) => (s.user?.id, s.user?.familyId)),
    );
    final first = widget.targets.first;
    if (scope != (first.accountId, first.familyId)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final route = ModalRoute.of(context);
        if (route != null && route.isActive) {
          Navigator.of(context).removeRoute(route);
        }
      });
      return const SizedBox.shrink();
    }
    final members = ref.watch(familyProvider.select((s) => s.members));
    final targets = widget.targets.where(_inFamily);
    return PopScope(
      canPop: _checking == null,
      child: PickStarPetDialog(
        title: '核对旧记录',
        actions: [
          TextButton(
            onPressed: _checking == null
                ? () => Navigator.of(context).pop()
                : null,
            child: const Text('关闭'),
          ),
        ],
        child: Flexible(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('这些任务已不在清单中。核对只会查看原记录，不会增加次数。'),
                if (targets.isEmpty) const Text('暂无可核对的记录。'),
                for (final target in targets) ...[
                  const Divider(),
                  Text(
                    '${taskRecipientName(members, target.memberId)} · 任务 #${target.taskId}',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  if (_receipts[target] case final receipt?)
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        '${receipt.taskIsActive ? "" : "任务已删除。"}'
                        '${receipt.createdAt.toLocal().toString().split(".").first} '
                        '已记录「${receipt.title}」，任务分值 ${receipt.points} 分。',
                      ),
                    )
                  else ...[
                    if (_failed == target)
                      Semantics(
                        liveRegion: true,
                        child: const Text('未能核对，已保留原编号，请稍后再试。'),
                      ),
                    TextButton(
                      onPressed: _checking == null
                          ? () => _lookup(target)
                          : null,
                      child: Text(_checking == target ? '核对中…' : '核对'),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
