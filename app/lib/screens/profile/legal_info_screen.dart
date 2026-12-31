import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/auth_provider.dart';
import '../../services/apple_sign_in_service.dart';
import '../../services/companion_routine.dart';
import '../../services/personal_service.dart';
import '../home/delete_account_dialog.dart';
import '../personal/personal_appearance.dart';
import '../personal/personal_dialogs.dart';
import '../personal/personal_theme.dart';

import '../../core/support_links.dart';
import '../../widgets/pickstarpet_button.dart';

class LegalInfoScreen extends StatelessWidget {
  const LegalInfoScreen({super.key, required this.kind, this.personal = false});

  final LegalInfoKind kind;
  final bool personal;

  @override
  Widget build(BuildContext context) {
    if (!personal) return _page(context);
    return Consumer(
      builder: (_, ref, child) {
        final id = ref.watch(authProvider.select((s) => s.user?.id));
        final routine = ref.watch(companionRoutineProvider(id)).valueOrNull;
        return PersonalAppearance(routine: routine, child: child!);
      },
      child: Builder(builder: _page),
    );
  }

  Widget _page(BuildContext context) {
    final title = switch (kind) {
      LegalInfoKind.privacy => '隐私政策',
      LegalInfoKind.terms => '用户协议',
      LegalInfoKind.support => '客服支持',
      LegalInfoKind.accountDelete => '删除账号/数据',
    };
    final body = switch (kind) {
      LegalInfoKind.privacy => '个人目标、旅行和心情记录随账号保存。打开心情手记时会验证身份。完整说明请查看在线隐私政策。',
      LegalInfoKind.terms => '个人基础陪伴和家庭养成免费。主题会员可进入扩展地点和主题商店。完整约定请查看在线用户协议。',
      LegalInfoKind.support =>
        '订阅、账号、恢复购买或使用问题，可先查看帮助页 FAQ，或发送邮件至 ${SupportLinks.supportEmail}。',
      LegalInfoKind.accountDelete =>
        '注销会永久删除个人空间及你创建的家庭。只想清空手记或重新领养伙伴，可在个人空间单独操作。',
    };

    return Scaffold(
      backgroundColor: personal
          ? PersonalSurfaces.of(context).paper
          : const Color(0xFFFDF6E3),
      appBar: AppBar(
        backgroundColor: personal
            ? PersonalSurfaces.of(context).paper
            : const Color(0xFFFDF6E3),
        foregroundColor: personal
            ? PersonalPalette.ink
            : const Color(0xFF4D3623),
        title: Text(title),
      ),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: personal ? 600 : double.infinity,
            ),
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                if (personal)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Text(
                        body,
                        style: Theme.of(
                          context,
                        ).textTheme.bodyLarge?.copyWith(height: 1.6),
                      ),
                    ),
                  )
                else
                  Text(
                    body,
                    style: const TextStyle(
                      color: Color(0xFF5B4632),
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      height: 1.5,
                    ),
                  ),
                const SizedBox(height: 24),
                ..._actionButtons(context),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _actionButtons(BuildContext context) {
    Widget link(String label, VoidCallback open) {
      if (!personal) return PickStarPetButton(label: label, onPressed: open);
      if (kind == LegalInfoKind.accountDelete) {
        return TextButton(onPressed: open, child: Text(label));
      }
      return FilledButton.icon(
        onPressed: open,
        icon: const Icon(Icons.open_in_new_rounded, size: 18),
        label: Text(label),
      );
    }

    return switch (kind) {
      LegalInfoKind.privacy => [
        link('查看完整隐私政策', () => SupportLinks.openPrivacy(context)),
      ],
      LegalInfoKind.terms => [
        link('查看完整用户协议', () => SupportLinks.openTerms(context)),
      ],
      LegalInfoKind.support => [
        link('打开帮助与支持', () => SupportLinks.openSupportPage(context)),
        const SizedBox(height: 12),
        link('发送邮件给客服', () => SupportLinks.openSupportEmail(context)),
      ],
      LegalInfoKind.accountDelete => [
        _DeleteAccountAction(personal: personal),
        const SizedBox(height: 12),
        link('查看帮助说明', () => SupportLinks.openSupportPage(context)),
      ],
    };
  }
}

enum LegalInfoKind { privacy, terms, support, accountDelete }

class _DeleteAccountAction extends ConsumerStatefulWidget {
  const _DeleteAccountAction({required this.personal});
  final bool personal;

  @override
  ConsumerState<_DeleteAccountAction> createState() =>
      _DeleteAccountActionState();
}

class _DeleteAccountActionState extends ConsumerState<_DeleteAccountAction> {
  bool busy = false;

  Future<void> close() async {
    final user = ref.read(authProvider).user;
    if (user == null || busy) return;
    setState(() => busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      if (!await showDeleteAccountDialog(
            context,
            expectedPublicId: user.publicId,
            personal: widget.personal,
          ) ||
          !mounted) {
        return;
      }
      final credentials = await ownerCredentials(
        context,
        ref,
        personal: widget.personal,
      );
      if (credentials == null ||
          !mounted ||
          ref.read(authProvider).user?.id != user.id) {
        return;
      }
      final manual = await ref
          .read(authProvider.notifier)
          .deleteAccount(user.id, {
            'public_id': user.publicId,
            if (credentials.$1 == 'apple')
              'apple': credentials.$2
            else
              'sms_code': credentials.$2['code'],
          });
      if (messenger.mounted) {
        messenger.showSnackBar(
          SnackBar(
            duration: Duration(seconds: manual ? 15 : 4),
            content: Text(
              manual
                  ? '账号已注销。请在 iPhone「设置 → Apple 账户 → 通过 Apple 登录」中停止使用拾星小宠。'
                  : '账号及相关数据已删除',
            ),
          ),
        );
      }
    } on AppleSignInCanceledException {
      return;
    } catch (error) {
      if (mounted) {
        messenger.showSnackBar(SnackBar(content: Text(personalError(error))));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final label = busy ? '正在验证…' : '注销整个账号';
    final onPressed = busy ? null : close;
    if (!widget.personal) {
      return PickStarPetButton(label: label, onPressed: onPressed);
    }
    final danger = Theme.of(context).colorScheme.error;
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: danger,
        minimumSize: const Size(48, 48),
        side: BorderSide(color: danger),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      child: Text(label),
    );
  }
}
