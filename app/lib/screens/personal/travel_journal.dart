import 'package:flutter/material.dart';

import '../../services/personal_service.dart';
import 'companion_backdrop.dart';
import 'companion_day.dart';
import 'piglet.dart';
import 'journey_tile.dart';
import 'personal_theme.dart';

class TravelJournal extends StatelessWidget {
  const TravelJournal({
    super.key,
    required this.journeys,
    required this.onMood,
    required this.onStory,
    this.onArchive,
    this.day,
  });
  final CompanionDay? day;
  final List<Json> journeys;
  final VoidCallback onMood;
  final ValueChanged<Json> onStory;
  final VoidCallback? onArchive;

  @override
  Widget build(BuildContext context) {
    final trips = journeys.where((trip) => trip['ready'] == true).toList();
    final text = Theme.of(context).textTheme;
    final away = journeys.any((trip) => trip['ready'] == false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: PersonalPalette.sage,
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onMood,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  ExcludeSemantics(
                    child: Piglet(
                      faceOnly: true,
                      size: 52,
                      coat: day?.coat ?? 'rose',
                      experience: day?.experience ?? 0,
                      head: day?.slot('head') ?? '',
                      animate: false,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '我的心情',
                          style: text.titleMedium?.copyWith(
                            color: PersonalPalette.ink,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          '验证身份后打开',
                          style: text.bodyMedium?.copyWith(
                            color: PersonalPalette.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Icon(
                    Icons.lock_outline_rounded,
                    color: PersonalPalette.pine,
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 22),
        Semantics(
          header: true,
          child: Text(
            '旅行故事',
            style: text.titleLarge?.copyWith(
              color: PersonalPalette.ink,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        const SizedBox(height: 10),
        if (trips.isEmpty)
          JournalEmpty(
            day: day,
            away: away,
            message: away
                ? '伙伴正在旅行，归来后就能在这里读到故事。'
                : '完成今天的小事，陪伙伴出发。归来时，它会带回第一篇故事。',
          ),
        for (final trip in trips)
          JourneyTile(trip: trip, onTap: () => onStory(trip)),
        if (onArchive != null)
          OutlinedButton.icon(
            onPressed: onArchive,
            icon: const Icon(Icons.history),
            label: const Text('更早的旅行'),
          ),
      ],
    );
  }
}

class JournalEmpty extends StatelessWidget {
  const JournalEmpty({
    super.key,
    required this.message,
    this.day,
    this.away = false,
  });
  final CompanionDay? day;
  final bool away;
  final String message;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: PersonalPalette.surface,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: PersonalPalette.line),
    ),
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: SizedBox(
              height: 132,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CompanionBackdrop(
                    away: away,
                    place: away ? day?.destination ?? 'courtyard' : 'courtyard',
                  ),
                  Center(
                    child: ExcludeSemantics(
                      child: Piglet(
                        size: 110,
                        coat: day?.coat ?? 'rose',
                        experience: day?.experience ?? 0,
                        head: day?.slot('head') ?? '',
                        neck: day?.slot('neck') ?? '',
                        away: away,
                        animate: false,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            message,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: PersonalPalette.muted,
              height: 1.5,
            ),
          ),
        ],
      ),
    ),
  );
}
