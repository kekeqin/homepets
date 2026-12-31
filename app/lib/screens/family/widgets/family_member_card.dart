import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../models/pet_artwork.dart';
import '../../../widgets/user_avatar.dart';
import '../models/family_member_view_data.dart';
import 'family_sprite_slice.dart';

class FamilyMemberCard extends StatelessWidget {
  const FamilyMemberCard({
    super.key,
    required this.member,
    this.showMemberId = false,
    this.displaySlot,
    this.petAvatarAssetPath,
    this.onPetTap,
    this.onMissingPetTap,
    this.onAvatarEditTap,
    this.avatarEditBusy = false,
    this.onLongPress,
  });

  final FamilyMemberViewData member;
  final bool showMemberId;

  static String shortName(String name) {
    final characters = name.characters;
    return characters.length > 8
        ? '${characters.take(6).toString().trimRight()}…'
        : name;
  }

  final int? displaySlot;
  final String? petAvatarAssetPath;
  final VoidCallback? onPetTap;
  final VoidCallback? onMissingPetTap;
  final VoidCallback? onAvatarEditTap;
  final bool avatarEditBusy;
  final VoidCallback? onLongPress;

  int get _fallbackProgressPoints {
    if (member.points <= 0) {
      return 0;
    }

    final remainder = member.points % 60;
    return remainder == 0 ? 60 : remainder;
  }

  double get _progressValue {
    final pet = member.pet;
    if (pet != null) {
      final levelThreshold = pet.levelThreshold;
      if (levelThreshold == null || levelThreshold == 0) {
        return 1.0;
      }
      return pet.progress.clamp(0.0, 1.0);
    }

    if (member.petType == null) {
      return member.points > 0 ? 0.16 : 0.06;
    }

    if (member.points <= 0) {
      return 0.14;
    }

    return (_fallbackProgressPoints / 60).clamp(0.0, 1.0);
  }

  String? get _petPreviewAssetPath {
    if (petAvatarAssetPath != null) {
      return petAvatarAssetPath;
    }

    final pet = member.pet;
    final petType = pet?.petType ?? member.petType;
    if (petType == null) {
      return null;
    }

    final seed = pet?.id ?? member.petId ?? member.id;
    final level = pet?.level ?? 1;
    return defaultGrowthPetDetailAvatarAssetPath(petType, level, seed);
  }

  String get _petTitle {
    final pet = member.pet;
    if (pet != null) {
      return pet.name;
    }

    final petType = member.petType;
    if (petType != null) {
      return '等待${petTypeLabel(petType)}入住';
    }

    return '还没有宠物';
  }

  String get _petLevelLabel {
    final pet = member.pet;
    if (pet != null) {
      return 'Lv.${pet.level}';
    }

    return member.points > 0 ? '成长值' : '待养成';
  }

  String get _portraitAssetPath {
    final normalizedAvatar = normalizedPresetUserAvatarAssetValue(
      member.avatarUrl,
    );
    if (normalizedAvatar != null) {
      return normalizedAvatar;
    }

    final nickname = member.nickname;
    if (nickname.contains('爸') || nickname.contains('爷')) {
      return userDadAvatarAssetPath;
    }
    if (nickname.contains('妈') || nickname.contains('奶')) {
      return userMomAvatarAssetPath;
    }
    if (displaySlot != null) {
      return switch (displaySlot! % 8) {
        0 =>
          member.role == 'admin'
              ? userDadAvatarAssetPath
              : userDefaultAvatarAssetPath,
        1 => userMomAvatarAssetPath,
        2 => userBoyAvatarAssetPath,
        3 => userGirlAvatarAssetPath,
        4 => userDadAvatarAssetPath,
        5 => userMomYellowAvatarAssetPath,
        6 => userBoyGreenAvatarAssetPath,
        _ => userGirlBobAvatarAssetPath,
      };
    }
    return member.role == 'admin'
        ? userDadAvatarAssetPath
        : userDefaultAvatarAssetPath;
  }

  @override
  Widget build(BuildContext context) {
    final name = member.displayName(showId: showMemberId);
    final plateName = showMemberId
        ? member.displayName(showId: true, compact: true)
        : shortName(name);
    final petAction = member.pet == null ? onMissingPetTap : onPetTap;
    return LayoutBuilder(
      builder: (context, constraints) {
        final shortestSide = math.min(
          constraints.maxWidth,
          constraints.maxHeight,
        );
        final scale = (shortestSide / 170).clamp(0.74, 1.16).toDouble();
        final cornerRadius = 18 * scale;
        final padding = EdgeInsets.fromLTRB(
          9 * scale,
          9 * scale,
          9 * scale,
          8 * scale,
        );
        final namePlateHeight = (34 * scale).clamp(28.0, 42.0).toDouble();
        final footerHeight = (52 * scale).clamp(42.0, 64.0).toDouble();
        final petIconSize = (34 * scale).clamp(26.0, 42.0).toDouble();
        final portraitSize = math.min(
          constraints.maxWidth * 0.80,
          (156 * scale).clamp(118.0, 176.0).toDouble(),
        );

        final card = ClipRRect(
          borderRadius: BorderRadius.circular(cornerRadius),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(cornerRadius),
              border: Border.all(color: Colors.black, width: 2.2 * scale),
            ),
            child: Stack(
              children: [
                Padding(
                  padding: padding,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        height: namePlateHeight,
                        child: Semantics(
                          container: true,
                          excludeSemantics: true,
                          label: name,
                          onLongPress: onLongPress,
                          child: name == plateName
                              ? _NamePlate(name: plateName, scale: scale)
                              : Tooltip(
                                  message: name,
                                  excludeFromSemantics: true,
                                  triggerMode: TooltipTriggerMode.tap,
                                  enableFeedback: false,
                                  child: _NamePlate(
                                    name: plateName,
                                    scale: scale,
                                  ),
                                ),
                        ),
                      ),
                      Expanded(
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Positioned.fill(
                              top: -3 * scale,
                              bottom: -16 * scale,
                              child: Semantics(
                                excludeSemantics: true,
                                button: onAvatarEditTap != null,
                                label: onAvatarEditTap == null
                                    ? null
                                    : '更换$name的头像',
                                onTap: avatarEditBusy ? null : onAvatarEditTap,
                                child: _MemberPortraitButton(
                                  member: member,
                                  assetPath: _portraitAssetPath,
                                  busy: avatarEditBusy,
                                  size: portraitSize,
                                  onTap: onAvatarEditTap,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      SizedBox(
                        height: footerHeight,
                        child: Semantics(
                          container: true,
                          excludeSemantics: true,
                          label: member.pet == null
                              ? '$name，$_petTitle'
                              : '$name，$_petTitle，$_petLevelLabel',
                          button: petAction != null,
                          onTap: petAction,
                          child: _PetFooter(
                            memberId: member.id,
                            petAssetPath: _petPreviewAssetPath,
                            petTitle: _petTitle,
                            levelLabel: _petLevelLabel,
                            progressValue: _progressValue,
                            petIconSize: petIconSize,
                            scale: scale,
                            onTap: member.pet != null ? onPetTap : null,
                            onMissingPetTap: member.pet == null
                                ? onMissingPetTap
                                : null,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );

        if (onLongPress == null) {
          return card;
        }

        return GestureDetector(
          excludeFromSemantics: true,
          onLongPress: onLongPress,
          behavior: HitTestBehavior.opaque,
          child: card,
        );
      },
    );
  }
}

class _NamePlate extends StatelessWidget {
  const _NamePlate({required this.name, required this.scale});

  final String name;
  final double scale;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xFFFFFEF6).withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(16 * scale),
        border: Border.all(color: const Color(0xFFF2A12A), width: 1.4 * scale),
      ),
      child: Center(
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: 8 * scale,
            vertical: 3 * scale,
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              name,
              maxLines: 1,
              style: TextStyle(
                color: const Color(0xFF3E230F),
                fontSize: 25 * scale,
                height: 1,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MemberPortraitButton extends StatelessWidget {
  const _MemberPortraitButton({
    required this.member,
    required this.assetPath,
    required this.busy,
    required this.size,
    required this.onTap,
  });

  final FamilyMemberViewData member;
  final String assetPath;
  final bool busy;
  final double size;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final child = Stack(
      fit: StackFit.expand,
      children: [
        Center(
          child: SizedBox.square(
            dimension: size,
            child: _FamilyMemberPortraitAsset(
              assetPath: assetPath,
              errorBuilder: (_, _, _) => UserAvatar(
                nickname: member.nickname,
                avatarValue: member.avatarUrl,
                size: size,
                backgroundColor: const Color(0x00FFFFFF),
                foregroundColor: const Color(0xFF7B5432),
              ),
            ),
          ),
        ),
        if (busy)
          const Center(
            child: SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Color(0xFFA86C35),
              ),
            ),
          ),
      ],
    );

    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: Key('family_member_avatar_edit_button_${member.id}'),
        onTap: busy ? null : onTap,
        borderRadius: BorderRadius.circular(18),
        child: child,
      ),
    );
  }
}

class _FamilyMemberPortraitAsset extends StatelessWidget {
  const _FamilyMemberPortraitAsset({
    required this.assetPath,
    this.errorBuilder,
  });

  final String assetPath;
  final ImageErrorWidgetBuilder? errorBuilder;

  @override
  Widget build(BuildContext context) {
    final transform = _FamilyMemberPortraitTransform.forPath(assetPath);

    return FractionalTranslation(
      translation: transform.offset,
      child: Transform.scale(
        scale: transform.scale,
        child: Image.asset(
          assetPath,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.medium,
          isAntiAlias: true,
          errorBuilder: errorBuilder,
        ),
      ),
    );
  }
}

class _FamilyMemberPortraitTransform {
  const _FamilyMemberPortraitTransform({
    this.offset = Offset.zero,
    this.scale = 1,
  });

  final Offset offset;
  final double scale;

  static _FamilyMemberPortraitTransform forPath(String assetPath) {
    return switch (assetPath.trim()) {
      userDadAvatarAssetPath => const _FamilyMemberPortraitTransform(
        offset: Offset(-0.014, 0.010),
        scale: 1.033,
      ),
      userBoyGreenAvatarAssetPath => const _FamilyMemberPortraitTransform(
        offset: Offset(-0.015, 0.031),
        scale: 1.062,
      ),
      userMomYellowAvatarAssetPath => const _FamilyMemberPortraitTransform(
        offset: Offset(-0.009, 0.025),
        scale: 0.952,
      ),
      userMomAvatarAssetPath => const _FamilyMemberPortraitTransform(
        offset: Offset(-0.014, 0.021),
        scale: 1.029,
      ),
      userBoyAvatarAssetPath => const _FamilyMemberPortraitTransform(
        offset: Offset(-0.017, 0.016),
        scale: 1.083,
      ),
      userDefaultAvatarAssetPath => const _FamilyMemberPortraitTransform(
        offset: Offset(-0.015, 0.022),
        scale: 1.033,
      ),
      userGirlBobAvatarAssetPath => const _FamilyMemberPortraitTransform(
        offset: Offset(0, 0),
        scale: 1,
      ),
      userGirlAvatarAssetPath => const _FamilyMemberPortraitTransform(
        offset: Offset(-0.015, -0.005),
        scale: 1.150,
      ),
      _ => const _FamilyMemberPortraitTransform(),
    };
  }
}

class _PetFooter extends StatelessWidget {
  const _PetFooter({
    required this.memberId,
    required this.petAssetPath,
    required this.petTitle,
    required this.levelLabel,
    required this.progressValue,
    required this.petIconSize,
    required this.scale,
    this.onTap,
    this.onMissingPetTap,
  });

  final int memberId;
  final String? petAssetPath;
  final String petTitle;
  final String levelLabel;
  final double progressValue;
  final double petIconSize;
  final double scale;
  final VoidCallback? onTap;
  final VoidCallback? onMissingPetTap;

  @override
  Widget build(BuildContext context) {
    final content = DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xFFFFFCF3).withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(15 * scale),
        border: Border.all(color: const Color(0xFFF3A52F), width: 1.2 * scale),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          7 * scale,
          5 * scale,
          7 * scale,
          5 * scale,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final iconSize = math.min(
              petIconSize,
              (constraints.maxWidth * 0.30).clamp(20.0, petIconSize),
            );
            final gap = (5 * scale).clamp(2.0, 7.0).toDouble();

            return Row(
              children: [
                _PetPreviewButton(
                  key: Key('family_member_pet_button_$memberId'),
                  assetPath: petAssetPath,
                  size: iconSize,
                  onTap: onTap ?? onMissingPetTap,
                ),
                SizedBox(width: gap),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        height: (16 * scale).clamp(10.0, 19.0).toDouble(),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                petTitle,
                                maxLines: 1,
                                style: TextStyle(
                                  color: const Color(0xFF3F230D),
                                  fontSize: 15 * scale,
                                  height: 1,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                              SizedBox(width: 5 * scale),
                              Text(
                                levelLabel,
                                maxLines: 1,
                                style: TextStyle(
                                  color: const Color(0xFF3F230D),
                                  fontSize: 14 * scale,
                                  height: 1,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      SizedBox(height: 5 * scale),
                      FamilySpriteProgressBar(
                        value: progressValue,
                        height: (10 * scale).clamp(7.0, 12.0).toDouble(),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );

    if (onMissingPetTap == null) {
      return content;
    }

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(15 * scale),
      child: InkWell(
        key: Key('family_member_missing_pet_button_$memberId'),
        onTap: onMissingPetTap,
        borderRadius: BorderRadius.circular(15 * scale),
        child: content,
      ),
    );
  }
}

class _PetPreviewButton extends StatelessWidget {
  const _PetPreviewButton({
    super.key,
    required this.assetPath,
    required this.size,
    this.onTap,
  });

  final String? assetPath;
  final double size;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final child = SizedBox(
      width: size,
      height: size,
      child: assetPath == null
          ? const Icon(Icons.pets_rounded, color: Color(0xFF6E3B10), size: 26)
          : Image.asset(
              assetPath!,
              fit: BoxFit.contain,
              filterQuality: FilterQuality.medium,
              isAntiAlias: true,
            ),
    );

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: child,
      ),
    );
  }
}
