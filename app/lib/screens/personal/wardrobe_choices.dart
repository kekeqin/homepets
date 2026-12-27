import 'package:flutter/material.dart';

import '../../services/personal_service.dart';
import 'companion_day.dart';
import 'companion_scene.dart';
import 'personal_theme.dart';
import 'piglet.dart';

class WardrobeCoats extends StatefulWidget {
  const WardrobeCoats({
    super.key,
    required this.home,
    required this.scene,
    required this.onSave,
  });
  final Json home;
  final Widget Function(Json home, Json? item) scene;
  final ValueChanged<String>? onSave;

  @override
  State<WardrobeCoats> createState() => _WardrobeCoatsState();
}

class _WardrobeCoatsState extends State<WardrobeCoats> {
  static const names = {'rose': '奶莓粉', 'cream': '奶油白', 'peach': '蜜桃橘'};
  String? choice;

  @override
  void didUpdateWidget(WardrobeCoats oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.home['coat'] != oldWidget.home['coat']) choice = null;
  }

  @override
  Widget build(BuildContext context) {
    final current = CompanionDay(widget.home).coat;
    final selected = choice ?? current;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        widget.scene({...widget.home, 'coat': selected}, null),
        const SizedBox(height: 16),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final item in names.entries)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: Material(
                    color: item.key == selected
                        ? PersonalPalette.sage
                        : PersonalPalette.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: BorderSide(
                        width: 2,
                        color: item.key == selected
                            ? PersonalPalette.pine
                            : Colors.transparent,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Semantics(
                      button: true,
                      selected: item.key == selected,
                      child: InkWell(
                        onTap: () => setState(() => choice = item.key),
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
        const Text(
          '三种配色都免费，随时可以换回来。',
          textAlign: TextAlign.center,
          style: TextStyle(color: PersonalPalette.muted),
        ),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: selected == current || widget.onSave == null
              ? null
              : () => widget.onSave!(selected),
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

class WardrobeTravel extends StatefulWidget {
  const WardrobeTravel({
    super.key,
    required this.home,
    required this.onTravel,
    required this.onPay,
  });
  final Json home;
  final VoidCallback? onTravel, onPay;

  @override
  State<WardrobeTravel> createState() => _WardrobeTravelState();
}

class _WardrobeTravelState extends State<WardrobeTravel> {
  bool seaside = false;
  @override
  Widget build(BuildContext context) {
    final day = CompanionDay(widget.home);
    final locked = seaside && widget.home['premium'] != true;
    final canStart = !day.paused && !day.departed && !day.underway;
    final goal = canStart && day.needsEnergy;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TickerMode(
          enabled: false,
          child: CompanionScene(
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
                onSelected: (_) => setState(() => seaside = bookshop),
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
              ? '能量已满，回到今天选好地点再出发。'
              : '回到今天查看小猪的旅行安排。',
          style: const TextStyle(color: PersonalPalette.muted),
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: locked ? widget.onPay : widget.onTravel,
          child: Text(
            locked
                ? '查看会员'
                : goal
                ? '去今天攒能量'
                : canStart
                ? '去今天选地点'
                : '回到今天',
          ),
        ),
      ],
    );
  }
}
