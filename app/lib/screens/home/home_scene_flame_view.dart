import 'dart:async';

import 'dart:math' as math;

import 'dart:ui' as ui;

import 'package:dio/dio.dart' show Options;
import 'package:flame_riverpod/flame_riverpod.dart';

import 'package:flutter/material.dart';

import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:go_router/go_router.dart';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/api_error_helper.dart';

import '../../models/pet.dart';
import '../../models/pet_artwork.dart';
import '../../models/task_completion.dart';

import '../../providers/auth_provider.dart';
import '../../providers/family_creation_provider.dart';
import '../../providers/family_provider.dart';
import '../../providers/subscription_provider.dart';
import '../../services/companion_routine.dart';
import '../../widgets/app_modal_shell.dart';
import '../../widgets/pickstarpet_button.dart';
import '../../widgets/pickstarpet_dialog.dart';
import '../../widgets/membership_top_notice.dart';
import '../../widgets/source_scaled_rrect_border.dart';

import '../personal/mode_entry.dart';
import '../family/family_screen.dart';
import '../family/models/family_member_view_data.dart';
import '../family/models/family_screen_state.dart';
import '../family/widgets/family_sprite_slice.dart';
import '../paywall/paywall_screen.dart';
import '../pet/pet_detail_screen.dart';
import 'game/home_scene_game.dart';
import 'guide/home_guide_controller.dart';
import 'guide/home_guide_overlay.dart';
import '../../core/support_links.dart';
import 'about_dialog.dart';
import 'edit_profile_dialog.dart';
import 'home_scene_semantics.dart';
import 'logout_confirm_dialog.dart';
import 'pending_task_receipts_dialog.dart';
import 'settings_dialog.dart';
import 'task_completion_dialog.dart';
import 'task_editor_dialog.dart';
import 'task_panel_board.dart';
import 'task_panel_row.dart';
import 'task_panel_sprite_catalog.dart';

enum _TaskPanelRowAction { edit, delete, complete }

enum _TaskWrite { saved, unconfirmed }

String _homeGuideAuthScopeSignature(AuthState state) {
  final user = state.user;
  return '${user?.id ?? 'anonymous'}:${user?.familyId ?? 'no_family'}';
}

const String _taskContextMenuBoardAsset =
    'assets/images/ui/task_context_menu_board_compact.webp';

const String _taskContextMenuEditButtonAsset =
    'assets/images/ui/task_context_menu_btn_edit.webp';

const String _taskContextMenuDeleteButtonAsset =
    'assets/images/ui/task_context_menu_btn_delete.webp';

const String _taskContextMenuCompleteButtonAsset =
    'assets/images/ui/task_context_menu_btn_cancel.webp';

const String _taskPanelNoteAsset = 'assets/images/ui/task_note.webp';
const String _membershipRequiredMessage = membershipRequiredMessage;
const String _sharedCloseButtonAsset = 'assets/images/ui/sprites/close.webp';
const String _taskPanelCloseButtonAsset = FamilyPopupAssets.closeButton;
const String _taskDeleteTrashAsset = 'assets/images/ui/task_delete/trash.webp';
const String _taskDeleteTitleAsset =
    'assets/images/ui/task_delete/title_text.webp';
const String _taskDeleteMemberButtonSpriteAsset =
    'assets/images/ui/sprites/delete_member_dialog_sprites.webp';
const Size _taskDeleteMemberButtonSpriteSheetSize = Size(1536, 1024);
const Rect _taskDeleteMemberIllustrationRegion = Rect.fromLTWH(
  284,
  818,
  211,
  134,
);
const Rect _taskDeleteMemberCancelButtonRegion = Rect.fromLTWH(
  639,
  856,
  257,
  102,
);
const Rect _taskDeleteMemberConfirmButtonRegion = Rect.fromLTWH(
  1005,
  856,
  258,
  102,
);
const String _taskDialogPanelBackgroundAsset =
    TaskBoardReferenceAsset.dialogPanel;
const Color _taskDialogOuterBorderColor = Color(0xFF6A3D20);
const double _taskMutationDialogMaxWidth = 430;
const double _taskMutationDialogHeightFactor = 0.76;
const Duration _taskPanelTransitionDuration = Duration(milliseconds: 320);

Size _taskMutationDialogSize(
  Size screenSize, {
  double horizontalGutter = PickStarPetDialogGutter.medium,
}) {
  const visibleWidthRatio =
      (TaskBoardReferenceAsset.dialogPanelWidth -
          TaskBoardReferenceAsset.dialogPanelVisibleLeftInset -
          TaskBoardReferenceAsset.dialogPanelVisibleRightInset) /
      TaskBoardReferenceAsset.dialogPanelWidth;
  final visibleWidthLimit = math.max(
    0.0,
    screenSize.width - horizontalGutter * 2,
  );
  final maxPanelWidth = math.min(
    visibleWidthLimit / visibleWidthRatio,
    _taskMutationDialogMaxWidth,
  );
  final maxPanelHeight = screenSize.height * _taskMutationDialogHeightFactor;
  final panelAspectRatio = TaskBoardReferenceAsset.dialogPanelAspectRatio;
  final panelWidth = math.min(maxPanelWidth, maxPanelHeight * panelAspectRatio);

  return Size(panelWidth, panelWidth / panelAspectRatio);
}

double _taskDialogVisibleCenterOffset(double panelWidth) {
  final scaledLeftInset =
      panelWidth *
      TaskBoardReferenceAsset.dialogPanelVisibleLeftInset /
      TaskBoardReferenceAsset.dialogPanelWidth;
  final scaledRightInset =
      panelWidth *
      TaskBoardReferenceAsset.dialogPanelVisibleRightInset /
      TaskBoardReferenceAsset.dialogPanelWidth;
  return (scaledRightInset - scaledLeftInset) / 2;
}

class HomeSceneFlameView extends ConsumerStatefulWidget {
  const HomeSceneFlameView({
    super.key,
    required this.device,
    this.openTasksPanelOnStart = false,
    this.openFamilyPanelOnStart = false,
    this.openShopPanelOnStart = false,
  });

  final HomeSceneDevice device;
  final bool openTasksPanelOnStart;
  final bool openFamilyPanelOnStart;
  final bool openShopPanelOnStart;

  @override
  ConsumerState<HomeSceneFlameView> createState() => _HomeSceneFlameViewState();
}

class _HomeSceneFlameViewState extends ConsumerState<HomeSceneFlameView>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  int _backgroundEpoch = 0;
  bool _routeCovered = false;
  Object? _activeReceipt;
  late HomeSceneGame _game;

  late GlobalKey<RiverpodAwareGameWidgetState<HomeSceneGame>> _gameKey;
  late final AnimationController _taskPanelController;

  Iterable<Pet> get _pets => ref
      .read(familyProvider)
      .members
      .map((member) => member.pet)
      .whereType<Pet>();

  // The board and its modal route share the same rolling four-hour window.
  final _taskSnapshot = ValueNotifier<AsyncValue<List<FamilyTask>>>(
    const AsyncData([]),
  );
  List<FamilyTask> get _homeTasks =>
      _taskSnapshot.value.valueOrNull ?? const [];
  Map<int, Set<int>> _pendingRecipients = const {};
  Timer? _taskExpiryTimer;
  bool _didRequestInitialTaskPanel = false;
  bool _didRequestInitialFamilyPanel = false;
  bool _didRequestInitialShopPanel = false;
  bool _familyPanelVisible = false;
  int _coveringDialogs = 0;
  bool _shopPanelVisible = false;
  bool _settingsPanelVisible = false;

  /// When true, the next settings dialog open will also show paywall on top so
  /// settings stays behind the membership sheet (e.g. save profile while blocked).
  bool _pendingPaywallOverSettings = false;
  bool _taskPanelVisible = false;
  bool _taskPanelExpanded = false;
  bool _taskPanelClosing = false;
  bool _taskPanelBackdropInteractive = false;
  int _taskPanelFirstTask = 0;
  double _taskPanelHorizontalDragOffset = 0;
  Rect? _taskPanelOriginRect;
  Future<bool>? _taskAssetsLoading;
  ({int taskId, int points})? _taskPanelReward;
  bool _choosingCompletion = false;
  _TaskWrite? _pendingTaskWrite;

  bool get _canAddTask =>
      _isAdmin &&
      _pendingTaskWrite == null &&
      !_taskSnapshot.value.hasError &&
      !_taskSnapshot.value.isLoading;
  int _taskLoadVersion = 0;
  int _lastReadTaskRevision = 0;
  int _loadingTaskRevision = 0;
  int _accountVersion = 0;
  HomeGuideController? _homeGuideController;
  HomeGuideProgress? _homeGuideProgress;
  bool _homeGuideLoading = true;
  bool _advanceHomeGuideAfterTaskPanelClose = false;
  bool _homeGuideCompletionPaywallQueued = false;
  OverlayEntry? _topSnackBarEntry;
  Timer? _topSnackBarTimer;
  bool _paywallDialogVisible = false;
  final math.Random _taskCompletionMessageRandom = math.Random();

  static const Duration _topSnackBarDuration = Duration(milliseconds: 1800);

  bool get _isAdmin {
    final user = ref.read(authProvider).user;

    return user?.isAdmin == true;
  }

  bool get _isReadOnlyAfterTrial {
    return ref.read(coreMutationBlockedProvider);
  }

  bool get _canCompleteTasks => !_isReadOnlyAfterTrial;

  void _showReadOnlyPaywall() {
    if (!mounted) {
      return;
    }
    _openPaywall();
  }

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addObserver(this);
    _game = _createGame();

    _gameKey = GlobalKey<RiverpodAwareGameWidgetState<HomeSceneGame>>();
    _taskPanelController = AnimationController(
      vsync: this,
      duration: _taskPanelTransitionDuration,
      reverseDuration: _taskPanelTransitionDuration,
    );

    _loadHomeTasks();
    _initHomeGuide();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      _syncGamePetsFromServer();
      unawaited(_ensureTaskPanelSpritesReady());
    });
    _maybeOpenInitialTaskPanel();
    _maybeOpenInitialFamilyPanel();
    _maybeOpenInitialShopPanel();
  }

  Future<bool> _ensureTaskPanelSpritesReady() {
    return _taskAssetsLoading ??= _loadTaskPanelAssets().whenComplete(() {
      _taskAssetsLoading = null;
    });
  }

  Future<bool> _loadTaskPanelAssets() async {
    // Leave the editor and member dialog artwork out of the first screen.
    final assets = <String>{
      _taskPanelNoteAsset,
      _taskPanelCloseButtonAsset,
      ...TaskBoardReferenceAsset.runtimeAssets,
    }..remove(_taskDialogPanelBackgroundAsset);
    var loaded = true;
    try {
      await Future.wait(
        assets.map(
          (path) => precacheImage(
            AssetImage(path),
            context,
            onError: (error, stack) {
              loaded = false;
              debugPrint('任务面板图片加载失败：$path ${error.runtimeType}');
            },
          ),
        ),
      );
      return mounted && loaded;
    } catch (error) {
      debugPrint('任务面板预加载失败：${error.runtimeType}');
      return false;
    }
  }

  @override
  void reassemble() {
    super.reassemble();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      unawaited(_game.reloadSceneLayoutForHotReload());
      _syncGameTasksFromServer();
      _syncGamePetsFromServer();
    });
  }

  @override
  void didUpdateWidget(covariant HomeSceneFlameView oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.device != widget.device) {
      _game.startExitAnimation();

      _game = _createGame();

      _gameKey = GlobalKey<RiverpodAwareGameWidgetState<HomeSceneGame>>();

      _syncGameTasksFromServer();
      _syncGamePetsFromServer();
    }

    if (!oldWidget.openTasksPanelOnStart && widget.openTasksPanelOnStart) {
      _didRequestInitialTaskPanel = false;
    }

    if (!oldWidget.openFamilyPanelOnStart && widget.openFamilyPanelOnStart) {
      _didRequestInitialFamilyPanel = false;
    }

    if (!oldWidget.openShopPanelOnStart && widget.openShopPanelOnStart) {
      _didRequestInitialShopPanel = false;
    }

    _maybeOpenInitialTaskPanel();
    _maybeOpenInitialFamilyPanel();
    _maybeOpenInitialShopPanel();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final covered = ModalRoute.isCurrentOf(context) == false;
    if (covered == _routeCovered) return;
    _routeCovered = covered;
    if (covered) {
      _backgroundEpoch++;
      _dismissReceipt();
    }
    _game.setSceneCovered(_sceneCovered);
  }

  // Keep refreshing the data, but never close a newly opened board or
  // celebrate an old response over another activity.
  void _dismissReceipt() {
    _activeReceipt = null;
    _taskPanelReward = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _backgroundEpoch++;
  }

  bool get _visible {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    return mounted &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed) &&
        ModalRoute.of(context)?.isCurrent == true;
  }

  Future<void> _onHotspotActivated() async {
    if (!_visible || _taskPanelVisible || _sceneCovered) return;
    final account = ref.read(authProvider).user?.id;
    if (account == null ||
        ref.read(companionRoutineProvider(account)).valueOrNull?.haptics !=
            true) {
      return;
    }
    try {
      await HapticFeedback.selectionClick();
    } catch (error) {
      debugPrint('家庭操作触感不可用：${error.runtimeType}');
    }
  }

  HomeSceneGame _createGame() {
    return HomeSceneGame(
      device: widget.device,
      onTaskTap: () => _handleTaskStickerTap(),

      onOpenFamily: _openFamily,

      onOpenShop: _openShop,

      onOpenPaywall: _openPaywall,

      onOpenSettings: _openSettings,

      onTaskItemLongPress: _showTaskPanelRowActions,

      onTaskAddTap: _handleTaskAddTap,

      onOpenPetDetail: (petId, avatarAssetPath) {
        _openPetDetail(petId, avatarAssetPath);
      },
      onGuideAnchorLayoutChanged: _handleGuideAnchorLayoutChanged,
      onHotspotActivated: _onHotspotActivated,
    )..setSceneCovered(_sceneCovered);
  }

  bool get _sceneCovered =>
      _routeCovered || _coveringDialogs > 0 || _taskPanelExpanded;

  Future<void> _whileCovered(Future<void> dialog) async {
    _coveringDialogs++;
    _game.setSceneCovered(true);
    try {
      await dialog;
    } finally {
      _coveringDialogs--;
      if (mounted) _game.setSceneCovered(_sceneCovered);
    }
  }

  void _handleGuideAnchorLayoutChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  void _maybeOpenInitialTaskPanel() {
    if (!widget.openTasksPanelOnStart || _didRequestInitialTaskPanel) {
      return;
    }

    _didRequestInitialTaskPanel = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      _handleTaskStickerTap();
    });
  }

  void _openFamily() {
    if (!mounted) {
      return;
    }

    _showFamilyPanel();
  }

  void _maybeOpenInitialFamilyPanel() {
    if (!widget.openFamilyPanelOnStart || _didRequestInitialFamilyPanel) {
      return;
    }

    _didRequestInitialFamilyPanel = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      _showFamilyPanel();
    });
  }

  Future<void> _showFamilyPanel() async {
    if (_familyPanelVisible) {
      return;
    }

    _familyPanelVisible = true;
    await _whileCovered(
      showFamilyDialog(
        context,
        petAvatarAssetPathsById: _game.debugPetDetailAvatarAssetPaths(),
      ),
    );
    _familyPanelVisible = false;

    if (!mounted) {
      return;
    }

    _game.shufflePetLayout();
  }

  HomeGuideSnapshot get _homeGuideSnapshot {
    final familyState = ref.read(familyProvider);
    final authState = ref.read(authProvider);
    return HomeGuideSnapshot(
      canManageMembers: _isAdmin,
      hasFamilyMembers: familyState.members.isNotEmpty,
      hasActiveTasks: _homeTasks.isNotEmpty,
      hasCurrentUserPet: _currentUserHasPet(authState, familyState),
      hasMembersMissingPets: familyState.members.any(_memberNeedsPet),
    );
  }

  bool _currentUserHasPet(AuthState authState, FamilyScreenState familyState) {
    final user = authState.user;
    if (user == null) {
      return false;
    }

    for (final member in familyState.members) {
      if (member.id == user.id) {
        return !_memberNeedsPet(member);
      }
    }

    return false;
  }

  bool _memberNeedsPet(FamilyMemberViewData member) {
    return member.needsPetSelection ||
        (member.pet == null && member.petId == null);
  }

  String get _homeGuideScopeId {
    final user = ref.read(authProvider).user;
    if (user == null) {
      return 'anonymous';
    }

    final familyId = user.familyId == null
        ? 'no_family'
        : 'family_${user.familyId}';
    return 'user_${user.id}_$familyId';
  }

  Future<void> _initHomeGuide() async {
    final preferences = await SharedPreferences.getInstance();
    if (!mounted) {
      return;
    }
    final controller = HomeGuideController(
      preferences: preferences,
      scopeId: _homeGuideScopeId,
    );
    setState(() {
      _homeGuideController = controller;
      _homeGuideProgress = controller.readProgress(_homeGuideSnapshot);
      _homeGuideLoading = false;
    });
    _maybeShowHomeGuideCompletionPaywall();
  }

  Future<void> _refreshFamily({bool reusePending = false}) async {
    if (!mounted) return;
    await ref
        .read(familyProvider.notifier)
        .refreshInBackground(reusePending: reusePending);
  }

  void _refreshHomeGuideProgress() {
    final controller = _homeGuideController;
    if (controller == null || _homeGuideLoading) {
      return;
    }
    final nextProgress = controller.readProgress(_homeGuideSnapshot);
    final currentProgress = _homeGuideProgress;
    if (currentProgress?.currentStep == nextProgress.currentStep &&
        currentProgress?.completed == nextProgress.completed &&
        currentProgress?.skipped == nextProgress.skipped) {
      return;
    }
    if (mounted) {
      setState(() => _homeGuideProgress = nextProgress);
    } else {
      _homeGuideProgress = nextProgress;
    }
    _maybeShowHomeGuideCompletionPaywall();
  }

  Rect? _homeGuideAnchorRect(Size size) {
    final progress = _homeGuideProgress;
    if (progress == null || !progress.shouldShow) {
      return null;
    }
    final rawRect = switch (progress.currentStep) {
      HomeGuideStep.taskSticker => _game.taskPanelOriginRect(),
      HomeGuideStep.familyFrame => _game.familyPhotoRect(),
      HomeGuideStep.petArea => _game.primaryPetRect(),
      HomeGuideStep.done => null,
    };
    if (rawRect == null) {
      return null;
    }
    return _clampPanelRect(rawRect, size);
  }

  bool get _shouldShowHomeGuideOverlay {
    final progress = _homeGuideProgress;
    final authState = ref.read(authProvider);
    return !_isReadOnlyAfterTrial &&
        !homeGuideBlockedByEntitlement(authState) &&
        !_homeGuideLoading &&
        progress != null &&
        progress.shouldShow &&
        !_taskPanelVisible &&
        !_familyPanelVisible &&
        !_shopPanelVisible &&
        !_settingsPanelVisible;
  }

  Future<void> _skipHomeGuide() async {
    final controller = _homeGuideController;
    if (controller == null) {
      return;
    }
    final nextProgress = await controller.skip();
    if (!mounted) {
      return;
    }
    setState(() => _homeGuideProgress = nextProgress);
    _maybeShowHomeGuideCompletionPaywall();
  }

  Future<void> _advanceHomeGuide(HomeGuideStep step) async {
    final controller = _homeGuideController;
    if (controller == null) {
      return;
    }
    final nextProgress = await controller.advance(step, _homeGuideSnapshot);
    if (!mounted) {
      return;
    }
    setState(() => _homeGuideProgress = nextProgress);
    _maybeShowHomeGuideCompletionPaywall();
  }

  void _maybeShowHomeGuideCompletionPaywall() {
    final controller = _homeGuideController;
    if (controller == null ||
        _homeGuideCompletionPaywallQueued ||
        !controller.shouldShowCompletionPaywall()) {
      return;
    }

    _homeGuideCompletionPaywallQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _homeGuideCompletionPaywallQueued = false;
      if (!mounted) {
        return;
      }

      final latestController = _homeGuideController;
      if (latestController == null ||
          !latestController.shouldShowCompletionPaywall() ||
          _paywallDialogVisible ||
          _isReadOnlyAfterTrial ||
          ref.read(authProvider).viewOnly) {
        return;
      }

      await latestController.markCompletionPaywallShown();
      // Completing a first check-in can also finish the guide. Keep its
      // receipt visible when the guide's deferred update arrives.
      if (!mounted || _topSnackBarEntry != null) {
        return;
      }
      _showTopSnackBar('引导已完成，开始体验吧');
    });
  }

  Future<void> _handleHomeGuideHotspotTap(HomeGuideStep step) async {
    switch (step) {
      case HomeGuideStep.taskSticker:
        await _handleTaskStickerTap(advanceHomeGuideAfterClose: true);
        break;
      case HomeGuideStep.familyFrame:
        await _showFamilyPanel();
        await _advanceHomeGuide(step);
        break;
      case HomeGuideStep.petArea:
        final petId = _game.primaryPetId();
        final avatarAssetPath = _game.primaryPetDetailAvatarAssetPath();
        if (petId != null && avatarAssetPath != null) {
          await _openPetDetail(petId, avatarAssetPath);
        } else {
          _game.playPetCompletionReaction(message: '完成任务后，我会陪你一起成长', points: 0);
        }
        await _advanceHomeGuide(step);
        break;
      case HomeGuideStep.done:
        break;
    }
  }

  void _openShop() {
    if (!mounted) {
      return;
    }

    _showShopComingSoonDialog();
  }

  void _openPaywall() {
    if (!mounted || _paywallDialogVisible) {
      return;
    }

    _clearTopSnackBar();
    unawaited(_openPaywallDialog());
  }

  Future<void> _openPaywallDialog() async {
    _paywallDialogVisible = true;
    try {
      await _whileCovered(showPaywallDialog(context));
    } finally {
      _paywallDialogVisible = false;
    }
    await _refreshFamily();
  }

  Future<void> _openSettings() async {
    if (!mounted) {
      return;
    }

    await _whileCovered(_showSettingsPanel());
    if (mounted) {
      _game.shufflePetLayout();
    }
  }

  Future<void> _showSettingsPanel() async {
    if (_settingsPanelVisible) {
      return;
    }

    final settingsContext = context;
    var keepSettingsOpen = true;

    while (mounted && keepSettingsOpen) {
      if (!settingsContext.mounted) {
        return;
      }

      _settingsPanelVisible = true;
      HomeSettingsAction? action;
      try {
        final settingsFuture = showSettingsDialog(settingsContext);
        // Re-open settings first, then stack paywall on top so settings stays
        // behind (instead of racing unawaited paywall under a new settings sheet).
        if (_pendingPaywallOverSettings) {
          _pendingPaywallOverSettings = false;
          await _waitForSettingsRoutePresented();
          if (mounted && !_paywallDialogVisible) {
            await _openPaywallDialog();
          }
        }
        action = await settingsFuture;
      } finally {
        _settingsPanelVisible = false;
      }

      if (!mounted || action == null) {
        return;
      }

      await _waitForDismissedSettingsRoute();
      if (!mounted) {
        return;
      }

      switch (action) {
        case HomeSettingsAction.myRecords:
          await context.push<void>('/profile');
          return;
        case HomeSettingsAction.editProfile:
          // Always allow opening edit profile so expired-trial users can still
          // view/copy their public_id. Paywall is enforced only when saving.
          final showPaywallAfter = await _showEditProfileDialog();
          if (showPaywallAfter) {
            _pendingPaywallOverSettings = true;
          }
          break;
        case HomeSettingsAction.about:
          // About is nested under settings: privacy/terms/support return to
          // About; pressing back on About reopens the main settings panel.
          await _runAboutFlow();
          break;
        case HomeSettingsAction.logout:
          final confirmed = await _showLogoutConfirmDialog();
          if (!mounted) {
            return;
          }

          if (!confirmed) {
            break;
          }

          keepSettingsOpen = false;
          await ref.read(authProvider.notifier).logout();
          if (!mounted) {
            return;
          }
          context.go('/login');
          return;
      }
    }
  }

  Future<void> _waitForSettingsRoutePresented() async {
    await Future<void>.delayed(const Duration(milliseconds: 80));
    await WidgetsBinding.instance.endOfFrame;
    await WidgetsBinding.instance.endOfFrame;
  }

  Future<void> _waitForDismissedSettingsRoute() async {
    await Future<void>.delayed(const Duration(milliseconds: 260));
    await WidgetsBinding.instance.endOfFrame;
  }

  /// Returns true when membership paywall should be shown after returning to
  /// settings (so paywall can stack on top of the reopened settings sheet).
  Future<bool> _showEditProfileDialog() async {
    final owner = ref.read(authProvider).user?.id;
    if (owner == null) {
      _showTopSnackBar('请先登录后再编辑资料');
      return false;
    }
    await ref.read(authProvider.notifier).refreshUser();
    if (!mounted) return false;
    final user = ref.read(authProvider).user;
    if (user == null || user.id != owner) return false;
    final canManageFamilyName = user.isAdmin && user.familyId != null;

    if (canManageFamilyName) {
      try {
        await ref.read(familyProvider.notifier).loadFamily();
      } catch (error) {
        if (!mounted) {
          return false;
        }
        showFriendlyApiErrorSnackBar(
          context,
          error,
          fallbackMessage:
              '\u52a0\u8f7d\u5bb6\u5ead\u8d44\u6599\u5931\u8d25\uff0c\u8bf7\u7a0d\u540e\u91cd\u8bd5',
        );
        return false;
      }
    }

    if (!mounted || ref.read(authProvider).user?.id != owner) return false;
    final familyState = ref.read(familyProvider);
    final canEditFamilyName = canManageFamilyName && familyState.hasFamily;
    final publicId = user.publicId;

    if (!mounted) {
      return false;
    }

    try {
      final result = await showEditProfileDialog(
        context,
        publicId: publicId,
        initialNickname: user.nickname,
        showFamilyNameField: canEditFamilyName,
        initialFamilyName: canEditFamilyName ? familyState.familyName : null,
        onPublicIdCopied: () {
          if (!mounted) {
            return;
          }
          _showTopSnackBar('专属 ID 已复制');
        },
      );

      if (!mounted || result == null) {
        return false;
      }

      final nextNickname = result.nickname.trim();
      final nextFamilyName = result.familyName?.trim();
      final nicknameChanged = nextNickname != user.nickname.trim();
      final familyNameChanged =
          canEditFamilyName &&
          nextFamilyName != null &&
          nextFamilyName != familyState.familyName.trim();

      if (!nicknameChanged && !familyNameChanged) {
        return false;
      }

      // Trial expired / subscription blocked: allow viewing public_id above,
      // but require paywall before mutating nickname or family name.
      // Defer paywall until settings is reopened so it stacks on top.
      if (_isReadOnlyAfterTrial) {
        return true;
      }

      var shouldReloadFamilyAfterNicknameChange = false;

      if (nicknameChanged) {
        final dio = ref.read(apiClientProvider).dio;
        await dio.put(
          '/api/users/${user.id}',
          data: {'nickname': nextNickname},
          options: Options(extra: {'expectedUserId': owner}),
        );
        if (!mounted || ref.read(authProvider).user?.id != owner) return false;
        await ref.read(authProvider.notifier).refreshUser();
        shouldReloadFamilyAfterNicknameChange = user.familyId != null;
      }

      if (!mounted || ref.read(authProvider).user?.id != owner) return false;
      if (familyNameChanged) {
        await ref
            .read(familyProvider.notifier)
            .updateFamilyName(nextFamilyName);
      }

      if (shouldReloadFamilyAfterNicknameChange) {
        await ref.read(familyProvider.notifier).loadFamily();
      }

      if (mounted) {
        _showTopSnackBar('资料已更新');
      }
      return false;
    } catch (error) {
      if (mounted) {
        showFriendlyApiErrorSnackBar(
          context,
          error,
          fallbackMessage: '更新资料失败，请稍后重试',
        );
      }
      return false;
    }
  }

  Future<bool> _showLogoutConfirmDialog() {
    return showLogoutConfirmDialog(context);
  }

  Future<void> _showDeleteAccountDialog() async {
    await context.push('/account/delete');
  }

  /// About dialog loop: after privacy / terms / support (or delete dialog)
  /// closes, reopen About so the user stays on that panel instead of home.
  Future<void> _runAboutFlow() async {
    while (mounted) {
      final action = await showHomeAboutDialog(context);
      if (!mounted || action == null) {
        return;
      }

      switch (action) {
        case HomeAboutAction.privacy:
          if (!mounted) {
            return;
          }
          await SupportLinks.openPrivacy(context);
        case HomeAboutAction.terms:
          if (!mounted) {
            return;
          }
          await SupportLinks.openTerms(context);
        case HomeAboutAction.support:
          if (!mounted) {
            return;
          }
          await SupportLinks.openSupportPage(context);
        case HomeAboutAction.deleteAccount:
          if (!mounted) {
            return;
          }
          await _showDeleteAccountDialog();
      }
      // Loop continues: About reopens after the destination is dismissed.
      if (!mounted) {
        return;
      }
    }
  }

  void _maybeOpenInitialShopPanel() {
    if (!widget.openShopPanelOnStart || _didRequestInitialShopPanel) {
      return;
    }

    _didRequestInitialShopPanel = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      _showShopComingSoonDialog();
    });
  }

  Future<void> _showShopComingSoonDialog() async {
    if (_shopPanelVisible) {
      return;
    }

    _shopPanelVisible = true;
    await _whileCovered(
      showAppModalDialog<void>(
        context: context,
        barrierLabel: 'shop_coming_soon',
        blurSigma: 6,
        barrierTint: PickStarPetDialogTheme.barrierTint,
        beginScale: 0.95,
        beginYOffset: 16,
        pageBuilder: (dialogContext) => PickStarPetDialog(
          minimumSafeArea: PickStarPetDialogGutter.mediumInsets,
          title: '星愿屋完善中',
          background: Image.asset(
            FamilyPopupAssets.cardPanel,
            fit: BoxFit.fill,
            excludeFromSemantics: true,
          ),
          actions: [
            Center(
              child: PickStarPetButton(
                width: 156,
                label: '知道了',
                onPressed: () => Navigator.of(dialogContext).pop(),
              ),
            ),
          ],
          child: Row(
            children: [
              Image.asset(
                'assets/images/ui/home/home_shop.webp',
                width: 56,
                height: 64,
                fit: BoxFit.contain,
                excludeFromSemantics: true,
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Text(
                  '星愿屋还在完善中，我们会尽快上线。',
                  style: TextStyle(
                    color: Color(0xFF6F563D),
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    _shopPanelVisible = false;

    if (mounted) {
      _game.shufflePetLayout();
    }
  }

  Rect _defaultTaskPanelOriginRect(Size size) {
    final width = math.min(size.width * 0.18, 118.0);
    final height = width * 1.16;
    return Rect.fromLTWH(size.width * 0.06, size.height * 0.10, width, height);
  }

  Rect _clampPanelRect(Rect rect, Size size) {
    final maxLeft = math.max(0.0, size.width - rect.width);
    final maxTop = math.max(0.0, size.height - rect.height);
    return Rect.fromLTWH(
      rect.left.clamp(0.0, maxLeft).toDouble(),
      rect.top.clamp(0.0, maxTop).toDouble(),
      rect.width,
      rect.height,
    );
  }

  Future<void> _handleTaskStickerTap({
    bool advanceHomeGuideAfterClose = false,
  }) async {
    if (!mounted || _taskPanelVisible) {
      return;
    }

    final epoch = _backgroundEpoch;
    final spritesReady = await _ensureTaskPanelSpritesReady();
    if (!mounted ||
        !_visible ||
        epoch != _backgroundEpoch ||
        _taskPanelVisible) {
      return;
    }
    if (!spritesReady) {
      _showTopSnackBar('任务面板资源未加载，请完全重启应用后再试');
      return;
    }

    final gameBox = _gameKey.currentContext?.findRenderObject() as RenderBox?;
    final gameSize = gameBox?.size ?? MediaQuery.sizeOf(context);
    final originRect = _clampPanelRect(
      _game.taskPanelOriginRect() ?? _defaultTaskPanelOriginRect(gameSize),
      gameSize,
    );

    if (advanceHomeGuideAfterClose) {
      _advanceHomeGuideAfterTaskPanelClose = true;
    }

    setState(() {
      _taskPanelOriginRect = originRect;
      _taskPanelVisible = true;
      _taskPanelExpanded = true;
      _taskPanelClosing = false;
      _taskPanelBackdropInteractive = false;
      _taskPanelFirstTask = _taskPanelFirstTask.clamp(
        0,
        math.max(0, _homeTasks.length - 1),
      );
    });

    _game.setSceneCovered(true);
    // A prior GET may have completed before a queued POST, including one
    // sent from a previous visit to this family.
    final creations = ref.read(familyCreationProvider);
    final loading = _taskSnapshot.value.isLoading;
    final readRevision = loading ? _loadingTaskRevision : _lastReadTaskRevision;
    final outdated = creations.taskRevision != readRevision;
    if (outdated || (!loading && creations.hasPendingTasks)) {
      // Supersede a GET started before a confirmed creation. Its result (or
      // error) cannot undo the newer list because _taskLoadVersion advances.
      if (outdated) _pendingTaskWrite = _TaskWrite.saved;
      unawaited(_loadHomeTasks());
    } else {
      _scheduleTaskExpiry(onOpen: true);
    }
    unawaited(_syncPendingRecipients());
    if (_game.reducedMotion) {
      _taskPanelController.value = 1;
    } else {
      await _taskPanelController.forward(from: 0);
    }
    if (!mounted || !_taskPanelVisible || !_taskPanelExpanded) {
      return;
    }

    setState(() => _taskPanelBackdropInteractive = true);
  }

  Future<void> _hideTaskPanel({bool afterReceipt = false}) async {
    if (!_taskPanelVisible || _taskPanelClosing) {
      return;
    }

    final shouldAdvanceHomeGuide = _advanceHomeGuideAfterTaskPanelClose;
    setState(() {
      if (!afterReceipt) _dismissReceipt();
      _taskPanelClosing = true;
      _taskPanelExpanded = false;
      _taskPanelBackdropInteractive = false;
    });
    _game.setSceneCovered(_sceneCovered);

    if (_game.reducedMotion) {
      _taskPanelController.value = 0;
    } else {
      await _taskPanelController.reverse(
        from: _taskPanelController.value == 0 ? 1 : _taskPanelController.value,
      );
    }
    if (!mounted) {
      return;
    }

    setState(() {
      _taskPanelVisible = false;
      _taskPanelClosing = false;
      _taskPanelBackdropInteractive = false;
      _advanceHomeGuideAfterTaskPanelClose = false;
      _taskPanelOriginRect = null;
      _taskExpiryTimer?.cancel();
    });

    if (shouldAdvanceHomeGuide) {
      await _advanceHomeGuide(HomeGuideStep.taskSticker);
      if (!mounted) {
        return;
      }
    }
  }

  void _setTaskPanelFirstTask(int first) {
    if (_taskPanelFirstTask == first) return;
    setState(() {
      _dismissReceipt();
      _taskPanelFirstTask = first;
    });
  }

  void _handleTaskPanelHorizontalDragStart(DragStartDetails details) {
    _taskPanelHorizontalDragOffset = 0;
  }

  void _handleTaskPanelHorizontalDragUpdate(DragUpdateDetails details) {
    _taskPanelHorizontalDragOffset += details.primaryDelta ?? 0;
  }

  void _handleTaskPanelHorizontalDragEnd(
    DragEndDetails details,
    TaskBoardLayout layout,
  ) {
    if (!_taskPanelBackdropInteractive || layout.pageCount <= 1) {
      _taskPanelHorizontalDragOffset = 0;
      return;
    }

    final dragOffset = _taskPanelHorizontalDragOffset;
    final velocity = details.primaryVelocity ?? 0;
    _taskPanelHorizontalDragOffset = 0;

    final distanceThreshold = math.min(
      96.0,
      math.max(44.0, layout.bounds.width * 0.16),
    );
    const velocityThreshold = 420.0;

    if (dragOffset <= -distanceThreshold || velocity <= -velocityThreshold) {
      if (layout.hasNext) {
        _setTaskPanelFirstTask(layout.start + layout.capacity);
      }
      return;
    }

    if (dragOffset >= distanceThreshold || velocity >= velocityThreshold) {
      if (layout.hasPrevious) {
        _setTaskPanelFirstTask(layout.start - layout.capacity);
      }
    }
  }

  void _handleTaskPanelHorizontalDragCancel() {
    _taskPanelHorizontalDragOffset = 0;
  }

  Future<void> _showTaskPanelRowActionsFromGlobalPosition(
    String taskLabel,
    Offset globalPosition,
  ) async {
    if (!mounted) {
      return;
    }

    if (_isReadOnlyAfterTrial) {
      _showReadOnlyPaywall();
      return;
    }

    if (!_isAdmin) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            '\u4ec5\u7ba1\u7406\u5458\u53ef\u65b0\u589e\u4efb\u52a1',
          ),
        ),
      );
      return;
    }

    final title = taskLabel.trim();
    List<FamilyTask> matches() =>
        _homeTasks.where((task) => task.title.trim() == title).toList();
    var tasks = matches();
    if (tasks.isEmpty) {
      await _loadHomeTasks();
      if (!mounted) return;
      tasks = matches();
    }
    if (tasks.isEmpty) {
      _showTopSnackBar('任务已更新，请重新选择');
      return;
    }
    if (tasks.length > 1) {
      _showTopSnackBar('有同名任务，请在任务列表中选择对应的一行');
      if (!_taskPanelVisible) _handleTaskStickerTap();
      return;
    }
    final selected = tasks.single;
    final overlayBox =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlayBox == null) {
      return;
    }

    final anchorInOverlay = overlayBox.globalToLocal(globalPosition);
    final action = await _showSpriteTaskContextMenu(anchorInOverlay);

    if (!mounted) {
      return;
    }

    switch (action) {
      case _TaskPanelRowAction.edit:
        await _editTask(selected);
        break;
      case _TaskPanelRowAction.delete:
        await _deleteTask(selected);
        break;
      case _TaskPanelRowAction.complete:
        await _completeTask(selected);
        break;
      case null:
        break;
    }
  }

  double _taskPanelIntervalValue(
    double value, {
    required double begin,
    required double end,
    Curve curve = Curves.linear,
  }) {
    if (value <= begin) {
      return 0;
    }
    if (value >= end) {
      return 1;
    }

    final normalized = ((value - begin) / (end - begin)).clamp(0.0, 1.0);
    return curve.transform(normalized.toDouble());
  }

  String _taskPanelRowAssetForIndex(int index) {
    return switch (index % 4) {
      0 => TaskBoardReferenceAsset.rowWarm,
      1 => TaskBoardReferenceAsset.rowGreen,
      2 => TaskBoardReferenceAsset.rowPink,
      _ => TaskBoardReferenceAsset.rowYellow,
    };
  }

  Widget? _taskSyncStatus() {
    final status = _taskSnapshot.value;
    final empty = _homeTasks.isEmpty;
    final retry =
        !status.isLoading && (status.hasError || _pendingTaskWrite != null);
    if (!empty && !status.isLoading && !retry) return null;
    final label = switch (_pendingTaskWrite) {
      _TaskWrite.unconfirmed => status.isLoading ? '正在核对任务…' : '创建结果待核对',
      _TaskWrite.saved when retry => '已保存，等待刷新',
      _ when status.isLoading => empty ? '正在读取任务…' : '正在更新清单…',
      _ when status.hasError => empty ? '没能读取任务' : '上次同步的任务',
      _ => '今天还没有任务',
    };
    final message = Text(
      label,
      style: const TextStyle(
        inherit: false,
        fontFamily: 'sans-serif',
        color: Color(0xff573720),
        fontSize: 15,
        fontWeight: FontWeight.w600,
      ),
    );
    if (empty) {
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Column(
          children: [
            message,
            if (retry)
              TextButton(onPressed: _loadHomeTasks, child: const Text('重新加载')),
          ],
        ),
      );
    }
    return SizedBox(
      height: 48,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Flexible(
            child: FittedBox(fit: BoxFit.scaleDown, child: message),
          ),
          if (retry)
            TextButton(onPressed: _loadHomeTasks, child: const Text('重新加载')),
        ],
      ),
    );
  }

  Widget _buildTaskPanelExpandedContent(
    TaskBoardLayout layout, {
    required bool add,
    required bool pending,
    required Widget? status,
  }) {
    final visibleTasks = _homeTasks.skip(layout.start).take(layout.capacity);
    return TaskPanelBoard(
      layout: layout,
      onPage: _setTaskPanelFirstTask,
      onClose: _hideTaskPanel,
      onPending: pending ? _showPendingReceipts : null,
      add: add ? _TaskPanelAddButton(onTap: _handleTaskAddTap) : null,
      status: status,
      rows: [
        for (final (index, task) in visibleTasks.indexed)
          _buildTaskPanelTaskRow(task: task, index: index),
      ],
    );
  }

  Widget _buildTaskPanelTaskRow({
    required FamilyTask task,
    required int index,
  }) {
    final actorId = ref.read(authProvider).user?.id;
    final members = ref.read(familyProvider).members;
    final mine = task.recent[actorId];
    final latest = task.recent.values.firstOrNull;
    final pending = members
        .where(
          (member) => _pendingRecipients[task.id]?.contains(member.id) == true,
        )
        .firstOrNull;
    final String activity;
    if (pending != null) {
      activity = '${taskRecipientName(members, pending.id)} · 上次结果待核对';
    } else if (task.legacyFamilyCompletion) {
      activity = '近 4 小时家人记过';
    } else if (mine != null) {
      activity = '近 4 小时我已记 ${mine.count} 次';
    } else if (latest != null) {
      final name = taskRecipientName(members, latest.memberId);
      activity = '近 4 小时 $name ${latest.count} 次 · 我还没做';
    } else {
      activity = '近 4 小时还没人记';
    }
    final reward = _taskPanelReward;
    return TaskPanelRow(
      key: ValueKey(task.id),
      task: task,
      activity: activity,
      compactActivity: pending != null
          ? '待核对'
          : mine != null
          ? '4小时 · 我已记 ${mine.count} 次'
          : (latest != null || task.legacyFamilyCompletion)
          ? '4小时 · 家人记过'
          : '4小时 · 未记',
      background: _taskPanelRowAssetForIndex(index),
      reward: reward?.taskId == task.id ? reward?.points : null,
      onView: reward == null
          ? () => _completeTask(task, viewDetails: true)
          : null,
      onComplete: reward == null ? () => _completeTask(task) : null,
      onEdit: _isAdmin ? () => _editTask(task) : null,
    );
  }

  Widget _buildAnimatedTaskPanelOverlay(Size size) {
    final collapsedRect = _clampPanelRect(
      _taskPanelOriginRect ?? _defaultTaskPanelOriginRect(size),
      size,
    );
    final pending = _unlistedCompletions().isNotEmpty;
    final status = _taskSyncStatus();
    final add = _canAddTask;
    final layout = TaskBoardLayout(
      viewport: size,
      safeTop: MediaQuery.paddingOf(context).top,
      scaler: MediaQuery.textScalerOf(context),
      firstTask: _taskPanelFirstTask,
      count: _homeTasks.length,
      controls: pending || add,
      showStatus: status != null,
    );
    final expandedRect = layout.bounds;
    return Positioned.fill(
      child: AnimatedBuilder(
        animation: _taskPanelController,
        // Keep text layout and row widgets at the final size during the
        // transition. Only the displayed scale changes on each frame.
        child: FittedBox(
          fit: BoxFit.fill,
          child: SizedBox.fromSize(
            size: expandedRect.size,
            child: RepaintBoundary(
              child: _buildTaskPanelExpandedContent(
                layout,
                add: add,
                pending: pending,
                status: status,
              ),
            ),
          ),
        ),
        builder: (context, panelContent) {
          final animationValue = _taskPanelController.value;
          final panelProgress = Curves.easeInOutCubicEmphasized.transform(
            animationValue,
          );
          final backdropOpacity = _taskPanelIntervalValue(
            animationValue,
            begin: 0.04,
            end: 1,
            curve: Curves.easeOutCubic,
          );
          final stickerOpacity =
              1 -
              _taskPanelIntervalValue(
                animationValue,
                begin: 0,
                end: 0.56,
                curve: Curves.easeOutCubic,
              );
          final boardOpacity = _taskPanelIntervalValue(
            animationValue,
            begin: 0.12,
            end: 0.72,
            curve: Curves.easeOutCubic,
          );
          final contentOpacity = _taskPanelIntervalValue(
            animationValue,
            begin: 0.40,
            end: 1,
            curve: Curves.easeOutCubic,
          );
          final panelRect = Rect.lerp(
            collapsedRect,
            expandedRect,
            panelProgress,
          )!;
          final panelShadowOpacity = ui.lerpDouble(0.10, 0.22, panelProgress)!;
          final panelShadowBlur = ui.lerpDouble(10, 24, panelProgress)!;
          final panelShadowOffset = ui.lerpDouble(4, 10, panelProgress)!;
          final panelScale = ui.lerpDouble(0.985, 1.0, panelProgress)!;
          final panelRotation = ui.lerpDouble(-0.035, 0, panelProgress)!;
          final boardSlide = ui.lerpDouble(12, 0, boardOpacity)!;
          final contentSlide = ui.lerpDouble(18, 0, contentOpacity)!;

          return Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  excludeFromSemantics: true,
                  onTap: _taskPanelBackdropInteractive ? _hideTaskPanel : null,
                  child: ClipRect(
                    child: BackdropFilter(
                      filter: ui.ImageFilter.blur(
                        sigmaX: 7 * backdropOpacity,
                        sigmaY: 7 * backdropOpacity,
                      ),
                      child: ColoredBox(
                        color: Color.lerp(
                          Colors.transparent,
                          PickStarPetDialogTheme.barrierTint,
                          backdropOpacity,
                        )!,
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: panelRect.left,
                top: panelRect.top,
                width: panelRect.width,
                height: panelRect.height,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  excludeFromSemantics: true,
                  onTap: () {},
                  onHorizontalDragStart: _handleTaskPanelHorizontalDragStart,
                  onHorizontalDragUpdate: _handleTaskPanelHorizontalDragUpdate,
                  onHorizontalDragCancel: _handleTaskPanelHorizontalDragCancel,
                  onHorizontalDragEnd: (details) =>
                      _handleTaskPanelHorizontalDragEnd(details, layout),
                  child: RepaintBoundary(
                    child: Transform.rotate(
                      angle: panelRotation,
                      child: Transform.scale(
                        scale: panelScale,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(
                              ui.lerpDouble(
                                18,
                                PickStarPetDialogTheme.borderRadius.topLeft.x,
                                panelProgress,
                              )!,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: PickStarPetDialogTheme.shadow.withValues(
                                  alpha: panelShadowOpacity,
                                ),
                                blurRadius: panelShadowBlur,
                                offset: Offset(0, panelShadowOffset),
                              ),
                            ],
                          ),
                          child: Stack(
                            fit: StackFit.expand,
                            clipBehavior: Clip.none,
                            children: [
                              Opacity(
                                opacity: stickerOpacity,
                                child: Image.asset(
                                  _taskPanelNoteAsset,
                                  fit: BoxFit.fill,
                                  filterQuality: FilterQuality.high,
                                ),
                              ),
                              Transform.translate(
                                offset: Offset(0, boardSlide),
                                child: Opacity(
                                  opacity: boardOpacity,
                                  child: TaskBoardBackdrop(layout: layout),
                                ),
                              ),
                              IgnorePointer(
                                ignoring: !_taskPanelBackdropInteractive,
                                child: Transform.translate(
                                  offset: Offset(0, contentSlide),
                                  child: Opacity(
                                    opacity: contentOpacity,
                                    child: panelContent!,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _showTaskPanelRowActions(
    String taskLabel,
    Offset localPosition,
  ) async {
    final gameBox = _gameKey.currentContext?.findRenderObject() as RenderBox?;
    if (gameBox == null) {
      return;
    }

    final globalPosition = gameBox.localToGlobal(localPosition);
    await _showTaskPanelRowActionsFromGlobalPosition(taskLabel, globalPosition);
  }

  Future<_TaskPanelRowAction?> _showSpriteTaskContextMenu(
    Offset anchorInOverlay,
  ) {
    return showGeneralDialog<_TaskPanelRowAction>(
      context: context,

      barrierLabel: 'task_context_menu',

      barrierDismissible: true,

      barrierColor: Colors.transparent,

      transitionDuration: const Duration(milliseconds: 120),

      pageBuilder: (context, animation, secondaryAnimation) {
        return _TaskContextSpriteMenu(anchorInOverlay: anchorInOverlay);
      },

      transitionBuilder: (context, animation, secondaryAnimation, child) {
        return FadeTransition(opacity: animation, child: child);
      },
    );
  }

  Future<void> _editTask(FamilyTask targetTask) async {
    if (_isReadOnlyAfterTrial) {
      _showReadOnlyPaywall();
      return;
    }

    if (!_isAdmin) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            '\u4ec5\u7ba1\u7406\u5458\u53ef\u7f16\u8f91\u4efb\u52a1',
          ),
        ),
      );
      return;
    }

    if (targetTask.id <= 0) {
      _showTopSnackBar('任务数据异常，请刷新后再试');
      return;
    }
    final owner = ref.read(authProvider).user;
    if (owner == null || owner.familyId == null) return;
    final outcome = await _showTaskEditorDialog(
      actor: owner.id,
      family: owner.familyId!,
      task: targetTask,
    );
    if (mounted &&
        outcome == TaskEditOutcome.delete &&
        ref.read(authProvider).user?.id == owner.id) {
      await _deleteTask(targetTask);
    }
  }

  Future<void> _deleteTask(FamilyTask targetTask) async {
    if (_isReadOnlyAfterTrial) {
      _showReadOnlyPaywall();
      return;
    }

    if (!_isAdmin) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            '\u4ec5\u7ba1\u7406\u5458\u53ef\u5220\u9664\u4efb\u52a1',
          ),
        ),
      );
      return;
    }

    final owner = ref.read(authProvider).user?.id;
    if (owner == null) return;
    final shouldDelete = await _confirmDeleteTask(targetTask.title);

    if (!mounted || !shouldDelete) {
      return;
    }

    final taskId = targetTask.id;

    if (taskId <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            '\u4efb\u52a1\u6570\u636e\u5f02\u5e38\uff0c\u8bf7\u5237\u65b0\u540e\u91cd\u8bd5',
          ),
        ),
      );

      return;
    }

    try {
      final dio = ref.read(apiClientProvider).dio;

      await dio.delete(
        '/api/tasks/$taskId',
        options: Options(extra: {'expectedUserId': owner}),
      );

      if (!mounted) return;

      await _loadHomeTasks();
    } catch (error) {
      if (mounted) {
        showFriendlyApiErrorSnackBar(
          context,
          error,
          fallbackMessage:
              '\u5220\u9664\u4efb\u52a1\u5931\u8d25\uff0c\u8bf7\u7a0d\u540e\u91cd\u8bd5',
        );
      }
    }
  }

  Future<void> _completeTask(
    FamilyTask task, {
    bool viewDetails = false,
  }) async {
    if (!viewDetails && !_canCompleteTasks) {
      _showReadOnlyPaywall();
      return;
    }

    if (_choosingCompletion || _activeReceipt != null) return;
    final user = ref.read(authProvider).user;
    if (user == null || user.familyId == null) return;
    final version = _accountVersion;
    bool current() => mounted && version == _accountVersion;

    Future<void> refresh(TaskCompletionReceipt receipt) async {
      if (!current()) return;
      if (receipt.memberId == user.id) {
        unawaited(ref.read(authProvider.notifier).refreshUser());
      }
      await Future.wait([
        _refreshFamily(),
        _loadHomeTasks(),
        _syncPendingRecipients(),
      ]);
      // A cached list may lag behind the authoritative lookup.
      if (current() &&
          !receipt.taskIsActive &&
          _homeTasks.any((t) => t.id == task.id)) {
        _publishTasks(_homeTasks.where((t) => t.id != task.id).toList());
      }
    }

    int? submittedEpoch;
    final TaskCompletionReceipt? receipt;
    _choosingCompletion = true;
    try {
      receipt = await showAppModalDialog<TaskCompletionReceipt>(
        context: context,
        barrierLabel: '关闭打卡',
        blurSigma: 6,
        barrierTint: PickStarPetDialogTheme.barrierTint,
        beginScale: 0.95,
        beginYOffset: 16,
        pageBuilder: (_) => TaskCompletionDialog(
          task: task,
          actor: user,
          onReconciled: refresh,
          onSubmitting: () => submittedEpoch = _backgroundEpoch,
          tasks: _taskSnapshot,
          reloadTasks: _loadHomeTasks,
          onConflict: (updated) {
            if (!current() || _taskSnapshot.value.isLoading) return;
            _publishTasks([
              for (final item in _homeTasks)
                if (item.id == updated.id) updated else item,
            ]);
          },
        ),
      );
      if (!current()) return;
      if (receipt == null || receipt.isReplay) {
        await _syncPendingRecipients();
        return;
      }
    } finally {
      _choosingCompletion = false;
    }

    final presentation = Object();
    _activeReceipt = presentation;
    bool here() => current() && _activeReceipt == presentation && _visible;
    try {
      final memberId = receipt.memberId;
      final recipient = taskRecipientName(
        ref.read(familyProvider).members,
        memberId,
        nickname: receipt.memberNickname,
      );
      final points = receipt.points;
      final before = _petForOwner(_pets, memberId);
      final celebrate =
          receipt.shouldCelebrate &&
          submittedEpoch == _backgroundEpoch &&
          here();
      if (celebrate) {
        setState(() => _taskPanelReward = (taskId: task.id, points: points));
      }
      await Future.wait([
        if (celebrate) Future<void>.delayed(TaskPanelRow.feedbackDuration),
        refresh(receipt),
      ]);
      if (!here()) return;
      if (_taskPanelVisible) {
        await _hideTaskPanel(afterReceipt: true);
        if (!here()) return;
      }
      final after = _petForOwner(_pets, memberId);
      final samePet = before != null && after != null && before.id == after.id;
      final leveledUp = samePet && after.level > before.level;
      if (celebrate &&
          submittedEpoch == _backgroundEpoch &&
          ref.read(authProvider).user?.id == user.id) {
        unawaited(
          ref
              .read(companionRoutineProvider(user.id))
              .valueOrNull
              ?.acknowledge(growth: leveledUp),
        );
        if (samePet) {
          _game.playPetCompletionReaction(
            petId: after.id,
            message: leveledUp
                ? '升级啦！Lv.${after.level}'
                : _taskCompletionMessageFor(points),
            points: points,
            leveledUp: leveledUp,
            level: after.level,
          );
        }
      }
      final growth = _game.reducedMotion && leveledUp
          ? '，${after.name}升到 ${after.level} 级'
          : '';
      _showTopSnackBar(
        receipt.shouldCelebrate
            ? '已给$recipient 记了 $points 分$growth'
            : '已为$recipient 记录，任务分值 $points 分',
        duration: const Duration(seconds: 3),
      );
    } finally {
      if (current() && _activeReceipt == presentation) {
        setState(_dismissReceipt);
      }
    }
  }

  Pet? _petForOwner(Iterable<Pet> pets, int ownerId) {
    for (final pet in pets) {
      if (pet.ownerId == ownerId) {
        return pet;
      }
    }
    return null;
  }

  String _taskCompletionMessageFor(int points) {
    final messages = points >= 20
        ? const <String>['我长大一点啦', '今天又进步啦', '能量满满！', '谢谢你陪我成长', '我变强一点啦']
        : const <String>['谢谢你！', '好开心呀', '收到奖励啦', '任务完成啦', '今天也很棒', '我会继续加油'];

    return messages[_taskCompletionMessageRandom.nextInt(messages.length)];
  }

  Future<void> _handleTaskAddTap() async {
    if (!mounted) {
      return;
    }

    final authState = ref.read(authProvider);
    final user = authState.user;

    if (_isReadOnlyAfterTrial) {
      _showReadOnlyPaywall();
      return;
    }

    if (user?.isAdmin != true) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            '\u4ec5\u7ba1\u7406\u5458\u53ef\u65b0\u589e\u4efb\u52a1',
          ),
        ),
      );

      return;
    }

    final familyId = user?.familyId;
    if (user == null || familyId == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请先创建家庭后再添加任务')));
      return;
    }

    if (!_canAddTask) return;
    if (_homeTasks.length >= HomeSceneGame.maxTaskCount) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            '\u4efb\u52a1\u6570\u91cf\u5df2\u8fbe\u4e0a\u9650\uff0c\u6700\u591a\u53ea\u80fd\u6dfb\u52a0 12 \u4e2a',
          ),
        ),
      );

      return;
    }

    await _showTaskEditorDialog(actor: user.id, family: familyId);
  }

  Future<TaskEditOutcome?> _showTaskEditorDialog({
    required int actor,
    required int family,
    FamilyTask? task,
  }) async {
    if (!_visible) return null;
    final version = _accountVersion;
    bool current() =>
        mounted &&
        _accountVersion == version &&
        ref.read(authProvider).user?.id == actor &&
        ref.read(authProvider).user?.familyId == family;
    final creation = task == null
        ? ref.read(familyCreationProvider).draft()
        : null;
    final result = await showAppModalDialog<TaskEditOutcome>(
      context: context,
      barrierLabel: '关闭任务编辑',
      blurSigma: 7,
      barrierTint: const Color(0x32674A30),
      transitionDuration: const Duration(milliseconds: 220),
      beginScale: 0.96,
      beginYOffset: 16,
      pageBuilder: (_) => TaskEditorDialog(
        creation: creation,
        actor: actor,
        family: family,
        editing: task != null,
        initialTitle: task?.title,
        initialPoints: task?.points,
        background: const _TaskDialogPanelBackground(),
        onSave: (name, points) async {
          void checkAccess() {
            if (!current() || !_isAdmin || _isReadOnlyAfterTrial) {
              throw StateError(_membershipRequiredMessage);
            }
          }

          checkAccess();
          if (task == null) {
            return creation!.submit(
              details: (title: name, points: points),
              choose: () => showFamilyCreationChoice(
                context,
                creation,
                addingMember: false,
              ),
              write: (submissionId) async {
                checkAccess();
                await ref
                    .read(familyServiceProvider)
                    .createTask(
                      accountId: actor,
                      familyId: family,
                      title: name,
                      points: points,
                      submissionId: submissionId,
                    );
              },
            );
          }
          final dio = ref.read(apiClientProvider).dio;
          final options = Options(extra: {'expectedUserId': actor});
          await dio.put(
            '/api/tasks/${task.id}',
            data: {'title': name, if (points != task.points) 'points': points},
            options: options,
          );
          return true;
        },
      ),
    );
    if (!current()) return null;
    final saved = result == TaskEditOutcome.saved;
    // Confirmed creations notify the visible board directly, even if this
    // editor belongs to an earlier visit that has already been disposed.
    if ((saved && task != null) || (!saved && creation?.unconfirmed == true)) {
      _pendingTaskWrite = saved ? _TaskWrite.saved : _TaskWrite.unconfirmed;
      await _loadHomeTasks();
    }
    return result;
  }

  Future<bool> _confirmDeleteTask(String taskLabel) async {
    if (_isReadOnlyAfterTrial) {
      _showReadOnlyPaywall();
      return false;
    }

    final result = await showAppModalDialog<bool>(
      context: context,
      barrierLabel: 'task_delete_confirm_dialog',
      blurSigma: 6,
      barrierTint: const Color(0x663C2A1D),
      transitionDuration: const Duration(milliseconds: 220),
      beginScale: 0.94,
      beginYOffset: 18,
      pageBuilder: (dialogContext) {
        return _TaskDeleteConfirmDialog(
          taskLabel: taskLabel,
          onCancel: () => Navigator.of(dialogContext).pop(false),
          onDelete: () => Navigator.of(dialogContext).pop(true),
        );
      },
    );

    return result ?? false;
  }

  List<CompletionTarget> _unlistedCompletions() {
    if (_pendingRecipients.isEmpty || _taskSnapshot.value.isLoading) {
      return const [];
    }
    final user = ref.read(authProvider).user;
    if (user == null || user.familyId == null) return const [];
    final members = ref.read(familyProvider).members.map((m) => m.id).toSet();
    final active = _homeTasks.map((t) => t.id).toSet();
    return [
      for (final item in _pendingRecipients.entries)
        if (!active.contains(item.key))
          for (final memberId in item.value)
            if (members.contains(memberId))
              (
                accountId: user.id,
                familyId: user.familyId!,
                taskId: item.key,
                memberId: memberId,
              ),
    ];
  }

  Future<void> _showPendingReceipts() async {
    if (_choosingCompletion) return;
    final version = _accountVersion;
    _choosingCompletion = true;
    try {
      try {
        await ref.read(familyProvider.notifier).loadFamily(reusePending: true);
      } catch (error) {
        if (mounted && version == _accountVersion) {
          showFriendlyApiErrorSnackBar(
            context,
            error,
            fallbackMessage: '未能核对家庭成员，请稍后重试',
          );
        }
        return;
      }
      if (!mounted || version != _accountVersion) return;
      final targets = _unlistedCompletions();
      if (targets.isEmpty) return;
      await showAppModalDialog<void>(
        context: context,
        barrierLabel: '关闭核对',
        blurSigma: 6,
        barrierTint: PickStarPetDialogTheme.barrierTint,
        beginScale: 0.95,
        beginYOffset: 16,
        pageBuilder: (_) => PendingTaskReceiptsDialog(targets: targets),
      );
      if (mounted && version == _accountVersion) await _syncPendingRecipients();
    } finally {
      _choosingCompletion = false;
    }
  }

  Future<void> _syncPendingRecipients() async {
    final version = _accountVersion;
    final user = ref.read(authProvider).user;
    final familyId = user?.familyId;
    if (user == null || familyId == null) return;
    try {
      final pending = await ref
          .read(familyServiceProvider)
          .pendingRecipients(user.id, familyId);
      if (!mounted || version != _accountVersion) return;
      if (pending.isEmpty && _pendingRecipients.isEmpty) return;
      setState(() => _pendingRecipients = pending);
    } catch (error) {
      debugPrint('读取待核对打卡失败：${error.runtimeType}');
    }
  }

  void _scheduleTaskExpiry({bool onOpen = false}) {
    _taskExpiryTimer?.cancel();
    if (!_taskPanelVisible) return;
    final delay = FamilyTask.nextRefresh(_homeTasks, onOpen: onOpen);
    if (delay != null) _taskExpiryTimer = Timer(delay, _loadHomeTasks);
  }

  void _publishTasks(List<FamilyTask> tasks) {
    setState(() {
      _taskSnapshot.value = AsyncData(tasks);
      _taskPanelFirstTask = _taskPanelFirstTask.clamp(
        0,
        math.max(0, _homeTasks.length - 1),
      );
    });
    _scheduleTaskExpiry();
    _syncGameTasksFromServer();
  }

  Future<void> _loadHomeTasks() async {
    if (!mounted) return;
    final load = ++_taskLoadVersion;
    final revision = ref.read(familyCreationProvider).taskRevision;
    _loadingTaskRevision = revision;
    final user = ref.read(authProvider).user;
    final familyId = user?.familyId;

    if (user == null || familyId == null) {
      _publishTasks(const []);
      return;
    }

    _taskSnapshot.value = const AsyncLoading<List<FamilyTask>>()
        .copyWithPrevious(_taskSnapshot.value);
    try {
      final dio = ref.read(apiClientProvider).dio;
      final response = await dio.get(
        '/api/families/$familyId/tasks',
        options: Options(extra: {'expectedUserId': user.id}),
      );
      if (!mounted ||
          load != _taskLoadVersion ||
          ref.read(authProvider).user?.familyId != familyId) {
        return;
      }
      final payload = response.data;

      if (payload is! List) {
        throw const FormatException('任务列表返回异常');
      }

      final tasks = payload
          .whereType<Map>()
          .where((task) => task['is_active'] != false)
          .map(FamilyTask.fromJson)
          .toList(growable: false);

      // A receipt arriving during this read still needs a newer snapshot.
      _lastReadTaskRevision = revision;
      _pendingTaskWrite = null;
      _publishTasks(tasks);
    } catch (error, stack) {
      if (mounted &&
          load == _taskLoadVersion &&
          ref.read(authProvider).user?.familyId == familyId) {
        _taskSnapshot.value = AsyncError<List<FamilyTask>>(
          error,
          stack,
        ).copyWithPrevious(_taskSnapshot.value);
        showFriendlyApiErrorSnackBar(
          context,
          error,
          fallbackMessage:
              '\u52a0\u8f7d\u4efb\u52a1\u5931\u8d25\uff0c\u8bf7\u7a0d\u540e\u91cd\u8bd5',
        );
      }
    }
  }

  void _syncGameTasksFromServer() {
    final seeds = _homeTasks
        .map(
          (item) => HomeSceneTaskSeed(title: item.title, points: item.points),
        )
        .toList();

    _game.replaceTaskEntries(seeds);
    _refreshHomeGuideProgress();
  }

  void _syncGamePetsFromServer() {
    // FamilyNotifier keeps one current pet per member in owner order.
    _game.replacePetEntries([
      for (final pet in _pets)
        HomeScenePetSeed(
          petId: pet.id,
          petType: _homePetTypeFor(pet),
          level: pet.level,
        ),
    ]);
    _refreshHomeGuideProgress();
  }

  String _homePetTypeFor(Pet pet) {
    final normalized = normalizePetType(pet.petType, fallback: '');
    if (normalized.isNotEmpty) {
      return normalized;
    }
    return switch (pet.petType.trim().toLowerCase()) {
      'panda' => 'cat',
      'bird' => 'rabbit',
      'fish' => 'turtle',
      _ => selectablePetTypes[pet.id % selectablePetTypes.length],
    };
  }

  Pet? _findPetById(int petId) {
    for (final pet in _pets) {
      if (pet.id == petId) {
        return pet;
      }
    }

    return null;
  }

  Future<void> _openPetDetail(int petId, String avatarAssetPath) async {
    final selectedPet = _findPetById(petId);

    if (selectedPet != null) {
      await _showPetDetailDialog(selectedPet, avatarAssetPath: avatarAssetPath);
      return;
    }

    await _refreshFamily(reusePending: true);
    if (!mounted) {
      return;
    }

    final refreshedPet = _findPetById(petId);
    if (refreshedPet == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('当前家庭还没有宠物，先去创建一个吧')));
      return;
    }

    await _showPetDetailDialog(refreshedPet, avatarAssetPath: avatarAssetPath);
  }

  Future<void> _showPetDetailDialog(
    Pet pet, {
    required String avatarAssetPath,
  }) async {
    if (!mounted) {
      return;
    }

    await _whileCovered(
      showPetDetailDialog(context, pet: pet, avatarAssetPath: avatarAssetPath),
    );
    if (mounted) {
      await _refreshFamily();
    }
  }

  void _clearTopSnackBar() {
    _topSnackBarTimer?.cancel();
    _topSnackBarTimer = null;
    _topSnackBarEntry?.remove();
    _topSnackBarEntry = null;
  }

  void _showTopSnackBar(
    String message, {
    VoidCallback? onTap,
    Duration duration = _topSnackBarDuration,
  }) {
    _clearTopSnackBar();

    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message), duration: duration));
      return;
    }

    final topPadding = MediaQuery.paddingOf(context).top;
    final entry = OverlayEntry(
      builder: (context) {
        return Positioned(
          top: topPadding + 14,
          left: 16,
          right: 16,
          child: SafeArea(
            bottom: false,
            child: _HomeTopNoticeCard(message: message, onTap: onTap),
          ),
        );
      },
    );

    _topSnackBarEntry = entry;
    overlay.insert(entry);
    _topSnackBarTimer = Timer(duration, _clearTopSnackBar);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clearTopSnackBar();
    _taskExpiryTimer?.cancel();
    _taskSnapshot.dispose();
    _taskPanelController.dispose();
    _game.startExitAnimation();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(coreMutationBlockedProvider);
    final reduce = MediaQuery.disableAnimationsOf(context);
    _game.setReducedMotion(reduce);
    if (reduce && _taskPanelController.isAnimating) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            !_game.reducedMotion ||
            !_taskPanelController.isAnimating) {
          return;
        }
        _taskPanelController.stop(canceled: false);
        _taskPanelController.value = _taskPanelExpanded ? 1 : 0;
      });
    }
    if (_taskPanelVisible) {
      ref.watch(familyProvider.select((state) => state.members));
      ref.watch(authProvider.select((state) => state.user?.isAdmin));
    }

    ref.listen<String>(authProvider.select(_homeGuideAuthScopeSignature), (
      previous,
      next,
    ) {
      if (previous == next) {
        return;
      }

      if (!mounted) return;
      _accountVersion++;
      _taskLoadVersion++;
      _clearTopSnackBar();
      setState(() {
        _homeGuideLoading = true;
        _homeGuideProgress = null;
        _homeGuideCompletionPaywallQueued = false;
        _pendingTaskWrite = null;
        _lastReadTaskRevision = 0;
        _taskSnapshot.value = const AsyncData([]);
        _pendingRecipients = const {};
        _taskPanelFirstTask = 0;
        _dismissReceipt();
        _taskExpiryTimer?.cancel();
      });
      _syncGameTasksFromServer();
      // The new account gets its own keyed scene and requests in initState.
    });

    ref.listen(
      familyCreationProvider.select((session) => session.taskRevision),
      (previous, revision) {
        if (!mounted || !_taskPanelVisible || revision <= (previous ?? 0)) {
          return;
        }
        _pendingTaskWrite = _TaskWrite.saved;
        unawaited(_loadHomeTasks());
      },
    );

    // FamilyNotifier owns reloads on account changes and after mutations.
    // Rendering a new snapshot must never trigger a new network request.
    ref.listen(familyProvider.select((state) => state.members), (_, _) {
      _syncGamePetsFromServer();
    });
    ref.listen(
      authProvider.select((state) => state.user?.isAdmin),
      (_, _) => _refreshHomeGuideProgress(),
    );

    ref.listen<SubscriptionState>(subscriptionProvider, (previous, next) {
      if (previous?.isInitialized == next.isInitialized &&
          previous?.accessAllowed == next.accessAllowed &&
          previous?.paywallRequired == next.paywallRequired) {
        return;
      }
      _maybeShowHomeGuideCompletionPaywall();
    });

    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final guideStep = _homeGuideProgress?.currentStep;
        // Keep the pending step so a successful image retry resumes the guide.
        final shouldShowGuideOverlay =
            _shouldShowHomeGuideOverlay &&
            !(guideStep == HomeGuideStep.petArea && _game.allPetImagesFailed);
        _game.setHomeGuideStep(shouldShowGuideOverlay ? guideStep : null);
        _game.setHomeGuidePetFrozen(shouldShowGuideOverlay);
        return ColoredBox(
          color: const Color(0xFFF6E8CB),
          child: Stack(
            fit: StackFit.expand,
            children: [
              RiverpodAwareGameWidget<HomeSceneGame>(
                key: _gameKey,
                game: _game,
                loadingBuilder: (BuildContext context) {
                  return const Center(child: CircularProgressIndicator());
                },
                errorBuilder: (BuildContext context, Object error) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Text(
                        '\u9996\u9875\u573a\u666f\u52a0\u8f7d\u5931\u8d25\uff1a$error',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Color(0xFF6F4D35),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  );
                },
              ),
              if (!shouldShowGuideOverlay && !_taskPanelVisible)
                HomeSceneSemantics(game: _game),
              if (_taskPanelVisible)
                PopScope(
                  canPop: false,
                  onPopInvokedWithResult: (didPop, _) {
                    if (!didPop) unawaited(_hideTaskPanel());
                  },
                  child: ValueListenableBuilder(
                    valueListenable: _taskSnapshot,
                    builder: (_, _, _) => _buildAnimatedTaskPanelOverlay(size),
                  ),
                ),
              if (shouldShowGuideOverlay)
                Builder(
                  builder: (context) {
                    final anchorRect = _homeGuideAnchorRect(size);
                    final step = guideStep;
                    if (step == null || step == HomeGuideStep.done) {
                      return const SizedBox.shrink();
                    }
                    return HomeGuideOverlay(
                      step: step,
                      anchorRect: anchorRect,
                      screenSize: size,
                      targetAssetPath: _game.guideTargetAssetPath(step),
                      targetAssetCropRect: _game.guideTargetAssetCropRect(step),
                      onHotspotTap: () => _game.activateHotspot(
                        () => _handleHomeGuideHotspotTap(step),
                      ),
                      onSkip: _skipHomeGuide,
                    );
                  },
                ),
              if (!_taskPanelVisible)
                _FamilySpaceHeader(
                  sceneHeight: size.height,
                  guiding: shouldShowGuideOverlay,
                ),
            ],
          ),
        );
      },
    );
  }
}

class _FamilySpaceHeader extends ConsumerWidget {
  const _FamilySpaceHeader({required this.sceneHeight, required this.guiding});

  final bool guiding;

  final double sceneHeight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final blocked = ref.watch(coreMutationBlockedProvider);
    // The task note hangs near the top-left corner on short screens.
    final headerBottom =
        MediaQuery.paddingOf(context).top + 4 + kMinInteractiveDimension;
    final compact = blocked || headerBottom > sceneHeight * 0.13;
    final titleFits =
        !guiding &&
        !compact &&
        MediaQuery.sizeOf(context).width >= 344 &&
        MediaQuery.textScalerOf(context).scale(18) <= 23;
    return Positioned(
      left: 12,
      right: 12,
      top: 4,
      child: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (blocked) const MembershipStatusBanner(),
            Stack(
              alignment: Alignment.centerLeft,
              children: [
                if (titleFits)
                  IgnorePointer(
                    child: Center(
                      child: Semantics(
                        header: true,
                        child: const Text(
                          '我们的家',
                          style: TextStyle(
                            color: Color(0xff573417),
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            shadows: [
                              Shadow(
                                color: Color(0xffffedbc),
                                offset: Offset(0, 1.5),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                PersonalModeButton(compact: compact),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _HomeTopNoticeCard extends StatelessWidget {
  const _HomeTopNoticeCard({required this.message, this.onTap});

  final String message;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    if (message == _membershipRequiredMessage) {
      return MembershipStatusBanner(onTap: onTap);
    }

    final content = DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xFF3A2B22).withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(14),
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
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );

    return Material(
      color: Colors.transparent,
      child: IgnorePointer(
        ignoring: onTap == null,
        child: Align(
          alignment: Alignment.topCenter,
          child: onTap == null
              ? content
              : InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: onTap,
                  child: content,
                ),
        ),
      ),
    );
  }
}

class _TaskPanelAddButton extends StatefulWidget {
  const _TaskPanelAddButton({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_TaskPanelAddButton> createState() => _TaskPanelAddButtonState();
}

class _TaskPanelAddButtonState extends State<_TaskPanelAddButton> {
  static const Duration _feedbackHoldDuration = Duration(milliseconds: 110);

  bool _pressed = false;
  bool _tapPending = false;

  void _setPressed(bool pressed) {
    if (_pressed == pressed) {
      return;
    }
    setState(() => _pressed = pressed);
  }

  void _handleTap() {
    if (_tapPending) {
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
      widget.onTap();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '\u6dfb\u52a0\u4efb\u52a1',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _handleTap,
        onTapDown: (_) => _setPressed(true),
        onTapCancel: () {
          if (!_tapPending) {
            _setPressed(false);
          }
        },
        child: AnimatedScale(
          duration: const Duration(milliseconds: 90),
          curve: Curves.easeOutCubic,
          scale: _pressed && !MediaQuery.disableAnimationsOf(context)
              ? 0.88
              : 1,
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 90),
            opacity: _pressed ? 0.76 : 1,
            child: Image.asset(
              TaskBoardReferenceAsset.addTaskButton,
              fit: BoxFit.contain,
              filterQuality: FilterQuality.high,
            ),
          ),
        ),
      ),
    );
  }
}

class _TaskContextSpriteMenu extends StatelessWidget {
  const _TaskContextSpriteMenu({required this.anchorInOverlay});

  final Offset anchorInOverlay;

  static const double _menuWidth = 190;

  static const double _menuHeight = _menuWidth * (169 / 135);

  static const double _screenPadding = PickStarPetDialogGutter.small;

  Offset _resolveMenuOffset(Size screenSize) {
    var left = anchorInOverlay.dx + 8;

    var top = anchorInOverlay.dy + 8;

    if (left + _menuWidth > screenSize.width - _screenPadding) {
      left = screenSize.width - _menuWidth - _screenPadding;
    }

    if (left < _screenPadding) {
      left = _screenPadding;
    }

    if (top + _menuHeight > screenSize.height - _screenPadding) {
      top = anchorInOverlay.dy - _menuHeight - 8;
    }

    if (top < _screenPadding) {
      top = _screenPadding;
    }

    return Offset(left, top);
  }

  @override
  Widget build(BuildContext context) {
    final offset = _resolveMenuOffset(MediaQuery.sizeOf(context));

    return Material(
      color: Colors.transparent,

      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,

              onTap: () => Navigator.of(context).pop(),
            ),
          ),

          Positioned(
            left: offset.dx,

            top: offset.dy,

            child: SizedBox(
              width: _menuWidth,

              height: _menuHeight,

              child: Stack(
                children: [
                  Positioned.fill(
                    child: Image.asset(
                      _taskContextMenuBoardAsset,
                      fit: BoxFit.fill,
                      filterQuality: FilterQuality.high,
                    ),
                  ),

                  Positioned.fill(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(26, 18, 26, 16),

                      child: Column(
                        children: [
                          _TaskContextSpriteButton(
                            assetPath: _taskContextMenuEditButtonAsset,

                            label: '\u7f16\u8f91',

                            onTap: () => Navigator.of(
                              context,
                            ).pop(_TaskPanelRowAction.edit),
                          ),

                          const SizedBox(height: 7),

                          _TaskContextSpriteButton(
                            assetPath: _taskContextMenuDeleteButtonAsset,

                            label: '\u5220\u9664',

                            textColor: const Color(0xFF6A3A2D),

                            onTap: () => Navigator.of(
                              context,
                            ).pop(_TaskPanelRowAction.delete),
                          ),

                          const SizedBox(height: 7),

                          _TaskContextSpriteButton(
                            assetPath: _taskContextMenuCompleteButtonAsset,

                            label: '\u5b8c\u6210',

                            textColor: const Color(0xFF4F6B3A),

                            useSpriteBackground: false,

                            plainBackgroundColor: const Color(0xFFE7E8DD),

                            onTap: () => Navigator.of(
                              context,
                            ).pop(_TaskPanelRowAction.complete),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TaskContextSpriteButton extends StatefulWidget {
  const _TaskContextSpriteButton({
    required this.assetPath,

    required this.label,

    required this.onTap,

    this.textColor = const Color(0xFF4D3623),

    this.useSpriteBackground = true,

    this.plainBackgroundColor = const Color(0xFFE8DDD0),
  });

  final String assetPath;

  final String label;

  final VoidCallback onTap;

  final Color textColor;

  final bool useSpriteBackground;

  final Color plainBackgroundColor;

  @override
  State<_TaskContextSpriteButton> createState() =>
      _TaskContextSpriteButtonState();
}

class _TaskContextSpriteButtonState extends State<_TaskContextSpriteButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 120 / 54,

      child: GestureDetector(
        behavior: HitTestBehavior.opaque,

        onTapDown: (_) => setState(() => _pressed = true),

        onTapCancel: () => setState(() => _pressed = false),

        onTapUp: (_) => setState(() => _pressed = false),

        onTap: widget.onTap,

        child: AnimatedScale(
          scale: _pressed ? 0.975 : 1,

          duration: const Duration(milliseconds: 80),

          curve: Curves.easeOut,

          child: Stack(
            fit: StackFit.expand,

            children: [
              if (widget.useSpriteBackground)
                Image.asset(
                  widget.assetPath,
                  fit: BoxFit.fill,
                  filterQuality: FilterQuality.high,
                )
              else
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: widget.plainBackgroundColor,
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(
                      color: const Color(0xFF9F876E),
                      width: 1.4,
                    ),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x22000000),
                        offset: Offset(0, 1.2),
                        blurRadius: 2,
                      ),
                    ],
                  ),
                ),

              Center(
                child: Text(
                  widget.label,

                  style: TextStyle(
                    color: widget.textColor,

                    fontWeight: FontWeight.w800,

                    fontSize: 14,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TaskDeleteConfirmDialog extends StatelessWidget {
  const _TaskDeleteConfirmDialog({
    required this.taskLabel,
    required this.onCancel,
    required this.onDelete,
  });

  final String taskLabel;
  final VoidCallback onCancel;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.sizeOf(context);
    final panelSize = _taskMutationDialogSize(
      screenSize,
      horizontalGutter: PickStarPetDialogGutter.small,
    );

    return SafeArea(
      minimum: const EdgeInsets.fromLTRB(
        PickStarPetDialogGutter.small,
        24,
        PickStarPetDialogGutter.small,
        24,
      ),
      child: Center(
        child: Transform.translate(
          offset: Offset(
            _taskDialogVisibleCenterOffset(panelSize.width),
            screenSize.height * 0.025,
          ),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {},
            child: Material(
              color: Colors.transparent,
              child: SizedBox(
                width: panelSize.width,
                height: panelSize.height,
                child: _TaskDeleteConfirmPanel(
                  taskLabel: taskLabel,
                  onCancel: onCancel,
                  onDelete: onDelete,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TaskDeleteConfirmPanel extends StatelessWidget {
  const _TaskDeleteConfirmPanel({
    required this.taskLabel,
    required this.onCancel,
    required this.onDelete,
  });

  final String taskLabel;
  final VoidCallback onCancel;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final panelSize = constraints.biggest;
        final width = panelSize.width;
        final height = panelSize.height;
        final messageFontSize = taskLabel.runes.length > 10
            ? width * 0.034
            : width * 0.039;
        final cancelButtonAspectRatio =
            _taskDeleteMemberCancelButtonRegion.width /
            _taskDeleteMemberCancelButtonRegion.height;
        final deleteButtonAspectRatio =
            _taskDeleteMemberConfirmButtonRegion.width /
            _taskDeleteMemberConfirmButtonRegion.height;
        final buttonGap = width * 0.035;
        final buttonMaxGroupWidth = width * 0.70;
        final buttonHeight = math.min(
          height * 0.112,
          (buttonMaxGroupWidth - buttonGap) /
              (cancelButtonAspectRatio + deleteButtonAspectRatio),
        );
        final cancelButtonWidth = buttonHeight * cancelButtonAspectRatio;
        final deleteButtonWidth = buttonHeight * deleteButtonAspectRatio;
        final buttonGroupWidth =
            cancelButtonWidth + buttonGap + deleteButtonWidth;
        final buttonLeft = (width - buttonGroupWidth) * 0.5;

        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(child: const _TaskDialogPanelBackground()),
            Positioned(
              top: height * 0.052,
              left: width * 0.5 - width * 0.086,
              width: width * 0.172,
              height: height * 0.185,
              child: Image.asset(
                _taskDeleteTrashAsset,
                fit: BoxFit.contain,
                filterQuality: FilterQuality.high,
              ),
            ),
            Positioned(
              top: height * 0.255,
              left: width * 0.5 - width * 0.205,
              width: width * 0.41,
              height: height * 0.116,
              child: Image.asset(
                _taskDeleteTitleAsset,
                fit: BoxFit.contain,
                filterQuality: FilterQuality.high,
              ),
            ),
            Positioned(
              top: height * 0.383,
              left: width * 0.06,
              right: width * 0.06,
              height: height * 0.105,
              child: Center(
                child: Text(
                  '确认删除任务「$taskLabel」吗？',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: const Color(0xFF4D3322),
                    fontSize: messageFontSize,
                    fontWeight: FontWeight.w800,
                    height: 1.14,
                  ),
                ),
              ),
            ),
            Positioned(
              top: height * 0.492,
              left: 0,
              right: 0,
              height: height * 0.065,
              child: Center(
                child: Text(
                  '删除后无法恢复',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: const Color(0xFF4D3322).withValues(alpha: 0.38),
                    fontFamily: 'PickStarPetFont',
                    fontSize: width * 0.038,
                    fontWeight: FontWeight.w800,
                    height: 1,
                  ),
                ),
              ),
            ),
            Positioned(
              top: height * 0.565,
              left: width * 0.31,
              width: width * 0.38,
              height: height * 0.19,
              child: FamilySpriteSlice(
                assetPath: _taskDeleteMemberButtonSpriteAsset,
                sheetSize: _taskDeleteMemberButtonSpriteSheetSize,
                region: _taskDeleteMemberIllustrationRegion,
                fit: BoxFit.contain,
                sampleInset: 0,
              ),
            ),
            Positioned(
              left: buttonLeft,
              bottom: height * 0.074,
              width: cancelButtonWidth,
              height: buttonHeight,
              child: _TaskDeleteActionButton(
                semanticLabel: '取消',
                region: _taskDeleteMemberCancelButtonRegion,
                onPressed: onCancel,
              ),
            ),
            Positioned(
              left: buttonLeft + cancelButtonWidth + buttonGap,
              bottom: height * 0.074,
              width: deleteButtonWidth,
              height: buttonHeight,
              child: _TaskDeleteActionButton(
                semanticLabel: '删除',
                region: _taskDeleteMemberConfirmButtonRegion,
                onPressed: onDelete,
              ),
            ),
            Positioned(
              top: 0,
              right: width * 0.005,
              width: width * 0.124,
              height: width * 0.124,
              child: _TaskDialogCloseButton(onPressed: onCancel),
            ),
          ],
        );
      },
    );
  }
}

class _TaskDeleteActionButton extends StatefulWidget {
  const _TaskDeleteActionButton({
    required this.semanticLabel,
    required this.region,
    required this.onPressed,
  });

  final String semanticLabel;
  final Rect region;
  final VoidCallback onPressed;

  @override
  State<_TaskDeleteActionButton> createState() =>
      _TaskDeleteActionButtonState();
}

class _TaskDeleteActionButtonState extends State<_TaskDeleteActionButton> {
  bool _pressed = false;

  void _setPressed(bool pressed) {
    if (_pressed == pressed) {
      return;
    }
    setState(() => _pressed = pressed);
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: widget.semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onPressed,
        onTapDown: (_) => _setPressed(true),
        onTapCancel: () => _setPressed(false),
        onTapUp: (_) => _setPressed(false),
        child: AnimatedScale(
          duration: const Duration(milliseconds: 90),
          curve: Curves.easeOutCubic,
          scale: _pressed ? 0.97 : 1,
          child: FamilySpriteSlice(
            assetPath: _taskDeleteMemberButtonSpriteAsset,
            sheetSize: _taskDeleteMemberButtonSpriteSheetSize,
            region: widget.region,
            fit: BoxFit.contain,
            sampleInset: 0,
          ),
        ),
      ),
    );
  }
}

class _TaskDialogPanelBackground extends StatelessWidget {
  const _TaskDialogPanelBackground();

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Image.asset(
          _taskDialogPanelBackgroundAsset,
          fit: BoxFit.fill,
          filterQuality: FilterQuality.high,
        ),
        const Positioned.fill(
          child: IgnorePointer(
            child: SourceScaledRRectBorder(
              sourceSize: Size(1149, 1369),
              sourceRect: Rect.fromLTRB(48, 43, 1098, 1315),
              sourceRadius: Radius.elliptical(58, 64),
              color: _taskDialogOuterBorderColor,
              strokeWidth: 2.4,
            ),
          ),
        ),
      ],
    );
  }
}

class _TaskDialogCloseButton extends StatelessWidget {
  const _TaskDialogCloseButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '关闭',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: Image.asset(
          _sharedCloseButtonAsset,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.high,
        ),
      ),
    );
  }
}
