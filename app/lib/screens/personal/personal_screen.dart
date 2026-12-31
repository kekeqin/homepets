import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../providers/auth_provider.dart';
import '../../services/companion_audio.dart';
import '../../services/companion_reminders.dart';
import '../../services/companion_routine.dart';
import '../../services/companion_widget.dart';
import '../../services/personal_service.dart';
import 'adoption_dialog.dart';
import 'companion_day.dart';
import 'companion_profile.dart';
import 'companion_scene.dart';
import 'companion_welcome.dart';
import 'friend_blessing.dart';
import 'goal_detail.dart';
import 'goal_editor.dart';
import 'goal_history.dart';
import 'journey_archive.dart';
import 'journey_destination.dart';
import 'journey_story.dart';
import 'mode_entry.dart';
import 'my_companion.dart';
import 'personal_appearance.dart';
import 'personal_dialogs.dart';
import 'personal_friends.dart';
import 'personal_navigation.dart';
import 'personal_paper_dialog.dart';
import 'personal_rewards.dart';
import 'personal_settings_section.dart';
import 'personal_theme.dart';
import 'personal_wardrobe.dart';
import 'pig_choice.dart';
import 'piglet.dart';
import 'practice_library.dart';
import 'routine_settings.dart';
import 'today_goals.dart' show periodGoals;
import 'today_view.dart';
import 'travel_journal.dart';

// Reset every personal route for this account, even when a new route replaces
// the one that submitted a deletion before its response arrives.
final _personalGeneration = StateProvider.autoDispose.family<int, int?>(
  (ref, uid) => 0,
);

// Contains no link, account data or story content, just a wake-up signal.
final arrivalRequestProvider = StateProvider.autoDispose.family<int, int?>(
  (ref, uid) => 0,
);

class _GoalTap {
  final id = newPersonalSubmissionId();
  bool acknowledged = false;
}

class PersonalScreen extends ConsumerWidget {
  const PersonalScreen({
    super.key,
    this.now = DateTime.now,
    this.familyPanel,
    this.openShop = false,
    this.openMine = false,
  });

  final String? familyPanel;
  final bool openShop;
  final bool openMine;
  final DateTime Function() now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(authProvider.select((s) => s.user?.id));
    final settings = ref.watch(companionRoutineProvider(account)).valueOrNull;
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(
        disableAnimations:
            media.disableAnimations || settings?.reducedMotion == true,
      ),
      child: PersonalAppearance(
        routine: settings,
        now: now,
        child: ScaffoldMessenger(
          key: ValueKey((account, ref.watch(_personalGeneration(account)))),
          child: _PersonalNavigation(
            account: account,
            now: now,
            familyPanel: familyPanel,
            openShop: openShop,
            openMine: openMine,
          ),
        ),
      ),
    );
  }
}

// Drafts, journal routes and popup menus all belong to this account's navigator.
class _PersonalNavigation extends StatefulWidget {
  const _PersonalNavigation({
    required this.account,
    required this.now,
    required this.familyPanel,
    required this.openShop,
    required this.openMine,
  });
  final int? account;
  final String? familyPanel;
  final bool openShop;
  final bool openMine;
  final DateTime Function() now;

  @override
  State<_PersonalNavigation> createState() => _PersonalNavigationState();
}

class _PersonalNavigationState extends State<_PersonalNavigation> {
  final navigator = GlobalKey<NavigatorState>();
  final pages = _PersonalPageObserver();
  bool? _hostVisible;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = ModalRoute.isCurrentOf(context) != false;
    if (_hostVisible != null && _hostVisible != visible) pages.revision++;
    _hostVisible = visible;
  }

  @override
  Widget build(BuildContext context) {
    final hostRoute = ModalRoute.of(context);
    return NavigatorPopHandler<Object?>(
      onPopWithResult: (result) => navigator.currentState?.maybePop(result),
      child: TickerMode(
        enabled: _hostVisible != false,
        child: HeroControllerScope.none(
          child: Navigator(
            key: navigator,
            observers: [pages],
            onGenerateRoute: (settings) => MaterialPageRoute<void>(
              settings: settings,
              builder: (_) => _PersonalBody(
                account: widget.account,
                now: widget.now,
                hostRoute: hostRoute,
                pages: pages,
                familyPanel: widget.familyPanel,
                openShop: widget.openShop,
                openMine: widget.openMine,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// A story read can finish after another sheet was opened and closed. Even
// then it must not take the user back to an older interaction.
class _PersonalPageObserver extends NavigatorObserver {
  int revision = 0;

  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    revision++;
  }
}

class _PersonalBody extends ConsumerStatefulWidget {
  const _PersonalBody({
    required this.account,
    required this.now,
    required this.hostRoute,
    required this.pages,
    required this.familyPanel,
    required this.openShop,
    required this.openMine,
  });
  final int? account;
  final String? familyPanel;
  final bool openShop;
  final bool openMine;
  final ModalRoute<dynamic>? hostRoute;
  final DateTime Function() now;
  final _PersonalPageObserver pages;
  @override
  ConsumerState<_PersonalBody> createState() => _PersonalState();
}

class _PersonalState extends ConsumerState<_PersonalBody>
    with WidgetsBindingObserver {
  late PersonalTab tab = widget.familyPanel != null || widget.openMine
      ? PersonalTab.me
      : widget.openShop
      ? PersonalTab.shop
      : PersonalTab.today;
  DateTime? syncedAt;
  int? visitStreak;
  (String, String)? lastPet;
  final pendingTaps = <(String?, String, int, int, int?), _GoalTap>{};
  bool needsFreshHome = false;
  bool busy = false;
  bool presenting = false;
  ({String path, int page, Object token})? readingStory;
  bool openEgg = false;
  WardrobeCategory? landingCategory;
  WardrobePreview _wardrobePreview = WardrobePreview();
  PracticeSync _practiceSync = PracticeSync();
  String reaction = '';
  String? pendingKeepsake;
  int? preferredDestination;
  GoalFeedback? feedback;
  (int, DateTime)? lastVisit;
  bool foreground = true;
  int interruption = 0;
  bool checkArrival = true;
  bool deferredArrivalTap = false;
  Timer? clock;
  late DateTime checkedDate;
  bool _managingGoals = false;
  bool get crossedMidnight => !DateUtils.isSameDay(checkedDate, widget.now());
  Timer? reactionTimer;
  PersonalService get api => ref.read(personalServiceProvider);
  CompanionRoutine get routine =>
      ref.read(companionRoutineProvider(widget.account)).valueOrNull ??
      const CompanionRoutine();
  bool get currentOwner =>
      mounted && ref.read(authProvider).user?.id == widget.account;
  bool get visible =>
      foreground &&
      widget.hostRoute?.isCurrent != false &&
      ModalRoute.of(context)?.isCurrent == true;
  int get uid => ref.read(authProvider).user!.id;
  @override
  void initState() {
    super.initState();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
    checkedDate = widget.now();
    _scheduleRefresh();
  }

  // Keep the usual one-minute refresh, shortening only the last interval
  // before midnight. No polling is needed while the app is in the background.
  void _scheduleRefresh() {
    clock?.cancel();
    if (!foreground) return;
    final now = widget.now().toLocal();
    final untilTomorrow = DateTime(
      now.year,
      now.month,
      now.day + 1,
    ).difference(now);
    const minute = Duration(minutes: 1);
    clock = Timer(untilTomorrow < minute ? untilTomorrow : minute, () {
      if (!mounted) return;
      refreshVisible();
      _scheduleRefresh();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The nested navigator can still be showing a draft or the journal.
    // Retry only a real notification tap when that route is dismissed.
    if (ModalRoute.isCurrentOf(context) != true) return;
    if (deferredArrivalTap || crossedMidnight) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (deferredArrivalTap) {
          _resumeArrivalTap();
        } else if (crossedMidnight) {
          refreshVisible();
        }
      });
    }
  }

  void _resumeArrivalTap() {
    if (!deferredArrivalTap ||
        !currentOwner ||
        busy ||
        presenting ||
        ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    // A family route may still be leaving. The destination is checked against
    // a fresh response and the visible route before consuming the link.
    deferredArrivalTap = false;
    unawaited(refreshHome());
  }

  @override
  void dispose() {
    clock?.cancel();
    reactionTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (!foreground) interruption++;
    _scheduleRefresh();
    if (foreground) {
      checkArrival = true;
      refreshVisible();
    }
  }

  Future<void> openArrival(CompanionDay day) async {
    if (!checkArrival ||
        !currentOwner ||
        widget.account == null ||
        !visible ||
        busy ||
        presenting) {
      return;
    }
    checkArrival = false;
    deferredArrivalTap = false;
    final source = widget.pages.revision;
    final target = await CompanionReminders.takeArrival(uid, day.id);
    if (target == null || !currentOwner) return;
    final provider = personalHomeProvider(widget.account);
    if (ref.read(provider).isLoading) {
      // A resume and a native notification can start the same refresh.
      // Wait for that read instead of discarding a valid single-use link.
      await refreshHome();
    }
    if (!currentOwner ||
        !visible ||
        busy ||
        presenting ||
        widget.pages.revision != source) {
      return;
    }
    final snapshot = ref.read(provider);
    final home = snapshot.valueOrNull;
    if (snapshot.hasError ||
        snapshot.isLoading ||
        home == null ||
        home['companion_id'] != day.id ||
        home['adopted'] != true) {
      return;
    }
    final trip = CompanionDay(home).trips
        .where(
          (item) =>
              item['id'] == target.id &&
              item['ready'] == true &&
              DateTime.tryParse(
                    item['returns_at'] as String? ?? '',
                  )?.millisecondsSinceEpoch ==
                  target.returnsAt,
        )
        .firstOrNull;
    if (trip == null) return;
    selectTab(PersonalTab.today);
    await readStory(trip);
  }

  void refreshVisible() {
    final syncBehindRoute =
        foreground &&
        widget.hostRoute?.isCurrent != false &&
        (tab == PersonalTab.shop ||
            tab == PersonalTab.bag ||
            (_managingGoals && crossedMidnight));
    if (!busy && currentOwner && (visible || syncBehindRoute)) {
      unawaited(refreshHome());
    }
  }

  Future<void> recordVisit(int account) async {
    if (!mounted || !visible || ref.read(authProvider).user?.id != account) {
      return;
    }
    final now = widget.now();
    final visit = (account, DateTime(now.year, now.month, now.day));
    if (lastVisit == visit) return;
    lastVisit = visit;
    try {
      final result = await api.post('/visits');
      if (currentOwner && lastVisit == visit && result['visit_streak'] is int) {
        setState(() => visitStreak = result['visit_streak'] as int);
      }
    } catch (error) {
      if (lastVisit == visit) lastVisit = null;
      debugPrint('Personal visit failed: ${error.runtimeType}');
    }
  }

  void message(String text) {
    if (currentOwner) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> refreshHome({bool afterAction = false}) async {
    if (!currentOwner) return;
    try {
      final home = personalHomeProvider(widget.account);
      // Passive refreshes share the current read. A write must supersede any
      // read that could have started before the server accepted the change.
      if (afterAction || crossedMidnight || !ref.read(home).isLoading) {
        // A newly opened route can join this read even while it is in flight.
        // A request started yesterday, however, may carry the previous date.
        checkedDate = widget.now();
        ref.invalidate(home);
      }
      await ref.read(home.future);
    } catch (error) {
      // The watched provider renders the offline or retry view.
      debugPrint('Personal refresh failed: ${error.runtimeType}');
    }
  }

  Future<void> run(
    Future<void> Function() action, {
    bool refreshOnSuccess = true,
    bool refreshOnError = false,
  }) async {
    if (!currentOwner || busy) return;
    setState(() => busy = true);
    var refresh = refreshOnSuccess;
    try {
      await action();
    } catch (error) {
      debugPrint('Personal action failed: ${error.runtimeType}');
      refresh = refreshOnError || isPersonalConflict(error);
      message(personalError(error));
    } finally {
      if (refresh && currentOwner) {
        await refreshHome(afterAction: true);
      }
      if (mounted) {
        setState(() => busy = false);
        _startFeedbackWindow();
      }
      if (checkArrival && currentOwner && widget.account != null && visible) {
        refreshVisible();
      }
    }
  }

  // The dialog owns its save button and retry state. A cancelled draft needs
  // no home request, but a write with a lost response must still be reconciled.
  Future<void> present(
    Future<void> Function(VoidCallback submitted) show, {
    bool exclusive = true,
  }) async {
    if (!currentOwner || busy || presenting) return;
    if (exclusive) setState(() => presenting = true);
    var refresh = false;
    try {
      await show(() => refresh = true);
    } catch (error) {
      debugPrint('Personal dialog failed: ${error.runtimeType}');
      refresh = refresh || isPersonalConflict(error);
      message(personalError(error));
    } finally {
      if (exclusive && mounted) setState(() => presenting = false);
      if (refresh && currentOwner) await refreshHome(afterAction: true);
      if (mounted && !refresh) _resumeArrivalTap();
    }
  }

  Future<void> pay() async {
    if (!currentOwner || busy || widget.hostRoute?.isCurrent == false) return;
    // A reminder can replace the membership route without a manual pop.
    // Browsing it never owns the personal page's write lock.
    await context.push<void>('/paywall?return=/personal');
    if (currentOwner) await refreshHome(afterAction: true);
  }

  List<Json> rows(Json h, String key) => (h[key] as List).cast<Json>();
  Future<void> goal(
    Json home, [
    String title = '',
    Json? existing,
    String period = 'anytime',
  ]) => present((submitted) async {
    final companionId = home['companion_id'] as String?;
    final reminder =
        companionId != null &&
            widget.account != null &&
            CompanionDay(home).supportsProgress
        ? GoalReminderDraft(uid, companionId, existing?['id'] as int?)
        : null;
    final submissionId = existing == null && companionId != null
        ? newPersonalSubmissionId()
        : null;
    await showDialog<void>(
      useRootNavigator: false,
      barrierDismissible: false,
      context: context,
      builder: (_) => GoalEditor(
        day: CompanionDay(home),
        title: title,
        reminder: reminder,
        weekdays: existing?['weekdays'] as String? ?? '',
        editing: existing != null,
        existing: existing,
        initialPeriod: period,
        extended: CompanionDay(home).supportsProgress,
        areas: CompanionDay(
          home,
        ).goals.map((g) => g['area']).whereType<String>().toSet().toList(),
        supportsRetry: existing != null || submissionId != null,
        onSave: (data) async {
          if (!currentOwner) return;
          submitted();
          var savedId = existing?['id'];
          if (existing != null && CompanionDay(home).supportsProgress) {
            await CompanionDay(home).put(api, '/goals/${existing["id"]}', data);
          } else if (existing != null) {
            await api.editGoal(existing['id'], data);
          } else if (companionId != null) {
            final saved = await api.postInSpace(
              companionId,
              '/goals',
              day: home['day'] as String?,
              data: {...data, 'submission_id': submissionId},
            );
            savedId = saved['id'];
          } else {
            await api.post('/goals', data);
          }
          if (savedId is int && currentOwner && reminder != null) {
            final ok = await reminder.commit(savedId, () => currentOwner);
            if (!ok) message('小事已保存，本机提醒未能保存。');
          }
        },
      ),
    );
  });

  Future<void> _previewAfterPay(Json home) async {
    await pay();
    if (!currentOwner || !visible || tab != PersonalTab.today) return;
    final state = ref.read(personalHomeProvider(widget.account));
    final latest = state.valueOrNull;
    if (state.hasError ||
        state.isLoading ||
        latest == null ||
        latest['companion_id'] != home['companion_id'] ||
        latest['day'] != home['day']) {
      return;
    }
    final day = CompanionDay(latest);
    if (!day.paused && day.trip == null && !day.needsEnergy) {
      await depart(latest);
    }
  }

  Future<void> depart(Json home) => present((submitted) async {
    final owner = ref.read(authProvider).user?.id;
    final companionId = home['companion_id'] as String?;
    bool stillOwner() => mounted && ref.read(authProvider).user?.id == owner;
    final place = await chooseDestination(
      context,
      CompanionDay(home),
      preferred: preferredDestination,
    );
    if (place == null || !stillOwner()) return;
    final current = ref.read(personalHomeProvider(widget.account)).valueOrNull;
    if (current == null ||
        current['companion_id'] != companionId ||
        current['day'] != home['day']) {
      message('旅行信息已更新，请重新选择。');
      return;
    }
    setState(() => preferredDestination = place);
    if (place == 1 && (home['premium'] != true || current['premium'] != true)) {
      unawaited(tab == PersonalTab.today ? _previewAfterPay(home) : pay());
      return;
    }
    if (tab != PersonalTab.today) selectTab(PersonalTab.today);
    final destination = {'place': place};
    final Json trip;
    setState(() => busy = true);
    try {
      submitted();
      trip = companionId == null
          ? await api.postForDay('/journeys', home['day'], destination)
          : await api.postInSpace(
              companionId,
              '/journeys',
              day: home['day'],
              data: destination,
            );
    } finally {
      if (mounted) setState(() => busy = false);
    }
    if (!stillOwner()) return;
    setState(() => preferredDestination = null);
    if (trip['ready'] == true) {
      await story(trip);
      return;
    }
    if (!CompanionReminders.supported || owner == null) return;
    final arrival = DateTime.tryParse(
      trip['returns_at'] as String? ?? '',
    )?.toLocal();
    if (arrival == null || !arrival.isAfter(DateTime.now())) return;
    final prefs = await SharedPreferences.getInstance();
    if (!stillOwner()) return;
    final key = 'arrival_$owner';
    var enabled = prefs.getBool(key);
    if (enabled == null) {
      if (!mounted || !visible || !arrival.isAfter(DateTime.now())) return;
      final time = MaterialLocalizations.of(context).formatTimeOfDay(
        TimeOfDay.fromDateTime(arrival),
        alwaysUse24HourFormat: true,
      );
      final when = DateUtils.isSameDay(arrival, DateTime.now()) ? '今天' : '明天';
      final yes = await confirm(
        context,
        '伙伴回来时提醒你？',
        '预计$when $time 回来。每次归来只发一条通知，可在「我的」里关闭。',
      );
      if (!stillOwner()) return;
      enabled = yes && await CompanionReminders.authorize();
      if (!stillOwner()) return;
      if (yes && !enabled) message('请在系统设置中允许提醒');
    } else if (!enabled) {
      return;
    }
    final saved = await CompanionReminders.setArrival(
      owner,
      enabled: enabled,
      companionId: companionId,
      journeyId: trip['id'] as int?,
      arrival: arrival,
      stillOwner: stillOwner,
    );
    if (!saved && stillOwner()) message('可在系统设置中允许拾星小宠发送提醒');
  });

  Future<void> readStory(Json trip) =>
      present((changed) => story(trip, changed: changed), exclusive: false);

  Future<void> story(
    Json trip, {
    VoidCallback? changed,
    bool Function()? stillHere,
  }) async {
    final account = ref.read(authProvider).user?.id;
    final path = '/journeys/${trip["id"]}';
    final page = widget.pages.revision;
    // Archive and history guard duplicate taps within *their* current page.
    // A page turn does not change the Navigator route, so a fresh visit to
    // the same story must supersede the earlier request, even on that route.
    if (stillHere == null &&
        readingStory?.path == path &&
        readingStory?.page == page) {
      return;
    }
    final request = (path: path, page: page, token: Object());
    readingStory = request;
    final provider = personalHomeProvider(account);
    final companion = ref.read(provider).valueOrNull?['companion_id'];
    final firstArrival = trip['read'] != true && trip['answer'] == null;
    if (trip['read'] != true) changed?.call();
    final Json latest;
    try {
      latest = await api.post('$path/read');
      if (!currentOwner ||
          readingStory != request ||
          widget.pages.revision != page ||
          !foreground ||
          widget.hostRoute?.isCurrent == false ||
          stillHere?.call() == false ||
          busy ||
          ref.read(provider).valueOrNull?['companion_id'] != companion) {
        return;
      }
    } finally {
      if (readingStory == request) readingStory = null;
    }
    if (latest.containsKey('answer') && latest['answer'] != trip['answer']) {
      changed?.call();
    }
    if (latest.containsKey('answers')) trip = latest;
    if (!mounted) return;
    final storyApi = api;
    final snapshot = ref.read(personalHomeProvider(widget.account)).valueOrNull;
    final day = snapshot == null ? null : CompanionDay(snapshot);
    await showJourneyStory(
      context,
      trip,
      day: day,
      reunion: firstArrival && trip['answer'] == null,
      onPlace: companion is! String || day == null
          ? null
          : (item) async {
              if (!currentOwner ||
                  ref.read(provider).valueOrNull?['companion_id'] !=
                      companion) {
                throw StateError('伙伴已变更');
              }
              final source = (widget.pages.revision, interruption);
              final expected = Uri.encodeQueryComponent(day.slot('keepsake'));
              changed?.call();
              final result = await storyApi.postInSpace(
                companion,
                '/equip/${Uri.encodeComponent(item)}?expected_keepsake=$expected',
              );
              if (result['ok'] != true) throw StateError('没有确认摆放');
              _placed(result, companion, source, keepsake: item);
            },
      onRespond: (answer) async {
        changed?.call();
        try {
          return await storyApi.post('$path/respond', {'answer': answer});
        } catch (error) {
          if (!isPersonalConflict(error) || !currentOwner) rethrow;
          final confirmed = await storyApi.post('$path/read');
          if (confirmed['answer'] == null) rethrow;
          return confirmed;
        }
      },
    );
  }

  void _placed(
    Json result,
    String? companion,
    (int, int) source, {
    String? keepsake,
  }) {
    if (result['changed'] != true ||
        result['equipped'] != true ||
        !currentOwner ||
        !foreground ||
        widget.hostRoute?.isCurrent == false ||
        source != (widget.pages.revision, interruption) ||
        ref
                .read(personalHomeProvider(widget.account))
                .valueOrNull?['companion_id'] !=
            companion) {
      return;
    }
    if (keepsake != null) pendingKeepsake = keepsake;
    if (routine.interactions) {
      unawaited(CompanionAudio.play(CompanionCue.place));
    }
  }

  Future<void> rename(CompanionDay day, String name) async {
    try {
      await api.renameCompanion(day.id!, day.name, name);
    } finally {
      if (currentOwner) ref.invalidate(personalHomeProvider(widget.account));
    }
  }

  Widget scene(
    Json home, {
    Json? preview,
    bool fittingRoom = false,
    bool offline = false,
  }) {
    final day = CompanionDay(home);
    final items = day.worn;
    if (preview != null) {
      items.removeWhere((item) => item['slot'] == preview['slot']);
      items.add(preview);
    }
    String slot(String type) =>
        items.where((e) => e['slot'] == type).firstOrNull?['id'] ?? '';
    return CompanionScene(
      name: day.name,
      coat: day.coat,
      experience: day.experience,
      adoptedOn: day.birthday,
      onRename: fittingRoom || offline || day.id == null
          ? null
          : (name) => rename(day, name),
      showGrowth: !fittingRoom,
      interactive: !fittingRoom,
      night: PersonalSurfaces.of(context).softNight,
      head: slot('head'),
      neck: slot('neck'),
      place: fittingRoom ? 'room' : day.place,
      away: !fittingRoom && day.underway,
      furniture: {
        for (final e in items)
          if (!['head', 'neck'].contains(e['slot']))
            e['slot'] as String: (e['id'] as String, e['title'] as String),
      },
      message: offline ? '陪你安静待一会儿。' : '',
    );
  }

  Future<void> pet(CompanionDay day) async {
    if (currentOwner &&
        visible &&
        routine.interactions &&
        !routine.restingAt(DateTime.now())) {
      unawaited(CompanionAudio.play(CompanionCue.pet));
    }
    if (!day.supportsProgress ||
        !currentOwner ||
        lastPet == (day.id, day.date)) {
      return;
    }
    final receipt = (day.id!, day.date);
    lastPet = receipt;
    try {
      await day.post(api, '/practices', {
        'kind': 'pet',
        'submission_id': newPersonalSubmissionId(),
      });
      // A quick switch to rewards can start reading before this tap arrives.
      if (currentOwner && tab == PersonalTab.rewards) {
        await refreshHome(afterAction: true);
      }
    } catch (e) {
      if (lastPet == receipt) lastPet = null;
      debugPrint('Pet action failed: ${e.runtimeType}');
    }
  }

  Widget today(CompanionDay day) => TodayView(
    key: ValueKey((widget.account, day.id, day.date)),
    day: day,
    reaction: reaction,
    revealKeepsake: pendingKeepsake,
    onRevealed: () => pendingKeepsake = null,
    feedback: feedback,
    routine:
        ref.watch(companionRoutineProvider(widget.account)).valueOrNull ??
        const CompanionRoutine(),
    onRefresh: refreshHome,
    onMenu: () => tools(day),
    onPet: () => unawaited(pet(day)),
    onShop: () => selectTab(PersonalTab.shop),
    onDepart: () => depart(day.home),
    onRead: readStory,
    onRelax: () => relax(day),
    onResume: () => pause(day, false),
    onPractice: () => practices(day),
    onAdd: (title, period) => goal(day.home, title, null, period),
    onComplete: (g) => run(() => completeGoal(day, g), refreshOnError: true),
    onDetails: (g, action) => adjust(day, g, action),
    onArrange: (items, before, after) =>
        run(() => arrange(day, items, before, after)),
  );

  Future<void> relax(CompanionDay day) async {
    if (!await confirm(
      context,
      '今天轻松一点？',
      '只做一件小事就可以出发。已完成的进度保留，故事一样完整，这一趟会带回 3 颗星星。',
    )) {
      return;
    }
    if (!currentOwner) return;
    await run(() async {
      await day.post(api, '/gentle');
      message('已切换轻松日。今天也可以慢慢来。');
    });
  }

  Future<void> pause(CompanionDay day, bool paused) async {
    if (paused &&
        !await confirm(context, '暂停日常计划？', '暂时收起小事和提醒，连续到访也会暂停计算。仍可以陪小猪做练习。')) {
      return;
    }
    if (!currentOwner) return;
    await run(() async {
      await day.put(api, '/pause', {'paused': paused});
      if (!currentOwner || widget.account == null) return;
      await CompanionReminders.setPaused(uid, paused, () => currentOwner);
      message(paused ? '小事和提醒已暂停。' : '欢迎回来，小猪准备好啦。');
    });
  }

  Future<void> arrange(
    CompanionDay day,
    List<Json> items,
    int before,
    int after,
  ) async {
    if (before == after || before < 0 || after < 0 || after >= items.length) {
      return;
    }
    if (items[before]['focus'] == true || items[after]['focus'] == true) {
      message('今日重点会排在最前面。');
      return;
    }
    final ids = items.map((g) => g['id'] as int).toList();
    ids.insert(after, ids.removeAt(before));
    await day.put(api, '/goal-order', {'ids': ids});
  }

  Future<void> adjust(CompanionDay day, Json g, String? selected) async {
    if (!currentOwner || busy) return;
    final group = periodGoals(day, g['period'] ?? 'anytime');
    final index = group.indexWhere((item) => item['id'] == g['id']);
    final action =
        selected ??
        await showGoalDetail(
          context,
          g,
          extended: day.supportsProgress,
          linkedEgg: day.isEggGoal(g),
          canMoveUp: index > 0 && group[index - 1]['focus'] != true,
          canMoveDown:
              index >= 0 && index < group.length - 1 && g['focus'] != true,
        );
    if (action == null || !currentOwner) return;
    if (action == 'edit') return goal(day.home, g['title'], g);
    await run(() async {
      switch (action) {
        case 'complete':
          await completeGoal(day, g);
        case 'down':
          await arrange(day, group, index, index + 1);
        case 'up':
          await arrange(day, group, index, index - 1);
        case 'undo':
          await day.post(api, '/goals/${g["id"]}/undo', {
            'submission_id': newPersonalSubmissionId(),
            if (g['revision'] is int) 'expected_revision': g['revision'],
          });
          reaction = '';
          feedback = null;
          message('已撤销这次打卡。');
        default:
          await day.post(api, '/goals/${g["id"]}/$action');
          message(switch (action) {
            'snooze' => '明天再做这件小事。',
            'skip' => '今天先跳过。',
            'pause' => '已暂停，可在全部目标中恢复。',
            'resume' => '已恢复这件小事。',
            _ => '目标已归档，之前的记录会保留。',
          });
      }
    }, refreshOnError: true);
  }

  Future<void> completeGoal(CompanionDay day, Json goal) async {
    final source = (widget.pages.revision, interruption);
    final count = goal['count'] as int? ?? 0;
    final target = goal['target'] as int? ?? 1;
    final revision = goal['revision'] as int?;
    final key = (day.id, day.date, goal['id'] as int, count, revision);
    // Reuse a tap across timeouts and stale home reads. Mark it acknowledged
    // only after a reply so a failed first attempt can still earn feedback.
    final tap = day.supportsProgress
        ? pendingTaps.putIfAbsent(key, _GoalTap.new)
        : null;
    final receipt = await day.post(
      api,
      '/goals/${goal["id"]}/complete',
      tap != null
          ? {'expected_revision': ?revision, 'submission_id': tap.id}
          : null,
    );
    if (!currentOwner || tap?.acknowledged == true) return;
    tap?.acknowledged = true;
    final home = ref.read(personalHomeProvider(widget.account)).valueOrNull;
    if (!foreground ||
        widget.hostRoute?.isCurrent == false ||
        source != (widget.pages.revision, interruption) ||
        home?['companion_id'] != day.id ||
        home?['day'] != day.date) {
      return;
    }
    if (receipt['advanced'] == false) {
      message('这次已经记录过了，正在更新进度。');
      return;
    }
    final next = receipt['count'] as int? ?? count + 1;
    final total = receipt['target'] as int? ?? target;
    final credited = receipt['credited'] == true;
    final partial = !credited && next < total;
    // Older servers only signal experience. Do not celebrate a no-op that
    // was already settled on another device.
    if (next <= count || next > total) return;
    final text = switch ((receipt['credited'], receipt['experience'])) {
      (true, sproutExperience) => '我又长大一点啦！',
      (true, bloomExperience) => '我长成大猪啦！',
      (true, _) => '哼哼，一起长大啦！',
      _ when partial => '再来 ${total - next} 次就好啦',
      _ => '这件小事记下啦！',
    };
    final experience = receipt['experience'];
    final milestones = [
      if (experience == sproutExperience || experience == bloomExperience)
        '进入${growthStage(experience as int)}',
      if (receipt['hatched'] == true) '小伙伴破壳啦',
    ];
    final status = [
      if (credited) ...[
        if (milestones.isEmpty) '已完成' else ...milestones,
        '经验 +1',
      ] else if (partial)
        '已做 $next / $total 次'
      else
        '已记录',
    ];
    // The source page can be All Goals. Its receipt is still current even
    // while that page covers the Today scene.
    if (credited || partial) {
      unawaited(
        routine.acknowledge(
          partial: partial,
          growth: credited && milestones.isNotEmpty,
        ),
      );
    }
    if (tab != PersonalTab.today || !visible) {
      message(status.join(' · '));
      return;
    }
    reactionTimer?.cancel();
    reactionTimer = null;
    setState(() {
      reaction = text;
      feedback = (
        id: goal['id'] as int,
        count: next,
        revision: revision == null ? null : revision + 1,
        status: status,
        credited: credited,
        duration: Duration(seconds: milestones.isEmpty ? 4 : 7),
      );
    });
  }

  // Show the server reply immediately, but count down only once a refresh
  // has finished and the matching undo button can actually be tapped.
  void _startFeedbackWindow() {
    final result = feedback;
    if (result == null || reactionTimer != null) return;
    reactionTimer = Timer(result.duration, () {
      if (!mounted) return;
      setState(() {
        reaction = '';
        feedback = null;
      });
    });
  }

  int? _verificationPage() =>
      currentOwner && widget.hostRoute?.isCurrent != false
      ? widget.pages.revision
      : null;

  Future<void> openJournal(String? companionId) async {
    final account = ref.read(authProvider).user?.id;
    final proof = await verifyOwner(
      context,
      ref,
      activePage: _verificationPage,
    );
    if (proof == null ||
        !mounted ||
        ref.read(authProvider).user?.id != account) {
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: 'privateJournal'),
        builder: (_) => PrivateJournal(proof: proof, companionId: companionId),
      ),
    );
  }

  Widget journal(Json h) {
    final before = h['next_before'] as int?;
    return TravelJournal(
      day: CompanionDay(h),
      journeys: rows(h, 'journeys'),
      onMood: () => present((_) => openJournal(h['companion_id'] as String?)),
      onStory: readStory,
      onArchive: before == null
          ? null
          : () => present((changed) async {
              final account = ref.read(authProvider).user?.id;
              await Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => JourneyArchive(
                    before: before,
                    account: account,
                    onRead: (trip, refreshArchive, stillHere) => story(
                      trip,
                      stillHere: stillHere,
                      changed: () {
                        refreshArchive();
                        changed();
                      },
                    ),
                  ),
                ),
              );
            }),
    );
  }

  WardrobeShelf shelf = WardrobeShelf.owned;
  Widget wardrobe(CompanionDay day) {
    final account = ref.read(authProvider).user?.id;
    bool sameOwner() => mounted && ref.read(authProvider).user?.id == account;
    Future<Json> write(
      String path,
      String? companionId,
      bool wear,
      Json item,
    ) async {
      final source = (widget.pages.revision, interruption);
      final result = companionId == null
          ? await api.post(path)
          : await api.postInSpace(companionId, path);
      if (wear && sameOwner() && visible) {
        _placed(
          result,
          companionId,
          source,
          keepsake: item['slot'] == 'keepsake' ? item['id'] as String? : null,
        );
      }
      return result;
    }

    void preview(int place) {
      if (!sameOwner() || place == preferredDestination) return;
      final home = ref.read(personalHomeProvider(account)).valueOrNull;
      if (home?['companion_id'] == day.id && home?['day'] == day.date) {
        setState(() => preferredDestination = place);
      }
    }

    void travel([int? place]) {
      if (!sameOwner()) return;
      if (day.trip == null && !day.paused && place != null) {
        preview(place);
      }
      if (day.trip == null && !day.needsEnergy && !day.paused) {
        // Cancelling the preview leaves the selected shelf in place.
        if (place == null) selectTab(PersonalTab.today);
        unawaited(depart(day.home));
        return;
      }
      selectTab(PersonalTab.today);
      if (day.trip == null) {
        message(
          day.paused
              ? '结束暂停后就能继续旅行。'
              : '再做 ${day.needed - day.energy} 件小事就能出发。',
        );
      }
    }

    return PersonalWardrobe(
      homeProvider: personalHomeProvider(account),
      shop: tab == PersonalTab.shop,
      startWithEgg: openEgg,
      initialCategory: landingCategory,
      preview: _wardrobePreview,
      onSwitchShelf: (category) => selectTab(
        tab == PersonalTab.shop ? PersonalTab.bag : PersonalTab.shop,
        category: category,
      ),
      shelf: tab == PersonalTab.bag
          ? WardrobeShelf.owned
          : (shelf == WardrobeShelf.owned ? WardrobeShelf.free : shelf),
      onCoat: (h, coat) => run(() async {
        await CompanionDay(h).put(api, '/companion/coat', {'coat': coat});
        message('已换好颜色');
      }, refreshOnError: true),
      onEgg: (h, selection) => run(() async {
        await CompanionDay(h).put(api, '/egg', selection);
        message(selection.containsKey('goal_id') ? '已经绑好啦' : '随行设置已更新');
      }, refreshOnError: true),
      onShop: () => selectTab(PersonalTab.shop),
      onRewards: day.supportsProgress
          ? () => selectTab(PersonalTab.rewards)
          : null,
      onTravel: travel,
      preferredDestination: preferredDestination,
      onPreviewDestination: preview,
      onDestination: travel,
      onShelf: (value) => setState(() => shelf = value),
      scene: (home, item) => scene(home, preview: item, fittingRoom: true),
      onEquip: (item, wear, companionId) => run(() async {
        if (!sameOwner()) return;
        await write('/equip/${item["id"]}?wear=$wear', companionId, wear, item);
      }, refreshOnError: true),
      onRedeem: (item, wear, companionId) => run(() async {
        if (!sameOwner()) return;
        final result = await write(
          '/redeem/${item["id"]}${wear ? "?wear=true" : ""}',
          companionId,
          wear,
          item,
        );
        if (sameOwner()) {
          final wearing = item['slot'] == 'head' || item['slot'] == 'neck';
          final status = wear && result['equipped'] == true
              ? (wearing ? '已穿戴' : '已摆放')
              : '已收入收藏';
          message('「${item["title"]}」$status');
        }
      }, refreshOnError: true),
      onPay: () async {
        if (sameOwner()) await pay();
      },
      onStory: readStory,
    );
  }

  String goalSchedule(Json goal, String day) {
    final days = goal['weekdays'] as String? ?? '';
    final schedule = days.isEmpty
        ? '做一次'
        : days == '1234567'
        ? '每天'
        : '每周${days.split('').map((v) => '一二三四五六日'[int.parse(v) - 1]).join('、')}';
    if (goal['backfilled'] == true) return '$schedule · 已补记';
    if (goal['paused'] == true) return '$schedule · 已暂停';
    if (goal['skipped_day'] == day) {
      return goal['deferred_until'] == null
          ? '$schedule · 今天已跳过'
          : '$schedule · 已推迟到明天';
    }
    return schedule;
  }

  Widget settings(Json h) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (h['adopted'] == true)
        MyCompanion(
          day: CompanionDay(h),
          onProfile: () => profile(CompanionDay(h)),
          onStories: openStories,
          onMood: () =>
              present((_) => openJournal(h['companion_id'] as String?)),
          onDiscoveries: () =>
              push(GrowthOverview(day: CompanionDay(h), onStory: readStory)),
        ),
      PersonalSettingsSection(
        title: '常用功能',
        children: [
          ListTile(
            leading: const Icon(Icons.cottage_outlined),
            title: const Text('家庭'),
            tileColor: widget.familyPanel != null
                ? PersonalSurfaces.of(context).sage
                : null,
            subtitle: Text(
              ref.watch(authProvider).user?.familyId == null
                  ? '创建家庭，与家人一起养宠物'
                  : '回到我的家庭',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => run(() async {
              await openFamilySpace(context, ref, panel: widget.familyPanel);
            }, refreshOnSuccess: false),
          ),
          if (h['adopted'] == true && !_hasFriends(h))
            ListTile(
              leading: const Icon(Icons.favorite_border_rounded),
              title: const Text('祝福卡'),
              subtitle: const Text('翻给身边的人看，也可以复制短句'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => push(
                Scaffold(
                  appBar: AppBar(title: const Text('祝福卡')),
                  body: SafeArea(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(18, 8, 18, 24),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 500),
                          child: const FriendBlessing(),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ListTile(
            leading: const Icon(Icons.stars_outlined),
            title: const Text('主题会员与恢复购买'),
            subtitle: h['premium'] == true ? const Text('主题会员已生效') : null,
            trailing: const Icon(Icons.chevron_right),
            onTap: pay,
          ),
        ],
      ),
      if (h['adopted'] == true || CompanionReminders.supported)
        PersonalSettingsSection(
          title: '日常陪伴',
          children: [
            if (h['adopted'] == true)
              ListTile(
                leading: const Icon(Icons.event_repeat),
                title: const Text('管理目标'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => allGoals(CompanionDay(h)),
              ),
            if (widget.account != null)
              ListTile(
                leading: const Icon(Icons.schedule_rounded),
                title: const Text('作息与偏好'),
                trailing: const Icon(Icons.chevron_right),
                onTap: editRoutine,
              ),
            if (CompanionReminders.supported)
              ListTile(
                leading: const Icon(Icons.notifications_none_rounded),
                title: const Text('提醒设置'),
                trailing: const Icon(Icons.chevron_right),
                subtitle: h['paused'] == true
                    ? const Text('日常计划暂停期间不发送提醒')
                    : null,
                onTap: h['paused'] == true
                    ? null
                    : () => present((_) => reminders(h)),
              ),
          ],
        ),
      PersonalSettingsSection(
        title: '账号与隐私',
        children: [
          ListTile(
            leading: const Icon(Icons.privacy_tip_outlined),
            title: const Text('隐私政策'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/personal/privacy'),
          ),
          ExpansionTile(
            key: const PageStorageKey('personal-data-management'),
            title: const Text('数据管理'),
            leading: const Icon(Icons.folder_outlined),
            tilePadding: const EdgeInsets.symmetric(horizontal: 14),
            children: [
              ListTile(
                title: const Text('删除个人空间'),
                subtitle: const Text('清除个人伙伴和手记，保留家庭与会员资格'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => removeSpace(h),
              ),
              ListTile(
                title: const Text('注销整个账号'),
                subtitle: const Text('删除账号、个人空间和你创建的家庭'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push('/personal/account-delete'),
              ),
            ],
          ),
          ListTile(
            leading: const Icon(Icons.logout_rounded),
            title: const Text('退出登录'),
            onTap: () => run(() async {
              await ref.read(authProvider.notifier).logout();
            }),
          ),
        ],
      ),
    ],
  );
  Future<void> removeSpace(Json home) => present((_) async {
    final companionId = home['adopted'] == false
        ? 'unadopted'
        : home['companion_id'] as String?;
    if (companionId == null || companionId.trim().isEmpty) {
      message('伙伴信息不完整，请刷新后再试。');
      await refreshHome();
      return;
    }
    if (!await confirm(
      context,
      '删除整个个人空间？',
      '个人伙伴、星星、装扮、发现和心情都将清除。家庭数据和账号会员资格保留。',
    )) {
      return;
    }
    if (!mounted || !currentOwner || widget.account == null) return;
    final owner = uid;
    final proof = await verifyOwner(
      context,
      ref,
      activePage: _verificationPage,
    );
    if (proof == null || !mounted || !currentOwner) return;
    final scope = ProviderScope.containerOf(context, listen: false);
    final service = api;
    await run(
      () async {
        await service.eraseCompanion(companionId, proof);
        await _finishRemoval(scope, service, owner, companionId);
      },
      refreshOnSuccess: false,
      refreshOnError: true,
    );
  });

  static Future<void> _finishRemoval(
    ProviderContainer scope,
    PersonalService service,
    int owner,
    String removed,
  ) async {
    // The initiating route may be gone. Only the same signed-in session may
    // reset its replacement and the Android widget.
    bool sameSession() =>
        scope.exists(authProvider) &&
        scope.read(authProvider).user?.id == owner &&
        identical(service, scope.read(personalServiceProvider));

    if (sameSession()) {
      final provider = personalHomeProvider(owner);
      final latest = scope.exists(provider)
          ? scope.read(provider).valueOrNull
          : null;
      if (latest?['adopted'] == true && latest?['companion_id'] != removed) {
        return;
      }
      unawaited(CompanionWidget.clear());
      scope.invalidate(provider);
      scope.read(_personalGeneration(owner).notifier).state++;
    } else if (scope.exists(authProvider) &&
        scope.read(authProvider).user?.id == owner) {
      // A new sign-in may have already adopted a different companion.
      return;
    }
    await CompanionReminders.forget(owner);
    if (sameSession()) scope.invalidate(companionRoutineProvider(owner));
  }

  Future<void> editRoutine() async {
    final account = widget.account;
    if (account == null || !currentOwner) return;
    final provider = companionRoutineProvider(account);
    final initial = await ref.read(provider.future);
    if (!currentOwner || !mounted) return;
    await Navigator.of(context).push<CompanionRoutine>(
      MaterialPageRoute(
        builder: (_) => RoutineSettings(
          initial: initial,
          onSave: (draft) async {
            if (!currentOwner) return false;
            final saved = await draft.save(account);
            if (!saved || !currentOwner) return false;
            // Let Today read the new audio settings before it becomes visible.
            ref.invalidate(provider);
            await ref.read(provider.future);
            return currentOwner;
          },
        ),
      ),
    );
  }

  Future<void> reminders(Json home) async {
    final id = uid;
    bool stillOwner() => mounted && ref.read(authProvider).user?.id == id;
    final prefs = await SharedPreferences.getInstance();
    if (!stillOwner()) return;
    final arrivals = prefs.getBool('arrival_$id') ?? false;
    final minutes = prefs.getInt('daily_$id');
    final time = TimeOfDay(
      hour: (minutes ?? 1200) ~/ 60,
      minute: (minutes ?? 1200) % 60,
    );
    final blocked =
        (arrivals || minutes != null) && !await CompanionReminders.authorized();
    if (!mounted || !stillOwner()) return;
    final choice = await showDialog<String>(
      useRootNavigator: false,
      context: context,
      builder: (ctx) => PersonalPaperDialog(
        title: '提醒设置',
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
        ],
        children: [
          PersonalDialogOption(
            icon: Icons.explore_outlined,
            title: arrivals ? '关闭归来提醒' : '开启归来提醒',
            subtitle: arrivals
                ? (blocked ? '系统通知已关闭，请在系统设置中允许提醒' : '伙伴归来时会发一条通知')
                : '当前已关闭',
            onTap: () => Navigator.pop(ctx, 'arrival'),
          ),
          const SizedBox(height: 8),
          PersonalDialogOption(
            icon: Icons.schedule_rounded,
            title: minutes == null ? '设置每日提醒' : '更改提醒时间',
            subtitle: minutes == null
                ? '当前已关闭'
                : '每天 ${MaterialLocalizations.of(ctx).formatTimeOfDay(time, alwaysUse24HourFormat: true)}${blocked ? ' · 系统通知已关闭' : ''}',
            onTap: () => Navigator.pop(ctx, 'daily'),
          ),
          if (minutes != null) ...[
            const SizedBox(height: 8),
            PersonalDialogOption(
              icon: Icons.notifications_off_outlined,
              title: '关闭每日提醒',
              onTap: () => Navigator.pop(ctx, 'off'),
            ),
          ],
          const SizedBox(height: 8),
          PersonalDialogOption(
            icon: Icons.settings_outlined,
            title: '系统通知设置',
            subtitle: '归来、每日和小事提醒的声音与振动由手机系统控制，与打卡音效分开。',
            onTap: () => Navigator.pop(ctx, 'system'),
          ),
        ],
      ),
    );
    if (choice == null || !mounted || !stillOwner()) return;
    if (choice == 'system') {
      if (!await CompanionReminders.openSettings() && stillOwner()) {
        message('请在手机的通知设置里找到「拾星小宠」。');
      }
      return;
    }
    bool saved;
    if (choice == 'arrival') {
      if (!arrivals && !await CompanionReminders.authorize()) {
        if (stillOwner()) message('请在系统设置中允许提醒');
        return;
      }
      final trip = (home['journeys'] as List?)
          ?.cast<Json>()
          .where((t) => t['ready'] == false)
          .firstOrNull;
      saved = await CompanionReminders.setArrival(
        id,
        enabled: !arrivals,
        companionId: home['companion_id'] as String?,
        journeyId: trip?['id'] as int?,
        arrival: DateTime.tryParse(trip?['returns_at'] as String? ?? ''),
        stillOwner: stillOwner,
      );
    } else if (choice == 'off') {
      saved = await CompanionReminders.setDaily(id, null, stillOwner);
    } else {
      final chosen = await showTimePicker(
        useRootNavigator: false,
        context: context,
        initialTime: time,
        helpText: '每日提醒时间',
        hourLabelText: '时',
        minuteLabelText: '分',
        confirmText: '保存',
        cancelText: '取消',
        errorInvalidText: '请输入有效的时间',
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
          child: child!,
        ),
      );
      if (chosen == null || !stillOwner()) return;
      if (!await CompanionReminders.authorize()) {
        if (stillOwner()) message('请在系统设置中允许提醒');
        return;
      }
      saved = await CompanionReminders.setDaily(
        id,
        chosen.hour * 60 + chosen.minute,
        stillOwner,
      );
    }
    if (stillOwner()) message(saved ? '提醒设置已更新' : '请在系统设置中允许提醒');
  }

  bool _hasFriends(Json? home) =>
      home?['companion_id'] != null && home?['social_enabled'] == true;

  void selectTab(
    PersonalTab target, {
    bool egg = false,
    WardrobeCategory? category,
  }) {
    if (!mounted || busy || target == tab) return;
    setState(() {
      widget.pages.revision++;
      tab = target;
      openEgg = egg;
      landingCategory = category;
      _wardrobePreview = WardrobePreview();
    });
  }

  Future<void> push(Widget child) => Navigator.of(
    context,
  ).push<void>(MaterialPageRoute(builder: (_) => child));

  void profile(CompanionDay day) {
    showDialog<void>(
      useRootNavigator: false,
      barrierDismissible: false,
      context: context,
      builder: (_) => CompanionProfile(
        name: day.name,
        growth: growthProgress(day.experience),
        adoptedOn: day.birthday,
        onRename: day.id == null ? null : (name) => rename(day, name),
        portrait: Piglet(
          coat: day.coat,
          head: day.slot('head'),
          neck: day.slot('neck'),
          experience: day.experience,
        ),
      ),
    );
  }

  void openStories() {
    push(
      Scaffold(
        appBar: AppBar(title: const Text('旅行手记'), centerTitle: true),
        body: SafeArea(
          child: Consumer(
            builder: (context, ref, _) {
              final snapshot = ref.watch(personalHomeProvider(widget.account));
              final h = snapshot.valueOrNull;
              if (snapshot.hasError || h == null || h['adopted'] != true) {
                return Center(
                  child: TextButton(
                    onPressed: () => refreshHome(),
                    child: const Text('重新加载'),
                  ),
                );
              }
              return page('stories', journal(h));
            },
          ),
        ),
      ),
    );
  }

  void practices(CompanionDay day) {
    final provider = personalHomeProvider(widget.account);
    push(
      PracticeLibrary(
        day: day,
        sync: _practiceSync,
        pendingHome: () {
          if (!currentOwner || !ref.read(provider).isLoading) return null;
          return ref.read(provider.future);
        },
        onRefresh: () async {
          // A linked submission can settle after both practice pages closed.
          if (!currentOwner) return;
          final home = ref.read(provider).valueOrNull;
          // A practice may already have confirmed a new date at midnight.
          // Only read the current home. Never re-apply yesterday's count.
          if (home != null && home['companion_id'] != day.id) return;
          await refreshHome(afterAction: true);
        },
        refreshedDay: () {
          if (!currentOwner) return null;
          final state = ref.read(provider);
          final home = state.valueOrNull;
          if (state.isLoading || state.hasError || home == null) return null;
          return CompanionDay(home);
        },
      ),
    );
  }

  void history(CompanionDay day, {bool areas = false}) {
    push(
      GoalHistory(
        day: day,
        now: widget.now,
        areasOnly: areas,
        onRefresh: () => refreshHome(afterAction: true),
        onStory: (trip, changed, stillHere) =>
            story(trip, changed: changed, stillHere: stillHere),
      ),
    );
  }

  Future<void> tools(CompanionDay day) async {
    final streak = visitStreak ?? day.home['visit_streak'] as int? ?? 0;
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
                child: Row(
                  children: [
                    Piglet(
                      size: 60,
                      faceOnly: true,
                      animate: false,
                      coat: day.coat,
                      head: day.slot('head'),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '照顾自己',
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          if (routine.showStreak && streak > 0)
                            Text(
                              day.paused ? '连续到访已暂停' : '连续到访 $streak 天',
                              style: TextStyle(
                                color: PersonalSurfaces.of(ctx).muted,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              for (final (heading, entries) in [
                (
                  '今天想做点什么',
                  [
                    ('practice', '放松练习', Icons.spa_rounded),
                    ('goals', '全部目标', Icons.checklist_rounded),
                    if (day.supportsProgress) ...[
                      ('areas', '照顾领域', Icons.local_florist_rounded),
                      ('history', '历史与回顾', Icons.calendar_month_rounded),
                    ],
                  ],
                ),
                (
                  '按自己的节奏',
                  [
                    if (day.canRelax)
                      ('relax', '今天轻松一点', Icons.wb_sunny_outlined),
                    if (day.supportsProgress)
                      (
                        'pause',
                        day.paused ? '结束暂停' : '暂停日常计划',
                        Icons.pause_circle_outline_rounded,
                      ),
                    if (widget.account != null)
                      ('routine', '作息与偏好', Icons.schedule_rounded),
                    if (CompanionReminders.supported && !day.paused)
                      ('reminder', '提醒设置', Icons.notifications_none_rounded),
                    ('me', '账号与偏好', Icons.settings_rounded),
                  ],
                ),
              ])
                PersonalSettingsSection(
                  title: heading,
                  children: [
                    for (final (id, title, icon) in entries)
                      ListTile(
                        enableFeedback: false,
                        title: Text(title),
                        leading: Icon(icon),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => Navigator.of(ctx).pop(id),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
    if (choice == null || !currentOwner) return;
    switch (choice) {
      case 'practice':
        practices(day);
      case 'areas':
        history(day, areas: true);
      case 'history':
        history(day);
      case 'relax':
        relax(day);
      case 'pause':
        pause(day, !day.paused);
      case 'routine':
        await editRoutine();
      case 'reminder':
        present((_) => reminders(day.home));
      case 'goals':
        allGoals(day);
      case 'me':
        selectTab(PersonalTab.me);
    }
  }

  Future<void> allGoals(CompanionDay day) async {
    if (_managingGoals) return;
    _managingGoals = true;
    try {
      await push(
        Consumer(
          builder: (_, ref, _) {
            final snapshot = ref.watch(personalHomeProvider(widget.account));
            final home = snapshot.valueOrNull;
            final current =
                !snapshot.hasError &&
                home != null &&
                home['companion_id'] == day.id &&
                home['adopted'] == true;
            final stored = current ? CompanionDay(home) : null;
            return Scaffold(
              appBar: AppBar(
                title: const Text('全部目标'),
                actions: [
                  if (stored != null)
                    IconButton(
                      tooltip: '添加目标',
                      icon: const Icon(Icons.add_rounded),
                      onPressed: snapshot.isLoading
                          ? null
                          : () => goal(stored.home),
                    ),
                ],
              ),
              body: SafeArea(
                child: stored == null
                    ? Center(
                        child: TextButton(
                          onPressed: () => refreshHome(),
                          child: const Text('重新加载'),
                        ),
                      )
                    : page(
                        'goals',
                        _goalList(stored, loading: snapshot.isLoading),
                      ),
              ),
            );
          },
        ),
      );
    } finally {
      _managingGoals = false;
    }
  }

  Widget _goalList(CompanionDay day, {required bool loading}) {
    final active = day.goals.where((goal) => goal['finished'] != true);
    return PersonalSettingsSection(
      title: '进行中和已暂停',
      children: [
        if (active.isEmpty) const ListTile(title: Text('还没有进行中的目标')),
        for (final goal in active)
          ListTile(
            enableFeedback: false,
            title: Text(goal['title']),
            subtitle: Text(goalSchedule(goal, day.date)),
            trailing: goal['paused'] == true
                ? TextButton(
                    onPressed: loading
                        ? null
                        : () => adjust(day, goal, 'resume'),
                    child: const Text('恢复'),
                  )
                : Tooltip(
                    message: '管理${goal["title"]}',
                    child: const Icon(Icons.chevron_right_rounded),
                  ),
            onTap: loading ? null : () => adjust(day, goal, null),
          ),
      ],
    );
  }

  Widget adoption(Json home) {
    final coat = ref.watch(pigChoiceProvider);
    return RefreshIndicator(
      onRefresh: refreshHome,
      child: CompanionWelcome(
        available: home['enrollment_open'] != false,
        coat: coat ?? 'rose',
        onColor: (value) => ref.read(pigChoiceProvider.notifier).state = value,
        onSkip: () => selectTab(PersonalTab.me),
        onAdopt: () => present(
          (submitted) => chooseAdoption(
            context,
            (home['starter_goals'] as List? ?? []).whereType<String>().toList(),
            coat: coat ?? 'rose',
            onAdopt: (choice) async {
              if (!currentOwner) return;
              submitted();
              await api.post('/adopt', {
                'name': choice.name,
                'coat': ?coat,
                if (choice.goal != null)
                  'first_goal': {
                    'title': choice.goal,
                    'weekdays': choice.repeatDaily ? '1234567' : '',
                  },
              });
            },
          ),
        ),
      ),
    );
  }

  Widget page(String name, Widget child, {Object? space}) => RefreshIndicator(
    onRefresh: refreshHome,
    child: SingleChildScrollView(
      key: PageStorageKey((widget.account, space, name)),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: SizedBox(width: double.infinity, child: child),
        ),
      ),
    ),
  );

  Widget unavailable(Object error, Json? h, PersonalTab active) {
    final offline = isPersonalConnectionFailure(error);
    final showPet =
        h?['adopted'] == true && active == PersonalTab.today && offline;
    final at = syncedAt;
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (showPet) scene(h!, offline: true),
          const SizedBox(height: 26),
          Text(
            showPet ? '这里是上次见到的伙伴。重新连接后就能查看今天的小事。' : personalError(error),
            textAlign: TextAlign.center,
          ),
          if (offline && at != null)
            Padding(
              padding: const EdgeInsets.only(top: 9),
              child: Text(
                '上次同步  ${at.month} 月 ${at.day} 日  ${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(at), alwaysUse24HourFormat: true)}',
                textAlign: TextAlign.center,
              ),
            ),
          const SizedBox(height: 12),
          Center(
            child: OutlinedButton.icon(
              icon: const Icon(Icons.refresh),
              label: const Text('重新加载'),
              onPressed: () =>
                  ref.invalidate(personalHomeProvider(widget.account)),
            ),
          ),
          if (offline && active == PersonalTab.today) ...[
            TextButton(
              onPressed: () => push(
                PracticeLibrary(
                  day: CompanionDay.practicePreview(),
                  onRefresh: () async {},
                ),
              ),
              child: const Text('先做个放松练习'),
            ),
            const Text('离线练习不会保存或同步。', textAlign: TextAlign.center),
            TextButton(
              onPressed: () => run(
                () => ref.read(authProvider.notifier).logout(),
                refreshOnSuccess: false,
              ),
              child: const Text('切换账号'),
            ),
          ],
          if (active == PersonalTab.me) ...[
            if (ref.watch(authProvider).user?.familyId != null)
              ListTile(
                leading: const Icon(Icons.cottage_rounded),
                tileColor: widget.familyPanel != null
                    ? PersonalSurfaces.of(context).sage
                    : null,
                title: const Text('家庭'),
                onTap: () => run(
                  () =>
                      openFamilySpace(context, ref, panel: widget.familyPanel),
                  refreshOnSuccess: false,
                ),
              ),
            ListTile(
              title: const Text('退出登录'),
              leading: const Icon(Icons.logout_rounded),
              onTap: () => run(
                () => ref.read(authProvider.notifier).logout(),
                refreshOnSuccess: false,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget content(Json home, PersonalTab currentTab) {
    final day = CompanionDay(home);
    if (currentTab == PersonalTab.today) {
      if (!day.adopted) return adoption(home);
      final preferences = ref.watch(companionRoutineProvider(widget.account));
      return GardenMusic(
        key: ValueKey((widget.account, day.id)),
        // Keep the gap between a destination sheet and its story quiet.
        enabled: !presenting && preferences.valueOrNull?.music == true,
        child: today(day),
      );
    }
    return SafeArea(
      bottom: false,
      child: page(
        currentTab.name,
        switch (currentTab) {
          PersonalTab.me => settings(home),
          PersonalTab.shop || PersonalTab.bag => wardrobe(day),
          PersonalTab.friends => PersonalFriends(
            day: day,
            onRefresh: () => refreshHome(afterAction: true),
          ),
          PersonalTab.rewards => PersonalRewards(
            day: day,
            onRefresh: () => refreshHome(afterAction: true),
            onAction: (action) {
              switch (action) {
                case 'practice':
                  practices(day);
                case 'premium':
                  unawaited(pay());
                case 'weekly':
                  history(day, areas: true);
                case 'egg':
                  selectTab(PersonalTab.bag, egg: true);
                case 'goals':
                  allGoals(day);
                case 'pet':
                  selectTab(PersonalTab.today);
                  message('轻轻摸一摸${day.name}吧。');
                default:
                  selectTab(PersonalTab.today);
              }
            },
          ),
          PersonalTab.today => throw StateError('今天的场景单独布局'),
        },
        space: (day.id, openEgg, landingCategory),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = personalHomeProvider(widget.account);
    final state = ref.watch(provider);
    ref.listen(arrivalRequestProvider(widget.account), (_, _) {
      checkArrival = true;
      deferredArrivalTap = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _resumeArrivalTap());
      WidgetsBinding.instance.scheduleFrame();
    });
    ref.listen(provider, (previous, next) {
      if (next.hasError &&
          !isPersonalConnectionFailure(next.error) &&
          currentOwner) {
        needsFreshHome = true;
        unawaited(CompanionWidget.clear());
      }
      if (!next.hasValue || next.hasError || next.isLoading) return;
      needsFreshHome = false;
      syncedAt = widget.now();
      final home = next.requireValue;
      if (currentOwner) {
        final day = CompanionDay(home);
        if (checkArrival && widget.account != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) => openArrival(day));
        }
        if (!day.adopted) {
          unawaited(CompanionWidget.clear());
        } else {
          final state = switch (day.trip) {
            {'ready': false} => 'away',
            {'answer': null} => 'story',
            _ when day.earlierStory != null => 'story',
            null => day.paused ? 'rest' : 'home',
            _ => 'rest',
          };
          unawaited(
            CompanionWidget.update(
              coat: day.coat,
              state: state,
              returnsAt: state == 'away'
                  ? DateTime.tryParse(day.trip?['returns_at'] as String? ?? '')
                  : null,
            ),
          );
        }
      }
      if (tab == PersonalTab.friends && !_hasFriends(home)) {
        tab = PersonalTab.me;
        widget.pages.revision++;
      }
      final previousHome = previous?.valueOrNull;
      final changedCompanion =
          previousHome?['companion_id'] != home['companion_id'];
      if (changedCompanion || previousHome?['day'] != home['day']) {
        pendingTaps.clear();
        pendingKeepsake = null;
        preferredDestination = null;
        _wardrobePreview = WardrobePreview();
        lastPet = null;
        reactionTimer?.cancel();
        reaction = '';
        feedback = null;
        if (changedCompanion) {
          _practiceSync = PracticeSync();
          visitStreak = null;
          openEgg = false;
          landingCategory = null;
        }
      } else if (pendingTaps.isNotEmpty) {
        final day = CompanionDay(home);
        final counts = {
          for (final g in day.goals) g['id']: (g['count'] ?? 0, g['revision']),
        };
        pendingTaps.removeWhere(
          (key, _) =>
              day.id != key.$1 ||
              day.date != key.$2 ||
              counts[key.$3] != (key.$4, key.$5),
        );
      }
      if (home['visit_streak'] case final int latest) {
        visitStreak = latest;
      }
      if (home['adopted'] == true && ref.read(pigChoiceProvider) != null) {
        ref.invalidate(pigChoiceProvider);
      }
      if (home.containsKey('paused') &&
          widget.account != null &&
          currentOwner) {
        unawaited(
          CompanionReminders.setPaused(
            uid,
            home['paused'] == true,
            () => currentOwner,
          ),
        );
      }
      if (widget.account != null && currentOwner) {
        unawaited(CompanionReminders.syncGoals(uid, home, () => currentOwner));
      }
    });
    // A different personal route can share the old provider's cached error.
    // An offline preview requires a successful read in THIS mounted screen.
    final previewAllowed =
        syncedAt != null && isPersonalConnectionFailure(state.error);
    final h =
        needsFreshHome ||
            (state.hasError && !previewAllowed) ||
            (state.isLoading && syncedAt == null)
        ? null
        : state.valueOrNull;
    final account = widget.account;
    if (h != null && account != null && !state.hasError) {
      WidgetsBinding.instance.addPostFrameCallback((_) => recordVisit(account));
    }
    final day = CompanionDay(h ?? const {});
    final active = day.adopted || tab == PersonalTab.me
        ? tab
        : PersonalTab.today;
    return Scaffold(
      appBar: active == PersonalTab.today
          ? null
          : AppBar(
              automaticallyImplyLeading: false,
              title: Text(
                active.label,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 24,
                ),
              ),
              centerTitle: false,
              titleSpacing: 20,
              actions: [
                if (day.adopted && !state.hasError)
                  Padding(
                    padding: const EdgeInsets.only(right: 16),
                    child: StarBalance(
                      stars: day.stars,
                      onTap: active == PersonalTab.shop
                          ? null
                          : () => selectTab(PersonalTab.shop),
                    ),
                  ),
              ],
            ),
      body: Stack(
        children: [
          Positioned.fill(
            child: AbsorbPointer(
              absorbing: busy,
              child: state.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => unavailable(e, h, active),
                data: (home) => h == null
                    ? const Center(child: CircularProgressIndicator())
                    : content(home, active),
              ),
            ),
          ),
          if (busy)
            Positioned(
              top: MediaQuery.paddingOf(context).top,
              left: 0,
              right: 0,
              child: const IgnorePointer(
                child: LinearProgressIndicator(minHeight: 2),
              ),
            ),
        ],
      ),
      bottomNavigationBar: PersonalNavigation(
        active: active,
        adopted: day.adopted,
        hasFriends: _hasFriends(h),
        onChanged: busy ? null : selectTab,
        avatar: Piglet(
          size: 30,
          faceOnly: true,
          animate: false,
          experience: day.experience,
          coat: day.coat,
          head: day.slot('head'),
        ),
      ),
    );
  }
}
