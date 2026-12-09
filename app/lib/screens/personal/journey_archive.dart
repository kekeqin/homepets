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
  final Future<void> Function(Json) onRead;
  @override
  ConsumerState<JourneyArchive> createState() => _ArchiveState();
}

class _ArchiveState extends ConsumerState<JourneyArchive> {
  late final cursors = [widget.before];
  late Future<Json> page;
  bool opening = false;

  @override
  void initState() {
    super.initState();
    page = load();
  }

  Future<Json> load() =>
      ref.read(personalServiceProvider).archive(cursors.last);

  Future<void> open(Json trip) async {
    if (opening) return;
    setState(() => opening = true);
    try {
      await widget.onRead(trip);
      if (mounted) setState(() => page = load());
    } catch (error) {
      if (mounted && ref.read(authProvider).user?.id == widget.account) {
        if (isPersonalConflict(error)) setState(() => page = load());
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(personalError(error))));
      }
    } finally {
      if (mounted) setState(() => opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final account = ref.watch(authProvider.select((s) => s.user?.id));
    return Scaffold(
      backgroundColor: PersonalPalette.paper,
      appBar: AppBar(
        backgroundColor: PersonalPalette.paper,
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
                        onPressed: () => setState(() => page = load()),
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
                          onTap: opening ? null : () => open(trip),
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
                              onPressed: opening
                                  ? null
                                  : () => setState(() {
                                      cursors.removeLast();
                                      page = load();
                                    }),
                              icon: const Icon(Icons.arrow_back),
                              label: const Text('上一页'),
                            ),
                          if (data['next_before'] case final int next)
                            OutlinedButton.icon(
                              onPressed: opening
                                  ? null
                                  : () => setState(() {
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
