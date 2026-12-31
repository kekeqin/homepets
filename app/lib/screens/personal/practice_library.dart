import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/auth_provider.dart';
import '../../services/personal_service.dart';
import 'companion_day.dart';
import 'personal_theme.dart';
import 'practice_garden.dart';
import 'practice_session.dart';

/// Keeps a pending progress check and its reason across routes for one companion.
class PracticeSync {
  (int?, String?)? _owner;
  Future<void>? _pending;

  // A 409 can outlive both routes. Keep the rejected day until a matching
  // snapshot is available, even if the first read failed or already ended.
  (int?, String?, String)? _rejected;

  Future<void> _run(
    int? account,
    String? companion,
    Future<void> Function() check,
  ) async {
    final owner = (account, companion);
    final existing = _pending;
    if (_owner == owner && existing != null) return existing;
    final done = Future<void>.microtask(check);
    _owner = owner;
    _pending = done;
    try {
      await done;
    } finally {
      if (_pending == done) _pending = null;
    }
  }
}

class PracticeLibrary extends ConsumerStatefulWidget {
  const PracticeLibrary({
    super.key,
    required this.day,
    required this.onRefresh,
    this.refreshedDay,
    this.pendingHome,
    this.sync,
    this.now,
  });

  final CompanionDay day;

  /// A write may settle after this route closes. Its owner checks the
  /// active account and companion before refreshing the home screen.
  final Future<void> Function() onRefresh;

  /// Read only the latest successful home response after [onRefresh] settles.
  final CompanionDay? Function()? refreshedDay;

  /// The home screen's existing read, without starting another request.
  final Future<void>? Function()? pendingHome;
  final PracticeSync? sync;
  final DateTime Function()? now;

  @override
  ConsumerState<PracticeLibrary> createState() => _PracticeLibraryState();
}

enum _Progress { ready, loading, failed, spaceChanged, dateChanged }

class _PracticeLibraryState extends ConsumerState<PracticeLibrary> {
  late final account = ref.read(authProvider).user?.id;
  late final _localSync = PracticeSync();
  PracticeSync get _sync => widget.sync ?? _localSync;
  final credited = <int, int>{};
  late CompanionDay day = widget.day;
  _Progress progress = _Progress.ready;
  bool opening = false;

  @override
  void initState() {
    super.initState();
    _joinPendingCheck();
  }

  void _joinPendingCheck() {
    final sync = _sync;
    final sameOwner = sync._owner == (account, day.id);
    // A passive read may predate the POST. Wait for the write first, including
    // any home read needed to reconcile a late conflict.
    final write = sameOwner ? sync._pending : null;
    final pending = write ?? widget.pendingHome?.call();
    if (pending != null) {
      unawaited(_refresh(join: pending));
    } else if ((sameOwner || widget.pendingHome != null) &&
        widget.refreshedDay != null) {
      // A check can finish between Navigator.push and this route's first
      // frame. Read the parent's result, not the day captured before the push.
      _applyDay(_snapshot());
    }
  }

  @override
  void didUpdateWidget(PracticeLibrary oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.day.home != oldWidget.day.home ||
        widget.sync != oldWidget.sync) {
      day = widget.day;
      credited.clear();
      progress = _Progress.ready;
      _joinPendingCheck();
    }
  }

  bool get _currentAccount =>
      mounted && account == ref.read(authProvider).user?.id;

  CompanionDay? _snapshot() {
    try {
      return widget.refreshedDay?.call();
    } catch (error) {
      debugPrint('读取练习进度失败：${error.runtimeType}');
      return null;
    }
  }

  void _applyDay(CompanionDay? latest) {
    final conflict = _sync._rejected == (account, day.id, day.date);
    if (latest == null) {
      progress = _Progress.failed;
    } else if (!latest.adopted ||
        latest.id != day.id ||
        latest.supportsProgress != day.supportsProgress) {
      // An older companion can still practise locally. Never change the
      // identity or the ability to save beneath an open practice.
      progress = _Progress.spaceChanged;
    } else if (!conflict && latest.home['day'] != day.date) {
      progress = _Progress.dateChanged;
    } else {
      // A reopened library may already have today's date. Finish that
      // companion's check so revisiting the old time zone gets normal guards.
      if (_sync._owner == (account, day.id)) _sync._rejected = null;
      day = latest;
      credited.clear();
      progress = _Progress.ready;
    }
  }

  Future<bool> _waitForLatestHome(
    Future<void> pending,
    bool Function() current,
  ) async {
    while (true) {
      var success = true;
      try {
        await pending;
      } catch (error) {
        debugPrint('同步练习进度失败：${error.runtimeType}');
        success = false;
      }
      if (!current()) return false;
      // A resume may have started another read. Only the most recent result
      // decides whether to show the retry button.
      final newer = widget.pendingHome?.call();
      if (newer == null || identical(newer, pending)) return success;
      pending = newer;
    }
  }

  Future<CompanionDay?> _refresh({
    PracticeOutcome? outcome,
    PracticeSubmission? submission,
    Future<void>? join,
    bool resolvingConflict = false,
  }) async {
    if (!_currentAccount ||
        (opening && !resolvingConflict) ||
        progress == _Progress.loading) {
      return null;
    }
    final source = widget.day.home;
    final sync = _sync;
    final companion = day.id;
    final date = day.date;
    final refreshHome = widget.onRefresh;
    // A popped route stays mounted during its exit animation. Only a route
    // still in the navigator may consume the shared conflict result.
    bool current() =>
        _currentAccount &&
        _sync == sync &&
        widget.day.home == source &&
        ModalRoute.of(context)?.isActive != false;
    final previous = progress;
    final changed = outcome == PracticeOutcome.spaceChanged;
    final needsSnapshot =
        outcome == PracticeOutcome.replay ||
        outcome == null ||
        progress == _Progress.failed;
    if (join != null) {
      // This route is still being mounted. Its own snapshot may predate the
      // write, so keep goal selection hidden until the existing read settles.
      progress = _Progress.loading;
    } else {
      setState(
        () => progress = changed ? _Progress.spaceChanged : _Progress.loading,
      );
    }
    var unchanged = false;
    Future<void> check() async {
      var conflict = resolvingConflict;
      if (submission != null) {
        try {
          await submission.request;
        } catch (error) {
          conflict = isPersonalConflict(error);
          debugPrint('练习提交未确认：${error.runtimeType}');
        }
        // Closing a normal unlinked practice cannot change a goal.
        if (!submission.linked && !conflict) {
          unchanged = true;
          return;
        }
      }
      // If both routes closed, only the surviving parent needs the receipt.
      if (mounted &&
          (!_currentAccount || day.id != companion || _sync != sync)) {
        return;
      }
      if (conflict) sync._rejected = (account, companion, date);
      await refreshHome();
    }

    CompanionDay? latest;
    try {
      final pending = join ?? sync._run(account, companion, check);
      final success = await _waitForLatestHome(pending, current);
      if (!current() || changed) return null;
      if (!success) {
        setState(() => progress = _Progress.failed);
        return null;
      }
      if (unchanged) {
        setState(() => progress = previous);
        return null;
      }
      if (widget.refreshedDay != null) {
        latest = _snapshot();
      } else if (join == null && needsSnapshot) {
        // A replay confirms the write, not the current count. Another device
        // could already have undone it. Legacy callers have no home snapshot.
        latest = CompanionDay(await ref.read(personalServiceProvider).home());
      } else if (join == null) {
        setState(() => progress = _Progress.ready);
        return null;
      }
    } catch (error) {
      debugPrint('刷新练习进度失败：${error.runtimeType}');
    }
    if (!current() || changed) return null;
    setState(() => _applyDay(latest));
    return latest;
  }

  Future<void> _open(PracticeKind kind) async {
    if (opening ||
        !_currentAccount ||
        (progress != _Progress.ready && progress != _Progress.failed)) {
      return;
    }
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    opening = true;
    final initialDay = day;
    final allowGoalLink = progress == _Progress.ready;
    final sharedHome = widget.refreshedDay != null;
    final source = widget.day;
    bool current() =>
        _currentAccount &&
        widget.day.id == source.id &&
        widget.day.date == source.date;
    final PracticeResult? result;
    PracticeSubmission? pendingSubmission;
    try {
      result = await Navigator.of(context).push<PracticeResult>(
        MaterialPageRoute(
          builder: (_) => PracticeSession(
            day: initialDay,
            kind: kind,
            owner: account,
            credited: credited,
            allowGoalLink: allowGoalLink,
            onSubmission: (write) => pendingSubmission = write,
            reloadDayForConflict: sharedHome
                ? () async {
                    if (!current()) return null;
                    // The server rejected this write. Reuse one home read for
                    // the session, this page and any route reopened meanwhile.
                    pendingSubmission = null;
                    return _refresh(resolvingConflict: true);
                  }
                : null,
            onReload: (today) {
              if (!current() || sharedHome) return;
              pendingSubmission = null;
              setState(() {
                day = today;
                credited.clear();
                progress = _Progress.ready;
              });
            },
            now: widget.now ?? DateTime.now,
          ),
        ),
      );
    } finally {
      opening = false;
    }
    if (!mounted || !current()) return;
    if (result == null) {
      if (pendingSubmission != null) {
        await _refresh(submission: pendingSubmission);
      }
      return;
    }
    if (result.outcome != PracticeOutcome.spaceChanged) {
      if (result.goal case final id?) credited[id] = (credited[id] ?? 0) + 1;
      final message = result.outcome == PracticeOutcome.conflict
          ? '这次练习可能已记录，请到「历史与回顾」查看。'
          : result.outcome == PracticeOutcome.replay
          ? '这次练习已记录过，不会重复打卡。'
          : result.goal == null
          ? '练习已记录'
          : '练习已记录，小事也打卡了一次。';
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
    if (sharedHome &&
        (result.outcome == PracticeOutcome.conflict ||
            result.outcome == PracticeOutcome.spaceChanged)) {
      return;
    }
    await _refresh(outcome: result.outcome);
  }

  @override
  Widget build(BuildContext context) {
    final tones = PersonalSurfaces.of(context);
    final current = ref.watch(authProvider.select((state) => state.user?.id));
    final text = Theme.of(context).textTheme;
    final kinds = progress == _Progress.loading
        ? const <PracticeKind>[]
        : PracticeKind.values;
    final blocked = current != account
        ? '账号已切换，请重新打开练习库。'
        : switch (progress) {
            _Progress.spaceChanged => '小猪已变更，请返回今天，重新打开练习库。',
            _Progress.dateChanged => '日期已更新，请返回今天，重新打开练习库。',
            _ => null,
          };
    return Scaffold(
      appBar: AppBar(title: const Text('练习库')),
      body: SafeArea(
        top: false,
        child: blocked != null
            ? Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(18),
                  child: Text(blocked, textAlign: TextAlign.center),
                ),
              )
            : SingleChildScrollView(
                key: ValueKey(progress),
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 26),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        PracticeGarden(day: day),
                        const SizedBox(height: 18),
                        if (progress == _Progress.loading)
                          Semantics(
                            liveRegion: true,
                            child: const Text(
                              '正在同步小事进度…',
                              textAlign: TextAlign.center,
                            ),
                          )
                        else if (progress == _Progress.failed) ...[
                          Semantics(
                            liveRegion: true,
                            child: const Text('小事进度暂时无法同步。你可以继续练习，暂不关联小事。'),
                          ),
                          TextButton.icon(
                            onPressed: _refresh,
                            icon: const Icon(Icons.refresh_rounded),
                            label: const Text('重新加载进度'),
                          ),
                        ] else ...[
                          Text(
                            '给自己一点时间',
                            style: text.headlineSmall?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '挑一个想做的练习，随时都可以停下来。',
                            style: text.bodyMedium?.copyWith(
                              color: tones.muted,
                            ),
                          ),
                        ],
                        const SizedBox(height: 18),
                        for (final kind in kinds)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Material(
                              color: tones.surface,
                              borderRadius: BorderRadius.circular(20),
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                enableFeedback: false,
                                onTap: () => _open(kind),
                                child: Padding(
                                  padding: const EdgeInsets.all(16),
                                  child: Row(
                                    children: [
                                      CircleAvatar(
                                        radius: 23,
                                        backgroundColor: kind.tint,
                                        child: Icon(
                                          kind.icon,
                                          color: PersonalPalette.ink,
                                        ),
                                      ),
                                      const SizedBox(width: 14),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              kind.title,
                                              style: text.titleMedium?.copyWith(
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                            const SizedBox(height: 3),
                                            Text(
                                              kind.summary,
                                              style: text.bodyMedium?.copyWith(
                                                color: tones.muted,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      Icon(
                                        Icons.chevron_right_rounded,
                                        color: tones.muted,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}
