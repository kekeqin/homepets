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

typedef GoalFeedback = ({
  int id,
  int count,
  int? revision,
  List<String> status,
  bool credited,
  Duration duration,
});

class TodayView extends StatefulWidget {
  const TodayView({
    super.key,
    required this.day,
    required this.reaction,
    this.feedback,
    this.revealKeepsake,
    this.onRevealed,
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
  final GoalFeedback? feedback;
  final String? revealKeepsake;
  final VoidCallback? onRevealed;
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
  String? highlighted;

  @override
  void initState() {
    super.initState();
    _revealKeepsake();
  }

  void _revealKeepsake() {
    final item = widget.revealKeepsake;
    final day = widget.day;
    if (item == null || day.underway || day.slot('keepsake') != item) return;
    sceneOverride = 'room';
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !identical(widget.day.home, day.home) ||
          widget.revealKeepsake != item ||
          highlighted == item ||
          ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      widget.onRevealed?.call();
      if (scroll.hasClients) scroll.jumpTo(0);
      // Only quote the reply from the trip associated with this actual item.
      final reply = switch (day.keepsake) {
        {
          'keepsake': final id,
          'answer': int _,
          'companion_reply': final String line,
        }
            when id == item =>
          line,
        _ => null,
      };
      final title = day.furniture['keepsake']!.$2;
      setState(() => highlighted = item);
      final notice = ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            reply == null || reply.isEmpty
                ? '「$title」已摆到窗边。'
                : '${day.name}看着「$title」说\n$reply',
          ),
          duration: const Duration(seconds: 5),
          showCloseIcon: true,
        ),
        snackBarAnimationStyle: MediaQuery.disableAnimationsOf(context)
            ? AnimationStyle.noAnimation
            : null,
      );
      notice.closed.then((_) {
        if (mounted && highlighted == item) setState(() => highlighted = null);
      });
    });
  }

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
    if (oldWidget.revealKeepsake != widget.revealKeepsake ||
        !identical(oldWidget.day.home, widget.day.home)) {
      _revealKeepsake();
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

  Widget _journey() {
    final day = widget.day;
    final feedback = widget.feedback;
    // Only offer to undo the exact revision currently acknowledged. A stale
    // home or another device's later tap must never undo a different action.
    final undo = feedback == null || feedback.revision == null
        ? null
        : day.goals
              .where(
                (g) =>
                    g['id'] == feedback.id &&
                    g['count'] == feedback.count &&
                    g['revision'] == feedback.revision &&
                    g['can_undo'] == true,
              )
              .firstOrNull;
    return TodayJourney(
      day: day,
      onDepart: widget.onDepart,
      onRead: () => widget.onRead(day.trip!),
      onResume: widget.onResume,
      onRelax: widget.onRelax,
      notice: feedback == null
          ? null
          : _ProgressNotice(
              feedback: feedback,
              onUndo: undo == null
                  ? null
                  : () => widget.onDetails(undo, 'undo'),
            ),
    );
  }

  Widget _earlierStory(Json story, {required bool compact}) {
    final tones = PersonalSurfaces.of(context);
    final label = widget.day.earlierStoryLabel(story);
    final note = '${story["day"]} · ${story["place"]}';
    if (compact) {
      return LayoutBuilder(
        builder: (context, space) {
          final width =
              MediaQuery.textScalerOf(context).scale(14) *
              label.characters.length;
          final title = width + 54 <= space.maxWidth ? label : '上次的故事';
          return TextButton.icon(
            onPressed: () => widget.onRead(story),
            style: TextButton.styleFrom(
              backgroundColor: tones.honey,
              foregroundColor: tones.amber,
              minimumSize: const Size(double.infinity, 48),
              padding: const EdgeInsets.symmetric(horizontal: 6),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            icon: const Icon(Icons.auto_stories_rounded, size: 20),
            label: Text(title, semanticsLabel: '$label，$note'),
          );
        },
      );
    }
    return Material(
      color: tones.honey,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        leading: const Icon(Icons.auto_stories_rounded),
        iconColor: tones.amber,
        title: Text(label),
        subtitle: Text(note),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => widget.onRead(story),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final day = widget.day;
    final feedback = widget.feedback;
    final now = DateTime.now();
    final night = widget.routine.restingAt(now);
    final top = MediaQuery.paddingOf(context).top;
    final place = day.underway ? day.destination : sceneOverride ?? day.place;
    final ground = groundColor(place, night);
    final tones = PersonalSurfaces.of(context);
    final sheet = tones.softNight
        ? tones.paper
        : switch (place) {
            'room' || 'bookshop' =>
              night ? const Color(0xffefe9f0) : const Color(0xffffedce),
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
          // Keep the first check-in on screen even on short landscape devices.
          // Leave the larger pane for long titles and large text.
          final split = box.maxHeight <= 480 && box.maxWidth >= 540;
          final roomForScene = box.maxHeight - (scaled > 21 ? 335 : 297);
          final height = math.max(
            160.0,
            math.min(
              math.min(total * (scaled > 21 ? .30 : .365), 430.0),
              math.max(0.0, roomForScene),
            ),
          );
          final scrollKey = PageStorageKey('today-${day.id}-${day.date}');
          final garden = _Garden(
            day: day,
            place: place,
            night: night,
            reaction: widget.reaction,
            celebration: feedback?.credited == true ? feedback : null,
            highlight: highlighted,
            onMenu: widget.onMenu,
            onShop: widget.onShop,
            onPet: widget.onPet,
            onKeepsake: day.keepsake == null
                ? null
                : () => widget.onRead(day.keepsake!),
            onChangePlace: () => setState(
              () => sceneOverride = place == 'room' ? 'courtyard' : 'room',
            ),
          );
          final margin = split ? 10.0 : 15.0;
          final background = split ? sheet : ground;
          final earlier = day.earlierStory;
          final compactStory = split || (total <= 620 && box.maxWidth <= 520);
          const column = BoxConstraints(maxWidth: 600);
          final header = PinnedHeaderSliver(
            child: AnimatedBuilder(
              animation: scroll,
              builder: (context, child) {
                final offset = scroll.hasClients ? scroll.offset : 0.0;
                final inset = split
                    ? top
                    : (offset - height + top).clamp(0.0, top);
                return ColoredBox(
                  color: background,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      margin,
                      inset + (split ? 6 : 2),
                      margin,
                      split ? 5 : 13,
                    ),
                    child: child,
                  ),
                );
              },
              child: Center(
                child: ConstrainedBox(constraints: column, child: _journey()),
              ),
            ),
          );
          final goals = SliverToBoxAdapter(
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
              padding: EdgeInsets.symmetric(horizontal: margin),
              child: ConstrainedBox(
                constraints: column,
                child: TodayGoals(
                  day: day,
                  onAdd: widget.onAdd,
                  onComplete: widget.onComplete,
                  onExpand: split ? null : () => expand(height),
                  onDetails: widget.onDetails,
                  onArrange: widget.onArrange,
                  onResume: widget.onResume,
                  onPractice: widget.onPractice,
                ),
              ),
            ),
          );
          final list = RefreshIndicator(
            edgeOffset: top,
            onRefresh: widget.onRefresh,
            child: CustomScrollView(
              key: scrollKey,
              controller: scroll,
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                if (!split)
                  SliverToBoxAdapter(
                    child: SizedBox(height: height, child: garden),
                  ),
                header,
                if (!split && earlier != null)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        margin,
                        0,
                        margin,
                        compactStory ? 4 : 12,
                      ),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: column,
                          child: _earlierStory(earlier, compact: compactStory),
                        ),
                      ),
                    ),
                  ),
                goals,
              ],
            ),
          );
          return ColoredBox(
            color: background,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (split)
                  SizedBox(
                    width: box.maxWidth * .43,
                    child: MediaQuery.removePadding(
                      context: context,
                      removeRight: true,
                      child: Column(
                        children: [
                          Expanded(child: garden),
                          if (earlier != null)
                            SafeArea(
                              top: false,
                              bottom: false,
                              child: _earlierStory(earlier, compact: true),
                            ),
                        ],
                      ),
                    ),
                  ),
                Expanded(
                  child: SafeArea(
                    top: false,
                    bottom: false,
                    left: !split,
                    child: list,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _ProgressNotice extends StatelessWidget {
  const _ProgressNotice({required this.feedback, required this.onUndo});

  final GoalFeedback feedback;
  final VoidCallback? onUndo;

  @override
  Widget build(BuildContext context) {
    final tones = PersonalSurfaces.of(context);
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        constraints: const BoxConstraints(minHeight: 68),
        decoration: BoxDecoration(
          color: tones.softNight ? tones.surface : const Color(0xfffcfff6),
          borderRadius: BorderRadius.circular(20),
          boxShadow: const [
            BoxShadow(color: Color(0x180c463c), offset: Offset(0, 3)),
          ],
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (MediaQuery.textScalerOf(context).scale(14) < 24) ...[
              Icon(
                feedback.credited
                    ? Icons.check_circle_rounded
                    : Icons.eco_rounded,
                size: 19,
                color: tones.pine,
              ),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Semantics(
                  label: feedback.status.join(' · '),
                  excludeSemantics: true,
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 10,
                    children: [
                      for (final phrase in feedback.status)
                        Text(
                          phrase,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            height: 1.22,
                            color: tones.pine,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (onUndo != null) ...[
              const SizedBox(width: 8),
              TextButton(
                onPressed: onUndo,
                style: TextButton.styleFrom(
                  enableFeedback: false,
                  backgroundColor: tones.sage,
                  minimumSize: const Size(56, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                child: const Text('撤销'),
              ),
            ],
          ],
        ),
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
    required this.celebration,
    required this.highlight,
    required this.onMenu,
    required this.onShop,
    required this.onPet,
    required this.onKeepsake,
    required this.onChangePlace,
  });
  final CompanionDay day;
  final String place, reaction;
  final GoalFeedback? celebration;
  final String? highlight;
  final bool night;
  final VoidCallback onMenu, onShop, onPet, onChangePlace;
  final VoidCallback? onKeepsake;

  @override
  Widget build(BuildContext context) {
    final egg = day.egg;
    final result = celebration;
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
          highlight: highlight,
          onPet: onPet,
          onKeepsake: onKeepsake,
          celebrating: result != null,
          // Recreating localized status strings is not another check-in.
          celebrationId: result == null
              ? null
              : (result.id, result.count, result.revision),
          responding: reaction.isNotEmpty,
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
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _Tool(tooltip: '自我照顾', onTap: onMenu, icon: Icons.menu_rounded),
                Flexible(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!day.underway)
                        _Tool(
                          tooltip: place == 'room' ? '去庭院' : '回房间',
                          onTap: onChangePlace,
                          icon: place == 'room'
                              ? Icons.yard_rounded
                              : Icons.cottage_rounded,
                        ),
                      Flexible(
                        child: StarBalance(stars: day.stars, onTap: onShop),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

Color _badgeColor(BuildContext context) {
  final tones = PersonalSurfaces.of(context);
  return tones.softNight ? tones.surface : const Color(0xf9fffff9);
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
      decoration: BoxDecoration(
        color: _badgeColor(context),
        shape: BoxShape.circle,
        boxShadow: const [
          BoxShadow(color: Color(0x290f583f), offset: Offset(0, 2)),
        ],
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
          widthFactor: 1,
          child: Container(
            constraints: const BoxConstraints(minHeight: 38, maxWidth: 114),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: _badgeColor(context),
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
