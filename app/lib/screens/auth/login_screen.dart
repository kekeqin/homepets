import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

import '../../core/support_links.dart';
import '../../providers/auth_provider.dart';
import '../personal/companion_backdrop.dart';
import '../personal/personal_theme.dart';
import '../personal/pig_choice.dart';
import '../personal/piglet.dart';

enum _Step { welcome, preview, verify }

const _coats = {
  'rose': ('奶莓粉', Color(0xffffc1bc)),
  'cream': ('奶油白', Color(0xffffebcb)),
  'peach': ('蜜桃橘', Color(0xffffba8b)),
};

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  static const submitButtonKey = Key('login_submit_button');
  static const sendCodeButtonKey = Key('login_send_code_button');
  static const appleButtonKey = Key('login_apple_button');
  static const panelKey = Key('login_panel');
  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  _Step _step = _Step.welcome;
  String _coat = 'rose';
  bool _fromPreview = false;
  final _phoneController = TextEditingController();
  final _codeController = TextEditingController();
  // These numbers live only for the lifetime of this login screen.
  final _sendingTo = <String, Object>{};
  final _cooldowns = <String, int>{};
  final _timers = <Timer>{};
  String _phone = '';
  int _phoneVersion = 0;
  String? _localError;
  String? _localNotice;
  bool _hideAuthErrorAfterEdit = false;
  bool _appleSignInAvailable = false;

  bool get _isSendingCode => _sendingTo.containsKey(_phone);
  int get _resendSeconds => _cooldowns[_phone] ?? 0;

  @override
  void initState() {
    super.initState();
    _phoneController.addListener(_handleInputChanged);
    _codeController.addListener(_handleInputChanged);
    _loadAppleSignInAvailability();
  }

  @override
  void dispose() {
    _clearSmsState();
    _phoneController.removeListener(_handleInputChanged);
    _codeController.removeListener(_handleInputChanged);
    _phoneController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  void _clearSmsState() {
    for (final timer in _timers) {
      timer.cancel();
    }
    _timers.clear();
    _sendingTo.clear();
    _cooldowns.clear();
    _phoneVersion++;
  }

  void _handleInputChanged() {
    final number = _phoneController.text.trim();
    if (number != _phone) {
      _phone = number;
      _phoneVersion++;
      if (_codeController.text.isNotEmpty) _codeController.clear();
    } else if (_localError == null &&
        _localNotice == null &&
        _hideAuthErrorAfterEdit) {
      return;
    }

    setState(() {
      _localError = null;
      _localNotice = null;
      _hideAuthErrorAfterEdit = true;
    });
  }

  String? _phoneErrorMessage() {
    if (_phoneController.text.trim().length != 11) {
      return '\u8bf7\u8f93\u5165\u6709\u6548\u624b\u673a\u53f7';
    }
    return null;
  }

  String? _inputErrorMessage() {
    final phoneError = _phoneErrorMessage();
    if (phoneError != null) {
      return phoneError;
    }
    if (_codeController.text.trim().isEmpty) {
      return '\u8bf7\u8f93\u5165\u77ed\u4fe1\u9a8c\u8bc1\u7801';
    }
    if (_codeController.text.trim().length < 4) {
      return '\u9a8c\u8bc1\u7801\u81f3\u5c11 4 \u4f4d';
    }
    return null;
  }

  Future<void> _sendCode() async {
    if (_isSendingCode || _resendSeconds > 0) return;
    final phoneError = _phoneErrorMessage();
    if (phoneError != null) {
      setState(() {
        _localError = phoneError;
        _localNotice = null;
        _hideAuthErrorAfterEdit = false;
      });
      return;
    }

    final sentTo = _phone;
    final request = Object();
    bool pending() => mounted && _sendingTo[sentTo] == request;
    final version = _phoneVersion;
    final originalCode = _codeController.text;
    bool stillEditing() =>
        mounted && _step == _Step.verify && _phoneVersion == version;

    setState(() {
      _localError = null;
      _localNotice = null;
      _hideAuthErrorAfterEdit = false;
      _sendingTo[sentTo] = request;
    });
    FocusScope.of(context).unfocus();

    final result = await ref
        .read(authProvider.notifier)
        .sendSmsCode(
          sentTo,
          stillEditing: stillEditing,
          onCooldown: (seconds) {
            if (pending()) _startCountdown(sentTo, seconds);
          },
        );
    if (!pending()) return;
    _sendingTo.remove(sentTo);
    if (!stillEditing()) {
      // After switching away and back the countdown still belongs here.
      if (_phone == sentTo) setState(() {});
      return;
    }

    final devCode = result?.devCode;
    if (devCode != null && _codeController.text == originalCode) {
      _codeController.text = devCode;
    }
    setState(() {
      _localNotice = devCode != null
          ? '开发验证码：$devCode'
          : result == null
          ? null
          : '验证码已发送到尾号 ${sentTo.substring(7)} 的手机';
      _hideAuthErrorAfterEdit = false;
    });
  }

  Future<void> _login() async {
    final inputError = _inputErrorMessage();
    if (inputError != null) {
      setState(() {
        _localError = inputError;
        _localNotice = null;
        _hideAuthErrorAfterEdit = false;
      });
      return;
    }

    setState(() {
      _localError = null;
      _localNotice = null;
      _hideAuthErrorAfterEdit = false;
    });
    FocusScope.of(context).unfocus();
    await ref
        .read(authProvider.notifier)
        .login(_phoneController.text.trim(), _codeController.text.trim());
  }

  Future<void> _loginWithApple() async {
    setState(() {
      _localError = null;
      _localNotice = null;
      _hideAuthErrorAfterEdit = false;
    });
    FocusScope.of(context).unfocus();
    await ref.read(authProvider.notifier).loginWithApple();
  }

  Future<void> _loadAppleSignInAvailability() async {
    final available = await ref.read(appleSignInServiceProvider).isAvailable();
    if (!mounted) {
      return;
    }
    setState(() => _appleSignInAvailable = available);
  }

  void _startCountdown(String number, int seconds) {
    _cooldowns[number] = math.max(0, seconds);
    if (seconds <= 0) return;
    _timers.add(
      Timer.periodic(const Duration(seconds: 1), (timer) {
        final left = math.max(0, seconds - timer.tick);
        if (left == 0) {
          timer.cancel();
          _timers.remove(timer);
        }
        _cooldowns[number] = left;
        if (_phone == number) setState(() {});
      }),
    );
  }

  void _verify({required bool preview}) {
    ref.read(pigChoiceProvider.notifier).state = preview ? _coat : null;
    setState(() {
      _fromPreview = preview;
      _step = _Step.verify;
    });
  }

  void _back() {
    if (_step == _Step.welcome || ref.read(authProvider).isLoading) return;
    FocusScope.of(context).unfocus();
    ref.invalidate(pigChoiceProvider);
    _phoneController.clear();
    _codeController.clear();
    setState(() {
      _step = _step == _Step.verify && _fromPreview
          ? _Step.preview
          : _Step.welcome;
      _localNotice = null;
      _localError = null;
      _hideAuthErrorAfterEdit = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(authProvider.select((state) => state.needsLogoutRetry), (
      _,
      failed,
    ) {
      if (!failed) return;
      _clearSmsState();
      _phoneController.clear();
      _codeController.clear();
      ref.invalidate(pigChoiceProvider);
      setState(() {
        _step = _Step.welcome;
        _fromPreview = false;
        _localNotice = null;
        _localError = null;
      });
    });
    final auth = ref.watch(authProvider);
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final loginTheme = personalTheme(Theme.of(context));
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: const BorderSide(color: PersonalPalette.line),
    );
    return Theme(
      data: loginTheme.copyWith(
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: PersonalPalette.paper,
          border: border,
          enabledBorder: border,
          focusedBorder: border.copyWith(
            borderSide: const BorderSide(color: PersonalPalette.pine, width: 2),
          ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 16,
          ),
        ),
      ),
      child: PopScope(
        canPop: _step == _Step.welcome,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _back();
        },
        child: Scaffold(
          backgroundColor: PersonalPalette.surface,
          body: LayoutBuilder(
            builder: (context, viewport) {
              final top = MediaQuery.paddingOf(context).top;
              final room =
                  viewport.maxHeight - MediaQuery.paddingOf(context).vertical;
              // Leave the controls close to the bottom on tall Android phones.
              // Cap the landscape on tablets, where the artwork is much wider.
              final sky = math.max(
                620.0,
                math.min(940.0, viewport.maxWidth * 1.5),
              );
              final height = switch (_step) {
                _ when auth.needsLogoutRetry => (room - 400).clamp(88.0, sky),
                _Step.welcome => (room - 324).clamp(212.0, sky),
                _Step.preview => (room - 414).clamp(200.0, sky * .92),
                _Step.verify when keyboardOpen => 64.0,
                _Step.verify =>
                  (room - (_appleSignInAvailable ? 514 : 450)).clamp(
                    144.0,
                    sky * .8,
                  ),
              };
              return SingleChildScrollView(
                key: ValueKey(_step),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _hero(height, top, keyboardOpen, auth),
                    SafeArea(
                      top: false,
                      minimum: const EdgeInsets.symmetric(
                        horizontal: 22,
                        vertical: 12,
                      ),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 432),
                          child: _actions(context, auth),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _hero(double height, double top, bool keyboardOpen, AuthState auth) {
    final size = math.min(
      height * .73,
      math.min(MediaQuery.sizeOf(context).width * .68, 364.0),
    );
    final preview =
        _step == _Step.preview || _step == _Step.verify && _fromPreview;
    return SizedBox(
      height: height + top,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (!keyboardOpen) ...[
            const CompanionBackdrop(away: false, place: 'courtyard'),
            Positioned(
              left: 0,
              right: 0,
              bottom: height * .09,
              child: Center(
                child: TweenAnimationBuilder<double>(
                  key: ValueKey(preview ? _coat : 'welcome'),
                  tween: Tween(begin: .90, end: 1),
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 440),
                  curve: Curves.easeOutBack,
                  builder: (_, value, child) => Transform.scale(
                    scale: value,
                    alignment: Alignment.bottomCenter,
                    child: child,
                  ),
                  child: Piglet(
                    size: size,
                    coat: preview ? _coat : 'rose',
                    animate: false,
                  ),
                ),
              ),
            ),
            const Positioned(
              bottom: -1,
              left: 0,
              right: 0,
              height: 24,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: PersonalPalette.surface,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
                ),
              ),
            ),
          ],
          if (_step != _Step.welcome)
            Positioned(
              top: top + 8,
              left: 16,
              child: IconButton.filledTonal(
                tooltip: '返回',
                style: IconButton.styleFrom(
                  minimumSize: const Size.square(48),
                  backgroundColor: PersonalPalette.surface,
                  foregroundColor: PersonalPalette.ink,
                ),
                onPressed: auth.isLoading ? null : _back,
                icon: const Icon(Icons.arrow_back_rounded),
              ),
            ),
        ],
      ),
    );
  }

  Widget _actions(BuildContext context, AuthState auth) {
    final (title, subtitle) = switch (_step) {
      _Step.welcome => ('拾星小宠', '做一件小事，陪它去看世界。'),
      _Step.preview => ('喜欢哪种颜色？', '先看一眼，以后还能换。'),
      _Step.verify when _fromPreview => ('和小猪见面吧', '验证后再领养，已有小猪会自动回来。'),
      _Step.verify => ('欢迎回来', '用原来的账号登录，找回小猪和进度。'),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              height: 1.25,
              fontSize: _step == _Step.welcome ? 34 : 26,
              fontWeight: FontWeight.w900,
              color: PersonalPalette.ink,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          subtitle,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 16,
            height: 1.5,
            color: PersonalPalette.muted,
          ),
        ),
        const SizedBox(height: 24),
        if (auth.needsLogoutRetry)
          _logoutWarning(auth)
        else if (auth.isClearingCredentials)
          const Text('正在确认本机退出…', textAlign: TextAlign.center)
        else if (_step == _Step.verify)
          _loginPanel(auth)
        else ...[
          if (_step == _Step.preview) ...[
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 12,
              runSpacing: 8,
              children: [
                for (final entry in _coats.entries) _swatch(entry.key),
              ],
            ),
            const SizedBox(height: 20),
          ],
          FilledButton(
            onPressed: _step == _Step.preview
                ? () => _verify(preview: true)
                : () => setState(() => _step = _Step.preview),
            style: FilledButton.styleFrom(
              minimumSize: const Size(48, 56),
              backgroundColor: PersonalPalette.pine,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
              textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
                fontSize: 18,
              ),
            ),
            child: Text(
              _step == _Step.preview ? '选${_coats[_coat]!.$1}，继续' : '认识我的小猪',
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () => _verify(preview: false),
            child: Text(
              _step == _Step.welcome ? '已有账号，登录' : '我已有小猪',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
          ),
        ],
        Wrap(
          alignment: WrapAlignment.center,
          children: [
            TextButton(
              onPressed: () => SupportLinks.openTerms(context),
              child: const Text(
                '用户协议',
                style: TextStyle(color: PersonalPalette.muted),
              ),
            ),
            TextButton(
              onPressed: () => SupportLinks.openPrivacy(context),
              child: const Text(
                '隐私政策',
                style: TextStyle(color: PersonalPalette.muted),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _logoutWarning(AuthState auth) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: PersonalPalette.blush,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          children: [
            Semantics(
              liveRegion: true,
              child: const Text(
                '本机退出未完成，请重试',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: Color(0xff99382e),
                ),
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              '重启应用不一定能退出。确认退出前，请不要把设备交给他人。',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 10),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              children: [
                FilledButton(
                  onPressed: auth.isClearingCredentials
                      ? null
                      : ref.read(authProvider.notifier).logout,
                  child: Text(auth.isClearingCredentials ? '正在退出…' : '重试退出'),
                ),
                TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (dialog) => AlertDialog(
                      scrollable: true,
                      title: const Text('如何安全退出'),
                      content: const SelectableText(
                        '请先自己保管设备，稍后再点「重试退出」。如果仍然失败，请联系 ${SupportLinks.supportEmail}。请勿发送验证码。',
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(dialog),
                          child: const Text('知道了'),
                        ),
                      ],
                    ),
                  ),
                  child: const Text('获取帮助'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _swatch(String coat) {
    final (label, color) = _coats[coat]!;
    final selected = coat == _coat;
    return Semantics(
      selected: selected,
      child: TextButton(
        style: TextButton.styleFrom(
          foregroundColor: selected
              ? PersonalPalette.pine
              : PersonalPalette.ink,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
        onPressed: () => setState(() => _coat = coat),
        child: Column(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected ? PersonalPalette.pine : PersonalPalette.line,
                  width: selected ? 3 : 1,
                ),
              ),
              padding: const EdgeInsets.all(3),
              child: DecoratedBox(
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                child: selected
                    ? const Icon(
                        Icons.check_rounded,
                        color: PersonalPalette.ink,
                      )
                    : null,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
  }

  Widget _loginPanel(AuthState auth) {
    final error = _localError ?? (_hideAuthErrorAfterEdit ? null : auth.error);
    final notice = error ?? _localNotice;
    final codeField = TextFormField(
      controller: _codeController,
      enabled: !auth.isLoading,
      keyboardType: TextInputType.number,
      autofillHints: const [AutofillHints.oneTimeCode],
      textInputAction: TextInputAction.done,
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(8),
      ],
      decoration: const InputDecoration(labelText: '短信验证码'),
      onFieldSubmitted: (_) {
        if (!auth.isLoading) _login();
      },
    );
    final sendButton = OutlinedButton(
      key: LoginScreen.sendCodeButtonKey,
      style: OutlinedButton.styleFrom(
        foregroundColor: PersonalPalette.pine,
        minimumSize: const Size(48, 52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        side: const BorderSide(color: PersonalPalette.line),
      ),
      onPressed: !_isSendingCode && _resendSeconds == 0 && !auth.isLoading
          ? _sendCode
          : null,
      child: Text(_sendCodeLabel),
    );
    return KeyedSubtree(
      key: LoginScreen.panelKey,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: AutofillGroup(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                controller: _phoneController,
                enabled: !auth.isLoading,
                keyboardType: TextInputType.phone,
                textInputAction: TextInputAction.next,
                autofillHints: const [AutofillHints.telephoneNumber],
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(11),
                ],
                decoration: const InputDecoration(labelText: '手机号'),
              ),
              const SizedBox(height: 12),
              LayoutBuilder(
                builder: (context, constraints) {
                  final stacked =
                      constraints.maxWidth < 270 ||
                      MediaQuery.textScalerOf(context).scale(16) > 21;
                  if (stacked) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        codeField,
                        const SizedBox(height: 8),
                        sendButton,
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(child: codeField),
                      const SizedBox(width: 8),
                      sendButton,
                    ],
                  );
                },
              ),
              if (notice != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      notice,
                      style: TextStyle(
                        fontSize: 13,
                        color: error != null
                            ? const Color(0xff99382e)
                            : PersonalPalette.pine,
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 16),
              FilledButton(
                key: LoginScreen.submitButtonKey,
                style: FilledButton.styleFrom(
                  backgroundColor: PersonalPalette.pine,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(48, 52),
                ),
                onPressed: auth.isLoading ? null : _login,
                child: Text(auth.isLoading ? '登录中' : '验证登录'),
              ),
              if (_appleSignInAvailable) ...[
                const SizedBox(height: 10),
                FilledButton.icon(
                  key: LoginScreen.appleButtonKey,
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.black,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(48, 52),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    textStyle: const TextStyle(
                      fontFamily: '.SF Pro Text',
                      fontFamilyFallback: ['PingFang SC', 'sans-serif'],
                      fontSize: 19,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onPressed: auth.isLoading ? null : _loginWithApple,
                  icon: CustomPaint(
                    size: const Size(28, 28),
                    painter: AppleLogoPainter(color: Colors.white),
                  ),
                  label: const Text('使用 Apple 登录', textAlign: TextAlign.center),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  String get _sendCodeLabel {
    if (_isSendingCode) {
      return '\u53d1\u9001\u4e2d';
    }
    if (_resendSeconds > 0) {
      return '${_resendSeconds}s';
    }
    return _cooldowns.containsKey(_phone)
        ? '\u91cd\u65b0\u53d1\u9001'
        : '\u83b7\u53d6\u9a8c\u8bc1\u7801';
  }
}
