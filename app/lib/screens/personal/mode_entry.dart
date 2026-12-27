import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../providers/auth_provider.dart';
import 'personal_theme.dart';

Future<void> switchSpace(BuildContext context, int uid, String route) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('home_space_$uid', route);
  } on Exception catch (error) {
    debugPrint('保存空间选择失败：${error.runtimeType}');
  }
  if (context.mounted) context.go(route);
}

class PersonalModeButton extends ConsumerWidget {
  const PersonalModeButton({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uid = ref.watch(authProvider.select((state) => state.user?.id));
    const icon = Icon(Icons.swap_horiz_rounded, size: 20);
    return Tooltip(
      message: '切换到个人空间',
      child: OutlinedButton.icon(
        onPressed: uid == null
            ? null
            : () => switchSpace(context, uid, '/personal'),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: compact ? EdgeInsets.zero : null,
          backgroundColor: PersonalPalette.surface,
          foregroundColor: PersonalPalette.pine,
          side: const BorderSide(color: PersonalPalette.line),
        ),
        icon: compact ? null : icon,
        label: compact ? icon : const Text('个人空间'),
      ),
    );
  }
}

class ModeEntry extends ConsumerStatefulWidget {
  const ModeEntry({super.key});
  @override
  ConsumerState<ModeEntry> createState() => _ModeEntryState();
}

class _ModeEntryState extends ConsumerState<ModeEntry> {
  int? resolving;
  bool retrying = false;
  bool retryFailed = false;
  Future<void> retry() async {
    setState(() => retrying = true);
    await ref.read(authProvider.notifier).refreshUser();
    if (!mounted) return;
    setState(() {
      retrying = false;
      retryFailed = ref.read(authProvider).user == null;
    });
  }

  Future<void> open(int uid, bool family) async {
    String? saved;
    try {
      final prefs = await SharedPreferences.getInstance();
      saved = prefs.getString('home_space_$uid');
    } on Exception catch (error) {
      debugPrint('读取上次空间失败：${error.runtimeType}');
    }
    if (!mounted || ref.read(authProvider).user?.id != uid) return;
    context.go(family && saved != '/personal' ? '/home' : '/personal');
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
        if (mounted) open(user.id, user.familyId != null);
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
                if (user == null)
                  TextButton(
                    onPressed: retrying ? null : retry,
                    child: const Text('重新获取账号'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
