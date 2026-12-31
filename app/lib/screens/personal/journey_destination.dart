import 'package:flutter/material.dart';

import 'companion_backdrop.dart';
import 'companion_day.dart';
import 'personal_theme.dart';
import 'piglet.dart';

/// Returns only the selected catalog index. The home screen owns entitlement
/// checks and starts the journey after rechecking the active account.
Future<int?> chooseDestination(
  BuildContext context,
  CompanionDay day, {
  int? preferred,
}) => showModalBottomSheet<int>(
  context: context,
  useRootNavigator: false,
  isScrollControlled: true,
  useSafeArea: true,
  constraints: const BoxConstraints(maxWidth: 520),
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
  ),
  builder: (context) => SafeArea(
    top: false,
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      header: true,
                      child: const Text(
                        '今天去哪里？',
                        style: TextStyle(
                          fontSize: 23,
                          fontWeight: FontWeight.w800,
                          color: PersonalPalette.ink,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      day.trips.isEmpty ? '第一次旅行，出发后马上回来。' : '这趟旅行需要 30 分钟。',
                      style: TextStyle(
                        color: PersonalSurfaces.of(context).muted,
                      ),
                    ),
                  ],
                ),
              ),
              ExcludeSemantics(
                child: Piglet(
                  faceOnly: true,
                  size: 64,
                  animate: false,
                  coat: day.coat,
                  experience: day.experience,
                  head: day.slot('head'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          for (final place in preferred == 1 ? const [1, 0] : const [0, 1])
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _Destination(
                index: place,
                selected: preferred == place,
                member: day.home['premium'] == true,
              ),
            ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
        ],
      ),
    ),
  ),
);

class _Destination extends StatelessWidget {
  const _Destination({
    required this.index,
    required this.member,
    required this.selected,
  });
  final int index;
  final bool member, selected;
  @override
  Widget build(BuildContext context) {
    final tones = PersonalSurfaces.of(context);
    final seaside = index == 1;
    final locked = seaside && !member;
    final title = seaside ? '潮汐书屋' : '雨后庭院';
    void select() => Navigator.pop(context, index);
    return Semantics(
      button: true,
      selected: selected,
      label: locked ? '$title，主题会员，查看会员' : '$title，确认出发',
      onTap: select,
      excludeSemantics: true,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: Material(
          child: InkWell(
            onTap: select,
            enableFeedback: false,
            child: Stack(
              children: [
                Positioned.fill(
                  child: CompanionBackdrop(
                    away: true,
                    place: seaside ? 'bookshop' : 'courtyard',
                  ),
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 132),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 58, 12, 12),
                    child: Align(
                      alignment: Alignment.bottomLeft,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: tones.surface.withAlpha(0xfa),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 9,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Wrap(
                                  spacing: 8,
                                  runSpacing: 3,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      title,
                                      style: const TextStyle(
                                        color: PersonalPalette.ink,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 17,
                                      ),
                                    ),
                                    if (selected)
                                      Text(
                                        '已选地点',
                                        style: TextStyle(
                                          color: tones.pine,
                                          fontWeight: FontWeight.w700,
                                          fontSize: 13,
                                        ),
                                      ),
                                    if (seaside)
                                      Text(
                                        '主题会员',
                                        style: TextStyle(
                                          color: tones.amber,
                                          fontWeight: FontWeight.w600,
                                          fontSize: 12,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Icon(
                                locked
                                    ? Icons.lock_outline_rounded
                                    : Icons.arrow_forward_rounded,
                                color: tones.pine,
                                size: 19,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
