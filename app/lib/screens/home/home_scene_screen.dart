import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/auth_provider.dart';

import 'game/home_scene_game.dart';
import 'home_scene_flame_view.dart';

class HomeSceneScreen extends ConsumerWidget {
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
  Widget build(BuildContext context, WidgetRef ref) {
    final household = ref.watch(
      authProvider.select((state) => (state.user?.id, state.user?.familyId)),
    );
    final width = MediaQuery.sizeOf(context).width;
    final device = width >= 900
        ? HomeSceneDevice.tablet
        : HomeSceneDevice.mobile;

    return HomeSceneFlameView(
      key: ValueKey(household),
      device: device,
      openTasksPanelOnStart: openTasksPanelOnStart,
      openFamilyPanelOnStart: openFamilyPanelOnStart,
      openShopPanelOnStart: openShopPanelOnStart,
    );
  }
}
