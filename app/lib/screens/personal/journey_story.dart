import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../../services/personal_service.dart';
import 'companion_day.dart';
import 'story_illustration.dart';
import 'journey_tile.dart';
import 'personal_theme.dart';
import 'room_object_art.dart';

Future<void> showJourneyStory(
  BuildContext context,
  Json trip, {
  CompanionDay? day,
  bool reunion = false,
  Future<void> Function(String item)? onPlace,
  required Future<Json> Function(int) onRespond,
}) async {
  final failure = await showDialog<(Object, StackTrace)>(
    useRootNavigator: false,
    context: context,
    builder: (_) => _StoryDialog(
      trip: trip,
      day: day,
      reunion: reunion,
      onPlace: onPlace,
      onRespond: onRespond,
    ),
  );
  if (failure != null) Error.throwWithStackTrace(failure.$1, failure.$2);
}

class _StoryDialog extends StatefulWidget {
  const _StoryDialog({
    required this.trip,
    required this.day,
    required this.reunion,
    required this.onPlace,
    required this.onRespond,
  });
  final CompanionDay? day;
  final bool reunion;
  final Future<void> Function(String item)? onPlace;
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
  String? placementError;
  Timer? greeting;

  @override
  void initState() {
    super.initState();
    if (widget.reunion) {
      greeting = Timer(const Duration(milliseconds: 1300), () {
        setState(() => greeting = null);
      });
    }
  }

  @override
  void dispose() {
    greeting?.cancel();
    super.dispose();
  }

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

  Future<void> place(String item) async {
    if (saving || widget.onPlace == null) return;
    setState(() => saving = true);
    try {
      await widget.onPlace!(item);
      if (mounted) Navigator.pop(context);
    } catch (error) {
      debugPrint('纪念品摆放未确认 ${error.runtimeType}');
      if (!mounted) return;
      setState(() {
        saving = false;
        placementError = isPersonalConflict(error)
            ? personalError(error)
            : '纪念品已经收进背包。没能确认摆放结果，请回房间看看。';
      });
    }
  }

  Widget _image(BuildContext context) {
    return ExcludeSemantics(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height < 640 ? 112 : 148,
        child: StoryIllustration(
          trip: trip,
          day: widget.day,
          greeting: greeting,
        ),
      ),
    );
  }

  Widget _choices(List<String> replies) {
    final tones = PersonalSurfaces.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          saving ? '正在回应…' : '选一句回应',
          style: TextStyle(color: tones.pine, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        for (var i = 0; i < replies.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: tones.pine,
                backgroundColor: tones.paper,
                side: BorderSide(
                  color: tones.softNight
                      ? tones.fieldOutline
                      : const Color(0xffa7d7c5),
                ),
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
    final tones = PersonalSurfaces.of(context);
    final text = Theme.of(context).textTheme;
    final name = widget.day?.name ?? '伙伴';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '你说：${replies[chosen]}',
          style: text.bodyLarge?.copyWith(color: tones.muted),
        ),
        if (trip['companion_reply'] case final String reply) ...[
          const SizedBox(height: 10),
          DecoratedBox(
            decoration: BoxDecoration(
              color: tones.sage,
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
                      color: tones.pine,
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
                        color: tones.ink,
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
                      color: tones.amber,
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
    final item = trip['keepsake'];
    final previous = widget.day?.furniture['keepsake'];
    final canPlace =
        justAnswered &&
        trip['new_keepsake'] == true &&
        item is String &&
        item != previous?.$1 &&
        widget.onPlace != null &&
        placementError == null;
    final tones = PersonalSurfaces.of(context);
    final text = Theme.of(context).textTheme;
    return PopScope(
      canPop: !saving,
      child: Dialog(
        insetPadding: const EdgeInsets.all(16),
        backgroundColor: tones.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _image(context),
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
                          Icon(
                            Icons.place_rounded,
                            color: tones.pine,
                            size: 17,
                          ),
                          Text(
                            trip['place'],
                            style: text.labelLarge?.copyWith(color: tones.pine),
                          ),
                          Text(
                            journalDate(trip['day']),
                            style: text.bodySmall?.copyWith(color: tones.muted),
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
                            color: tones.ink,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        trip['text'],
                        style: text.bodyLarge?.copyWith(
                          color: tones.ink,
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
                        if (canPlace) ...[
                          if (previous != null) ...[
                            Row(
                              children: [
                                ExcludeSemantics(
                                  child: RoomObjectArt(
                                    id: previous.$1,
                                    size: 36,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    '窗边的「${previous.$2}」会收回背包。',
                                    style: text.bodyMedium?.copyWith(
                                      color: tones.muted,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                          ],
                          FilledButton(
                            onPressed: saving ? null : () => place(item),
                            child: Text(saving ? '正在摆放…' : '摆到窗边'),
                          ),
                          TextButton(
                            onPressed: saving
                                ? null
                                : () => Navigator.pop(context),
                            child: const Text('先收进背包'),
                          ),
                        ] else ...[
                          if (placementError case final hint?) ...[
                            Semantics(liveRegion: true, child: Text(hint)),
                            const SizedBox(height: 12),
                          ],
                          FilledButton(
                            onPressed: () => Navigator.pop(context),
                            child: const Text('合上手记'),
                          ),
                        ],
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
