import 'package:flutter/material.dart';

import '../../services/personal_service.dart';
import 'personal_theme.dart';
import 'room_object_art.dart';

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
    final large = MediaQuery.textScalerOf(context).scale(14) > 20;
    final seaside = trip['place'] == '潮汐书屋';
    final stamp = DecoratedBox(
      decoration: BoxDecoration(
        color: seaside ? const Color(0xffd9f3ff) : const Color(0xffe7f6d6),
        borderRadius: BorderRadius.circular(16),
      ),
      child: SizedBox.square(
        dimension: 64,
        child: Center(
          child: trip['keepsake'] is String
              ? RoomObjectArt(id: trip['keepsake'], size: 52)
              : Icon(
                  seaside
                      ? Icons.menu_book_rounded
                      : Icons.local_florist_rounded,
                  size: 34,
                  color: PersonalPalette.pine,
                ),
        ),
      ),
    );
    final badge = Tooltip(
      message: read ? '已读' : '未读',
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: answered ? PersonalPalette.sage : PersonalPalette.honey,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          child: Text(
            status,
            style: text.labelMedium?.copyWith(
              color: answered ? PersonalPalette.pine : PersonalPalette.amber,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ),
    );
    final title = Text(
      trip['title'],
      style: text.titleMedium?.copyWith(
        color: PersonalPalette.ink,
        fontWeight: FontWeight.w800,
      ),
    );
    final details = Wrap(
      spacing: 8,
      runSpacing: 2,
      children: [
        Text(
          trip['place'],
          style: text.bodySmall?.copyWith(color: PersonalPalette.muted),
        ),
        Text(
          date,
          style: text.bodySmall?.copyWith(color: PersonalPalette.muted),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Semantics(
        button: true,
        enabled: onTap != null,
        onTap: onTap,
        label: '${trip['title']}，${trip['place']}，$date，$status',
        child: ExcludeSemantics(
          child: Material(
            color: PersonalPalette.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: BorderSide(
                color: read ? PersonalPalette.line : const Color(0xffffd479),
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: large
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 12,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [stamp, badge],
                          ),
                          const SizedBox(height: 8),
                          title,
                          const SizedBox(height: 6),
                          details,
                        ],
                      )
                    : Row(
                        children: [
                          stamp,
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [title, badge],
                                ),
                                const SizedBox(height: 6),
                                details,
                              ],
                            ),
                          ),
                          const Icon(
                            Icons.chevron_right_rounded,
                            size: 20,
                            color: PersonalPalette.pine,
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
