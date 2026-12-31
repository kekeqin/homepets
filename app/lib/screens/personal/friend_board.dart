import 'package:flutter/material.dart';

import '../../services/personal_service.dart';
import 'companion_day.dart';
import 'friend_controls.dart';
import 'personal_dialogs.dart' show confirm;
import 'personal_theme.dart';
import 'piglet.dart';

/// Mounted only for an eligible account. No address book or account search.
class FriendBoard extends StatefulWidget {
  const FriendBoard({
    super.key,
    required this.day,
    required this.board,
    required this.act,
    required this.revision,
  });
  final int revision;
  final CompanionDay day;
  final Json board;
  final FriendAction act;

  @override
  State<FriendBoard> createState() => _FriendBoardState();
}

class _FriendBoardState extends State<FriendBoard> {
  String? selected;
  bool inviting = false;
  List<Json> entries(String key) =>
      (widget.board[key] as List? ?? const []).cast<Json>();

  Widget avatar(Json user) => ExcludeSemantics(
    child: Piglet(
      faceOnly: true,
      animate: false,
      size: 46,
      coat: user['coat'] as String? ?? 'rose',
    ),
  );

  Widget friendRow(Json friend) {
    final id = friend['id'] as String;
    final opened = selected == id;
    return Padding(
      key: ValueKey(id),
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        borderRadius: BorderRadius.circular(20),
        color: PersonalSurfaces.of(context).surface,
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              leading: avatar(friend),
              title: Text(friend['nickname'] as String),
              subtitle: Text(switch (friend['state']) {
                'incoming' => '想和你成为好友',
                'outgoing' => '等待对方确认',
                _ => friend['muted'] == true ? '已静音' : '查看问候和分享',
              }),
              trailing: Icon(
                opened ? Icons.expand_less_rounded : Icons.expand_more_rounded,
              ),
              onTap: () => setState(() => selected = opened ? null : id),
            ),
            if (opened)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: FriendControls(
                  key: ValueKey(id),
                  friend: friend,
                  day: widget.day,
                  act: widget.act,
                  greetings: entries(
                    'greetings',
                  ).where((g) => g['friend_id'] == id).toList(),
                  shares: entries(
                    'shares',
                  ).where((s) => s['friend_id'] == id).toList(),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visits = widget.board['allow_visits'] == true;
    final friends = entries('friends');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: PersonalSurfaces.of(context).sage,
          borderRadius: BorderRadius.circular(22),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    avatar(widget.board),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '公开昵称 · ${widget.board['nickname']}',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  value: visits,
                  title: const Text('允许好友来访'),
                  subtitle: const Text('关闭后不接收问候和礼物。已分享的目标可单独撤回。'),
                  onChanged: (value) =>
                      widget.act('/settings', {'allow_visits': value}),
                ),
                OutlinedButton.icon(
                  onPressed: () => setState(() => inviting = !inviting),
                  icon: Icon(
                    inviting
                        ? Icons.expand_less_rounded
                        : Icons.person_add_alt_1_rounded,
                  ),
                  label: Text(inviting ? '收起邀请' : '邀请好友'),
                ),
                if (inviting)
                  _Invitation(act: widget.act, revision: widget.revision),
                if (widget.board['can_stop_sharing'] == true)
                  TextButton.icon(
                    icon: const Icon(Icons.link_off_rounded),
                    label: const Text('停止全部目标分享'),
                    onPressed: () async {
                      final accepted = await confirm(
                        context,
                        '停止全部分享？',
                        '会撤回全部目标邀请，也会结束和好友正在分享或一起做的目标，包括暂时看不到的好友。自己的目标和记录都会保留。',
                      );
                      if (mounted && accepted) {
                        await widget.act('/stop-sharing');
                      }
                    },
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        if (friends.isEmpty)
          const Text('和认识的人交换邀请码。双方确认后才能互相问候。', textAlign: TextAlign.center)
        else
          for (final friend in friends) friendRow(friend),
      ],
    );
  }
}

class _Invitation extends StatefulWidget {
  const _Invitation({required this.act, required this.revision});
  final int revision;
  final FriendAction act;
  @override
  State<_Invitation> createState() => _InvitationState();
}

class _InvitationState extends State<_Invitation> {
  final controller = TextEditingController();
  String? myCode;
  String? error;
  ({String code, Json user})? preview;

  @override
  void didUpdateWidget(_Invitation oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The board can revalidate friends, but not an unconnected code owner.
    if (oldWidget.revision != widget.revision) preview = null;
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> createCode() async {
    final response = await widget.act('/invite');
    if (mounted && response != null) {
      setState(() => myCode = response['code'] as String);
    }
  }

  Future<void> lookup() async {
    final code = controller.text.trim().toLowerCase();
    if (!RegExp(r'^[a-f0-9]{12}$').hasMatch(code)) {
      setState(() => error = '请输入完整的 12 位邀请码。');
      return;
    }
    FocusScope.of(context).unfocus();
    final revision = widget.revision;
    final response = await widget.act('/preview', {'code': code});
    if (mounted &&
        revision == widget.revision &&
        response != null &&
        controller.text.trim().toLowerCase() == code) {
      setState(() => preview = (code: code, user: response));
    }
  }

  @override
  Widget build(BuildContext context) {
    final lookingAt = preview;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('邀请码只给认识的人。对方会看到小猪的昵称和头像。每个码 24 小时内只能用一次，重新生成会让旧码失效。'),
        if (myCode != null)
          Text(
            myCode!,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 20,
              letterSpacing: 1,
            ),
          ),
        TextButton(
          onPressed: createCode,
          child: Text(myCode == null ? '生成邀请码' : '重新生成'),
        ),
        const Divider(),
        const SizedBox(height: 8),
        TextField(
          controller: controller,
          autocorrect: false,
          enableSuggestions: false,
          decoration: personalFieldDecoration(
            context,
            labelText: '好友的邀请码',
          ).copyWith(errorText: error),
          onChanged: (_) => setState(() {
            preview = null;
            error = null;
          }),
        ),
        if (lookingAt == null)
          TextButton(onPressed: lookup, child: const Text('预览好友'))
        else ...[
          Center(
            child: Piglet(
              coat: lookingAt.user['coat'] as String,
              size: 92,
              animate: false,
            ),
          ),
          Text('向「${lookingAt.user['nickname']}」申请好友？对方会看到你的小猪昵称和头像。'),
          FilledButton(
            onPressed: () => widget.act('/request', {'code': lookingAt.code}),
            child: const Text('确认申请'),
          ),
        ],
      ],
    );
  }
}
