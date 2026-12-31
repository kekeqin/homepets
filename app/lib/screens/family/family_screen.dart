import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' hide FamilyNotifier;
import 'package:go_router/go_router.dart';

import '../../core/api_error_helper.dart';
import '../../models/pet.dart';
import '../../providers/auth_provider.dart';
import '../../providers/family_creation_provider.dart';
import '../../providers/family_provider.dart';
import '../../providers/subscription_provider.dart';
import '../../widgets/app_modal_shell.dart';
import '../../widgets/pickstarpet_button.dart';
import '../../widgets/source_scaled_rrect_border.dart';
import '../member/widgets/member_avatar_picker_sheet.dart';
import '../paywall/paywall_screen.dart';
import '../pet/pet_detail_screen.dart';
import 'dialogs/add_member_flow_dialog.dart';
import 'dialogs/delete_member_dialog.dart';
import 'models/family_member_view_data.dart';
import 'models/family_screen_state.dart';
import 'widgets/family_hint_card.dart';
import 'widgets/family_member_grid.dart';
import 'widgets/family_sprite_slice.dart';

class _FamilyPalette {
  static const pageTop = Color(0xFFFFF0DC);
  static const pageBottom = Color(0xFFF1DDBF);
  static const stageBorder = Color(0xFFE1C7A7);
  static const sectionTop = Color(0xFFFFF7EA);
  static const sectionBottom = Color(0xFFF6E5CC);
  static const sectionLine = Color(0xFFE7D0B1);
  static const text = Color(0xFF684328);
  static const muted = Color(0xFF98745A);
  static const accent = Color(0xFFD99955);
  static const accentDark = Color(0xFFA86C35);
  static const deepBrown = Color(0xFF3F230D);
}

const AppModalVisibleFrame _familyDialogVisibleFrame = AppModalVisibleFrame(
  sourceWidth: 1149,
  leftInset: 48,
  rightInset: 51,
);
const Size _familyPanelSourceSize = Size(1149, 1369);
const Rect _familyPanelOuterBorderRect = Rect.fromLTRB(48, 43, 1098, 1315);
const Radius _familyPanelOuterBorderRadius = Radius.elliptical(58, 64);

/// Give the prior request the prominent action. A fresh ID is an explicit
/// choice because the earlier creation might still be processing.
Future<FamilyCreationChoice?> showFamilyCreationChoice(
  BuildContext context,
  FamilyCreationDraft draft, {
  required bool addingMember,
}) {
  FocusManager.instance.primaryFocus?.unfocus();
  return showAppModalDialog<FamilyCreationChoice>(
    context: context,
    barrierLabel: '返回编辑',
    blurSigma: 5,
    barrierTint: const Color(0x665A3A21),
    pageBuilder: (_) => Consumer(
      builder: (context, ref, _) {
        ref.listen(
          authProvider.select(
            (state) =>
                (state.user?.id, state.user?.familyId, state.user?.isAdmin),
          ),
          (_, _) {
            final route = ModalRoute.of(context);
            if (route != null && route.isActive) {
              Navigator.of(context).removeRoute(route);
            }
          },
        );
        final confirmed = ref.watch(
          familyCreationProvider.select((_) => draft.previousConfirmed),
        );
        final supportsReplay = ref.watch(
          familyProvider.select((family) => family.supportsCreationReplay),
        );
        final review =
            !confirmed && (!draft.previousSupportsReplay || !supportsReplay);
        void close([FamilyCreationChoice? choice]) =>
            Navigator.of(context).pop(choice);
        return AppModalShell(
          layout: const AppModalLayout(
            mobileWidthFactor: 1,
            mobileMaxWidth: 350,
            mobileHeightFactor: .96,
            mobileMaxHeight: 480,
            tabletWidthFactor: .42,
            tabletMaxWidth: 380,
            tabletHeightFactor: .96,
            tabletMaxHeight: 480,
          ),
          minimumSafeArea: PickStarPetDialogGutter.largeInsets,
          borderRadius: PickStarPetDialogTheme.borderRadius,
          gradient: PickStarPetDialogTheme.shellGradient,
          border: Border.all(
            color: PickStarPetDialogTheme.outerBorderColor,
            width: 2.4,
          ),
          boxShadow: PickStarPetDialogTheme.shellShadow,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  confirmed ? '上次提交已确认' : '上次提交待确认',
                  style: const TextStyle(
                    color: _FamilyPalette.deepBrown,
                    fontSize: 20,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  review
                      ? '上次提交可能已保存。请先回清单核对，另建一份可能会重复。'
                      : confirmed
                      ? (addingMember
                            ? '这位家人已经添加。继续可查看结果，另建一份会再添加一位家人。'
                            : '这个任务已经创建。继续可查看结果，另建一份会再创建一个任务。')
                      : (addingMember
                            ? '家人和宠物信息与上次相同。另建一份可能会重复添加。'
                            : '任务名和积分与上次相同。另建一份可能会重复添加。'),
                  style: const TextStyle(
                    color: _FamilyPalette.text,
                    fontSize: 15,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 16),
                PickStarPetButton(
                  label: review ? '回清单核对' : '继续上次提交',
                  onPressed: () => close(
                    review
                        ? FamilyCreationChoice.review
                        : FamilyCreationChoice.resume,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: PickStarPetButton(
                        variant: PickStarPetButtonVariant.secondary,
                        label: '取消',
                        onPressed: close,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: PickStarPetButton(
                        variant: PickStarPetButtonVariant.secondary,
                        label: '另建一份',
                        onPressed: () => close(FamilyCreationChoice.another),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

Future<void> showFamilyDialog(
  BuildContext context, {
  bool useRootNavigator = true,
  Map<int, String> petAvatarAssetPathsById = const <int, String>{},
}) {
  return showAppModalDialog<void>(
    context: context,
    useRootNavigator: useRootNavigator,
    barrierLabel: '关闭家庭相框',
    blurSigma: 7,
    barrierTint: PickStarPetDialogTheme.barrierTint,
    transitionDuration: const Duration(milliseconds: 220),
    beginScale: 0.96,
    beginYOffset: 16,
    pageBuilder: (dialogContext) => FamilyScreen(
      embedded: true,
      petAvatarAssetPathsById: petAvatarAssetPathsById,
      onClose: () => Navigator.of(dialogContext).pop(),
    ),
  );
}

class FamilyScreen extends ConsumerStatefulWidget {
  const FamilyScreen({
    super.key,
    this.embedded = false,
    this.petAvatarAssetPathsById = const <int, String>{},
    this.onClose,
  });

  final bool embedded;
  final Map<int, String> petAvatarAssetPathsById;
  final VoidCallback? onClose;

  @override
  ConsumerState<FamilyScreen> createState() => _FamilyScreenState();
}

class _FamilyScreenState extends ConsumerState<FamilyScreen>
    with SingleTickerProviderStateMixin {
  static const _maxMembers = FamilyMemberGrid.maxDisplayMembers;
  static const _topNoticeDuration = Duration(milliseconds: 1800);
  bool _addingMember = false;
  bool _memberNeedsCheck = false;
  // Preserve the user's page when the panel moves under a progress/error row.
  final _membersPanelKey = GlobalKey();
  int? _focusMemberId;
  int? _updatingAvatarMemberId;
  int? _deletingMemberId;
  int? _selectingPetMemberId;
  bool _didAutoPromptCurrentUserPet = false;
  bool _initialRefreshSucceeded = false;
  bool _paywallDialogVisible = false;
  bool _didPrecacheAddMemberFlowAssets = false;
  OverlayEntry? _topNoticeEntry;

  late final AnimationController _entryController;

  @override
  void initState() {
    super.initState();
    _entryController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 620),
    )..forward();

    _focusMemberId = ref.read(familyCreationProvider).unseenMemberId;
    Future<void>.microtask(() => _loadFamily(reusePending: true));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) _entryController.value = 1;
    if (_didPrecacheAddMemberFlowAssets) {
      return;
    }
    _didPrecacheAddMemberFlowAssets = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      unawaited(precacheAddMemberFlowAssets(context));
    });
  }

  @override
  void dispose() {
    _topNoticeEntry?.remove();
    _topNoticeEntry = null;
    _entryController.dispose();
    super.dispose();
  }

  void _showTopNotice(String message) {
    _topNoticeEntry?.remove();
    _topNoticeEntry = null;

    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
      );
      return;
    }

    final topPadding = MediaQuery.paddingOf(context).top;
    final noticeEntry = OverlayEntry(
      builder: (context) {
        return Positioned(
          top: topPadding + 14,
          left: 16,
          right: 16,
          child: SafeArea(
            bottom: false,
            child: _FamilyTopNoticeCard(message: message),
          ),
        );
      },
    );

    _topNoticeEntry = noticeEntry;
    overlay.insert(noticeEntry);
    Future<void>.delayed(_topNoticeDuration, () {
      if (_topNoticeEntry != noticeEntry) {
        return;
      }
      noticeEntry.remove();
      _topNoticeEntry = null;
    });
  }

  Future<void> _loadFamily({bool reusePending = false}) async {
    if (!mounted) return;
    try {
      await ref
          .read(familyProvider.notifier)
          .loadFamily(reusePending: reusePending);
      if (mounted) {
        _initialRefreshSucceeded = true;
        _memberNeedsCheck = false;
        _maybePromptCurrentUserPetSelection();
      }
    } catch (error) {
      // The provider keeps cached members and exposes a persistent retry state.
      debugPrint('加载家庭信息失败：${error.runtimeType}');
    }
  }

  bool get _isReadOnlyAfterTrial {
    return ref.read(coreMutationBlockedProvider);
  }

  void _showMembershipRequiredPaywall() {
    if (!mounted || _paywallDialogVisible) {
      return;
    }
    unawaited(_openPaywallDialog());
  }

  Future<void> _openPaywallDialog() async {
    _paywallDialogVisible = true;
    try {
      await showPaywallDialog(context);
    } finally {
      _paywallDialogVisible = false;
    }
  }

  bool _memberHasPet(FamilyMemberViewData member) {
    return member.pet != null || member.petId != null || member.petType != null;
  }

  FamilyMemberViewData? _currentUserMemberWithoutPet(
    AuthState authState,
    FamilyScreenState familyState,
  ) {
    final user = authState.user;
    if (user == null ||
        !user.isAdmin ||
        familyState.loading ||
        familyState.errorMessage != null ||
        !familyState.hasFamily) {
      return null;
    }

    for (final member in familyState.members) {
      if (member.id == user.id && !_memberHasPet(member)) {
        return member;
      }
    }
    return null;
  }

  void _maybePromptCurrentUserPetSelection() {
    if (!mounted ||
        !_initialRefreshSucceeded ||
        _isReadOnlyAfterTrial ||
        _didAutoPromptCurrentUserPet ||
        _selectingPetMemberId != null) {
      return;
    }
    final member = _currentUserMemberWithoutPet(
      ref.read(authProvider),
      ref.read(familyProvider),
    );
    if (member == null) {
      return;
    }

    final generation = _generation;
    _didAutoPromptCurrentUserPet = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_isCurrent(generation) || _selectingPetMemberId != null) {
        return;
      }
      _onMissingPetTap(ref.read(authProvider), member, autoPrompt: true);
    });
  }

  void _handleLeadingAction() {
    if (widget.embedded) {
      final onClose = widget.onClose;
      if (onClose != null) {
        onClose();
        return;
      }
      Navigator.of(context).maybePop();
      return;
    }

    context.go('/home');
  }

  String _familyTitle(String familyName) {
    final trimmed = familyName.trim();
    return trimmed.isEmpty ? '家庭小屋' : trimmed;
  }

  int _petCount(List<FamilyMemberViewData> members) {
    return members.where((member) => member.petType != null).length;
  }

  Future<void> _openPetDetail(Pet pet, String? avatarAssetPath) async {
    await showPetDetailDialog(
      context,
      pet: pet,
      avatarAssetPath: avatarAssetPath,
    );
  }

  int get _generation => ref.read(familyProvider.notifier).generation;
  bool _isCurrent(int generation) => mounted && generation == _generation;

  bool _canEditAvatarForMember(AuthState auth, FamilyMemberViewData member) =>
      auth.user?.id == member.id || auth.user?.isAdmin == true;

  bool _canDeleteMember(AuthState auth, FamilyMemberViewData member) =>
      auth.user?.isAdmin == true && auth.user?.id != member.id;

  // A dialog may outlive a family switch, even a switch back to the same ID.
  Future<void> _saveMemberChange(
    int generation, {
    required ValueChanged<bool> setBusy,
    required Future<String> Function(FamilyNotifier) save,
    String? failure,
    bool refreshProfile = false,
  }) async {
    if (failure == null &&
        (!_isCurrent(generation) ||
            ref.read(authProvider).user?.isAdmin != true)) {
      throw StateError('家庭或管理权限已变化，请重新操作');
    }
    if (!_isCurrent(generation)) return;
    setState(() => setBusy(true));
    try {
      final message = await save(ref.read(familyProvider.notifier));
      if (!_isCurrent(generation)) return;
      if (refreshProfile) await ref.read(authProvider.notifier).refreshUser();
      if (!_isCurrent(generation)) return;
      final synced = ref.read(familyProvider).errorMessage == null;
      _showTopNotice(synced ? message : '$message，家庭资料暂未同步，请下拉刷新');
    } catch (error) {
      // The creation session outlives this route. Even if navigation has
      // disposed the editor, it must still learn of a missing receipt.
      if (failure == null) rethrow;
      if (mounted && generation == _generation) {
        showFriendlyApiErrorSnackBar(context, error, fallbackMessage: failure);
      }
    } finally {
      if (mounted) setState(() => setBusy(false));
    }
  }

  Future<void> _onMissingPetTap(
    AuthState authState,
    FamilyMemberViewData member, {
    bool autoPrompt = false,
  }) async {
    if (_isReadOnlyAfterTrial) {
      if (!autoPrompt) {
        _showMembershipRequiredPaywall();
      }
      return;
    }

    if (ref.read(familyProvider.notifier).isSelectingPet(member.id)) {
      if (!autoPrompt) _showTopNotice('正在核对宠物，请稍后再试');
      return;
    }
    if (_memberHasPet(member) ||
        ref.read(familyProvider).errorMessage != null) {
      if (!autoPrompt) _showTopNotice('请先刷新家庭，核对宠物信息');
      return;
    }
    if (_selectingPetMemberId != null) return;
    if (authState.user?.isAdmin != true) {
      if (!autoPrompt) {
        _showTopNotice('请家长为成员选择宠物');
      }
      return;
    }

    final generation = _generation;
    final showId = member.needsIdIn(ref.read(familyProvider).members);
    await showSelectPetFlowDialog(
      context,
      owner: (actor: authState.user?.id, family: authState.user?.familyId),
      memberName: member.displayName(showId: showId, compact: true),
      onSave: (draft) => _saveMemberChange(
        generation,
        setBusy: (busy) => _selectingPetMemberId = busy ? member.id : null,
        refreshProfile: authState.user?.id == member.id,
        save: (family) async {
          final checked = await family.assignMemberPet(
            memberId: member.id,
            petType: draft.petType,
            petName: draft.petName,
          );
          final name = member.displayName(showId: showId);
          final pet = checked?.pet;
          return pet == null ? '$name 的宠物待核对' : '$name 已领养 ${pet.name}';
        },
      ),
    );
  }

  Future<void> _onAvatarEditTap(
    AuthState authState,
    FamilyMemberViewData member,
  ) async {
    if (_isReadOnlyAfterTrial) {
      _showMembershipRequiredPaywall();
      return;
    }

    if (_updatingAvatarMemberId != null ||
        !_canEditAvatarForMember(authState, member)) {
      return;
    }

    final generation = _generation;
    final pickedAvatar = await showMemberAvatarPickerSheet(
      context,
      nickname: member.nickname,
      initialAvatarValue: member.avatarUrl,
    );
    if (!mounted || pickedAvatar == member.avatarUrl) {
      return;
    }

    await _saveMemberChange(
      generation,
      setBusy: (busy) => _updatingAvatarMemberId = busy ? member.id : null,
      refreshProfile: authState.user?.id == member.id,
      failure: '头像更新失败，请稍后重试',
      save: (family) async {
        await family.updateMemberAvatar(
          memberId: member.id,
          avatarUrl: pickedAvatar,
        );
        return '头像已更新';
      },
    );
  }

  Future<void> _onMemberLongPress(
    AuthState authState,
    FamilyMemberViewData member,
  ) async {
    if (_isReadOnlyAfterTrial) {
      _showMembershipRequiredPaywall();
      return;
    }

    if (_deletingMemberId != null || !_canDeleteMember(authState, member)) {
      return;
    }

    final generation = _generation;
    final memberName = member.displayName(
      showId: member.needsIdIn(ref.read(familyProvider).members),
    );
    final label = [
      memberName,
      if (member.pet?.name case final String name) name,
    ].join(' · ');
    final confirm = await showDeleteMemberDialog(
      context,
      memberName: label,
      familyProfile: member.familyProfile,
    );
    if (!confirm) {
      return;
    }

    await _saveMemberChange(
      generation,
      setBusy: (busy) => _deletingMemberId = busy ? member.id : null,
      failure: '移除成员失败，请稍后重试',
      save: (family) async {
        await family.deleteMember(memberId: member.id);
        return member.familyProfile == true
            ? '已删除$memberName的家庭档案'
            : '已将$memberName移出家庭';
      },
    );
  }

  Future<void> _onAddMemberTap(
    AuthState authState,
    FamilyScreenState familyState,
  ) async {
    if (!mounted ||
        ModalRoute.of(context)?.isCurrent != true ||
        familyState.loading ||
        familyState.errorMessage != null ||
        _addingMember) {
      return;
    }

    final user = authState.user;
    if (_isReadOnlyAfterTrial) {
      _showMembershipRequiredPaywall();
      return;
    }

    final canManageMembers = user?.isAdmin == true;
    if (!canManageMembers || user?.familyId == null) {
      _showTopNotice('只有家长可以添加成员');
      return;
    }

    if (familyState.members.length >= _maxMembers) {
      _showTopNotice('当前家庭最多支持 8 位成员');
      return;
    }

    final generation = _generation;
    final creation = ref.read(familyCreationProvider).draft();
    final result = await showAddMemberFlowDialog(
      context,
      creation: creation,
      owner: (actor: user?.id, family: user?.familyId),
      onSave: (draft) => creation.submit(
        details: (
          nickname: draft.nickname,
          petType: draft.petType,
          petName: draft.petName,
        ),
        choose: () =>
            showFamilyCreationChoice(context, creation, addingMember: true),
        write: (submissionId) => _saveMemberChange(
          generation,
          setBusy: (busy) => _addingMember = busy,
          save: (family) async {
            final member = await family.addMemberWithPet(
              submissionId: submissionId,
              reusingSubmission: creation.reusingSubmission,
              initialMemberIds: creation.initialMemberIds,
              onMemberCreated: creation.memberCreated,
              nickname: draft.nickname,
              petType: draft.petType,
              petName: draft.petName,
            );
            final name = member.displayName(
              showId: member.needsIdIn(familyState.members),
            );
            if (member.petType == null) {
              if (_isCurrent(generation) && _isReadOnlyAfterTrial) {
                return '已添加$name，暂未选择宠物';
              }
              return _isCurrent(generation) &&
                      ref.read(familyProvider).errorMessage == null
                  ? '已添加$name，点成员卡片选择宠物'
                  : '已添加$name，宠物待核对';
            }
            return '已添加$name，并领养了${member.pet?.name ?? draft.petName}';
          },
        ),
      ),
    );
    if (!_isCurrent(generation)) return;
    if (result != null && creation.createdMemberId != null) {
      setState(() => _focusMemberId = creation.createdMemberId);
    } else if (result == null && creation.unconfirmed) {
      _memberNeedsCheck = true;
      await _loadFamily();
    }
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authProvider);
    final familyState = ref.watch(familyProvider);
    // A notification may have removed the editor that initiated the write.
    // Only a new member receipt can focus a page, never an ordinary refresh.
    ref.listen(
      familyCreationProvider.select((session) => session.unseenMemberId),
      (_, id) {
        if (id != null) setState(() => _focusMemberId = id);
      },
    );
    ref.listen(authProvider.select((s) => (s.user?.id, s.user?.familyId)), (
      _,
      _,
    ) {
      _didAutoPromptCurrentUserPet = false;
      _memberNeedsCheck = false;
      _focusMemberId = null;
      _topNoticeEntry?.remove();
      _topNoticeEntry = null;
    });
    final creations = ref.read(familyCreationProvider);
    final focus = creations.unseenMemberId;
    if (focus != null &&
        focus == _focusMemberId &&
        familyState.members.any((member) => member.id == focus) &&
        ModalRoute.isCurrentOf(context) != false) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            _membersPanelKey.currentContext != null &&
            ModalRoute.isCurrentOf(context) != false) {
          creations.memberShown(focus);
        }
      });
    }
    if (!ref.watch(coreMutationBlockedProvider) &&
        !_didAutoPromptCurrentUserPet) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _maybePromptCurrentUserPetSelection(),
      );
    }

    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final width = size.width - padding.horizontal;
    final height =
        size.height - math.max(10, padding.top) - math.max(8, padding.bottom);
    final wide = width > height && height > 0 && height < 470;
    final aspectRatio = familyState.members.length <= 2
        ? 1.0
        : wide
        ? (width / height).clamp(1.3, 2.04).toDouble()
        : 0.64;
    final body = _buildBody(authState, familyState, aspectRatio);
    if (widget.embedded) {
      return AppModalShell(
        layout: AppModalLayouts.family(aspectRatio),
        minimumSafeArea: const EdgeInsets.fromLTRB(
          PickStarPetDialogGutter.large,
          10,
          PickStarPetDialogGutter.large,
          8,
        ),
        visibleFrame: _familyDialogVisibleFrame,
        clipChild: false,
        child: body,
      );
    }

    final content = DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [_FamilyPalette.pageTop, _FamilyPalette.pageBottom],
        ),
      ),
      child: SafeArea(bottom: false, child: body),
    );

    return Scaffold(backgroundColor: _FamilyPalette.pageBottom, body: content);
  }

  Widget _buildBody(
    AuthState authState,
    FamilyScreenState familyState,
    double stageAspectRatio,
  ) {
    final members = familyState.members;
    final petCount = _petCount(members);
    final familyTitle = _familyTitle(familyState.familyName);
    final canManageMembers =
        authState.user?.isAdmin == true &&
        familyState.hasFamily &&
        !familyState.loading &&
        familyState.errorMessage == null;

    void onAddMemberTap() {
      _onAddMemberTap(authState, familyState);
    }

    return RefreshIndicator(
      color: _FamilyPalette.accentDark,
      onRefresh: _loadFamily,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final horizontalPadding = widget.embedded ? 0.0 : 22.0;
          final verticalPadding = widget.embedded ? 0.0 : 18.0;
          final availableWidth = (constraints.maxWidth - horizontalPadding * 2)
              .clamp(0.0, double.infinity)
              .toDouble();
          final availableHeight =
              constraints.hasBoundedHeight && constraints.maxHeight.isFinite
              ? (constraints.maxHeight - verticalPadding * 2)
                    .clamp(0.0, double.infinity)
                    .toDouble()
              : double.infinity;
          final heightFromWidth = availableWidth / stageAspectRatio;
          final stageHeight = availableHeight.isFinite
              ? math.min(heightFromWidth, availableHeight)
              : heightFromWidth;

          final stage = SizedBox(
            height: stageHeight,
            child: _FamilyStageCard(
              embedded: widget.embedded,
              aspectRatio: stageAspectRatio,
              title: familyTitle,
              petCount: petCount,
              memberCount: members.length,
              canManageMembers: canManageMembers,
              addingMember: _addingMember,
              onLeadingTap: _handleLeadingAction,
              onAddMemberTap: onAddMemberTap,
              membersPanel: _buildMembersContent(
                authState,
                familyState,
                _FamilyMembersPanel(
                  key: _membersPanelKey,
                  focusMemberId: _focusMemberId,
                  compact: widget.embedded,
                  members: members,
                  petAvatarAssetPathsById: widget.petAvatarAssetPathsById,
                  entryAnimation: _entryController,
                  canManageMembers: authState.user?.isAdmin == true,
                  onAddMemberTap: canManageMembers && !_addingMember
                      ? onAddMemberTap
                      : null,
                  onPetTap: _openPetDetail,
                  onMissingPetTap: (member) =>
                      _onMissingPetTap(authState, member),
                  canEditAvatar: (member) =>
                      _canEditAvatarForMember(authState, member),
                  onAvatarEditTap: (member) =>
                      _onAvatarEditTap(authState, member),
                  updatingAvatarMemberId: _updatingAvatarMemberId,
                  canDeleteMember: (member) =>
                      _canDeleteMember(authState, member),
                  onMemberLongPress: (member) =>
                      _onMemberLongPress(authState, member),
                ),
              ),
            ),
          );

          return SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics(),
            ),
            padding: EdgeInsets.fromLTRB(
              horizontalPadding,
              widget.embedded ? 0 : verticalPadding,
              horizontalPadding,
              widget.embedded ? 0 : verticalPadding + 8,
            ),
            child: Align(alignment: Alignment.topCenter, child: stage),
          );
        },
      ),
    );
  }

  Widget _buildMembersContent(
    AuthState auth,
    FamilyScreenState family,
    Widget panel,
  ) {
    if (!auth.isAuthenticated) {
      return const FamilyHintCard(title: '请先登录', message: '登录后可查看家庭成员。');
    }
    final cached = family.members.isNotEmpty;
    if (family.loading) {
      return cached
          ? Column(
              children: [
                const LinearProgressIndicator(color: _FamilyPalette.accentDark),
                Expanded(child: panel),
              ],
            )
          : const Center(
              child: CircularProgressIndicator(
                color: _FamilyPalette.accentDark,
              ),
            );
    }
    if (family.errorMessage != null) {
      final retry = Semantics(
        liveRegion: true,
        child: Row(
          children: [
            Expanded(
              child: Text(
                _memberNeedsCheck
                    ? '添加结果待核对'
                    : cached
                    ? '刷新失败，显示上次的成员'
                    : '暂时无法加载家庭成员',
                textAlign: TextAlign.center,
                style: const TextStyle(color: _FamilyPalette.text),
              ),
            ),
            TextButton(
              onPressed: () => _loadFamily(reusePending: true),
              child: const Text('重试'),
            ),
          ],
        ),
      );
      return cached
          ? Column(
              children: [
                retry,
                Expanded(child: panel),
              ],
            )
          : Center(child: retry);
    }
    if (!family.hasFamily) {
      return const FamilyHintCard(title: '暂未加入家庭', message: '先创建家庭或通过邀请码加入吧。');
    }
    return panel;
  }
}

class _FamilyTopNoticeCard extends StatelessWidget {
  const _FamilyTopNoticeCard({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Align(
        alignment: Alignment.topCenter,
        child: Material(
          color: Colors.transparent,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: _FamilyPalette.deepBrown.withValues(alpha: 0.94),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: const Color(0xFFFFE4B5).withValues(alpha: 0.52),
                width: 1.2,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.18),
                  blurRadius: 18,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              child: Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  height: 1.25,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FamilyStageCard extends StatelessWidget {
  const _FamilyStageCard({
    required this.embedded,
    required this.aspectRatio,
    required this.title,
    required this.petCount,
    required this.memberCount,
    required this.canManageMembers,
    required this.addingMember,
    required this.onLeadingTap,
    required this.onAddMemberTap,
    required this.membersPanel,
  });

  final bool embedded;
  final String title;
  final int petCount;
  final int memberCount;
  final bool canManageMembers;
  final bool addingMember;
  final VoidCallback onLeadingTap;
  final VoidCallback onAddMemberTap;
  final Widget membersPanel;
  final double aspectRatio;

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: aspectRatio,
      child: Stack(
        clipBehavior: Clip.none,
        fit: StackFit.expand,
        children: [
          Positioned.fill(child: const _FamilyOuterPanelBackground()),
          LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final height = constraints.maxHeight;
              final titleWidth = math.min(
                height * 0.52,
                (width * 0.32).clamp(132.0, 210.0).toDouble(),
              );
              final titleHeight = titleWidth / 3.03;
              final headerBottom =
                  height * 0.058 + math.max(50.0, titleHeight) + 6;

              return Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: width * 0.070,
                    top: height * 0.058,
                    child:
                        canManageMembers &&
                            memberCount != 1 &&
                            memberCount < FamilyMemberGrid.maxDisplayMembers
                        ? _HeroAddButton(
                            compact: embedded || width < 430,
                            busy: addingMember,
                            onTap: onAddMemberTap,
                          )
                        : SizedBox(width: width * 0.15, height: width * 0.15),
                  ),
                  Positioned(
                    top: height * 0.055,
                    left: (width - titleWidth) / 2,
                    width: titleWidth,
                    height: titleHeight,
                    child: _FamilyTitleText(title: title),
                  ),
                  Positioned(
                    left: width * 0.055,
                    right: width * 0.055,
                    top: math.max(height * 0.158, headerBottom),
                    bottom: height * 0.062,
                    child: membersPanel,
                  ),
                ],
              );
            },
          ),
          Positioned(
            top: 0,
            right: 2,
            child: _CircleIconButton(
              icon: embedded ? Icons.close_rounded : Icons.arrow_back_rounded,
              tooltip: embedded ? '关闭' : '返回首页',
              onTap: onLeadingTap,
            ),
          ),
        ],
      ),
    );
  }
}

class _FamilyOuterPanelBackground extends StatelessWidget {
  const _FamilyOuterPanelBackground();

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Image.asset(
          FamilyPopupAssets.mainPanel,
          fit: BoxFit.fill,
          filterQuality: FilterQuality.medium,
          isAntiAlias: true,
        ),
        const Positioned.fill(
          child: IgnorePointer(
            child: SourceScaledRRectBorder(
              sourceSize: _familyPanelSourceSize,
              sourceRect: _familyPanelOuterBorderRect,
              sourceRadius: _familyPanelOuterBorderRadius,
              color: PickStarPetDialogTheme.outerBorderColor,
              strokeWidth: PickStarPetDialogTheme.outerBorderWidth,
            ),
          ),
        ),
      ],
    );
  }
}

class _FamilyTitleText extends StatelessWidget {
  const _FamilyTitleText({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final displayTitle = title.trim().isEmpty ? '家庭小屋' : title.trim();

    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          displayTitle,
          maxLines: 1,
          style: const TextStyle(
            color: _FamilyPalette.deepBrown,
            fontSize: 28,
            fontWeight: FontWeight.w900,
            height: 1,
            shadows: [
              Shadow(
                color: Color(0x66FFFFFF),
                offset: Offset(0, 1.5),
                blurRadius: 0.2,
              ),
              Shadow(
                color: Color(0x33A86C35),
                offset: Offset(0, 2.5),
                blurRadius: 0.4,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ignore: unused_element
class _FamilyStageHeader extends StatelessWidget {
  const _FamilyStageHeader({
    required this.embedded,
    required this.title,
    required this.familyPoints,
    required this.petCount,
    required this.memberCount,
    required this.canManageMembers,
    required this.addingMember,
    required this.onLeadingTap,
    required this.onAddMemberTap,
  });

  final bool embedded;
  final String title;
  final int familyPoints;
  final int petCount;
  final int memberCount;
  final bool canManageMembers;
  final bool addingMember;
  final VoidCallback onLeadingTap;
  final VoidCallback onAddMemberTap;

  @override
  Widget build(BuildContext context) {
    final trailingWidth = embedded ? 40.0 : 46.0;

    return Row(
      children: [
        _CircleIconButton(
          icon: embedded ? Icons.close_rounded : Icons.arrow_back_rounded,
          tooltip: embedded ? '关闭' : '返回首页',
          onTap: onLeadingTap,
        ),
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: _FamilyPalette.text,
              fontSize: embedded ? 24 : 28,
              fontWeight: FontWeight.w900,
              height: 1.0,
            ),
          ),
        ),
        canManageMembers
            ? _HeroAddButton(
                compact: embedded,
                busy: addingMember,
                onTap: onAddMemberTap,
              )
            : SizedBox(width: trailingWidth, height: trailingWidth),
      ],
    );
  }
}

// ignore: unused_element
class _FamilySnapshotPanel extends StatelessWidget {
  const _FamilySnapshotPanel({
    required this.embedded,
    required this.familyPoints,
    required this.petCount,
    required this.memberCount,
  });

  final bool embedded;
  final int familyPoints;
  final int petCount;
  final int memberCount;

  @override
  Widget build(BuildContext context) {
    final heroHeight = embedded ? 84.0 : 104.0;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(
        embedded ? 14 : 18,
        embedded ? 14 : 16,
        embedded ? 14 : 18,
        embedded ? 14 : 16,
      ),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [_FamilyPalette.sectionTop, _FamilyPalette.sectionBottom],
        ),
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: _FamilyPalette.stageBorder),
      ),
      child: Stack(
        alignment: Alignment.centerRight,
        children: [
          Padding(
            padding: EdgeInsets.only(right: heroHeight * 0.9),
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _FamilyStatPill(
                  icon: Icons.family_restroom_rounded,
                  value: '$memberCount',
                ),
                _FamilyStatPill(icon: Icons.pets_rounded, value: '$petCount'),
                _FamilyStatPill(
                  icon: Icons.auto_awesome_rounded,
                  value: '$familyPoints',
                ),
              ],
            ),
          ),
          IgnorePointer(
            child: SizedBox(
              height: heroHeight,
              width: heroHeight * 1.18,
              child: Image.asset(
                FamilyHomePartAssets.familyIllustration,
                fit: BoxFit.contain,
                filterQuality: FilterQuality.medium,
                isAntiAlias: false,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ignore: unused_element
class _FamilyStatPill extends StatelessWidget {
  const _FamilyStatPill({required this.icon, required this.value});

  final IconData icon;
  final String value;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 58),
      child: SizedBox(
        height: 36,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: Image.asset(
                FamilyHomePartAssets.statBadgeFrame,
                fit: BoxFit.fill,
                filterQuality: FilterQuality.medium,
                isAntiAlias: false,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 16, color: _FamilyPalette.muted),
                  const SizedBox(width: 6),
                  Text(
                    value,
                    style: const TextStyle(
                      color: _FamilyPalette.text,
                      fontSize: 14,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HeroAddButton extends StatefulWidget {
  const _HeroAddButton({
    required this.compact,
    required this.busy,
    required this.onTap,
  });

  final bool compact;
  final bool busy;
  final VoidCallback? onTap;

  @override
  State<_HeroAddButton> createState() => _HeroAddButtonState();
}

class _HeroAddButtonState extends State<_HeroAddButton> {
  static const Duration _feedbackHoldDuration = Duration(milliseconds: 45);

  bool _pressed = false;
  bool _tapPending = false;

  bool get _enabled => widget.onTap != null && !widget.busy && !_tapPending;

  void _setPressed(bool pressed) {
    if (!_enabled || _pressed == pressed) {
      return;
    }
    setState(() => _pressed = pressed);
  }

  void _handleTap() {
    if (!_enabled) {
      return;
    }
    setState(() {
      _pressed = true;
      _tapPending = true;
    });
    Future<void>.delayed(_feedbackHoldDuration, () {
      if (!mounted) {
        return;
      }
      setState(() {
        _pressed = false;
        _tapPending = false;
      });
      widget.onTap?.call();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        enableFeedback: false,
        onTap: _enabled ? _handleTap : null,
        onTapDown: (_) => _setPressed(true),
        onTapCancel: () {
          if (!_tapPending) {
            _setPressed(false);
          }
        },
        borderRadius: BorderRadius.circular(999),
        child: AnimatedScale(
          duration: const Duration(milliseconds: 90),
          curve: Curves.easeOutCubic,
          scale: _pressed && !MediaQuery.disableAnimationsOf(context)
              ? 0.86
              : 1,
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 90),
            opacity: _pressed ? 0.76 : 1,
            child: SizedBox(
              width: widget.compact ? 50 : 58,
              height: widget.compact ? 50 : 58,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Image.asset(
                    FamilyPopupAssets.addButton,
                    fit: BoxFit.contain,
                    filterQuality: FilterQuality.medium,
                    isAntiAlias: true,
                  ),
                  Positioned(
                    left: widget.compact ? 7 : 8,
                    right: widget.compact ? 7 : 8,
                    bottom: widget.compact ? 4 : 5,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        '\u6dfb\u52a0',
                        maxLines: 1,
                        style: TextStyle(
                          color: const Color(0xFF3F230D),
                          fontSize: widget.compact ? 14 : 16,
                          height: 1,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ),
                  if (widget.busy)
                    Center(
                      child: SizedBox(
                        width: widget.compact ? 15 : 18,
                        height: widget.compact ? 15 : 18,
                        child: CircularProgressIndicator(
                          strokeWidth: widget.compact ? 1.7 : 1.9,
                          color: _FamilyPalette.accentDark,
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

class _FamilyMembersPanel extends StatelessWidget {
  const _FamilyMembersPanel({
    super.key,
    required this.focusMemberId,
    required this.compact,
    required this.members,
    required this.petAvatarAssetPathsById,
    required this.entryAnimation,
    required this.canManageMembers,
    required this.onAddMemberTap,
    required this.onPetTap,
    required this.onMissingPetTap,
    required this.canEditAvatar,
    required this.onAvatarEditTap,
    required this.updatingAvatarMemberId,
    required this.canDeleteMember,
    required this.onMemberLongPress,
  });

  final int? focusMemberId;
  final bool compact;
  final List<FamilyMemberViewData> members;
  final Map<int, String> petAvatarAssetPathsById;
  final Animation<double> entryAnimation;
  final bool canManageMembers;
  final VoidCallback? onAddMemberTap;
  final FamilyPetTap onPetTap;
  final ValueChanged<FamilyMemberViewData> onMissingPetTap;
  final bool Function(FamilyMemberViewData member) canEditAvatar;
  final ValueChanged<FamilyMemberViewData> onAvatarEditTap;
  final int? updatingAvatarMemberId;
  final bool Function(FamilyMemberViewData member) canDeleteMember;
  final ValueChanged<FamilyMemberViewData> onMemberLongPress;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: compact ? 0 : 4),
      child: FamilyMemberGrid(
        members: members,
        focusMemberId: focusMemberId,
        petAvatarAssetPathsById: petAvatarAssetPathsById,
        entryAnimation: entryAnimation,
        canAddMembers: canManageMembers,
        onAddMemberTap: onAddMemberTap,
        onPetTap: onPetTap,
        onMissingPetTap: onMissingPetTap,
        canEditAvatar: canEditAvatar,
        onAvatarEditTap: onAvatarEditTap,
        updatingAvatarMemberId: updatingAvatarMemberId,
        canDeleteMember: canDeleteMember,
        onMemberLongPress: onMemberLongPress,
      ),
    );
  }
}

// ignore: unused_element
class _FamilyActionBar extends StatelessWidget {
  const _FamilyActionBar({
    required this.canManageMembers,
    required this.onAddMemberTap,
    required this.onRefresh,
  });

  final bool canManageMembers;
  final VoidCallback onAddMemberTap;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final buttonStyle = FilledButton.styleFrom(
      backgroundColor: const Color(0xFFF8E6D1),
      foregroundColor: _FamilyPalette.text,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
      elevation: 0,
      padding: const EdgeInsets.symmetric(vertical: 16),
      textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
    );

    if (!canManageMembers) {
      return SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          onPressed: () => onRefresh(),
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('刷新家庭'),
          style: buttonStyle,
        ),
      );
    }

    return Row(
      children: [
        Expanded(
          child: FilledButton.icon(
            onPressed: onAddMemberTap,
            icon: const Icon(Icons.add_rounded),
            label: const Text('添加成员'),
            style: buttonStyle,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: FilledButton.icon(
            onPressed: () => onRefresh(),
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('刷新'),
            style: buttonStyle,
          ),
        ),
      ],
    );
  }
}

// ignore: unused_element
class _FamilyWarmthNote extends StatelessWidget {
  const _FamilyWarmthNote();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFFFFAF5), Color(0xFFFFF2E7)],
        ),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFFF1DECE)),
      ),
      child: Row(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
            ),
            child: const Icon(
              Icons.favorite_border_rounded,
              color: _FamilyPalette.accent,
              size: 28,
            ),
          ),
          const SizedBox(width: 14),
          const Expanded(
            child: Text(
              '家人和宠物的每一次互动，都会留下温暖的成长记录。',
              style: TextStyle(
                color: _FamilyPalette.muted,
                fontSize: 14,
                height: 1.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CircleIconButton extends StatelessWidget {
  const _CircleIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    if (icon == Icons.close_rounded) {
      return Tooltip(
        message: tooltip,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Center(
              child: Image.asset(
                FamilyPopupAssets.closeButton,
                width: 44,
                height: 44,
                filterQuality: FilterQuality.medium,
                isAntiAlias: true,
              ),
            ),
          ),
        ),
      );
    }

    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Ink(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.84),
            shape: BoxShape.circle,
            border: Border.all(color: _FamilyPalette.sectionLine),
            boxShadow: const [
              BoxShadow(
                color: Color(0x0F6B3608),
                blurRadius: 10,
                offset: Offset(0, 4),
              ),
            ],
          ),
          child: Icon(icon, color: _FamilyPalette.muted, size: 18),
        ),
      ),
    );
  }
}
