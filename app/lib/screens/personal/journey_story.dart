import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../../services/personal_service.dart';
import 'companion_backdrop.dart';
import 'companion_day.dart';
import 'piglet.dart';
import 'journey_tile.dart';
import 'personal_theme.dart';
import 'room_object_art.dart';

Future<void> showJourneyStory(
  BuildContext context,
  Json trip, {
  CompanionDay? day,
  required Future<Json> Function(int) onRespond,
}) async {
  final failure = await showDialog<(Object, StackTrace)>(
    useRootNavigator: false,
    context: context,
    builder: (_) => _StoryDialog(trip: trip, day: day, onRespond: onRespond),
  );
  if (failure != null) Error.throwWithStackTrace(failure.$1, failure.$2);
}

class _StoryDialog extends StatefulWidget {
  const _StoryDialog({
    required this.trip,
    required this.day,
    required this.onRespond,
  });
  final CompanionDay? day;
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

  Widget _image(BuildContext context, bool answered) {
    final day = widget.day;
    final height = MediaQuery.sizeOf(context).height < 640 ? 112.0 : 148.0;
    return ExcludeSemantics(
      child: SizedBox(
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            CompanionBackdrop(
              away: false,
              place: trip['place'] == '潮汐书屋' ? 'bookshop' : 'courtyard',
            ),
            Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Piglet(
                    size: height * .87,
                    coat: day?.coat ?? 'rose',
                    experience: day?.experience ?? 0,
                    head: day?.slot('head') ?? '',
                    neck: day?.slot('neck') ?? '',
                    happy: answered,
                    animate: false,
                  ),
                  if (trip['keepsake'] case final String id)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: PersonalPalette.surface,
                        border: Border.all(
                          color: PersonalPalette.honey,
                          width: 3,
                        ),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x25000000),
                            offset: Offset(0, 3),
                            blurRadius: 5,
                          ),
                        ],
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(5),
                        child: RoomObjectArt(id: id, size: height * .36),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _choices(List<String> replies) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          saving ? '正在回应…' : '选一句回应',
          style: const TextStyle(
            color: PersonalPalette.pine,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        for (var i = 0; i < replies.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: PersonalPalette.pine,
                backgroundColor: PersonalPalette.paper,
                side: const BorderSide(color: Color(0xffa7d7c5)),
                minimumSize: const Size(48, 48),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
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
      ],
    );
  }

  Widget _conversation(int chosen, List<String> replies) {
    final text = Theme.of(context).textTheme;
    final name = widget.day?.name ?? '伙伴';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '你说：${replies[chosen]}',
          style: text.bodyLarge?.copyWith(color: PersonalPalette.muted),
        ),
        if (trip['companion_reply'] case final String reply) ...[
          const SizedBox(height: 10),
          DecoratedBox(
            decoration: BoxDecoration(
              color: PersonalPalette.sage,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$name说',
                    style: text.labelLarge?.copyWith(
                      color: PersonalPalette.pine,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Semantics(
                    liveRegion: justAnswered,
                    child: Text(
                      reply,
                      style: text.bodyLarge?.copyWith(
                        height: 1.5,
                        color: PersonalPalette.ink,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        if (justAnswered && trip['stars'] is int) ...[
          const SizedBox(height: 10),
          Semantics(
            liveRegion: true,
            child: Row(
              children: [
                const Icon(
                  Icons.star_rounded,
                  color: PersonalPalette.energy,
                  size: 26,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    trip['new_keepsake'] == false
                        ? '纪念品已在收藏中，这趟旅行获得 ${trip['stars']} 颗星星'
                        : '收下了「${trip['title']}」和 ${trip['stars']} 颗星星',
                    style: text.bodyMedium?.copyWith(
                      color: PersonalPalette.amber,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final replies = (trip['answers'] as List).cast<String>();
    final chosen = trip['answer'] as int?;
    final text = Theme.of(context).textTheme;
    return PopScope(
      canPop: !saving,
      child: Dialog(
        insetPadding: const EdgeInsets.all(16),
        backgroundColor: PersonalPalette.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _image(context, chosen != null),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 2,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          const Icon(
                            Icons.place_rounded,
                            color: PersonalPalette.pine,
                            size: 17,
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
                      const SizedBox(height: 8),
                      Semantics(
                        header: true,
                        namesRoute: true,
                        child: Text(
                          trip['title'],
                          style: text.titleLarge?.copyWith(
                            color: PersonalPalette.ink,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        trip['text'],
                        style: text.bodyLarge?.copyWith(
                          color: PersonalPalette.ink,
                          height: 1.55,
                        ),
                      ),
                      const SizedBox(height: 16),
                      if (chosen == null) ...[
                        _choices(replies),
                        TextButton(
                          onPressed: saving
                              ? null
                              : () => Navigator.pop(context),
                          child: const Text('稍后回应'),
                        ),
                      ] else ...[
                        _conversation(chosen, replies),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('合上手记'),
                        ),
                        const SizedBox(height: 6),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
