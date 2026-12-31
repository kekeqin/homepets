import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'companion_backdrop.dart';
import 'companion_profile.dart';
import 'personal_theme.dart';
import 'piglet.dart';
import 'room_layout.dart';
import 'room_object_art.dart';

export 'piglet.dart' show sproutExperience, bloomExperience, growthStage;

String growthProgress(int experience) {
  final stage = growthStage(experience);
  if (experience >= bloomExperience) return '$stage · 已积累 $experience 点经验';
  final remaining =
      (experience >= sproutExperience ? bloomExperience : sproutExperience) -
      experience;
  return '$stage · $experience 点经验 · 再做 $remaining 件小事就长大啦';
}

class CompanionScene extends StatefulWidget {
  const CompanionScene({
    super.key,
    required this.name,
    this.experience = 0,
    this.head = '',
    this.neck = '',
    this.furniture = const {},
    this.away = false,
    this.celebrating = false,
    this.celebrationId,
    this.highlight,
    this.responding = false,
    this.message = '',
    this.showGrowth = false,
    this.interactive = true,
    this.adoptedOn,
    this.onRename,
    this.edgeToEdge = false,
    this.place = '',
    this.night = false,
    this.sleeping = false,
    this.coat = 'rose',
    this.onPet,
    this.onKeepsake,
  });

  final bool edgeToEdge, night, sleeping;
  final String place, coat;
  final VoidCallback? onPet, onKeepsake;
  final String name, head, neck, message;
  final int experience;
  final DateTime? adoptedOn;
  final Future<void> Function(String)? onRename;
  final Map<String, (String, String)> furniture;
  final Object? celebrationId;
  final String? highlight;
  final bool away, celebrating, responding, showGrowth, interactive;

  @override
  State<CompanionScene> createState() => _SceneState();
}

class _SceneState extends State<CompanionScene> {
  Timer? feedback;
  Object? actionId;
  bool touched = false;
  bool petted = false;

  @override
  void didUpdateWidget(CompanionScene oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A receipt already on screen when this scene is rebuilt (e.g. rotation)
    // keeps its text, but only a new receipt starts a gesture.
    if (widget.celebrationId == oldWidget.celebrationId) return;
    if (widget.celebrationId != null) {
      feedback?.cancel();
      touched = false;
      actionId = widget.celebrationId;
    } else if (!touched) {
      actionId = null;
    }
  }

  String get speech {
    if (touched) {
      if (widget.sleeping) return '哼哼……晚安呀。';
      if (widget.away) return '它在路上朝你挥了挥手。';
      return '眯起眼睛，轻轻蹭了蹭你的手。';
    }
    return widget.message;
  }

  @override
  void dispose() {
    feedback?.cancel();
    super.dispose();
  }

  void greet({bool stroke = false}) {
    feedback?.cancel();
    setState(() {
      touched = true;
      petted = stroke;
      actionId = Object();
    });
    feedback = Timer(const Duration(seconds: 2), () {
      if (!mounted) return;
      setState(() {
        touched = false;
        actionId = null;
      });
    });
    widget.onPet?.call();
  }

  Future<void> showGrowth() {
    // Keep edits attached to the profile that was opened during a refresh.
    final profile = CompanionProfile(
      name: widget.name,
      growth: growthProgress(widget.experience),
      portrait: Piglet(
        experience: widget.experience,
        head: widget.head,
        neck: widget.neck,
        coat: widget.coat,
      ),
      adoptedOn: widget.adoptedOn,
      onRename: widget.onRename,
    );
    return showDialog<void>(
      useRootNavigator: false,
      barrierDismissible: false,
      context: context,
      builder: (_) => profile,
    );
  }

  Widget placedFurniture(String slot, (String, String) item, RoomLayout room) {
    final bounds = room.furniture(slot);
    final size = bounds.width;
    final onTap = slot == 'keepsake' && widget.interactive
        ? widget.onKeepsake
        : null;
    final hitSize = onTap == null ? size : math.max(size, 48.0);
    return Positioned(
      left: bounds.center.dx - hitSize * .5,
      top: bounds.center.dy - hitSize * .5,
      width: hitSize,
      height: hitSize,
      child: Semantics(
        button: onTap != null,
        label: item.$2,
        onTap: onTap,
        child: ExcludeSemantics(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (slot == 'keepsake' && widget.highlight == item.$1)
                  Container(
                    key: const ValueKey('new-keepsake'),
                    width: size + 14,
                    height: size + 14,
                    decoration: BoxDecoration(
                      color: PersonalSurfaces.of(context).honey,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 2),
                      boxShadow: const [
                        BoxShadow(color: Color(0x80ffb136), blurRadius: 8),
                      ],
                    ),
                  ),
                RoomObjectArt(id: item.$1, size: size),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget pet(double size) {
    final pig = Piglet(
      size: size,
      experience: widget.experience,
      head: widget.head,
      neck: widget.neck,
      coat: widget.coat,
      away: widget.away,
      sleeping: widget.sleeping && !touched,
      happy: widget.celebrating || touched,
      petted: touched && petted,
      actionId: actionId,
      action: actionId == null
          ? null
          : touched
          ? PigletAction.pet
          : PigletAction.celebrate,
    );
    if (!widget.interactive) return pig;
    return Semantics(
      container: true,
      excludeSemantics: true,
      button: true,
      label: widget.away ? '向${widget.name}打招呼' : '摸摸${widget.name}',
      onTap: greet,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: greet,
        onLongPress: () => greet(stroke: true),
        onHorizontalDragStart: (_) => greet(stroke: true),
        child: pig,
      ),
    );
  }

  Widget stage(BuildContext context, BoxConstraints box) {
    final tones = PersonalSurfaces.of(context);
    final full = widget.edgeToEdge;
    final width = box.maxWidth;
    final height = full && box.hasBoundedHeight
        ? box.maxHeight
        : (width / 1.95).clamp(144.0, 252.0);
    if (height <= 0 || width <= 0) return const SizedBox.shrink();
    final size = math.min(
      width * (full ? .42 : .46),
      height * (full ? .56 : .88),
    );
    final top = full ? height * .86 - size * .94 : height * .53 - size / 2;
    final margin = math.min(70.0, width * .20);
    // On a short screen the ears nearly touch the toolbar. Put a shorter
    // reply beside the pig and preserve the full sentence for screen readers.
    final compact =
        top <
        math.max(72.0, MediaQuery.paddingOf(context).top + 48) +
            MediaQuery.textScalerOf(context).scale(14) * 1.4;
    final reply = !compact
        ? speech
        : widget.sleeping
        ? '晚安'
        : touched
        ? '哼哼'
        : widget.celebrating
        ? '好耶'
        : '记下啦';
    final room = !full && widget.place.isEmpty && widget.furniture.isNotEmpty
        ? 'room'
        : widget.place;
    final layout = RoomLayout(Size(width, height));
    return SizedBox(
      height: height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          CompanionBackdrop(
            away: widget.away,
            place: room,
            night: widget.night,
            toolbarBottom: full
                ? math.max(10.0, MediaQuery.paddingOf(context).top) + 48
                : 0,
          ),
          Positioned(top: top, left: (width - size) / 2, child: pet(size)),
          if (!widget.away && room == 'room')
            for (final entry in widget.furniture.entries)
              placedFurniture(entry.key, entry.value, layout),
          if (full &&
              (touched || widget.celebrating || widget.responding) &&
              speech.isNotEmpty)
            Positioned(
              left: compact ? (width + size) / 2 : margin,
              right: compact ? 4 : margin,
              bottom: compact ? height * .21 : height - top,
              child: IgnorePointer(
                child: Center(
                  child: Semantics(
                    liveRegion: true,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: tones.surface,
                        borderRadius: BorderRadius.circular(20),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x16000000),
                            offset: Offset(0, 2),
                            blurRadius: 5,
                          ),
                        ],
                      ),
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: compact ? 6 : 12,
                          vertical: 6,
                        ),
                        child: Text(
                          reply,
                          semanticsLabel: speech,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: PersonalPalette.ink,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (!full && widget.interactive)
            Positioned(
              bottom: 0,
              right: 0,
              child: IconButton(
                onPressed: greet,
                tooltip: '打个招呼',
                icon: CircleAvatar(
                  radius: 14,
                  backgroundColor: tones.surface,
                  child: Icon(
                    Icons.touch_app_outlined,
                    size: 16,
                    color: tones.pine,
                  ),
                ),
              ),
            ),
          if (!full && widget.showGrowth)
            Positioned(
              top: 4,
              left: 8,
              child: Tooltip(
                message: '查看伙伴资料与成长',
                child: TextButton.icon(
                  onPressed: showGrowth,
                  style: TextButton.styleFrom(
                    backgroundColor: tones.surface,
                    foregroundColor: tones.pine,
                    visualDensity: VisualDensity.compact,
                    minimumSize: const Size(48, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  icon: const Icon(Icons.pets_outlined, size: 16),
                  label: Text(growthStage(widget.experience)),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tones = PersonalSurfaces.of(context);
    final scene = LayoutBuilder(builder: stage);
    if (widget.edgeToEdge) return scene;
    return Material(
      color: tones.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: tones.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          scene,
          if (speech.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 11),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Icon(
                      Icons.chat_bubble_outline_rounded,
                      size: 17,
                      color: tones.pine,
                    ),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Semantics(
                      liveRegion: touched,
                      child: Text(
                        speech,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: PersonalPalette.ink,
                          height: 1.42,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
