import 'package:flutter/material.dart';

import '../../../widgets/app_modal_shell.dart';
import '../../../widgets/pickstarpet_button.dart';
import '../../../widgets/source_scaled_rrect_border.dart';
import '../widgets/family_sprite_slice.dart';

const String _deleteMemberDialogAsset =
    'assets/images/ui/sprites/delete_member_dialog_sprites.webp';
const Size _deleteMemberDialogSheetSize = Size(1536, 1024);

const Rect _deleteMemberTrashRegion = Rect.fromLTWH(99, 698, 110, 115);
const Rect _deleteMemberIllustrationRegion = Rect.fromLTWH(284, 818, 211, 134);

const String _deleteMemberTaskPanelAsset = 'assets/images/ui/task/33.webp';
const double _deleteMemberTaskPanelSourceWidth = 1149;
const double _deleteMemberTaskPanelSourceHeight = 1369;
const double _deleteMemberTaskPanelVisibleLeftInset = 48;
const double _deleteMemberTaskPanelVisibleRightInset = 51;
const Color _deleteMemberTaskPanelBorderColor = Color(0xFF6A3D20);
const String _deleteMemberFontFamily = 'PickStarPetFont';
const Color _deleteMemberTextColor = Color(0xFF4D3322);

const double _dialogDesignWidth = _deleteMemberTaskPanelSourceWidth;
const double _dialogDesignHeight = _deleteMemberTaskPanelSourceHeight;

const AppModalLayout _deleteMemberDialogLayout = AppModalLayout(
  mobileWidthFactor: 1.0,
  mobileMaxWidth: 430,
  mobileHeightFactor: 0.76,
  mobileMaxHeight: 560,
  tabletWidthFactor: 0.48,
  tabletMaxWidth: 430,
  tabletHeightFactor: 0.78,
  tabletMaxHeight: 620,
  contentAspectRatio: _dialogDesignWidth / _dialogDesignHeight,
);

const AppModalVisibleFrame _deleteMemberDialogVisibleFrame =
    AppModalVisibleFrame(
      sourceWidth: _deleteMemberTaskPanelSourceWidth,
      leftInset: _deleteMemberTaskPanelVisibleLeftInset,
      rightInset: _deleteMemberTaskPanelVisibleRightInset,
    );

Future<bool> showDeleteMemberDialog(
  BuildContext context, {
  required String memberName,
  bool? familyProfile,
  bool useRootNavigator = true,
}) async {
  final result = await showAppModalDialog<bool>(
    context: context,
    useRootNavigator: useRootNavigator,
    barrierLabel: '取消移除成员',
    blurSigma: 6,
    barrierTint: const Color(0x5C4D3523),
    beginScale: 0.96,
    beginYOffset: 16,
    pageBuilder: (dialogContext) {
      return _DeleteMemberDialog(
        memberName: memberName,
        familyProfile: familyProfile,
        onCancel: () => Navigator.of(dialogContext).pop(false),
        onDelete: () => Navigator.of(dialogContext).pop(true),
      );
    },
  );

  return result ?? false;
}

class _DeleteMemberDialog extends StatelessWidget {
  const _DeleteMemberDialog({
    required this.memberName,
    required this.familyProfile,
    required this.onCancel,
    required this.onDelete,
  });

  final String memberName;
  final bool? familyProfile;
  final VoidCallback onCancel;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return AppModalShell(
      layout: _deleteMemberDialogLayout,
      minimumSafeArea: PickStarPetDialogGutter.mediumInsets,
      visibleFrame: _deleteMemberDialogVisibleFrame,
      clipChild: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final compact =
              constraints.maxHeight < 360 ||
              MediaQuery.textScalerOf(context).scale(15) > 20;
          final action = familyProfile == true ? '删除' : '移除';
          final explanation = switch (familyProfile) {
            true => '这个孩子的档案、家庭宠物、积分和任务记录会一起删除，无法恢复。',
            false => '该成员会离开家庭，家庭宠物和积分会清除。独立账号和个人空间保留。',
            null => '家庭宠物和积分会清除。无独立登录的孩子档案和任务记录也会删除。独立账号和个人空间保留。',
          };
          final buttonWidth = (width * .37).clamp(60.0, 142.0);
          final buttonHeight = (width * .14).clamp(48.0, 56.0);

          return Stack(
            fit: StackFit.expand,
            children: [
              const _DeleteMemberTaskPanelBackground(),
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: width * .10,
                  vertical: constraints.maxHeight * .08,
                ),
                child: Column(
                  children: [
                    Expanded(
                      child: Center(
                        child: SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (!compact) ...[
                                SizedBox.square(
                                  dimension: width * .15,
                                  child: const FamilySpriteSlice(
                                    assetPath: _deleteMemberDialogAsset,
                                    sheetSize: _deleteMemberDialogSheetSize,
                                    region: _deleteMemberTrashRegion,
                                    fit: BoxFit.contain,
                                    sampleInset: 0,
                                  ),
                                ),
                                const SizedBox(height: 8),
                              ],
                              Semantics(
                                header: true,
                                child: Text(
                                  '$action成员',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: _deleteMemberTextColor,
                                    fontFamily: _deleteMemberFontFamily,
                                    fontSize: 22,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 10),
                              Text(
                                '确认$action「$memberName」吗？',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: _deleteMemberTextColor,
                                  fontFamily: _deleteMemberFontFamily,
                                  fontSize: 17,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                explanation,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: Color(0xff674731),
                                  fontSize: 15,
                                  height: 1.4,
                                ),
                              ),
                              if (!compact && constraints.maxHeight > 440)
                                SizedBox(
                                  height: width * .16,
                                  width: width * .3,
                                  child: const FamilySpriteSlice(
                                    assetPath: _deleteMemberDialogAsset,
                                    sheetSize: _deleteMemberDialogSheetSize,
                                    region: _deleteMemberIllustrationRegion,
                                    fit: BoxFit.contain,
                                    sampleInset: 0,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        PickStarPetButton(
                          label: '取消',
                          variant: PickStarPetButtonVariant.secondary,
                          width: buttonWidth,
                          height: buttonHeight,
                          onPressed: onCancel,
                        ),
                        PickStarPetButton(
                          label: action,
                          width: buttonWidth,
                          height: buttonHeight,
                          onPressed: onDelete,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _DeleteMemberTaskPanelBackground extends StatelessWidget {
  const _DeleteMemberTaskPanelBackground();

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: const [
        Image(
          image: AssetImage(_deleteMemberTaskPanelAsset),
          fit: BoxFit.fill,
          filterQuality: FilterQuality.high,
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: SourceScaledRRectBorder(
              sourceSize: Size(1149, 1369),
              sourceRect: Rect.fromLTRB(48, 43, 1098, 1315),
              sourceRadius: Radius.elliptical(58, 64),
              color: _deleteMemberTaskPanelBorderColor,
              strokeWidth: 2.4,
            ),
          ),
        ),
      ],
    );
  }
}
