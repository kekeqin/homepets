import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/personal_service.dart';
import 'companion_day.dart';
import 'friend_blessing.dart';
import 'friend_board.dart';

// Ignore ordering, new greetings and daily progress. A change in who can
// see or act on a relationship or share must discard pending confirmations.
Set<Record> _access(Json board) => {
  (visits: board['allow_visits'], stopSharing: board['can_stop_sharing']),
  for (final friend in (board['friends'] as List? ?? const []).cast<Json>())
    (
      friend: friend['id'],
      name: friend['nickname'],
      state: friend['state'],
      muted: friend['muted'],
      visits: friend['can_visit'],
    ),
  for (final share in (board['shares'] as List? ?? const []).cast<Json>())
    (
      share: share['id'],
      friend: share['friend_id'],
      state: share['state'],
      mode: share['mode'],
      outgoing: share['outgoing'],
      title: share['title'],
    ),
};

class PersonalFriends extends ConsumerWidget {
  const PersonalFriends({
    super.key,
    required this.day,
    required this.onRefresh,
  });
  final CompanionDay day;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (day.id == null) return const FriendBlessing();
    final api = ref.watch(personalServiceProvider);
    return _FriendsSession(
      key: ValueKey((api, day.id, day.date)),
      api: api,
      day: day,
      onRefresh: onRefresh,
    );
  }
}

class _FriendsSession extends StatefulWidget {
  const _FriendsSession({
    super.key,
    required this.day,
    required this.onRefresh,
    required this.api,
  });
  final CompanionDay day;
  final Future<void> Function() onRefresh;
  final PersonalService api;

  @override
  State<_FriendsSession> createState() => _FriendsSessionState();
}

/// Keep all friend data, including previews and confirmations, off the disk
/// and inside the active account's foreground widget tree.
class _FriendsSessionState extends State<_FriendsSession>
    with WidgetsBindingObserver {
  Json? board;
  bool busy = false;
  bool foreground = true;
  // A newer read supersedes an older read, but only clearing the board
  // invalidates a pending action or a draft held by the child widgets.
  int epoch = 0;
  int latestRead = 0;
  String? message;
  bool failed = false;
  bool current(int token) => mounted && foreground && epoch == token;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    if (foreground) load();
  }

  @override
  void didUpdateWidget(_FriendsSession old) {
    super.didUpdateWidget(old);
    if (foreground && old.day.home != widget.day.home) load(passive: true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (foreground) {
      load();
    } else {
      setState(clearBoard);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void clearBoard({String? notice}) {
    epoch++;
    board = null;
    failed = false;
    message = notice;
  }

  bool forbidden(Object error) =>
      error is DioException && error.response?.statusCode == 403;

  Future<void> load({String? notice, bool passive = false}) async {
    if (!passive) setState(() => clearBoard(notice: notice));
    final read = ++latestRead;
    final token = epoch;
    try {
      final day = widget.day;
      final data = await widget.api.readInSpace(
        day.id!,
        '/social',
        day: day.date,
      );
      if (!current(token) || read != latestRead) return;
      setState(() {
        final previous = board;
        if (data['enabled'] != true) {
          clearBoard();
          return;
        }
        if (previous != null && !setEquals(_access(previous), _access(data))) {
          clearBoard();
        }
        failed = false;
        board = data;
      });
    } catch (error) {
      if (!current(token) || read != latestRead) return;
      setState(() {
        clearBoard();
        failed = !forbidden(error);
      });
    }
  }

  Future<Json?> act(String path, [Json? data]) async {
    if (!mounted || !foreground || busy || board == null) return null;
    final token = epoch;
    final refresh = widget.onRefresh;
    setState(() {
      busy = true;
      message = null;
    });
    final gift = path.endsWith('/gifts');
    String? notice;
    try {
      final day = widget.day;
      final api = widget.api;
      final result = path == '/settings'
          ? await day.put(api, '/social$path', data!)
          : await day.post(api, '/social$path', data);
      if (path == '/invite' || path == '/preview') {
        if (mounted) setState(() => busy = false);
        return current(token) ? result : null;
      }
      if (gift) notice = '礼物已送出。';
      if (path == '/stop-sharing') notice = '已停止全部目标分享。';
    } catch (error) {
      if (current(token) && forbidden(error)) setState(clearBoard);
      notice = personalError(error);
    }
    // A gift may have arrived even if its response was lost. Reconcile the
    // balance before allowing another explicit purchase.
    if (gift) {
      try {
        await refresh();
      } catch (error) {
        notice = '请下拉刷新，核对余额后再试。';
      }
    }
    if (mounted) setState(() => busy = false);
    if (current(token)) await load(notice: notice);
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final social = board;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (failed)
          TextButton.icon(
            onPressed: load,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('同步未完成，重新加载'),
          ),
        if (social != null) ...[
          if (message != null)
            Semantics(
              liveRegion: true,
              child: Text(message!, textAlign: TextAlign.center),
            ),
          if (busy) const LinearProgressIndicator(semanticsLabel: '处理中'),
          AbsorbPointer(
            absorbing: busy,
            child: FriendBoard(
              key: ValueKey(epoch),
              revision: latestRead,
              day: widget.day,
              board: social,
              act: act,
            ),
          ),
          const SizedBox(height: 22),
        ],
        const FriendBlessing(key: ValueKey('blessing')),
      ],
    );
  }
}
