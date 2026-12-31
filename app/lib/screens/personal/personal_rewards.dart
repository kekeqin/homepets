import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/personal_service.dart';
import 'companion_day.dart';
import 'little_friend.dart';
import 'personal_theme.dart';
import 'monthly_postcard.dart';

final _boardProvider = FutureProvider.autoDispose
    .family<Json, (String, String)>((ref, key) {
      return ref
          .watch(personalServiceProvider)
          .readInSpace(key.$1, '/rewards', day: key.$2);
    });

class PersonalRewards extends ConsumerStatefulWidget {
  const PersonalRewards({
    super.key,
    required this.day,
    required this.onAction,
    required this.onRefresh,
  });
  final CompanionDay day;
  final ValueChanged<String> onAction;
  final Future<void> Function() onRefresh;

  @override
  ConsumerState<PersonalRewards> createState() => _PersonalRewardsState();
}

class _PersonalRewardsState extends ConsumerState<PersonalRewards> {
  final currentMonth = _MonthLink();
  final previousMonth = _MonthLink();
  bool sending = false;
  final confirmed = <(String?, String, String)>{};
  CompanionDay get day => widget.day;

  @override
  void didUpdateWidget(PersonalRewards oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.day.home, day.home) &&
        day.id != null &&
        !sending) {
      final key = (day.id!, day.date);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && key == (day.id, day.date)) {
          ref.invalidate(_boardProvider(key));
        }
      });
    }
  }

  Future<void> submit({Json? prize, bool? enabled}) async {
    final claimKey = (day.id, day.date, prize?['id'] as String? ?? '');
    if (sending || confirmed.contains(claimKey)) return;
    final api = ref.read(personalServiceProvider);
    final refresh = widget.onRefresh;
    final current = day;
    final key = (current.id!, current.date);
    bool valid() =>
        mounted &&
        key == (day.id, day.date) &&
        ref.read(personalServiceProvider) == api;
    setState(() => sending = true);
    try {
      if (prize != null) {
        final receipt = await current.post(api, '/rewards/claim', {
          'id': prize['id'],
        });
        if (mounted && valid()) {
          confirmed.add(claimKey);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                receipt['credited'] == true
                    ? '收到 ${prize["stars"]} 颗星星！'
                    : '这份奖励已经领过啦。',
              ),
            ),
          );
        }
      } else {
        await current.put(api, '/rewards', {'enabled': enabled});
      }
    } catch (error) {
      if (mounted && valid()) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(personalError(error))));
      }
    } finally {
      if (valid()) ref.invalidate(_boardProvider(key));
      // The owning screen still reconciles the wallet after a tab change.
      try {
        await refresh();
      } finally {
        if (mounted) setState(() => sending = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (day.id == null) {
      return _note(
        '完成小事后，听听小猪带回的故事。回应故事就能收到星星。',
        '回到今天',
        () => widget.onAction('goal'),
      );
    }
    final provider = _boardProvider((day.id!, day.date));
    final state = ref.watch(provider);
    return state.when(
      error: (e, _) =>
          _note(personalError(e), '重新加载', () => ref.invalidate(provider)),
      loading: () => const Padding(
        padding: EdgeInsets.all(42),
        child: Center(child: CircularProgressIndicator()),
      ),
      data: (board) {
        final daily = (board['daily'] as List).cast<Json>();
        final weekly = (board['weekly'] as List).cast<Json>();
        final months = (board['months'] as List).cast<Json>();
        final egg = day.egg;
        final rebind =
            egg?['pet'] == null &&
            egg?['goal_id'] != null &&
            day.home['goals'] is List &&
            day.boundEggGoal == null;
        final monthly = board['enabled'] == true;
        final previous = months.skip(1).firstOrNull;
        final missed = previous == null ? 0 : available(previous).length;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (months.isNotEmpty && monthly)
              MonthlyPostcard(
                month: months.first,
                day: day,
                ready: available(months.first).length,
                onOpen: currentMonth.open,
              ),
            if (monthly && missed > 0)
              TextButton.icon(
                onPressed: previousMonth.open,
                icon: const Icon(Icons.history_rounded),
                label: Text('上月还有 $missed 份礼物可补领', textAlign: TextAlign.center),
              ),
            const _Label('每日探索'),
            for (final reward in daily) _row(reward, daily: true),
            const _Label('本周的照顾'),
            if (weekly.isEmpty)
              _note(
                '在同一个领域完成三件小事，就有一份小礼物。',
                '看看照顾领域',
                () => widget.onAction('weekly'),
              ),
            for (final reward in weekly) _row(reward, weekly: true),
            if (weekly.isNotEmpty)
              Text(
                '每周最多领取三个领域的奖励。',
                style: TextStyle(
                  color: PersonalSurfaces.of(context).muted,
                  fontSize: 13,
                ),
              ),
            if (egg != null) ...[
              const _Label('小伙伴'),
              if (rebind)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '孵化进度已保留 ${egg["count"]} / ${egg["target"]}',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 6),
                        const Text('原来的小事已停止，选一件重复的小事就能继续孵化。'),
                        const SizedBox(height: 12),
                        if (day.eggGoals.isEmpty)
                          FilledButton(
                            onPressed: () => widget.onAction('goals'),
                            child: const Text(
                              '添加或恢复重复小事',
                              textAlign: TextAlign.center,
                            ),
                          )
                        else
                          FilledButton(
                            onPressed: () => widget.onAction('egg'),
                            child: const Text('换一件小事'),
                          ),
                      ],
                    ),
                  ),
                )
              else
                Card(
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      vertical: 7,
                      horizontal: 12,
                    ),
                    leading: LittleFriend(name: egg['pet'] ?? '伙伴蛋', size: 44),
                    title: Text(egg['pet'] ?? '照顾一枚蛋'),
                    subtitle: Text(
                      egg['pet'] != null
                          ? (egg['following'] == true ? '正在随行' : '在背包里等你')
                          : egg['goal_id'] == null
                          ? '绑定一件会重复的小事'
                          : '孵化进度 ${egg["count"]} / ${egg["target"]}',
                    ),
                    onTap: () => widget.onAction('egg'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                  ),
                ),
            ],
            SwitchListTile(
              contentPadding: const EdgeInsets.fromLTRB(2, 12, 0, 0),
              title: const Text(
                '每月活动',
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
              ),
              subtitle: const Text(
                '关闭期间不累计，重新开启后也不补算。已领的礼物保留。本月礼物可在开启后补领到下月 14 日。',
              ),
              value: monthly,
              onChanged: sending ? null : (value) => submit(enabled: value),
            ),
            if (monthly && months.isNotEmpty)
              _month(months.first, currentMonth),
            if (monthly && previous != null && (previous['days'] as int) > 0)
              _month(previous, previousMonth),
          ],
        );
      },
    );
  }

  String rewardState(Json item) {
    final key = (day.id, day.date, item['id'] as String);
    return confirmed.contains(key) ? 'claimed' : item['state'] as String;
  }

  Iterable<Json> available(Json month) => (month['rewards'] as List)
      .cast<Json>()
      .where((item) => rewardState(item) == 'ready');

  Widget _month(Json month, _MonthLink link) {
    final next = available(month).firstOrNull;
    return Card(
      child: ExpansionTile(
        key: PageStorageKey(('monthly-rewards', day.id, month['month'])),
        // A jump to a late milestone needs the whole list laid out first.
        expansionAnimationStyle: AnimationStyle.noAnimation,
        title: Text(
          '${month["title"]} · ${month["days"]} 天',
          key: link.heading,
        ),
        subtitle: Text('可领取至 ${month["claim_until"]}'),
        childrenPadding: const EdgeInsets.fromLTRB(7, 0, 7, 4),
        children: [
          for (final item in (month['rewards'] as List).cast<Json>())
            if (item == next)
              KeyedSubtree(key: link.prize, child: _row(item))
            else
              _row(item, previous: link == previousMonth),
        ],
      ),
    );
  }

  Widget _row(
    Json item, {
    bool daily = false,
    bool weekly = false,
    bool previous = false,
  }) {
    final tones = PersonalSurfaces.of(context);
    final state = rewardState(item);
    final goals = (item['goals'] as List? ?? const []).whereType<String>();
    final action = switch (state) {
      'ready' => '领取',
      'premium' => '查看会员',
      'claimed' => '已领取',
      'closed' => '已结束',
      'locked' when previous => '上月未达成',
      _ =>
        daily
            ? '去做'
            : weekly
            ? '查看'
            : '还差 ${item["target"] - item["count"]} 天',
    };
    final VoidCallback? tap = switch (state) {
      'ready' => () => submit(prize: item),
      'premium' => () => widget.onAction('premium'),
      'locked' when daily => () => widget.onAction(item['id']),
      'locked' when weekly => () => widget.onAction('weekly'),
      _ => null,
    };
    final (icon, color) = switch (item['id']) {
      'pet' => (Icons.favorite_rounded, const Color(0xffee8279)),
      'practice' => (Icons.spa_rounded, tones.pine),
      'goal' => (Icons.check_circle_rounded, const Color(0xff5192ca)),
      _ when weekly => (Icons.local_florist_rounded, const Color(0xff936ec8)),
      _ => (Icons.redeem_rounded, const Color(0xffd28037)),
    };
    final big =
        MediaQuery.textScalerOf(context).scale(16) > 21 ||
        MediaQuery.sizeOf(context).width < 355;
    final trailing = tap == null
        ? Text(
            action,
            style: TextStyle(color: tones.muted, fontWeight: FontWeight.w600),
          )
        : FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size(64, 48),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              foregroundColor: state == 'ready' ? Colors.white : tones.pine,
              backgroundColor: state == 'ready' ? tones.pine : tones.sage,
            ),
            onPressed: sending ? null : tap,
            child: Text(action),
          );
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(13, 11, 12, 11),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  if (daily || weekly) ...[
                    CircleAvatar(
                      backgroundColor: color.withValues(alpha: .13),
                      radius: 21,
                      child: Icon(icon, color: color, size: 23),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item['title'],
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 16,
                          ),
                        ),
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            const Icon(
                              Icons.star_rounded,
                              color: PersonalPalette.energy,
                              size: 19,
                            ),
                            Text(
                              ' +${item["stars"]}',
                              style: TextStyle(
                                color: tones.amber,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            if (weekly)
                              Text(
                                '   ${item["count"]} / ${item["target"]}',
                                style: TextStyle(color: tones.muted),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (!big) ...[const SizedBox(width: 5), trailing],
                ],
              ),
              if (big) Align(alignment: Alignment.centerRight, child: trailing),
              if (goals.isNotEmpty)
                ExpansionTile(
                  key: PageStorageKey(('weekly-goals', day.id, item['id'])),
                  tilePadding: EdgeInsets.zero,
                  title: Text(
                    '看看这一周',
                    style: TextStyle(fontSize: 14, color: tones.pine),
                  ),
                  children: [
                    for (final title in goals)
                      ListTile(
                        title: Text(title),
                        leading: const Icon(Icons.done_rounded),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _note(String text, String label, VoidCallback onTap) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Text(text, textAlign: TextAlign.center),
          TextButton(onPressed: onTap, child: Text(label)),
        ],
      ),
    ),
  );
}

/// Both the current event and last month's unclaimed gifts may be visible.
/// The keys point into an existing expansion tile, leaving its storage alone.
class _MonthLink {
  final heading = GlobalKey();
  final prize = GlobalKey();

  void open() {
    final title = heading.currentContext;
    if (title == null) return;
    void reveal() {
      if (!title.mounted) return;
      final target = prize.currentContext ?? title;
      Scrollable.ensureVisible(
        target,
        alignment: .24,
        duration: MediaQuery.disableAnimationsOf(target)
            ? Duration.zero
            : const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }

    final controller = ExpansibleController.of(title);
    if (controller.isExpanded) {
      reveal();
    } else {
      controller.expand();
      WidgetsBinding.instance.addPostFrameCallback((_) => reveal());
    }
  }
}

class _Label extends StatelessWidget {
  const _Label(this.title);
  final String title;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(3, 19, 0, 12),
    child: Semantics(
      header: true,
      child: Text(
        title,
        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
      ),
    ),
  );
}
