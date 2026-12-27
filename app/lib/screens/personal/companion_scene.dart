import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'companion_backdrop.dart';
import 'companion_profile.dart';
import 'personal_theme.dart';
import 'piglet.dart';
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
  final bool away, celebrating, showGrowth, interactive;

  @override
  State<CompanionScene> createState() => _SceneState();
}

class _SceneState extends State<CompanionScene> {
  Timer? feedback;
  bool touched = false;
  bool petted = false;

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
    });
    feedback = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => touched = false);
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

  Widget placedFurniture(String slot, (String, String) item, Size scene) {
    // Background stretches with its room. Objects stay square with their
    // baseline (7/8 of each drawing) anchored to the sill or cabinet.
    final (x, y, width) = switch (slot) {
      'desk' => (330.5, 117.4, 29.0),
      'window' => (55.0, 135.4, 37.0),
      _ => (92.0, 135.0, 24.0),
    };
    final scaleX = scene.width / companionArtboard.width;
    final scaleY = scene.height / companionArtboard.height;
    final size = width * math.min(scaleX, scaleY * 1.35);
    final onTap = slot == 'keepsake' && widget.interactive
        ? widget.onKeepsake
        : null;
    final hitSize = onTap == null ? size : math.max(size, 48.0);
    return Positioned(
      left: x * scaleX - hitSize * .5,
      top: y * scaleY - size * .375 - hitSize * .5,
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
            child: Center(
              child: RoomObjectArt(id: item.$1, size: size),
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
    final full = widget.edgeToEdge;
    final width = box.maxWidth;
    final height = full && box.hasBoundedHeight
        ? box.maxHeight
        : (width / 1.95).clamp(144.0, 252.0);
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
        : '好耶';
    final room = !full && widget.place.isEmpty && widget.furniture.isNotEmpty
        ? 'room'
        : widget.place;
    return SizedBox(
      height: height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          CompanionBackdrop(
            away: widget.away,
            place: room,
            night: widget.night,
          ),
          Positioned(top: top, left: (width - size) / 2, child: pet(size)),
          if (!widget.away && room == 'room')
            for (final entry in widget.furniture.entries)
              placedFurniture(entry.key, entry.value, Size(width, height)),
          if (full && (touched || widget.celebrating) && speech.isNotEmpty)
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
                        color: PersonalPalette.surface,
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
                icon: const CircleAvatar(
                  radius: 14,
                  backgroundColor: PersonalPalette.surface,
                  child: Icon(
                    Icons.touch_app_outlined,
                    size: 16,
                    color: PersonalPalette.pine,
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
                    backgroundColor: PersonalPalette.surface,
                    foregroundColor: PersonalPalette.pine,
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
    final scene = LayoutBuilder(builder: stage);
    if (widget.edgeToEdge) return scene;
    return Material(
      color: PersonalPalette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: const BorderSide(color: PersonalPalette.line),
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
                  const Padding(
                    padding: EdgeInsets.only(top: 2),
                    child: Icon(
                      Icons.chat_bubble_outline_rounded,
                      size: 17,
                      color: PersonalPalette.pine,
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
