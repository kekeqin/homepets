import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../providers/auth_provider.dart';
import '../../services/personal_service.dart';
import 'companion_day.dart';
import 'personal_theme.dart';
import 'practice_library.dart';

/// Only a tap on the family button can create this in-memory route argument.
class FamilyVisit {
  const FamilyVisit._(this.account, this.family, this.panel);

  final int account;
  final int family;
  final String? panel;
}

Future<void> openFamilySpace(
  BuildContext context,
  WidgetRef ref, {
  String? panel,
}) async {
  final user = ref.read(authProvider).user;
  bool current() =>
      context.mounted && ref.read(authProvider).user?.id == user?.id;
  if (user?.familyId == null) {
    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: const Text('和家人一起养宠物'),
        content: const Text('创建家庭后，可以添加成员、安排任务，一起照顾家庭宠物。你的个人手记仍然只对自己可见。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('创建家庭'),
          ),
        ],
      ),
    );
    if (confirmed != true || user == null || !current()) return;
    if (ref.read(authProvider).user?.familyId == null) {
      try {
        await ref.read(personalServiceProvider).post('/family');
        if (!current()) return;
        await ref.read(authProvider.notifier).refreshUser();
      } catch (error) {
        debugPrint('创建家庭失败：${error.runtimeType}');
        if (context.mounted && current()) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(personalError(error))));
        }
        return;
      }
    }
  }
  if (!context.mounted || !current()) return;
  final family = ref.read(authProvider).user?.familyId;
  if (family == null) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('暂时无法读取家庭信息，请稍后重试。')));
    return;
  }
  // A deep link can replace this route without popping it. Do not keep the
  // personal page locked for the duration of the family visit.
  final visit = context.push<void>(
    '/home',
    extra: FamilyVisit._(user!.id, family, panel),
  );
  if (panel == null) return;
  unawaited(
    visit.then((_) {
      if (!context.mounted || !current()) return;
      final uri = GoRouter.of(context).routerDelegate.currentConfiguration.uri;
      if (uri.path == '/personal' && uri.queryParameters['family'] == panel) {
        context.go('/personal?tab=me');
      }
    }),
  );
}

class PersonalModeButton extends StatelessWidget {
  const PersonalModeButton({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    const icon = Icon(Icons.arrow_back_rounded, size: 20);
    void goBack() => context.pop();
    return Semantics(
      container: true,
      button: true,
      excludeSemantics: true,
      label: '返回我的',
      onTap: goBack,
      child: Tooltip(
        message: '返回我的',
        child: OutlinedButton.icon(
          onPressed: goBack,
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(48, 48),
            padding: compact ? EdgeInsets.zero : null,
            backgroundColor: const Color(0xfffff7e6),
            foregroundColor: const Color(0xff623e28),
            textStyle: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              fontFamily: 'sans-serif',
            ),
            side: const BorderSide(color: Color(0xffa77445), width: 1.5),
          ),
          icon: compact ? null : icon,
          label: compact ? icon : const Text('我的'),
        ),
      ),
    );
  }
}

class ModeEntry extends ConsumerStatefulWidget {
  const ModeEntry({super.key, this.destination = '/personal'});

  final String destination;
  @override
  ConsumerState<ModeEntry> createState() => _ModeEntryState();
}

class _ModeEntryState extends ConsumerState<ModeEntry> {
  int? resolving;
  bool retrying = false;
  bool retryFailed = false;
  Future<void> retry() async {
    if (retrying || !ref.read(authProvider).isAuthenticated) return;
    setState(() => retrying = true);
    await ref.read(authProvider.notifier).refreshUser();
    if (!mounted) return;
    setState(() {
      retrying = false;
      retryFailed = ref.read(authProvider).user == null;
    });
  }

  void practice() {
    final auth = ref.read(authProvider);
    if (!auth.isAuthenticated || auth.user != null || retrying) return;
    // No account, companion ID or cached data. PracticeSession cannot save.
    final day = CompanionDay.practicePreview();
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => Theme(
          data: personalTheme(Theme.of(context)),
          child: PracticeLibrary(day: day, onRefresh: () async {}),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final user = auth.user;
    final showFailure =
        user == null && !retrying && (retryFailed || auth.error != null);
    if (user != null && resolving != user.id) {
      resolving = user.id;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ref.read(authProvider).user?.id == user.id) {
          context.go(widget.destination);
        }
      });
    }
    return Scaffold(
      backgroundColor: PersonalPalette.paper,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!showFailure)
                  const CircularProgressIndicator(color: PersonalPalette.pine),
                const SizedBox(height: 16),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    user != null
                        ? '正在打开你的空间'
                        : showFailure
                        ? '暂时无法读取账号，请检查网络连接。'
                        : '正在获取账号信息',
                    textAlign: TextAlign.center,
                  ),
                ),
                if (user == null && auth.isAuthenticated) ...[
                  const SizedBox(height: 16),
                  if (showFailure) ...[
                    FilledButton.icon(
                      icon: const Icon(Icons.refresh),
                      onPressed: retry,
                      label: const Text('重试'),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton(
                      onPressed: practice,
                      child: const Text('先做个练习'),
                    ),
                    const Text(
                      '离线练习不会保存或同步。',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: PersonalPalette.muted),
                    ),
                  ] else
                    TextButton(
                      onPressed: retrying ? null : retry,
                      child: const Text('重新获取账号'),
                    ),
                  TextButton(
                    onPressed: ref.read(authProvider.notifier).logout,
                    child: const Text('切换账号'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
