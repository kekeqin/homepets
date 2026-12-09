import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../../services/personal_service.dart';
import 'journey_tile.dart';
import 'personal_theme.dart';
import 'room_object_art.dart';

Future<void> showJourneyStory(
  BuildContext context,
  Json trip, {
  required Future<Json> Function(int) onRespond,
}) async {
  final failure = await showDialog<(Object, StackTrace)>(
    useRootNavigator: false,
    context: context,
    builder: (_) => _StoryDialog(trip: trip, onRespond: onRespond),
  );
  if (failure != null) Error.throwWithStackTrace(failure.$1, failure.$2);
}

class _StoryDialog extends StatefulWidget {
  const _StoryDialog({required this.trip, required this.onRespond});
  final Json trip;
  final Future<Json> Function(int) onRespond;
  @override
  State<_StoryDialog> createState() => _StoryDialogState();
}

class _StoryDialogState extends State<_StoryDialog> {
  late Json trip = widget.trip;
  bool saving = false;
  bool justAnswered = false;
  int? unconfirmedChoice;

  Future<void> respond(int choice) async {
    if (saving || trip['answer'] != null) return;
    setState(() => saving = true);
    try {
      final saved = await widget.onRespond(choice);
      if (!mounted) return;
      setState(() {
        trip = {...trip, 'answer': choice, ...saved};
        justAnswered = trip['answer'] == choice;
        saving = false;
        unconfirmedChoice = null;
      });
    } catch (error, stack) {
      if (!mounted) return;
      if (error is DioException && error.type != DioExceptionType.cancel) {
        final status = error.response?.statusCode;
        if (status == null || status == 408 || status >= 500) {
          setState(() {
            saving = false;
            unconfirmedChoice = choice;
          });
          return;
        }
      }
      Navigator.pop(context, (error, stack));
    }
  }

  @override
  Widget build(BuildContext context) {
    final replies = (trip['answers'] as List).cast<String>();
    final chosen = trip['answer'] as int?;
    final text = Theme.of(context).textTheme;
    return PopScope(
      canPop: !saving,
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        backgroundColor: PersonalPalette.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Icon(
                      Icons.place_outlined,
                      color: PersonalPalette.pine,
                      size: 18,
                    ),
                    Text(
                      trip['place'],
                      style: text.labelLarge?.copyWith(
                        color: PersonalPalette.pine,
                      ),
                    ),
                    Text(
                      journalDate(trip['day']),
                      style: text.bodySmall?.copyWith(
                        color: PersonalPalette.muted,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    if (trip['keepsake'] case final String id) ...[
                      ExcludeSemantics(child: RoomObjectArt(id: id, size: 56)),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: Semantics(
                        header: true,
                        namesRoute: true,
                        child: Text(
                          trip['title'],
                          style: text.headlineSmall?.copyWith(
                            color: PersonalPalette.ink,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  trip['text'],
                  style: text.bodyLarge?.copyWith(
                    color: PersonalPalette.ink,
                    height: 1.6,
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Divider(color: PersonalPalette.line),
                ),
                if (chosen == null) ...[
                  Text(
                    '选一句回应',
                    style: text.titleSmall?.copyWith(
                      color: PersonalPalette.pine,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (var i = 0; i < replies.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: OutlinedButton(
                        onPressed: saving || unconfirmedChoice != null
                            ? null
                            : () => respond(i),
                        child: Text(replies[i], textAlign: TextAlign.center),
                      ),
                    ),
                  if (unconfirmedChoice case final choice?) ...[
                    Semantics(
                      liveRegion: true,
                      child: Text('「${replies[choice]}」尚未确认。可以重试，也可以稍后回来看看。'),
                    ),
                    FilledButton(
                      onPressed: saving ? null : () => respond(choice),
                      child: const Text('重试这句回应'),
                    ),
                  ],
                ] else ...[
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: PersonalPalette.sage,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        '你说：${replies[chosen]}',
                        style: text.bodyLarge?.copyWith(
                          color: PersonalPalette.pine,
                        ),
                      ),
                    ),
                  ),
                  if (trip['companion_reply'] case final String reply) ...[
                    const SizedBox(height: 12),
                    Text(
                      '伙伴说',
                      style: text.labelLarge?.copyWith(
                        color: PersonalPalette.pine,
                      ),
                    ),
                    Semantics(
                      liveRegion: justAnswered,
                      child: Text(
                        reply,
                        style: text.bodyLarge?.copyWith(
                          height: 1.6,
                          color: PersonalPalette.ink,
                        ),
                      ),
                    ),
                  ],
                  if (justAnswered && trip['stars'] is int)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        trip['new_keepsake'] == false
                            ? '纪念品已在收藏中，这趟旅行获得 ${trip['stars']} 颗星星'
                            : '收下了「${trip["title"]}」和 ${trip['stars']} 颗星星',
                        style: text.bodySmall?.copyWith(
                          color: PersonalPalette.muted,
                        ),
                      ),
                    ),
                ],
                TextButton(
                  onPressed: saving ? null : () => Navigator.pop(context),
                  child: Text(chosen == null ? '稍后回应' : '合上手记'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
