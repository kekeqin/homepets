import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/auth_provider.dart';
import '../../providers/family_provider.dart';
import '../../services/companion_routine.dart';

import 'game/home_scene_game.dart';
import 'home_scene_flame_view.dart';

class HomeSceneScreen extends ConsumerStatefulWidget {
  const HomeSceneScreen({
    super.key,
    this.openTasksPanelOnStart = false,
    this.openFamilyPanelOnStart = false,
    this.openShopPanelOnStart = false,
  });

  final bool openTasksPanelOnStart;
  final bool openFamilyPanelOnStart;
  final bool openShopPanelOnStart;

  @override
  ConsumerState<HomeSceneScreen> createState() => _HomeSceneScreenState();
}

class _HomeSceneScreenState extends ConsumerState<HomeSceneScreen> {
  @override
  void initState() {
    super.initState();
    // One load per route entry. FamilyNotifier handles account switches even
    // when a different key replaces the entire Flame view below.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(
          ref
              .read(familyProvider.notifier)
              .refreshInBackground(reusePending: true),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final household = ref.watch(
      authProvider.select((state) => (state.user?.id, state.user?.familyId)),
    );
    final media = MediaQuery.of(context);
    final routine = ref
        .watch(companionRoutineProvider(household.$1))
        .valueOrNull;
    final width = media.size.width;
    final device = width >= 900
        ? HomeSceneDevice.tablet
        : HomeSceneDevice.mobile;

    // Keep the floor and its tap targets clear of system navigation.
    return MediaQuery(
      data: media.copyWith(
        disableAnimations:
            media.disableAnimations || routine?.reducedMotion == true,
      ),
      child: ColoredBox(
        color: const Color(0xFFE77F48),
        child: SafeArea(
          top: false,
          maintainBottomViewPadding: true,
          child: HomeSceneFlameView(
            key: ValueKey(household),
            device: device,
            openTasksPanelOnStart: widget.openTasksPanelOnStart,
            openFamilyPanelOnStart: widget.openFamilyPanelOnStart,
            openShopPanelOnStart: widget.openShopPanelOnStart,
          ),
        ),
      ),
    );
  }
}
