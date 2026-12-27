import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/companion_routine.dart';
import '../../services/personal_service.dart';
import 'companion_backdrop.dart';
import 'companion_day.dart';
import 'companion_scene.dart';
import 'little_friend.dart';
import 'personal_theme.dart';
import 'today_goals.dart';
import 'today_journey.dart';

class TodayView extends StatefulWidget {
  const TodayView({
    super.key,
    required this.day,
    required this.reaction,
    this.routine = const CompanionRoutine(),
    required this.onRefresh,
    required this.onMenu,
    required this.onPet,
    required this.onShop,
    required this.onDepart,
    required this.onRead,
    required this.onRelax,
    required this.onResume,
    required this.onPractice,
    required this.onAdd,
    required this.onComplete,
    required this.onDetails,
    required this.onArrange,
  });
  final CompanionDay day;
  final CompanionRoutine routine;
  final String reaction;
  final Future<void> Function() onRefresh;
  final VoidCallback onMenu,
      onPet,
      onShop,
      onDepart,
      onRelax,
      onResume,
      onPractice;
  final ValueChanged<Json> onRead, onComplete;
  final void Function(String title, String period) onAdd;
  final void Function(Json goal, String? action) onDetails;
  final void Function(List<Json> items, int oldIndex, int newIndex) onArrange;

  @override
  State<TodayView> createState() => _TodayViewState();
}

class _TodayViewState extends State<TodayView> {
  final scroll = ScrollController();
  String? sceneOverride;

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(TodayView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.day.trip?['id'] != oldWidget.day.trip?['id'] ||
        oldWidget.day.underway != widget.day.underway ||
        oldWidget.day.place != widget.day.place) {
      sceneOverride = null;
    }
  }

  void expand(double height) {
    if (!scroll.hasClients) return;
    final target = scroll.offset < height * .6
        ? math.min(height, scroll.position.maxScrollExtent)
        : 0.0;
    if (MediaQuery.disableAnimationsOf(context)) {
      scroll.jumpTo(target);
    } else {
      scroll.animateTo(
        target,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final day = widget.day;
    final now = DateTime.now();
    final night = widget.routine.restingAt(now);
    final top = MediaQuery.paddingOf(context).top;
    final place = day.underway ? day.destination : sceneOverride ?? day.place;
    final ground = groundColor(place, night);
    final sheet = switch (place) {
      'room' ||
      'bookshop' => night ? const Color(0xffefe9f0) : const Color(0xffffedce),
      _ => night ? const Color(0xffd5ebe5) : const Color(0xffdcf3d2),
    };
    final scaled = MediaQuery.textScalerOf(context).scale(16);
    final status = night
        ? SystemUiOverlayStyle.light
        : SystemUiOverlayStyle.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: status.copyWith(statusBarColor: Colors.transparent),
      child: LayoutBuilder(
        builder: (context, box) {
          final total = MediaQuery.sizeOf(context).height;
          final roomForScene = box.maxHeight - (scaled > 21 ? 335 : 297);
          final height = math.max(
            160.0,
            math.min(
              math.min(total * (scaled > 21 ? .30 : .365), 430.0),
              math.max(0.0, roomForScene),
            ),
          );
          final scrollKey = PageStorageKey('today-${day.id}-${day.date}');
          return ColoredBox(
            color: ground,
            child: RefreshIndicator(
              edgeOffset: top,
              onRefresh: widget.onRefresh,
              child: CustomScrollView(
                key: scrollKey,
                controller: scroll,
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverToBoxAdapter(
                    child: SizedBox(
                      height: height,
                      child: _Garden(
                        day: day,
                        place: place,
                        night: night,
                        reaction: widget.reaction,
                        onMenu: widget.onMenu,
                        onShop: widget.onShop,
                        onPet: widget.onPet,
                        onKeepsake: day.keepsake == null
                            ? null
                            : () => widget.onRead(day.keepsake!),
                        onChangePlace: () => setState(
                          () => sceneOverride = place == 'room'
                              ? 'courtyard'
                              : 'room',
                        ),
                      ),
                    ),
                  ),
                  PinnedHeaderSliver(
                    child: AnimatedBuilder(
                      animation: scroll,
                      builder: (context, child) {
                        final offset = scroll.hasClients ? scroll.offset : 0.0;
                        final inset = (offset - height + top).clamp(0.0, top);
                        return ColoredBox(
                          color: ground,
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(15, inset + 2, 15, 13),
                            child: child,
                          ),
                        );
                      },
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 600),
                          child: TodayJourney(
                            day: day,
                            onDepart: widget.onDepart,
                            onRead: () => widget.onRead(day.trip!),
                            onResume: widget.onResume,
                          ),
                        ),
                      ),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: Container(
                      decoration: BoxDecoration(
                        color: sheet,
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(29),
                        ),
                      ),
                      alignment: Alignment.topCenter,
                      constraints: BoxConstraints(
                        minHeight: math.max(box.maxHeight - top - 80, 0),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 15),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 600),
                        child: TodayGoals(
                          day: day,
                          onAdd: widget.onAdd,
                          onComplete: widget.onComplete,
                          onExpand: () => expand(height),
                          onDetails: widget.onDetails,
                          onArrange: widget.onArrange,
                          onRelax: widget.onRelax,
                          onResume: widget.onResume,
                          onPractice: widget.onPractice,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _Garden extends StatelessWidget {
  const _Garden({
    required this.day,
    required this.place,
    required this.night,
    required this.reaction,
    required this.onMenu,
    required this.onShop,
    required this.onPet,
    required this.onKeepsake,
    required this.onChangePlace,
  });
  final CompanionDay day;
  final String place, reaction;
  final bool night;
  final VoidCallback onMenu, onShop, onPet, onChangePlace;
  final VoidCallback? onKeepsake;

  @override
  Widget build(BuildContext context) {
    final egg = day.egg;
    return Stack(
      fit: StackFit.expand,
      children: [
        CompanionScene(
          name: day.name,
          head: day.slot('head'),
          neck: day.slot('neck'),
          coat: day.coat,
          experience: day.experience,
          adoptedOn: day.birthday,
          night: night,
          place: place,
          away: day.underway,
          sleeping:
              night &&
              place == 'room' &&
              !day.underway &&
              day.trip?['answer'] != null &&
              reaction.isEmpty,
          edgeToEdge: true,
          furniture: day.furniture,
          onPet: onPet,
          onKeepsake: onKeepsake,
          celebrating: reaction.isNotEmpty,
          message: reaction,
        ),
        if (egg?['following'] == true && egg?['pet'] is String)
          Align(
            alignment: const Alignment(-.57, .66),
            child: IgnorePointer(
              child: LittleFriend(name: egg!['pet'], size: 50),
            ),
          ),
        SafeArea(
          bottom: false,
          minimum: const EdgeInsets.fromLTRB(11, 10, 11, 0),
          child: Align(
            alignment: Alignment.topCenter,
            child: Row(
              children: [
                _Tool(tooltip: '自我照顾', onTap: onMenu, icon: Icons.menu_rounded),
                const Spacer(),
                if (!day.underway)
                  _Tool(
                    tooltip: place == 'room' ? '去庭院' : '回房间',
                    onTap: onChangePlace,
                    icon: place == 'room'
                        ? Icons.yard_rounded
                        : Icons.cottage_rounded,
                  ),
                StarBalance(stars: day.stars, onTap: onShop),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _Tool extends StatelessWidget {
  const _Tool({required this.tooltip, required this.onTap, required this.icon});
  final String tooltip;
  final VoidCallback onTap;
  final IconData icon;

  @override
  Widget build(BuildContext context) => IconButton(
    onPressed: onTap,
    tooltip: tooltip,
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints.tightFor(width: 48, height: 48),
    icon: DecoratedBox(
      decoration: const BoxDecoration(
        color: Color(0xf9fffff9),
        shape: BoxShape.circle,
        boxShadow: [BoxShadow(color: Color(0x290f583f), offset: Offset(0, 2))],
      ),
      child: SizedBox.square(
        dimension: 39,
        child: Icon(icon, color: PersonalPalette.ink, size: 23),
      ),
    ),
  );
}

class StarBalance extends StatelessWidget {
  const StarBalance({super.key, required this.stars, this.onTap});
  final int stars;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Semantics(
    button: onTap != null,
    excludeSemantics: true,
    onTap: onTap,
    label: '星星余额，$stars颗',
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(24),
      child: SizedBox(
        height: 48,
        child: Center(
          child: Container(
            constraints: const BoxConstraints(minHeight: 38, maxWidth: 114),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: const Color(0xf9fffff9),
              borderRadius: BorderRadius.circular(22),
              boxShadow: const [
                BoxShadow(color: Color(0x210f583f), offset: Offset(0, 2)),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.star_rounded,
                  size: 23,
                  color: PersonalPalette.energy,
                ),
                const SizedBox(width: 3),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      '$stars',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: PersonalPalette.ink,
                      ),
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
