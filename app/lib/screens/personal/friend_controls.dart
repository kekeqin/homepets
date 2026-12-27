import 'package:flutter/material.dart';

import '../../services/personal_service.dart';
import 'companion_day.dart';
import 'friend_blessing.dart';
import 'personal_theme.dart';

typedef FriendAction = Future<Json?> Function(String path, [Json? body]);

enum _Action {
  hug('拥抱'),
  night('晚安'),
  highfive('击掌'),
  share('分享进度'),
  together('一起做'),
  gift('送礼物'),
  remove('移除好友'),
  block('拉黑'),
  report('举报并拉黑');

  const _Action(this.label);
  final String label;
}

class FriendControls extends StatefulWidget {
  const FriendControls({
    super.key,
    required this.day,
    required this.friend,
    required this.greetings,
    required this.shares,
    required this.act,
  });
  final CompanionDay day;
  final Json friend;
  final List<Json> greetings, shares;
  final FriendAction act;
  @override
  State<FriendControls> createState() => _FriendControlsState();
}

class _FriendControlsState extends State<FriendControls> {
  _Action? selected;
  Json? item;
  Json? accepting;
  Json get friend => widget.friend;
  String get name => friend['nickname'] as String;
  String get path => '/friends/${friend['id']}';
  List<Json> get goals => widget.day.goals
      .where(
        (g) =>
            g['weekdays'] == '1234567' &&
            g['paused'] != true &&
            g['finished'] != true,
      )
      .toList();
  List<Json> get products => (widget.day.home['shop'] as List? ?? const [])
      .cast<Json>()
      .where((i) => i['premium'] == false && i['price'] > 0)
      .toList();
  Set<String> get sent => widget.greetings
      .where((g) => g['outgoing'] == true && g['day'] == widget.day.date)
      .map((g) => g['kind'] as String)
      .toSet();

  @override
  void didUpdateWidget(FriendControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (sent.contains(selected?.name)) selected = null;
    final pending = accepting;
    if (pending != null) {
      accepting = widget.shares
          .where((s) => s['id'] == pending['id'])
          .firstOrNull;
    }
    // Rebind to the new snapshot only while the confirmed terms still match.
    final previous = item;
    if (previous == null) return;
    item = (selected == _Action.gift ? products : goals)
        .where(
          (option) =>
              option['id'] == previous['id'] &&
              option['title'] == previous['title'] &&
              option['price'] == previous['price'],
        )
        .firstOrNull;
  }

  void choose(_Action? action, {Json? share}) {
    setState(() {
      selected = action;
      item = null;
      accepting = share;
    });
  }

  Widget confirm(String description, String label, VoidCallback? submit) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(description),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: submit,
            child: Text(label, textAlign: TextAlign.center),
          ),
          TextButton(onPressed: () => choose(null), child: const Text('取消')),
        ],
      ),
    );
  }

  Widget gifts() {
    final options = products;
    final gift = item;
    final stars = widget.day.stars;
    final price = gift?['price'] as int? ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('为$name选一件礼物 · 余额 $stars 颗星星'),
        if (options.isEmpty) const Text('暂时没有可赠送的物品。'),
        Wrap(
          spacing: 6,
          children: [
            for (final product in options)
              ChoiceChip(
                label: Text('${product['title']} · ${product['price']} 星'),
                selected: product == gift,
                onSelected: (_) => setState(() => item = product),
              ),
          ],
        ),
        if (gift != null)
          confirm(
            '用 $price 颗星星送给「$name」一件「${gift['title']}」。对方会收到新物品，你自己的收藏不会转出。',
            stars < price ? '还差 ${price - stars} 颗星星' : '确认赠送',
            stars < price
                ? null
                : () => widget.act('$path/gifts', {
                    'item': gift['id'],
                    'price': price,
                    'submission_id': newPersonalSubmissionId(),
                  }),
          ),
      ],
    );
  }

  Widget proposal(bool together) {
    final goal = item;
    final pending = accepting;
    final options = goals;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (pending != null) Text('和$name一起做「${pending['title']}」'),
        Text(options.isEmpty ? '请先在「今天」添加一项每日重复目标。' : '选择一件自己的每日小事'),
        for (final option in options)
          TextButton.icon(
            onPressed: () => setState(() => item = option),
            icon: Icon(
              goal == option
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_unchecked_rounded,
            ),
            label: Text(option['title'] as String),
          ),
        if (goal != null)
          confirm(
            pending != null
                ? '绑定「${goal['title']}」。你和$name只会互相看到当天是否完成，自己的目标名称不会发给对方。'
                : '「$name」将看到目标名称「${goal['title']}」。接受后，${together ? '双方可以互看当天是否完成。' : '对方可以看到你当天是否完成。'}请先确认名称没有私人信息。',
            pending != null ? '确认一起做' : '确认分享',
            () => pending != null
                ? widget.act('/shares/${pending['id']}/accept', {
                    'goal_id': goal['id'],
                    'title': goal['title'],
                  })
                : widget.act('$path/shares', {
                    'goal_id': goal['id'],
                    'title': goal['title'],
                    'mode': together ? 'together' : 'share',
                    'submission_id': newPersonalSubmissionId(),
                  }),
          ),
      ],
    );
  }

  Widget panel(_Action action) {
    switch (action) {
      case _Action.gift:
        return gifts();
      case _Action.share:
      case _Action.together:
        return proposal(action == _Action.together);
      case _Action.hug:
      case _Action.highfive:
      case _Action.night:
        return confirm(
          '免费送给「$name」一个${action.label}。',
          '确认送出',
          () => widget.act('$path/greetings', {
            'kind': action.name,
            'submission_id': newPersonalSubmissionId(),
          }),
        );
      case _Action.block:
      case _Action.report:
      case _Action.remove:
        return confirm(
          '${action.label}「$name」后，双方的问候和目标分享会被清除。',
          '确认${action.label}',
          () => widget.act('$path/${action.name}'),
        );
    }
  }

  Widget choice(_Action action, {bool disabled = false}) {
    final active = selected == action && accepting == null;
    return ChoiceChip(
      selected: active,
      label: Text(disabled ? '${action.label}已送' : action.label),
      onSelected: disabled ? null : (_) => choose(active ? null : action),
    );
  }

  Widget shareRow(Json share) {
    final incoming = share['outgoing'] != true;
    final pending = share['state'] == 'pending';
    final together = share['mode'] == 'together';
    final link = '/shares/${share['id']}';
    String progress(bool achieved) => achieved ? '已完成' : '还没完成';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(),
        Text(
          '${together ? '一起做' : '进度分享'} · ${share['title']}',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        if (!pending) ...[
          Text(
            '${incoming ? name : '我'}今天${progress(share['owner_done'] == true)}',
          ),
          if (together)
            Text(
              '${incoming ? '我' : name}今天${progress(share['peer_done'] == true)}',
            ),
        ] else if (!incoming)
          const Text('等待对方确认')
        else if (!together)
          Text('接受后，可以看到$name每天是否完成这件小事。'),
        Wrap(
          spacing: 6,
          children: [
            if (pending && incoming)
              TextButton(
                onPressed: () => together
                    ? choose(_Action.together, share: share)
                    : widget.act('$link/accept', {}),
                child: Text(together ? '选一件一起做' : '接受分享'),
              ),
            TextButton(
              onPressed: () => widget.act('$link/revoke'),
              child: Text(pending ? (incoming ? '拒绝分享' : '撤回邀请') : '停止分享'),
            ),
          ],
        ),
        if (accepting == share) proposal(true),
      ],
    );
  }

  Widget relationship() {
    final muted = friend['muted'] == true;
    final canVisit = friend['can_visit'] == true;
    final latest = widget.greetings
        .where((g) => g['outgoing'] == false)
        .firstOrNull;
    final greeting = Greeting.values
        .where((g) => g.name == latest?['kind'])
        .firstOrNull;
    final sentToday = sent;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (greeting != null)
          Text('${latest!['day']} · $name送来${greeting.label}'),
        for (final share in widget.shares) shareRow(share),
        const Divider(),
        if (!canVisit) const Text('对方暂时关闭了来访。'),
        Wrap(
          spacing: 6,
          children: [
            if (canVisit) ...[
              for (final action in [
                _Action.hug,
                _Action.highfive,
                _Action.night,
              ])
                choice(action, disabled: sentToday.contains(action.name)),
              choice(_Action.gift),
            ],
            choice(_Action.share),
            choice(_Action.together),
          ],
        ),
        if (accepting == null && selected != null && !safety.contains(selected))
          panel(selected!),
        const Divider(),
        Wrap(
          spacing: 8,
          children: [
            TextButton(
              onPressed: () => widget.act('$path/${muted ? 'unmute' : 'mute'}'),
              child: Text(muted ? '取消静音' : '静音'),
            ),
            TextButton(
              onPressed: () => choose(_Action.remove),
              child: const Text('移除好友'),
            ),
          ],
        ),
      ],
    );
  }

  static const safety = {_Action.remove, _Action.block, _Action.report};

  @override
  Widget build(BuildContext context) {
    final incoming = friend['state'] == 'incoming';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (friend['state'] == 'accepted')
          relationship()
        else ...[
          if (incoming) const Text('同意后将互相看到小猪的公开昵称和头像。'),
          Wrap(
            spacing: 8,
            children: [
              if (incoming)
                FilledButton(
                  onPressed: () => widget.act('$path/accept'),
                  child: const Text('同意申请'),
                ),
              TextButton(
                onPressed: () => widget.act('$path/remove'),
                child: Text(incoming ? '拒绝申请' : '取消申请'),
              ),
            ],
          ),
        ],
        Wrap(
          spacing: 8,
          children: [
            for (final action in [_Action.block, _Action.report])
              TextButton(
                onPressed: () => choose(action),
                child: Text(
                  action.label,
                  style: const TextStyle(color: PersonalPalette.muted),
                ),
              ),
          ],
        ),
        if (safety.contains(selected)) panel(selected!),
      ],
    );
  }
}
