import 'package:flutter/material.dart';

import '../../services/personal_service.dart';
import 'personal_theme.dart';

String journalDate(String day) {
  final date = DateTime.tryParse(day);
  if (date == null) return day;
  return '${date.year}年${date.month}月${date.day}日';
}

class JourneyTile extends StatelessWidget {
  const JourneyTile({super.key, required this.trip, required this.onTap});
  final Json trip;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final read = trip['read'] == true || trip['answer'] != null;
    final answered = trip['answer'] != null;
    final status = answered
        ? '已回应'
        : read
        ? '待回应'
        : '未读';
    final date = journalDate(trip['day']);
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Semantics(
        button: true,
        enabled: onTap != null,
        onTap: onTap,
        label: '${trip["title"]}，${trip["place"]}，$date，$status',
        child: ExcludeSemantics(
          child: Material(
            color: PersonalPalette.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: const BorderSide(color: PersonalPalette.line),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 10,
                      runSpacing: 4,
                      children: [
                        Tooltip(
                          message: read ? '已读' : '未读',
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: read
                                  ? PersonalPalette.sage
                                  : PersonalPalette.honey,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              child: Text(
                                status,
                                style: text.labelMedium?.copyWith(
                                  color: read
                                      ? PersonalPalette.pine
                                      : PersonalPalette.amber,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ),
                        ),
                        Text(
                          date,
                          style: text.bodySmall?.copyWith(
                            color: PersonalPalette.muted,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      trip['title'],
                      style: text.titleMedium?.copyWith(
                        color: PersonalPalette.ink,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        const Icon(
                          Icons.place_outlined,
                          size: 16,
                          color: PersonalPalette.muted,
                        ),
                        const SizedBox(width: 3),
                        Expanded(
                          child: Text(
                            trip['place'],
                            style: text.bodyMedium?.copyWith(
                              color: PersonalPalette.muted,
                            ),
                          ),
                        ),
                        const Icon(
                          Icons.chevron_right_rounded,
                          size: 20,
                          color: PersonalPalette.pine,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
