import 'package:flutter/material.dart';

import '../../services/personal_service.dart';
import 'companion_day.dart';
import 'companion_scene.dart';
import 'personal_theme.dart';
import 'piglet.dart';

class WardrobeCoats extends StatelessWidget {
  const WardrobeCoats({
    super.key,
    required this.home,
    required this.scene,
    required this.choice,
    required this.onPreview,
    required this.onSave,
  });
  final Json home;
  final Widget Function(Json home, Json? item) scene;
  final String? choice;
  final ValueChanged<String> onPreview;
  final ValueChanged<String>? onSave;

  static const names = {'rose': '奶莓粉', 'cream': '奶油白', 'peach': '蜜桃橘'};

  @override
  Widget build(BuildContext context) {
    final tones = PersonalSurfaces.of(context);
    final current = CompanionDay(home).coat;
    final selected = choice ?? current;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        scene({...home, 'coat': selected}, null),
        const SizedBox(height: 16),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final item in names.entries)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: Material(
                    color: item.key == selected ? tones.sage : tones.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: BorderSide(
                        width: 2,
                        color: item.key == selected
                            ? tones.pine
                            : Colors.transparent,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Semantics(
                      button: true,
                      selected: item.key == selected,
                      child: InkWell(
                        onTap: () => onPreview(item.key),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: 10,
                            horizontal: 4,
                          ),
                          child: Column(
                            children: [
                              ExcludeSemantics(
                                child: Piglet(
                                  size: 60,
                                  coat: item.key,
                                  faceOnly: true,
                                  animate: false,
                                ),
                              ),
                              Text(
                                item.value,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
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
        ),
        const SizedBox(height: 12),
        Text(
          '三种配色都免费，随时可以换回来。',
          textAlign: TextAlign.center,
          style: TextStyle(color: tones.muted),
        ),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: selected == current || onSave == null
              ? null
              : () => onSave!(selected),
          child: Text(
            selected == current
                ? '正在使用${names[current]}'
                : '使用${names[selected]}',
            textAlign: TextAlign.center,
          ),
        ),
      ],
    );
  }
}

class WardrobeTravel extends StatelessWidget {
  const WardrobeTravel({
    super.key,
    required this.home,
    required this.place,
    required this.onPreview,
    required this.onTravel,
    required this.onPay,
  });
  final Json home;
  final int place;
  final ValueChanged<int> onPreview;
  final ValueChanged<int>? onTravel;
  final VoidCallback? onPay;

  @override
  Widget build(BuildContext context) {
    final tones = PersonalSurfaces.of(context);
    final day = CompanionDay(home);
    final seaside = place == 1;
    final locked = seaside && home['premium'] != true;
    final canStart = !day.paused && !day.departed && !day.underway;
    final goal = canStart && day.needsEnergy;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TickerMode(
          enabled: false,
          child: CompanionScene(
            night: tones.softNight,
            name: day.name,
            experience: day.experience,
            coat: day.coat,
            head: day.slot('head'),
            neck: day.slot('neck'),
            interactive: false,
            away: true,
            place: seaside ? 'bookshop' : 'courtyard',
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final bookshop in [false, true])
              ChoiceChip(
                label: Text(bookshop ? '潮汐书屋' : '雨后庭院'),
                selected: seaside == bookshop,
                showCheckmark: false,
                onSelected: (_) => onPreview(bookshop ? 1 : 0),
                avatar: Icon(
                  bookshop ? Icons.menu_book_rounded : Icons.park_rounded,
                  size: 18,
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          seaside ? '翻开海边书屋的绘本，听听浪花的声音。' : '雨停了，跟小猪去院子里找找新叶子。',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        Text(
          locked
              ? '会员地点，可以先看看风景。'
              : goal
              ? '还差 ${day.needed - day.energy} 点能量，在今天完成小事就能出发。'
              : canStart
              ? '能量已满，确认地点后再出发。'
              : '回到今天查看小猪的旅行安排。',
          style: TextStyle(color: tones.muted),
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: locked
              ? onPay
              : onTravel == null
              ? null
              : () => onTravel!(seaside ? 1 : 0),
          child: Text(
            locked
                ? '查看会员'
                : goal
                ? '去今天攒能量'
                : canStart
                ? '确认旅行地点'
                : '回到今天',
          ),
        ),
      ],
    );
  }
}
