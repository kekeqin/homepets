import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/auth_provider.dart';
import 'companion_day.dart';
import 'personal_theme.dart';
import 'practice_garden.dart';
import 'practice_session.dart';

class PracticeLibrary extends ConsumerStatefulWidget {
  const PracticeLibrary({
    super.key,
    required this.day,
    required this.onRefresh,
    this.now,
  });

  final CompanionDay day;
  final Future<void> Function() onRefresh;
  final DateTime Function()? now;

  @override
  ConsumerState<PracticeLibrary> createState() => _PracticeLibraryState();
}

class _PracticeLibraryState extends ConsumerState<PracticeLibrary> {
  late final account = ref.read(authProvider).user?.id;
  final credited = <int, int>{};
  late CompanionDay day = widget.day;
  bool spaceChanged = false;
  bool opening = false;

  @override
  void didUpdateWidget(PracticeLibrary oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.day.home != oldWidget.day.home) {
      day = widget.day;
      credited.clear();
    }
  }

  Future<void> _open(PracticeKind kind) async {
    if (opening || spaceChanged || account != ref.read(authProvider).user?.id) {
      return;
    }
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    opening = true;
    final initialDay = day;
    final source = widget.day;
    bool current() =>
        mounted &&
        account == ref.read(authProvider).user?.id &&
        widget.day.id == source.id &&
        widget.day.date == source.date;
    final PracticeResult? result;
    try {
      result = await Navigator.of(context).push<PracticeResult>(
        MaterialPageRoute(
          builder: (_) => PracticeSession(
            day: initialDay,
            kind: kind,
            owner: account,
            credited: credited,
            onReload: (today) {
              if (!current()) return;
              setState(() {
                day = today;
                credited.clear();
              });
            },
            now: widget.now ?? DateTime.now,
          ),
        ),
      );
    } finally {
      opening = false;
    }
    if (!mounted || result == null || !current()) return;
    if (result.outcome == PracticeOutcome.spaceChanged) {
      setState(() => spaceChanged = true);
    } else {
      if (result.goal case final id?) credited[id] = (credited[id] ?? 0) + 1;
      final message = result.outcome == PracticeOutcome.conflict
          ? '这次练习可能已记录，请到「历史与回顾」查看。'
          : result.goal == null
          ? '练习已记录'
          : '练习已记录，小事也打卡了一次。';
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
    try {
      await widget.onRefresh();
    } catch (error) {
      debugPrint('刷新练习进度失败：${error.runtimeType}');
      if (mounted && account == ref.read(authProvider).user?.id) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('暂时无法刷新进度，请稍后回到今天查看。')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = ref.watch(authProvider.select((state) => state.user?.id));
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('练习库')),
      body: SafeArea(
        top: false,
        child: current != account
            ? const Center(child: Text('账号已切换，请重新打开练习库。'))
            : spaceChanged
            ? const Center(child: Text('小猪已变更，请返回今天，重新打开练习库。'))
            : SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 26),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        PracticeGarden(day: day),
                        const SizedBox(height: 18),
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
                            color: PersonalPalette.muted,
                          ),
                        ),
                        const SizedBox(height: 18),
                        for (final kind in PracticeKind.values)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Material(
                              color: PersonalPalette.surface,
                              borderRadius: BorderRadius.circular(20),
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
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
                                                color: PersonalPalette.muted,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const Icon(
                                        Icons.chevron_right_rounded,
                                        color: PersonalPalette.muted,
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
