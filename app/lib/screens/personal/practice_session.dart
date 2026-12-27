import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/auth_provider.dart';
import '../../services/personal_service.dart';
import 'companion_day.dart';
import 'personal_theme.dart';
import 'practice_garden.dart';

enum PracticeOutcome { saved, conflict, spaceChanged }

typedef PracticeResult = ({PracticeOutcome outcome, int? goal});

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
    required this.onReload,
    required this.now,
  });

  final CompanionDay day;
  final PracticeKind kind;
  final int? owner;
  final Map<int, int> credited;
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
    runningSince = null;
    FocusScope.of(context).unfocus();
    draft.clear();
    if (scroll.hasClients) scroll.jumpTo(0);
    setState(() => finished = true);
  }

  Iterable<Json> get _eligible => day.goals.where((goal) {
    final count =
        (goal['count'] as int? ?? 0) + (widget.credited[goal['id']] ?? 0);
    return !day.paused &&
        goal['visible'] == true &&
        goal['done'] != true &&
        goal['paused'] != true &&
        count < (goal['target'] as int? ?? 1);
  });

  Future<void> _submit() async {
    if (submitting || !current || !canSave || hidden) return;
    setState(() {
      submitting = true;
      error = null;
    });
    if (checkingDay) return _reloadDay();
    // Freeze the selection before the first request. A timeout may have
    // occurred after the server credited both the practice and its goal.
    submission ??= {
      'kind': widget.kind.name,
      'submission_id': submissionId,
      if (goalId != null) 'goal_id': goalId,
    };
    try {
      await day.post(
        ref.read(personalServiceProvider),
        '/practices',
        submission,
      );
      if (!mounted || !current || ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      Navigator.pop<PracticeResult>(context, (
        outcome: PracticeOutcome.saved,
        goal: goalId,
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
        error = personalError(failure);
      });
    }
  }

  Future<void> _reloadDay() async {
    setState(() => checkingDay = true);
    try {
      final today = CompanionDay(
        await ref.read(personalServiceProvider).home(),
      );
      if (!mounted || !current || ModalRoute.of(context)?.isCurrent != true) {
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
      if (!current) return;
      setState(() {
        submitting = false;
        error = '暂时无法确认今天的安排，请重新加载。';
      });
    }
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
    if (hidden) return const Scaffold(backgroundColor: PersonalPalette.paper);
    final kind = widget.kind;
    final breathing = kind == PracticeKind.breathing && started && !finished;
    return Scaffold(
      appBar: AppBar(title: Text(kind.title)),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 490),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (MediaQuery.viewInsetsOf(context).bottom == 0) ...[
                    PracticeGarden(
                      day: day,
                      finished: finished,
                      inhale: breathing && runningSince != null
                          ? shown % 8 < 4
                          : null,
                    ),
                    const SizedBox(height: 20),
                  ],
                  if (finished)
                    ..._review()
                  else if (kind.writing)
                    ..._write()
                  else
                    ..._timer(),
                  const SizedBox(height: 10),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(
                      finished && submission == null && canSave
                          ? '不记录，返回'
                          : '返回练习库',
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
    const Text(
      '文字只在这里显示，写好或退出后清空，不会上传。',
      style: TextStyle(color: PersonalPalette.muted),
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
    final left = seconds - shown;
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
      _title(started && runningSince == null ? '已暂停' : prompt),
      const SizedBox(height: 8),
      Text(
        '${(left ~/ 60).toString().padLeft(2, '0')}:${(left % 60).toString().padLeft(2, '0')}',
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.displaySmall?.copyWith(
          color: PersonalPalette.pine,
          fontWeight: FontWeight.w800,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      const SizedBox(height: 10),
      if (started)
        LinearProgressIndicator(
          value: shown / seconds,
          minHeight: 8,
          borderRadius: BorderRadius.circular(8),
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

  List<Widget> _review() => [
    _title('给自己一点掌声'),
    const SizedBox(height: 12),
    Text('${day.name}陪你做完了这次练习。', textAlign: TextAlign.center),
    if (canSave) ...[
      const SizedBox(height: 18),
      if (goalUnavailable) ...[
        Semantics(
          liveRegion: true,
          child: const Text('关联的小事已更新，练习还没有记录。可以重新选择，或只记录这次练习。'),
        ),
        const SizedBox(height: 12),
      ],
      if (changedDay) ...[
        Semantics(
          liveRegion: true,
          child: Text('日期已更新。要把这次练习记到今天（${day.date}）吗？'),
        ),
        const SizedBox(height: 12),
      ],
      if (_eligible.isNotEmpty) ...[
        const Text('顺便给一件小事打卡？', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            ChoiceChip(
              label: const Text('不关联'),
              selected: goalId == null,
              onSelected: submission == null
                  ? (_) => setState(() => goalId = null)
                  : null,
            ),
            for (final goal in _eligible)
              ChoiceChip(
                label: Text(goal['title']),
                selected: goalId == goal['id'],
                onSelected: submission == null
                    ? (_) => setState(() => goalId = goal['id'])
                    : null,
              ),
          ],
        ),
        const SizedBox(height: 10),
      ],
      if (error case final message?)
        Semantics(liveRegion: true, child: Text(message)),
      const SizedBox(height: 12),
      FilledButton(
        onPressed: submitting ? null : _submit,
        child: Text(_submitLabel),
      ),
    ],
  ];
}
