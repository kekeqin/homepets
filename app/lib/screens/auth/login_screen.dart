import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

import '../../core/support_links.dart';
import '../../providers/auth_provider.dart';
import '../personal/companion_scene.dart';
import '../personal/personal_theme.dart';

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
  final _phoneController = TextEditingController();
  final _codeController = TextEditingController();
  Timer? _resendTimer;
  String? _localError;
  String? _localNotice;
  bool _hideAuthErrorAfterEdit = false;
  bool _isSendingCode = false;
  bool _hasSentCode = false;
  bool _appleSignInAvailable = false;
  int _resendSeconds = 0;

  @override
  void initState() {
    super.initState();
    _phoneController.addListener(_handleInputChanged);
    _codeController.addListener(_handleInputChanged);
    _loadAppleSignInAvailability();
  }

  @override
  void dispose() {
    _resendTimer?.cancel();
    _phoneController.removeListener(_handleInputChanged);
    _codeController.removeListener(_handleInputChanged);
    _phoneController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  void _handleInputChanged() {
    if (_localError == null &&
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
    final phoneError = _phoneErrorMessage();
    if (phoneError != null) {
      setState(() {
        _localError = phoneError;
        _localNotice = null;
        _hideAuthErrorAfterEdit = false;
      });
      return;
    }

    setState(() {
      _localError = null;
      _localNotice = null;
      _hideAuthErrorAfterEdit = false;
      _isSendingCode = true;
    });
    FocusScope.of(context).unfocus();

    final sentTo = _phoneController.text.trim();
    final sendResult = await ref
        .read(authProvider.notifier)
        .sendSmsCode(sentTo);
    if (!mounted) {
      return;
    }

    final devCode = sendResult?.devCode;
    if (devCode != null) {
      _codeController.text = devCode;
    }

    setState(() {
      _isSendingCode = false;
      _localNotice = devCode != null
          ? '开发验证码：$devCode'
          : sendResult == null
          ? null
          : '验证码已发送到尾号 ${sentTo.substring(7)} 的手机';
      _hideAuthErrorAfterEdit = false;
    });

    if (sendResult != null) {
      _startCountdown(sendResult.cooldownSeconds);
    }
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

  void _startCountdown(int seconds) {
    _resendTimer?.cancel();
    if (seconds <= 0) {
      setState(() {
        _hasSentCode = true;
        _resendSeconds = 0;
      });
      return;
    }

    setState(() {
      _hasSentCode = true;
      _resendSeconds = seconds;
    });
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_resendSeconds <= 1) {
        timer.cancel();
        setState(() => _resendSeconds = 0);
        return;
      }
      setState(() => _resendSeconds--);
    });
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final theme = Theme.of(context);
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final loginTheme = personalTheme(theme);
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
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
      child: Scaffold(
        backgroundColor: PersonalPalette.paper,
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, viewport) {
              final showRoom = !keyboardOpen && viewport.maxHeight > 440;
              return SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: 432,
                      minHeight: viewport.maxHeight,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (showRoom) ...[
                            const ExcludeSemantics(
                              child: TickerMode(
                                enabled: false,
                                child: CompanionScene(
                                  name: '星芽',
                                  interactive: false,
                                ),
                              ),
                            ),
                            const SizedBox(height: 18),
                          ],
                          _loginPanel(auth),
                          const SizedBox(height: 6),
                          Wrap(
                            alignment: WrapAlignment.center,
                            children: [
                              TextButton(
                                onPressed: () =>
                                    SupportLinks.openTerms(context),
                                child: const Text('用户协议'),
                              ),
                              TextButton(
                                onPressed: () =>
                                    SupportLinks.openPrivacy(context),
                                child: const Text('隐私政策'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _loginPanel(AuthState auth) {
    final error = _localError ?? (_hideAuthErrorAfterEdit ? null : auth.error);
    final notice = error ?? _localNotice;
    final theme = Theme.of(context);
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
    return DecoratedBox(
      key: LoginScreen.panelKey,
      decoration: BoxDecoration(
        color: PersonalPalette.surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: PersonalPalette.line),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: AutofillGroup(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Text(
                  '登录拾星小宠',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    color: PersonalPalette.ink,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '用已有账号继续，首次登录后可领养星芽。',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: PersonalPalette.muted,
                ),
              ),
              const SizedBox(height: 20),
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
                      fontFamilyFallback: ['PingFang SC', 'PickStarPetFont'],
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
    return _hasSentCode
        ? '\u91cd\u65b0\u53d1\u9001'
        : '\u83b7\u53d6\u9a8c\u8bc1\u7801';
  }
}
