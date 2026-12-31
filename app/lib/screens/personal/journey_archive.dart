import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/auth_provider.dart';
import '../../services/personal_service.dart';
import 'personal_theme.dart';

import 'journey_tile.dart';
import 'travel_journal.dart';

class JourneyArchive extends ConsumerStatefulWidget {
  const JourneyArchive({
    super.key,
    required this.before,
    required this.account,
    required this.onRead,
  });
  final int before;
  final int? account;
  final Future<void> Function(
    Json trip,
    VoidCallback changed,
    bool Function() stillHere,
  )
  onRead;
  @override
  ConsumerState<JourneyArchive> createState() => _ArchiveState();
}

class _ArchiveState extends ConsumerState<JourneyArchive> {
  late final cursors = [widget.before];
  late Future<Json> page;
  Future<Json>? reading;

  @override
  void initState() {
    super.initState();
    page = load();
  }

  Future<Json> load() =>
      ref.read(personalServiceProvider).archive(cursors.last);

  Future<void> open(Json trip) async {
    final source = page;
    final route = ModalRoute.of(context);
    bool stillHere() =>
        mounted &&
        identical(source, page) &&
        route?.isCurrent != false &&
        ref.read(authProvider).user?.id == widget.account;
    if (identical(reading, source) || !stillHere()) return;
    setState(() {
      reading = source;
    });
    var changed = false;
    try {
      await widget.onRead(trip, () => changed = true, stillHere);
    } catch (error) {
      if (mounted && stillHere()) {
        changed = changed || isPersonalConflict(error);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(personalError(error))));
      }
    } finally {
      if (mounted && identical(reading, source)) {
        setState(() {
          reading = null;
          if (changed && stillHere()) page = load();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tones = PersonalSurfaces.of(context);
    final account = ref.watch(authProvider.select((s) => s.user?.id));
    return Scaffold(
      backgroundColor: tones.paper,
      appBar: AppBar(
        backgroundColor: tones.paper,
        foregroundColor: PersonalPalette.ink,
        title: const Text('更早的旅行'),
      ),
      body: SafeArea(
        top: false,
        child: account != widget.account
            ? const Center(child: Text('账号已切换，请重新打开手记'))
            : FutureBuilder<Json>(
                future: page,
                builder: (context, state) {
                  if (state.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (state.hasError) {
                    return Center(
                      child: TextButton(
                        onPressed: () => setState(() {
                          page = load();
                        }),
                        child: Text('${personalError(state.error!)} 重试'),
                      ),
                    );
                  }
                  final data = state.requireData;
                  final trips = (data['journeys'] as List).cast<Json>();
                  return ListView(
                    key: PageStorageKey(cursors.last),
                    padding: EdgeInsets.symmetric(
                      vertical: 12,
                      horizontal: ((MediaQuery.sizeOf(context).width - 600) / 2)
                          .clamp(16.0, double.infinity)
                          .toDouble(),
                    ),
                    children: [
                      for (final trip in trips)
                        JourneyTile(
                          trip: trip,
                          onTap: identical(reading, page)
                              ? null
                              : () => open(trip),
                        ),
                      if (trips.isEmpty)
                        const JournalEmpty(message: '这一页没有更早的故事了。'),
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 12,
                        runSpacing: 8,
                        children: [
                          if (cursors.length > 1)
                            OutlinedButton.icon(
                              onPressed: () => setState(() {
                                cursors.removeLast();
                                page = load();
                              }),
                              icon: const Icon(Icons.arrow_back),
                              label: const Text('上一页'),
                            ),
                          if (data['next_before'] case final int next)
                            OutlinedButton.icon(
                              onPressed: () => setState(() {
                                cursors.add(next);
                                page = load();
                              }),
                              icon: const Icon(Icons.arrow_forward),
                              label: const Text('下一页'),
                            ),
                        ],
                      ),
                    ],
                  );
                },
              ),
      ),
    );
  }
}
