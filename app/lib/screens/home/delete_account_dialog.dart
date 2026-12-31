import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../widgets/app_modal_shell.dart';
import '../../widgets/pickstarpet_button.dart';
import '../../widgets/pickstarpet_text_field.dart';
import '../personal/personal_paper_dialog.dart';
import '../personal/personal_theme.dart';

const String _deleteFrameAsset = 'assets/images/ui/setup/frame.webp';

const double _deleteDialogDesignWidth = 441;
const double _deleteDialogDesignHeight = 700;
const double _deleteFrameSourceWidth = 1024;
const double _deleteFrameSourceHeight = 1536;
const double _deleteFrameCropLeft = 53;
const double _deleteFrameCropTop = 118;
const double _deleteFrameCropWidth = 946;
const double _deleteFrameCropHeight = 1159;
const double _deleteFrameDrawWidth =
    _deleteDialogDesignWidth * _deleteFrameSourceWidth / _deleteFrameCropWidth;
const double _deleteFrameDrawHeight =
    _deleteDialogDesignHeight *
    _deleteFrameSourceHeight /
    _deleteFrameCropHeight;
const double _deleteFrameDrawLeft =
    -_deleteFrameCropLeft * _deleteDialogDesignWidth / _deleteFrameCropWidth;
const double _deleteFrameDrawTop =
    -_deleteFrameCropTop * _deleteDialogDesignHeight / _deleteFrameCropHeight;

const Color _deleteTextColor = Color(0xFF30251D);
const Color _deleteMutedColor = Color(0xFF6F563D);
const Color _deleteDangerColor = Color(0xFFB54A3A);

const AppModalLayout _deleteDialogLayout = AppModalLayout(
  mobileWidthFactor: 1.0,
  mobileMaxWidth: 430,
  mobileHeightFactor: 0.92,
  mobileMaxHeight: 760,
  tabletWidthFactor: 0.46,
  tabletMaxWidth: 540,
  tabletHeightFactor: 0.86,
  tabletMaxHeight: 820,
  contentAspectRatio: _deleteDialogDesignWidth / _deleteDialogDesignHeight,
);

const List<String> _deleteRiskLines = [
  '删除后将无法再登录该账号。',
  '个人伙伴、目标、旅行和心情记录将被删除，无法恢复。',
  '你创建的家庭、儿童档案、宠物和任务也会删除。有独立账号的成员会保留自己的个人空间。',
  '如有自动续费，请在应用商店管理订阅。',
  '核对专属 ID 后，还需使用当前账号验证身份。',
];

/// Settings-style wood panel to confirm account deletion by public ID.
///
/// Returns `true` when the user confirms with a matching ID and the
/// app may proceed to identity verification; `false` when cancelled.
Future<bool> showDeleteAccountDialog(
  BuildContext context, {
  required String expectedPublicId,
  bool useRootNavigator = true,
  bool personal = false,
}) async {
  Widget panel(BuildContext dialogContext) => _DeleteAccountDialogPanel(
    expectedPublicId: expectedPublicId.trim(),
    personal: personal,
    onCancel: () => Navigator.of(dialogContext).pop(false),
    onConfirmed: () => Navigator.of(dialogContext).pop(true),
  );
  if (personal) {
    return await showDialog<bool>(
          context: context,
          useRootNavigator: useRootNavigator,
          builder: panel,
        ) ==
        true;
  }
  final result = await showAppModalDialog<bool>(
    context: context,
    useRootNavigator: useRootNavigator,
    barrierLabel: 'delete_account_dialog',
    blurSigma: 6,
    barrierTint: PickStarPetDialogTheme.barrierTint,
    beginScale: 0.96,
    beginYOffset: 16,
    pageBuilder: panel,
  );
  return result == true;
}

class _DeleteAccountDialogPanel extends StatefulWidget {
  const _DeleteAccountDialogPanel({
    required this.expectedPublicId,
    required this.personal,
    required this.onCancel,
    required this.onConfirmed,
  });

  final String expectedPublicId;
  final bool personal;
  final VoidCallback onCancel;
  final VoidCallback onConfirmed;

  @override
  State<_DeleteAccountDialogPanel> createState() =>
      _DeleteAccountDialogPanelState();
}

class _DeleteAccountDialogPanelState extends State<_DeleteAccountDialogPanel> {
  late final TextEditingController _idController;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _idController = TextEditingController();
  }

  @override
  void dispose() {
    _idController.dispose();
    super.dispose();
  }

  bool _matchesExpected(String raw) {
    final expected = widget.expectedPublicId.trim().toUpperCase();
    final input = raw.trim().toUpperCase();
    if (expected.isEmpty || input.isEmpty) {
      return false;
    }
    return input == expected;
  }

  void _handleConfirm() {
    final input = _idController.text;
    if (widget.expectedPublicId.trim().isEmpty) {
      setState(() {
        _errorText = '暂未获取到专属 ID，请稍后重试或联系客服';
      });
      return;
    }

    if (!_matchesExpected(input)) {
      setState(() {
        _errorText = '专属 ID 不正确，请核对后再试';
      });
      return;
    }

    widget.onConfirmed();
  }

  String get _idHelp => widget.expectedPublicId.isEmpty
      ? '可在「编辑资料」中查看专属 ID'
      : '当前专属 ID 为 ${widget.expectedPublicId}';

  List<TextInputFormatter> get _idFormatters => [
    FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9]')),
    _UpperCaseTextFormatter(),
  ];

  Widget _paperPanel(BuildContext context) {
    final theme = Theme.of(context);
    return PersonalPaperDialog(
      title: '删除账号',
      actions: [
        TextButton(onPressed: widget.onCancel, child: const Text('取消')),
        FilledButton(
          onPressed: _handleConfirm,
          style: FilledButton.styleFrom(
            backgroundColor: theme.colorScheme.error,
            foregroundColor: theme.colorScheme.onError,
          ),
          child: const Text('确定'),
        ),
      ],
      children: [
        Text(
          '删除账号前请仔细阅读以下风险：',
          style: theme.textTheme.titleSmall?.copyWith(
            color: theme.colorScheme.error,
          ),
        ),
        const SizedBox(height: 8),
        for (final line in _deleteRiskLines)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              line,
              style: theme.textTheme.bodyMedium?.copyWith(height: 1.45),
            ),
          ),
        const SizedBox(height: 12),
        Text('请输入你的专属 ID 以确认删除', style: theme.textTheme.titleSmall),
        const SizedBox(height: 4),
        Text(
          _idHelp,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: PersonalSurfaces.of(context).muted,
          ),
        ),
        const SizedBox(height: 10),
        TextFormField(
          controller: _idController,
          maxLength: 16,
          inputFormatters: _idFormatters,
          textInputAction: TextInputAction.done,
          decoration: personalFieldDecoration(
            context,
            hintText: '请输入专属 ID',
          ).copyWith(errorText: _errorText, errorMaxLines: 3, counterText: ''),
          onFieldSubmitted: (_) => _handleConfirm(),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.personal) return _paperPanel(context);
    return AppModalShell(
      layout: _deleteDialogLayout,
      minimumSafeArea: PickStarPetDialogGutter.mediumInsets,
      clipChild: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxWidth = constraints.maxWidth.isFinite
              ? constraints.maxWidth
              : _deleteDialogDesignWidth;
          final maxHeight = constraints.maxHeight.isFinite
              ? constraints.maxHeight
              : _deleteDialogDesignHeight;
          final aspect = _deleteDialogDesignWidth / _deleteDialogDesignHeight;
          final panelWidth = math.min(maxWidth, maxHeight * aspect);
          final panelHeight = panelWidth / aspect;

          return Center(
            child: SizedBox(
              width: panelWidth,
              height: panelHeight,
              child: FittedBox(
                fit: BoxFit.contain,
                child: SizedBox(
                  width: _deleteDialogDesignWidth,
                  height: _deleteDialogDesignHeight,
                  child: Stack(
                    clipBehavior: Clip.hardEdge,
                    children: [
                      const Positioned.fill(child: _DeletePanelFrame()),
                      Positioned(
                        left: 36,
                        top: 40,
                        right: 36,
                        bottom: 36,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const Text(
                              '删除账号',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: _deleteTextColor,
                                fontFamily: 'PickStarPetFont',
                                fontSize: 30,
                                fontWeight: FontWeight.w900,
                                height: 1.05,
                              ),
                            ),
                            const SizedBox(height: 14),
                            Expanded(
                              child: SingleChildScrollView(
                                physics: const BouncingScrollPhysics(),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    const Text(
                                      '删除账号前请仔细阅读以下风险：',
                                      style: TextStyle(
                                        color: _deleteDangerColor,
                                        fontFamily: 'PickStarPetFont',
                                        fontSize: 16,
                                        fontWeight: FontWeight.w900,
                                        height: 1.35,
                                      ),
                                    ),
                                    const SizedBox(height: 10),
                                    for (final line in _deleteRiskLines) ...[
                                      _RiskLine(text: line),
                                      const SizedBox(height: 8),
                                    ],
                                    const SizedBox(height: 12),
                                    const Text(
                                      '请输入你的专属 ID 以确认删除',
                                      style: TextStyle(
                                        color: _deleteTextColor,
                                        fontFamily: 'PickStarPetFont',
                                        fontSize: 16,
                                        fontWeight: FontWeight.w900,
                                        height: 1.3,
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      _idHelp,
                                      style: const TextStyle(
                                        color: _deleteMutedColor,
                                        fontFamily: 'PickStarPetFont',
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                        height: 1.3,
                                      ),
                                    ),
                                    const SizedBox(height: 10),
                                    PickStarPetTextField(
                                      controller: _idController,
                                      hintText: '请输入专属 ID',
                                      height: 58,
                                      textInputAction: TextInputAction.done,
                                      keyboardType: TextInputType.text,
                                      maxLength: 16,
                                      inputFormatters: _idFormatters,
                                      onFieldSubmitted: (_) {
                                        _handleConfirm();
                                      },
                                    ),
                                    if (_errorText != null) ...[
                                      const SizedBox(height: 8),
                                      Text(
                                        _errorText!,
                                        style: const TextStyle(
                                          color: _deleteDangerColor,
                                          fontFamily: 'PickStarPetFont',
                                          fontSize: 14,
                                          fontWeight: FontWeight.w800,
                                          height: 1.3,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 14),
                            Row(
                              children: [
                                Expanded(
                                  child: PickStarPetButton(
                                    label: '取消',
                                    variant: PickStarPetButtonVariant.secondary,
                                    height: 52,
                                    onPressed: widget.onCancel,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: PickStarPetButton(
                                    label: '确定',
                                    height: 52,
                                    onPressed: _handleConfirm,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _RiskLine extends StatelessWidget {
  const _RiskLine({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 6),
          child: Icon(
            Icons.warning_amber_rounded,
            size: 16,
            color: _deleteDangerColor,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              color: _deleteMutedColor,
              fontFamily: 'PickStarPetFont',
              fontSize: 14,
              fontWeight: FontWeight.w700,
              height: 1.4,
            ),
          ),
        ),
      ],
    );
  }
}

class _DeletePanelFrame extends StatelessWidget {
  const _DeletePanelFrame();

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: Stack(
        clipBehavior: Clip.hardEdge,
        children: [
          Positioned(
            left: _deleteFrameDrawLeft,
            top: _deleteFrameDrawTop,
            width: _deleteFrameDrawWidth,
            height: _deleteFrameDrawHeight,
            child: Image.asset(
              _deleteFrameAsset,
              fit: BoxFit.fill,
              filterQuality: FilterQuality.high,
            ),
          ),
        ],
      ),
    );
  }
}

class _UpperCaseTextFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    return newValue.copyWith(
      text: newValue.text.toUpperCase(),
      selection: newValue.selection,
    );
  }
}
