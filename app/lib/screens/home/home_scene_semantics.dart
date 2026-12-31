import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/family_provider.dart';
import 'game/home_scene_game.dart';

/// Mirrors the resting positions of the interactive Flame sprites. The boxes
/// do not participate in pointer hit testing, so Flame keeps its tap effects.
class HomeSceneSemantics extends ConsumerWidget {
  const HomeSceneSemantics({super.key, required this.game});

  final HomeSceneGame game;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final members = ref.watch(familyProvider.select((state) => state.members));
    final petNames = <int, String>{};
    for (final member in members) {
      final pet = member.pet;
      if (pet == null) continue;
      final owner = member.displayName(showId: member.needsIdIn(members));
      petNames[pet.id] = '$owner的${pet.name}，${pet.level}级';
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        for (final target in game.accessibleHotspots(petNames))
          Positioned.fromRect(
            rect: target.rect,
            child: Semantics(
              container: true,
              button: true,
              label: target.label,
              onTap: target.onTap,
              child: const SizedBox.expand(),
            ),
          ),
      ],
    );
  }
}
