import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/auth_provider.dart';
import '../../services/companion_routine.dart';
import '../../services/personal_service.dart';
import 'piglet.dart' show bloomExperience, sproutExperience;
import 'companion_day.dart';
import 'personal_theme.dart';
import 'practice_garden.dart';

enum PracticeOutcome { saved, replay, conflict, spaceChanged }

typedef PracticeResult = ({PracticeOutcome outcome, int? goal});
typedef PracticeSubmission = ({Future<void> request, bool linked});

enum PracticeKind {
  breathing('呼吸练习', '陪小猪慢慢呼吸四轮', Icons.air_rounded, Color(0xffd9f4fc)),
  focus(
    '专注计时',
    '留几分钟，只做眼前的事',
    Icons.hourglass_top_rounded,
    PersonalPalette.honey,
  ),
  note('随手记录', '写下此刻的一个念头', Icons.edit_outlined, PersonalPalette.sage),
  gratitude(
    '感谢练习',
    '想想今天收到的善意',
    Icons.favorite_outline_rounded,
    PersonalPalette.blush,
  ),
  stretch(
    '舒展练习',
    '给肩膀和手指放个假',
    Icons.self_improvement_rounded,
    Color(0xffeae6ff),
  );

  const PracticeKind(this.title, this.summary, this.icon, this.tint);
  final String title, summary;
  final IconData icon;
  final Color tint;
  bool get writing => this == note || this == gratitude;
}

class PracticeSession extends ConsumerStatefulWidget {
  const PracticeSession({
    super.key,
    required this.day,
    required this.kind,
    required this.owner,
    required this.credited,
    this.allowGoalLink = true,
    this.onSubmission,
    this.reloadDayForConflict,
    required this.onReload,
    required this.now,
  });

  final CompanionDay day;
  final PracticeKind kind;
  final int? owner;
  final Map<int, int> credited;
  final bool allowGoalLink;
  final ValueChanged<PracticeSubmission>? onSubmission;

  /// Share the parent screen's fresh home response after a rejected write.
  final Future<CompanionDay?> Function()? reloadDayForConflict;
  final ValueChanged<CompanionDay> onReload;
  final DateTime Function() now;

  @override
  ConsumerState<PracticeSession> createState() => _PracticeSessionState();
}

class _PracticeSessionState extends ConsumerState<PracticeSession>
    with WidgetsBindingObserver {
  final draft = TextEditingController();
  final scroll = ScrollController();
  Timer? timer;
  late int seconds = switch (widget.kind) {
    PracticeKind.breathing => 32,
    PracticeKind.stretch => 30,
    _ => 300,
  };
  Duration elapsed = Duration.zero;
  DateTime? runningSince;
  int shown = 0;
  bool hidden = false;
  int interruption = 0;
  bool started = false;
  bool finished = false;
  late CompanionDay day = widget.day;
  late final submissionId = newPersonalSubmissionId();
  int? goalId;
  Json? submission;
  bool submitting = false;
  bool checkingDay = false;
  bool goalUnavailable = false;
  String? error;
  bool get current =>
      mounted && widget.owner == ref.read(authProvider).user?.id;
  bool get canSave => day.supportsProgress;
  bool get changedDay => day.date != widget.day.date;
  bool get _early =>
      finished && !widget.kind.writing && elapsed < Duration(seconds: seconds);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    hidden = state != null && state != AppLifecycleState.resumed;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    timer?.cancel();
    scroll.dispose();
    draft.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final background = state != AppLifecycleState.resumed;
    if (hidden == background) return;
    setState(() => hidden = background);
    if (hidden) {
      interruption++;
      timer?.cancel();
      FocusManager.instance.primaryFocus?.unfocus();
    } else if (runningSince != null) {
      _tick();
      if (!finished) _watchClock();
    }
  }

  // The timer only schedules a redraw. Read elapsed wall time across app
  // suspension, preserving sub-second portions when explicitly paused.
  Duration get _elapsed {
    final from = runningSince;
    if (from == null) return elapsed;
    final passed = widget.now().difference(from);
    return elapsed + (passed.isNegative ? Duration.zero : passed);
  }

  void _tick() {
    final time = _elapsed.inSeconds;
    if (time >= seconds) {
      _finish();
    } else if (time != shown) {
      setState(() => shown = time);
    }
  }

  void _watchClock() {
    timer?.cancel();
    timer = Timer.periodic(const Duration(milliseconds: 250), (_) => _tick());
  }

  void _toggle() {
    if (runningSince == null) {
      setState(() {
        started = true;
        runningSince = widget.now();
      });
      _watchClock();
    } else {
      timer?.cancel();
      elapsed = _elapsed;
      setState(() => runningSince = null);
      _tick();
    }
  }

  void _finish() {
    timer?.cancel();
    final now = _elapsed;
    final limit = Duration(seconds: seconds);
    elapsed = now > limit ? limit : now;
    shown = elapsed.inSeconds;
    runningSince = null;
    FocusScope.of(context).unfocus();
    draft.clear();
    if (scroll.hasClients) scroll.jumpTo(0);
    setState(() => finished = true);
  }

  void _resume() {
    if (!_early || submitting || submission != null || hidden || !current) {
      return;
    }
    if (scroll.hasClients) scroll.jumpTo(0);
    finished = false;
    goalId = null;
    _toggle();
  }

  String get _timeSpent {
    final minutes = shown ~/ 60;
    final remainder = shown % 60;
    if (shown == 0) return '不到 1 秒';
    if (minutes == 0) return ' $shown 秒';
    if (remainder == 0) return ' $minutes 分钟';
    return ' $minutes 分 $remainder 秒';
  }

  Iterable<Json> get _eligible => day.goals.where((goal) {
    final count =
        (goal['count'] as int? ?? 0) + (widget.credited[goal['id']] ?? 0);
    return !day.paused &&
        goal['visible'] == true &&
        goal['backfilled'] != true &&
        goal['done'] != true &&
        goal['paused'] != true &&
        count < (goal['target'] as int? ?? 1);
  });

  Future<void> _submit() async {
    if (submitting || !current || !canSave || hidden) return;
    setState(() {
      submitting = true;
      error = null;
      if (!checkingDay) goalUnavailable = false;
    });
    if (checkingDay) return _reloadDay();
    // Freeze the selection before the first request. A timeout may have
    // occurred after the server credited both the practice and its goal.
    submission ??= {
      'kind': widget.kind.name,
      'submission_id': submissionId,
      if (goalId != null) 'goal_id': goalId,
    };
    final startedIn = interruption;
    try {
      final request = day.post(
        ref.read(personalServiceProvider),
        '/practices',
        submission,
      );
      // An unlinked write can also be rejected after midnight, even if the
      // user has already closed this route when the response arrives.
      widget.onSubmission?.call((request: request, linked: goalId != null));
      final receipt = await request;
      if (!mounted || !current || ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      final linked = goalId != null;
      final replay = linked && receipt['advanced'] == false;
      // Older servers just say "ok", which may be a retry. In that case
      // keep the record and refresh, without a second reward sound.
      if (linked &&
          receipt['advanced'] == true &&
          !hidden &&
          startedIn == interruption &&
          TickerMode.valuesOf(context).enabled) {
        final credited = receipt['credited'] == true;
        final growth =
            credited &&
            (receipt['hatched'] == true ||
                receipt['experience'] == sproutExperience ||
                receipt['experience'] == bloomExperience);
        final settings = ref
            .read(companionRoutineProvider(widget.owner))
            .valueOrNull;
        unawaited(settings?.acknowledge(growth: growth, partial: !credited));
      }
      Navigator.pop<PracticeResult>(context, (
        outcome: replay ? PracticeOutcome.replay : PracticeOutcome.saved,
        goal: replay ? null : goalId,
      ));
    } catch (failure) {
      debugPrint('练习记录失败：${failure.runtimeType}');
      if (!mounted || !current || ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      if (isPersonalConflict(failure)) {
        goalUnavailable =
            failure is DioException &&
            failure.response?.headers['x-practice-conflict']?.contains(
                  'goal-unavailable',
                ) ==
                true;
        return _reloadDay();
      }
      setState(() {
        submitting = false;
        error =
            failure is TimeoutException || isPersonalConnectionFailure(failure)
            ? '暂时无法确认是否已记录。重试会保留本次选择，不会重复记录。'
            : personalError(failure);
      });
    }
  }

  Future<void> _reloadDay() async {
    setState(() => checkingDay = true);
    try {
      final reload = widget.reloadDayForConflict;
      final today = reload == null
          ? CompanionDay(await ref.read(personalServiceProvider).home())
          : await reload();
      if (!mounted || !current || ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      if (today == null) {
        _showReloadError();
        return;
      }
      if (!today.adopted || today.id != day.id || !today.supportsProgress) {
        Navigator.pop<PracticeResult>(context, (
          outcome: PracticeOutcome.spaceChanged,
          goal: null,
        ));
        return;
      }
      final sameDay = today.date == day.date;
      widget.onReload(today);
      if (sameDay && !goalUnavailable) {
        // A timed-out write may already own this ID on the previous day.
        Navigator.pop<PracticeResult>(context, (
          outcome: PracticeOutcome.conflict,
          goal: null,
        ));
        return;
      }
      if (scroll.hasClients) scroll.jumpTo(0);
      setState(() {
        day = today;
        goalId = null;
        submission = null;
        submitting = false;
        checkingDay = false;
      });
    } catch (failure) {
      debugPrint('重新读取练习日期失败：${failure.runtimeType}');
      if (current) _showReloadError();
    }
  }

  void _showReloadError() {
    setState(() {
      submitting = false;
      error = '暂时无法确认今天的安排，请重新加载。';
    });
  }

  @override
  Widget build(BuildContext context) {
    final owner = ref.watch(authProvider.select((state) => state.user?.id));
    if (owner != widget.owner) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('账号已切换，请重新打开练习库。')),
      );
    }
    if (hidden) {
      return Scaffold(backgroundColor: PersonalSurfaces.of(context).paper);
    }
    if (canSave) ref.watch(companionRoutineProvider(widget.owner));
    final kind = widget.kind;
    final guided =
        kind == PracticeKind.breathing || kind == PracticeKind.stretch;
    final garden = PracticeGarden(
      day: day,
      finished: finished && !_early,
      elapsed: guided && started && !finished ? _elapsed : null,
      stretch: kind == PracticeKind.stretch,
      paused: runningSince == null,
    );
    return Scaffold(
      appBar: AppBar(title: Text(kind.title)),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, box) {
            final split =
                (guided || finished) &&
                box.maxWidth >= 600 &&
                box.maxHeight < 450;
            final compact = finished && canSave && box.maxHeight < 560;
            final controls = SingleChildScrollView(
              controller: scroll,
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 490),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!split &&
                          MediaQuery.viewInsetsOf(context).bottom == 0) ...[
                        if (compact)
                          SizedBox(height: box.maxHeight * .16, child: garden)
                        else
                          garden,
                        SizedBox(height: compact ? 10 : 20),
                      ],
                      if (finished)
                        ..._review(compact: compact)
                      else if (kind.writing)
                        ..._write()
                      else
                        ..._timer(),
                      ..._actions(split: split, compact: compact),
                    ],
                  ),
                ),
              ),
            );
            if (!split) return controls;
            return Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(left: 16),
                    child: garden,
                  ),
                ),
                Expanded(child: controls),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _title(String value) => Semantics(
    header: true,
    child: Text(
      value,
      style: Theme.of(
        context,
      ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
      textAlign: TextAlign.center,
    ),
  );

  List<Widget> _write() => [
    _title(
      widget.kind == PracticeKind.gratitude ? '今天有什么让你觉得温暖？' : '现在想到什么，就写什么。',
    ),
    const SizedBox(height: 12),
    Text(
      '文字只在这里显示，写好或退出后清空，不会上传。',
      style: TextStyle(color: PersonalSurfaces.of(context).muted),
    ),
    const SizedBox(height: 16),
    TextField(
      controller: draft,
      enableIMEPersonalizedLearning: false,
      autocorrect: false,
      enableSuggestions: false,
      minLines: 4,
      maxLines: 8,
      maxLength: 500,
      decoration: personalFieldDecoration(
        context,
        hintText: widget.kind == PracticeKind.gratitude ? '我想谢谢……' : '我在想……',
      ),
    ),
    const SizedBox(height: 16),
    ValueListenableBuilder(
      valueListenable: draft,
      builder: (_, value, _) => FilledButton(
        onPressed: value.text.trim().isEmpty ? null : _finish,
        child: const Text('写好了'),
      ),
    ),
  ];

  List<Widget> _timer() {
    final tones = PersonalSurfaces.of(context);
    final left = seconds - shown;
    final sections = switch (widget.kind) {
      PracticeKind.breathing => 4,
      PracticeKind.stretch => 3,
      _ => 1,
    };
    final section = 1 + shown ~/ (seconds ~/ sections);
    final prompt = switch (widget.kind) {
      PracticeKind.breathing =>
        !started
            ? '按自己舒服的节奏呼吸。'
            : shown % 8 < 4
            ? '轻轻吸气'
            : '慢慢呼气',
      PracticeKind.stretch =>
        !started
            ? '动作轻一点，不舒服就停下。'
            : shown < 10
            ? '让肩膀自然垂下'
            : shown < 20
            ? '轻轻张开手指'
            : '松开双手，放在腿上',
      _ => '选一件想专心做的事。',
    };
    return [
      if (!started && widget.kind == PracticeKind.focus) ...[
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          children: [
            for (final minutes in [1, 5, 10, 25])
              ChoiceChip(
                label: Text('$minutes 分钟'),
                selected: seconds == minutes * 60,
                onSelected: (_) => setState(() => seconds = minutes * 60),
              ),
          ],
        ),
        const SizedBox(height: 16),
      ],
      Semantics(
        liveRegion: started,
        child: _title(started && runningSince == null ? '已暂停' : prompt),
      ),
      const SizedBox(height: 8),
      Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 14,
        children: [
          if (started && sections > 1)
            Text(
              '第 $section / $sections ${sections == 4 ? "轮" : "步"}',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: tones.muted,
                fontWeight: FontWeight.w600,
              ),
            ),
          Text(
            '${(left ~/ 60).toString().padLeft(2, '0')}:${(left % 60).toString().padLeft(2, '0')}',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.displaySmall?.copyWith(
              color: tones.pine,
              fontWeight: FontWeight.w800,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
      const SizedBox(height: 10),
      if (started)
        Semantics(
          label: '练习进度',
          value: '${(shown * 100 / seconds).floor()}%',
          excludeSemantics: true,
          child: Row(
            spacing: 5,
            children: [
              for (var i = 0; i < sections; i++)
                Expanded(
                  child: LinearProgressIndicator(
                    value: (shown * sections / seconds - i).clamp(0, 1),
                    minHeight: 8,
                    backgroundColor: const Color(0xffcce3da),
                    color: tones.pine,
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
            ],
          ),
        ),
      const SizedBox(height: 22),
      FilledButton(
        onPressed: _toggle,
        child: Text(
          !started
              ? '开始练习'
              : runningSince == null
              ? '继续'
              : '暂停',
        ),
      ),
      if (started) TextButton(onPressed: _finish, child: const Text('结束练习')),
    ];
  }

  String get _submitLabel {
    if (checkingDay) return submitting ? '正在加载今天…' : '重新加载今天';
    if (submitting) return '正在记录…';
    if (error != null) return '重试记录';
    return changedDay ? '记录到今天' : '记录这次练习';
  }

  List<Widget> _actions({required bool split, required bool compact}) {
    final leave = TextButton(
      onPressed: () => Navigator.pop(context),
      child: Text(
        finished && submission == null && canSave ? '不记录，返回' : '返回练习库',
      ),
    );
    if (!finished || !canSave) return [const SizedBox(height: 10), leave];
    final save = FilledButton(
      style: FilledButton.styleFrom(
        enableFeedback: false,
        disabledForegroundColor: PersonalSurfaces.of(context).muted,
      ),
      onPressed: submitting ? null : _submit,
      child: Text(_submitLabel),
    );
    if (split) {
      return [
        OverflowBar(
          alignment: MainAxisAlignment.center,
          overflowAlignment: OverflowBarAlignment.center,
          overflowDirection: VerticalDirection.up,
          spacing: 12,
          children: [leave, save],
        ),
      ];
    }
    return [save, if (!compact) const SizedBox(height: 10), leave];
  }

  Widget _linkChoice(int? id, String title) {
    final tones = PersonalSurfaces.of(context);
    final selected = goalId == id;
    return OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        enableFeedback: false,
        minimumSize: const Size(48, 48),
        visualDensity: VisualDensity.standard,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        foregroundColor: selected ? tones.pine : PersonalPalette.ink,
        disabledForegroundColor: tones.muted,
        disabledIconColor: tones.muted,
        backgroundColor: selected ? tones.sage : tones.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        side: BorderSide(color: selected ? tones.pine : tones.fieldOutline),
      ),
      onPressed: submission == null ? () => setState(() => goalId = id) : null,
      icon: Icon(
        selected
            ? Icons.check_circle_rounded
            : Icons.radio_button_unchecked_rounded,
        size: 19,
      ),
      label: Semantics(
        selected: selected,
        inMutuallyExclusiveGroup: true,
        child: Text(title),
      ),
    );
  }

  List<Widget> _review({required bool compact}) => [
    _title('给自己一点掌声'),
    SizedBox(height: compact ? 6 : 12),
    Text(
      widget.kind.writing
          ? '${day.name}陪你做完了这次练习。'
          : '${day.name}这次陪你练了$_timeSpent。',
      textAlign: TextAlign.center,
    ),
    if (_early && submission == null) ...[
      SizedBox(height: compact ? 8 : 16),
      OutlinedButton.icon(
        onPressed: _resume,
        icon: const Icon(Icons.play_arrow_rounded),
        label: const Text('继续练习'),
      ),
    ],
    if (canSave) ...[
      SizedBox(height: compact ? 10 : 18),
      if (!checkingDay && goalUnavailable) ...[
        Semantics(
          liveRegion: true,
          child: Text(
            widget.allowGoalLink && _eligible.isNotEmpty
                ? '关联的小事已更新，练习还没有记录。可以重新选择，或只记录这次练习。'
                : '关联的小事已更新。你可以只记录这次练习。',
          ),
        ),
        const SizedBox(height: 12),
      ],
      if (submission == null && changedDay) ...[
        Semantics(
          liveRegion: true,
          child: Text('日期已更新。要把这次练习记到今天（${day.date}）吗？'),
        ),
        const SizedBox(height: 12),
      ],
      if (!widget.allowGoalLink)
        const Text('小事进度还没同步，这次只记录练习。')
      else if (!checkingDay && _eligible.isNotEmpty) ...[
        if (submission == null)
          const Text(
            '顺便给一件小事打卡？',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
        SizedBox(height: compact ? 4 : 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            _linkChoice(null, '不关联'),
            for (final goal in _eligible)
              _linkChoice(goal['id'], goal['title']),
          ],
        ),
        if (!compact) const SizedBox(height: 10),
      ],
      if (error case final message?)
        Semantics(liveRegion: true, child: Text(message)),
      const SizedBox(height: 12),
    ],
  ];
}
