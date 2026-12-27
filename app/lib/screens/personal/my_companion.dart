import 'package:flutter/material.dart';

import '../../services/personal_service.dart';
import 'companion_backdrop.dart';
import 'companion_day.dart';
import 'companion_scene.dart';
import 'personal_settings_section.dart';
import 'personal_theme.dart';
import 'piglet.dart';

class MyCompanion extends StatelessWidget {
  const MyCompanion({
    super.key,
    required this.day,
    required this.onProfile,
    required this.onStories,
    required this.onMood,
    required this.onDiscoveries,
  });

  final CompanionDay day;
  final VoidCallback onProfile, onStories, onMood, onDiscoveries;

  @override
  Widget build(BuildContext context) {
    final birthday = day.birthday;
    final since = birthday == null
        ? null
        : DateTime.parse(day.date).difference(birthday).inDays + 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          clipBehavior: Clip.antiAlias,
          borderRadius: BorderRadius.circular(25),
          color: const Color(0xffdbf1e7),
          child: InkWell(
            onTap: onProfile,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 16, 12, 16),
              child: Row(
                children: [
                  Piglet(
                    coat: day.coat,
                    experience: day.experience,
                    size: 85,
                    head: day.slot('head'),
                    neck: day.slot('neck'),
                  ),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          day.name,
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          [
                            growthStage(day.experience),
                            if (since != null && since > 0) '相遇第 $since 天',
                          ].join(' · '),
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            color: PersonalPalette.pine,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Icon(
                    Icons.chevron_right_rounded,
                    color: PersonalPalette.pine,
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        PersonalSettingsSection(
          title: '一起长大',
          children: [
            ListTile(
              leading: const Icon(Icons.park_rounded),
              title: const Text('成长与发现'),
              onTap: onDiscoveries,
              trailing: const Icon(Icons.chevron_right_rounded),
            ),
            ListTile(
              leading: const Icon(Icons.auto_stories_rounded),
              title: const Text('旅行手记'),
              onTap: onStories,
              trailing: const Icon(Icons.chevron_right_rounded),
            ),
            ListTile(
              leading: const Icon(Icons.lock_outline_rounded),
              title: const Text('私密心情'),
              onTap: onMood,
              trailing: const Icon(Icons.chevron_right_rounded),
            ),
          ],
        ),
      ],
    );
  }
}

class GrowthOverview extends StatelessWidget {
  const GrowthOverview({super.key, required this.day, required this.onStory});
  final CompanionDay day;
  final ValueChanged<Json> onStory;

  @override
  Widget build(BuildContext context) {
    final interests = (day.home['preferences'] as List? ?? const [])
        .whereType<String>();
    final traits = (day.home['traits'] as Json? ?? const {}).entries.toList();
    final discoveries = (day.home['discoveries'] as Json? ?? const {});
    final titles = {
      for (final item in (day.home['shop'] as List).cast<Json>())
        item['id']: item['title'],
    };
    return Scaffold(
      appBar: AppBar(title: const Text('成长与发现'), centerTitle: true),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 32),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 600),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Piglet(
                        coat: day.coat,
                        experience: day.experience,
                        size: 134,
                        head: day.slot('head'),
                        neck: day.slot('neck'),
                        happy: true,
                      ),
                    ),
                    Text(
                      day.name,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 23,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      growthProgress(day.experience),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 18),
                    PersonalSettingsSection(
                      title: '在旅行中认识自己',
                      children: [
                        if (traits.isEmpty)
                          const ListTile(title: Text('听过故事，回应小猪，就能慢慢发现它的性格。')),
                        for (final trait in traits)
                          ListTile(
                            title: Text(trait.key),
                            trailing: Text('${trait.value} 次'),
                            subtitle: LinearProgressIndicator(
                              value:
                                  (trait.value as int) /
                                  interests.length.clamp(1, 1000),
                              minHeight: 7,
                              borderRadius: BorderRadius.circular(6),
                            ),
                          ),
                        if (interests.isNotEmpty)
                          ExpansionTile(
                            title: const Text('我们聊过的事'),
                            children: [
                              for (final memory in interests)
                                ListTile(title: Text(memory)),
                            ],
                          ),
                      ],
                    ),
                    for (final place
                        in (day.home['places'] as List)
                            .whereType<String>()) ...[
                      _Place(
                        name: place,
                        memories: discoveries.entries
                            .where((e) => e.value['place'] == place)
                            .toList(),
                        titles: titles,
                        onStory: onStory,
                      ),
                      const SizedBox(height: 15),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Place extends StatelessWidget {
  const _Place({
    required this.name,
    required this.memories,
    required this.titles,
    required this.onStory,
  });
  final String name;
  final List<MapEntry<String, dynamic>> memories;
  final Map<dynamic, dynamic> titles;
  final ValueChanged<Json> onStory;

  @override
  Widget build(BuildContext context) => Card(
    clipBehavior: Clip.antiAlias,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 146,
          child: CompanionBackdrop(
            away: false,
            place: name == '潮汐书屋' ? 'bookshop' : 'courtyard',
          ),
        ),
        ListTile(
          title: Text(
            name,
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
          trailing: Text('发现 ${memories.length} / 14'),
        ),
        for (final memory in memories)
          ListTile(
            title: Text(titles[memory.key] ?? '看看那天的发现'),
            subtitle: Text(memory.value['day']),
            leading: const Icon(
              Icons.auto_stories_rounded,
              color: PersonalPalette.pine,
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => onStory(memory.value as Json),
          ),
      ],
    ),
  );
}
