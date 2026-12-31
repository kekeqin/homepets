import 'package:flutter/material.dart';

import 'companion_day.dart';
import 'personal_theme.dart';

/// A single spot for counting, departure, walking, a story and today's memory.
class TodayJourney extends StatelessWidget {
  const TodayJourney({
    super.key,
    required this.day,
    required this.onDepart,
    required this.onRead,
    required this.onResume,
    required this.onRelax,
    this.notice,
  });

  final CompanionDay day;
  final VoidCallback onDepart, onRead, onResume, onRelax;
  final Widget? notice;

  @override
  Widget build(BuildContext context) {
    final journey = _journey(context);
    final receipt = notice;
    if (receipt == null) return journey;
    if (journey is _Meter) {
      // Reuse the meter's space so the next check-in stays under the finger.
      // Keep its natural height, including wrapped labels at larger scales.
      return Stack(
        alignment: Alignment.center,
        children: [
          Visibility(
            visible: false,
            maintainSize: true,
            maintainAnimation: true,
            maintainState: true,
            child: journey,
          ),
          receipt,
        ],
      );
    }
    // Keep the next action available immediately, also on a short screen.
    return LayoutBuilder(
      builder: (context, space) {
        final scale = MediaQuery.textScalerOf(context).scale(18);
        if (space.maxWidth < 310 || scale > 22) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [receipt, const SizedBox(height: 6), journey],
          );
        }
        return Row(
          children: [
            Expanded(child: receipt),
            const SizedBox(width: 8),
            SizedBox(width: scale * 5.3, child: journey),
          ],
        );
      },
    );
  }

  Widget _journey(BuildContext context) {
    final trip = day.trip;
    final large = MediaQuery.textScalerOf(context).scale(15) > 20;
    if (trip != null && trip['ready'] == true) {
      final answered = trip['answer'] != null;
      return _Action(
        compact: notice != null,
        icon: answered ? Icons.auto_stories_rounded : Icons.chat_bubble_rounded,
        title: answered
            ? '重温今天的故事'
            : (large || day.name.characters.length > 6
                  ? '听听今天的发现'
                  : '听听${day.name}的发现'),
        onTap: onRead,
      );
    }
    if (trip != null) {
      final end = DateTime.parse(trip['returns_at']);
      final seconds = end.difference(DateTime.now()).inSeconds;
      final minutes = (seconds / 60).ceil();
      return _Meter(
        label: '正在去${trip["place"]}',
        shortLabel: trip['place'] as String?,
        shortCount: minutes > 0 ? '$minutes分钟' : '快到家',
        onRelax: day.canRelax ? onRelax : null,
        count: minutes > 0 ? '还有 $minutes 分钟' : '快到家啦',
        value: 1 - seconds / (30 * 60),
        icon: Icons.directions_walk_rounded,
        semantics:
            '前往${trip["place"]}，${TimeOfDay.fromDateTime(end.toLocal()).format(context)} 归来',
      );
    }
    if (day.paused) {
      return _Action(
        compact: notice != null,
        icon: Icons.free_breakfast_rounded,
        title: '结束暂停',
        onTap: onResume,
      );
    }
    if (!day.needsEnergy) {
      return _Action(
        compact: notice != null,
        icon: Icons.explore_rounded,
        title: '一起出发',
        primary: true,
        onTap: onDepart,
      );
    }
    final left = day.needed - day.energy;
    return _Meter(
      label: day.gentle ? '轻松日，做一件就能出发' : '再做 $left 件小事就能出发',
      onRelax: day.canRelax ? onRelax : null,
      count: '${day.energy} / ${day.needed}',
      value: day.energy / day.needed,
      icon: Icons.bolt_rounded,
      semantics: '出发能量，已完成 ${day.energy} 件，需要 ${day.needed} 件',
    );
  }
}

class _Meter extends StatelessWidget {
  const _Meter({
    required this.label,
    required this.count,
    required this.value,
    required this.icon,
    required this.semantics,
    required this.onRelax,
    this.shortLabel,
    this.shortCount,
  });

  final String label, count, semantics;
  final String? shortLabel, shortCount;
  final double value;
  final IconData icon;
  final VoidCallback? onRelax;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, space) {
      final tones = PersonalSurfaces.of(context);
      final scale = MediaQuery.textScalerOf(context).scale(15);
      final units = space.maxWidth / scale;
      final showIcon = units >= (onRelax == null ? 18 : 23);
      final energy = icon == Icons.bolt_rounded;
      final compact = units < (onRelax == null ? 11 : 17);
      final shortTrip = !energy && compact && onRelax != null;
      final iconLabel = onRelax != null && units < (energy ? 11 : 13);
      final caption = shortTrip
          ? shortLabel ?? label
          : !energy || showIcon
          ? label
          : compact
          ? '能量'
          : '出发能量';
      return Container(
        constraints: const BoxConstraints(minHeight: 68),
        padding: EdgeInsets.fromLTRB(12, 8, onRelax == null ? 14 : 8, 8),
        decoration: BoxDecoration(
          color: tones.softNight ? tones.surface : const Color(0xfffcfff6),
          borderRadius: BorderRadius.circular(20),
          boxShadow: const [
            BoxShadow(color: Color(0x180c463c), offset: Offset(0, 3)),
          ],
        ),
        child: Row(
          children: [
            if (showIcon) ...[
              SizedBox.square(
                dimension: 42,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Transform.translate(
                      offset: const Offset(0, 2),
                      child: Icon(
                        icon,
                        size: 42,
                        color: const Color(0xffe9882f),
                      ),
                    ),
                    Icon(icon, size: 42, color: PersonalPalette.energy),
                  ],
                ),
              ),
              const SizedBox(width: 6),
            ],
            Expanded(
              child: Semantics(
                container: true,
                label: semantics,
                liveRegion: true,
                excludeSemantics: true,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: iconLabel ? 2 : 5,
                      children: [
                        if (iconLabel)
                          Icon(icon, size: 16, color: tones.amber)
                        else
                          Text(
                            caption,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        Text(
                          shortTrip ? shortCount ?? count : count,
                          style: TextStyle(
                            fontSize: 15,
                            color: tones.pine,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 7),
                    TweenAnimationBuilder<double>(
                      tween: Tween(end: value.clamp(0, 1)),
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 450),
                      curve: Curves.easeOutCubic,
                      builder: (context, amount, _) => ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: LinearProgressIndicator(
                          value: amount,
                          minHeight: 11,
                          color: tones.softNight
                              ? const Color(0xff99480d)
                              : const Color(0xffbf610a),
                          borderRadius: BorderRadius.circular(8),
                          backgroundColor: tones.softNight
                              ? tones.line
                              : const Color(0xffdfebdf),
                          stopIndicatorRadius: 0,
                          trackGap: 0,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (onRelax != null) ...[
              const SizedBox(width: 8),
              Semantics(
                container: true,
                label: '今天轻松一点',
                button: true,
                onTap: onRelax,
                excludeSemantics: true,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: space.maxWidth * .42),
                  child: TextButton(
                    onPressed: onRelax,
                    style: TextButton.styleFrom(
                      foregroundColor: tones.pine,
                      backgroundColor: tones.sage,
                      padding: EdgeInsets.symmetric(
                        horizontal: iconLabel ? 6 : 9,
                      ),
                      minimumSize: const Size(48, 44),
                      textStyle: Theme.of(context).textTheme.labelLarge
                          ?.copyWith(fontSize: 14, fontWeight: FontWeight.w700),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: Text(units >= 29 ? '今天轻松一点' : '轻松日'),
                  ),
                ),
              ),
            ],
          ],
        ),
      );
    },
  );
}

class _Action extends StatelessWidget {
  const _Action({
    required this.title,
    required this.icon,
    required this.onTap,
    required this.compact,
    this.primary = false,
  });
  final String title;
  final IconData icon;
  final VoidCallback onTap;
  final bool compact, primary;
  @override
  Widget build(BuildContext context) {
    final tones = PersonalSurfaces.of(context);
    final secondary = tones.softNight ? tones.surface : const Color(0xfffffbea);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        boxShadow: const [
          BoxShadow(color: Color(0x290b503a), offset: Offset(0, 3)),
        ],
      ),
      child: FilledButton(
        style: FilledButton.styleFrom(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 8 : 16,
            vertical: compact ? 6 : 12,
          ),
          minimumSize: Size(double.infinity, compact ? 52 : 68),
          backgroundColor: primary ? tones.pine : secondary,
          foregroundColor: primary ? Colors.white : tones.pine,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
        ),
        onPressed: onTap,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (!compact) ...[Icon(icon, size: 26), const SizedBox(width: 10)],
            Flexible(
              child: Text(
                title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 18,
                  height: 1.2,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
