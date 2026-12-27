import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../providers/auth_provider.dart';
import '../../services/companion_reminders.dart';
import '../../services/companion_routine.dart';
import '../../services/companion_widget.dart';
import '../../services/personal_service.dart';
import 'adoption_dialog.dart';
import 'companion_day.dart';
import 'companion_profile.dart';
import 'companion_scene.dart';
import 'companion_welcome.dart';
import 'goal_detail.dart';
import 'goal_editor.dart';
import 'goal_history.dart';
import 'journey_archive.dart';
import 'journey_destination.dart';
import 'journey_story.dart';
import 'mode_entry.dart';
import 'my_companion.dart';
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

class PersonalScreen extends ConsumerWidget {
  const PersonalScreen({
    super.key,
    this.familyPanel,
    this.openShop = false,
    this.openMine = false,
  });

  final String? familyPanel;
  final bool openShop;
  final bool openMine;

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
      child: Theme(
        data: personalTheme(Theme.of(context)),
        child: ScaffoldMessenger(
          key: ValueKey((account, ref.watch(_personalGeneration(account)))),
          child: _PersonalNavigation(
            account: account,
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
    required this.familyPanel,
    required this.openShop,
    required this.openMine,
  });
  final int? account;
  final String? familyPanel;
  final bool openShop;
  final bool openMine;

  @override
  State<_PersonalNavigation> createState() => _PersonalNavigationState();
}

class _PersonalNavigationState extends State<_PersonalNavigation> {
  final navigator = GlobalKey<NavigatorState>();

  @override
  Widget build(BuildContext context) {
    final hostRoute = ModalRoute.of(context);
    return NavigatorPopHandler<Object?>(
      onPopWithResult: (result) => navigator.currentState?.maybePop(result),
      child: HeroControllerScope.none(
        child: Navigator(
          key: navigator,
          onGenerateRoute: (settings) => MaterialPageRoute<void>(
            settings: settings,
            builder: (_) => _PersonalBody(
              account: widget.account,
              hostRoute: hostRoute,
              familyPanel: widget.familyPanel,
              openShop: widget.openShop,
              openMine: widget.openMine,
            ),
          ),
        ),
      ),
    );
  }
}

class _PersonalBody extends ConsumerStatefulWidget {
  const _PersonalBody({
    required this.account,
    required this.hostRoute,
    required this.familyPanel,
    required this.openShop,
    required this.openMine,
  });
  final int? account;
  final String? familyPanel;
  final bool openShop;
  final bool openMine;
  final ModalRoute<dynamic>? hostRoute;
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
  final pendingTaps = <(String?, String, int, int, int?), String>{};
  bool needsFreshHome = false;
  bool busy = false;
  bool openEgg = false;
  String reaction = '';
  (int, DateTime)? lastVisit;
  bool foreground = true;
  Timer? clock;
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
    clock = Timer.periodic(const Duration(minutes: 1), (_) => refreshVisible());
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
    if (foreground) refreshVisible();
  }

  void refreshVisible() {
    final wardrobeVisible =
        (tab == PersonalTab.shop || tab == PersonalTab.bag) &&
        foreground &&
        widget.hostRoute?.isCurrent != false;
    if (!busy && currentOwner && (visible || wardrobeVisible)) {
      unawaited(refreshHome());
    }
  }

  Future<void> recordVisit(int account) async {
    if (!mounted || !visible || ref.read(authProvider).user?.id != account) {
      return;
    }
    final now = DateTime.now();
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
      if (afterAction || !ref.read(home).isLoading) ref.invalidate(home);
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
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> pay() async {
    await context.push('/paywall?return=/personal');
  }

  List<Json> rows(Json h, String key) => (h[key] as List).cast<Json>();
  Future<void> goal(
    Json home, [
    String title = '',
    Json? existing,
    String period = 'anytime',
  ]) async {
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
  }

  Future<void> depart(Json home) async {
    final owner = ref.read(authProvider).user?.id;
    final companionId = home['companion_id'] as String?;
    bool stillOwner() => mounted && ref.read(authProvider).user?.id == owner;
    final place = await chooseDestination(context, CompanionDay(home));
    if (place == null || !stillOwner()) return;
    if (place == 1 && home['premium'] != true) {
      await pay();
      return;
    }
    final destination = {'place': place};
    final trip = companionId == null
        ? await api.postForDay('/journeys', home['day'], destination)
        : await api.postInSpace(
            companionId,
            '/journeys',
            day: home['day'],
            data: destination,
          );
    if (!stillOwner()) return;
    if (trip['ready'] == true) {
      await story(trip);
    }
    if (!CompanionReminders.supported || owner == null || !stillOwner()) return;
    final prefs = await SharedPreferences.getInstance();
    if (!stillOwner()) return;
    final key = 'arrival_$owner';
    var enabled = prefs.getBool(key);
    if (enabled == null) {
      if (!mounted) return;
      final yes = await confirm(
        context,
        '伙伴回来时提醒你？',
        '只在旅程结束时发一条消息，你也可以在「我的」里调整。',
      );
      if (!stillOwner()) return;
      enabled = yes && await CompanionReminders.authorize();
      if (!stillOwner()) return;
      if (yes && !enabled) message('请在系统设置中允许提醒');
    } else if (!enabled || trip['ready'] == true) {
      return;
    }
    final saved = await CompanionReminders.setArrival(
      owner,
      enabled: enabled,
      arrival: trip['ready'] == true
          ? null
          : DateTime.tryParse(trip['returns_at'] as String? ?? ''),
      stillOwner: stillOwner,
    );
    if (!saved && stillOwner()) message('可在系统设置中允许拾星小宠发送提醒');
  }

  Future<void> story(Json trip) async {
    final account = ref.read(authProvider).user?.id;
    final path = '/journeys/${trip["id"]}';
    final latest = await api.post('$path/read');
    if (latest.containsKey('answers')) trip = latest;
    if (!mounted || ref.read(authProvider).user?.id != account) return;
    final storyApi = api;
    final snapshot = ref.read(personalHomeProvider(widget.account)).valueOrNull;
    await showJourneyStory(
      context,
      trip,
      day: snapshot == null ? null : CompanionDay(snapshot),
      onRespond: (answer) async {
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
    routine:
        ref.watch(companionRoutineProvider(widget.account)).valueOrNull ??
        const CompanionRoutine(),
    onRefresh: refreshHome,
    onMenu: () => tools(day),
    onPet: () => unawaited(pet(day)),
    onShop: () => selectTab(PersonalTab.shop),
    onDepart: () => run(() => depart(day.home)),
    onRead: (trip) => run(() => story(trip)),
    onRelax: () => relax(day),
    onResume: () => pause(day, false),
    onPractice: () => practices(day),
    onAdd: (title, period) => run(() => goal(day.home, title, null, period)),
    onComplete: (g) => run(() => completeGoal(day, g), refreshOnError: true),
    onDetails: (g, action) =>
        run(() => adjust(day, g, action), refreshOnError: true),
    onArrange: (items, before, after) =>
        run(() => arrange(day, items, before, after)),
  );

  void relax(CompanionDay day) => run(() async {
    if (!await confirm(
      context,
      '今天轻松一点？',
      '只做一件小事就可以出发。已完成的进度保留，故事一样完整，这一趟会带回 3 颗星星。',
    )) {
      return;
    }
    if (!currentOwner) return;
    await day.post(api, '/gentle');
    message('已切换轻松日。今天也可以慢慢来。');
  });

  void pause(CompanionDay day, bool paused) => run(() async {
    if (paused &&
        !await confirm(context, '暂停日常计划？', '暂时收起小事和提醒，连续到访也会暂停计算。仍可以陪小猪做练习。')) {
      return;
    }
    if (!currentOwner) return;
    await day.put(api, '/pause', {'paused': paused});
    if (!currentOwner || widget.account == null) return;
    await CompanionReminders.setPaused(uid, paused, () => currentOwner);
    message(paused ? '小事和提醒已暂停。' : '欢迎回来，小猪准备好啦。');
  });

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
    final group = periodGoals(day, g['period'] ?? 'anytime');
    final index = group.indexWhere((item) => item['id'] == g['id']);
    final action =
        selected ??
        await showGoalDetail(
          context,
          g,
          extended: day.supportsProgress,
          canMoveUp: index > 0 && group[index - 1]['focus'] != true,
          canMoveDown:
              index >= 0 && index < group.length - 1 && g['focus'] != true,
        );
    if (action == null || !currentOwner) return;
    switch (action) {
      case 'edit':
        await goal(day.home, g['title'], g);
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
        message('已撤销这次打卡。');
      default:
        await day.post(api, '/goals/${g["id"]}/$action');
        message(switch (action) {
          'snooze' => '明天再做这件小事。',
          'skip' => '今天先跳过。',
          'pause' => '已暂停，可在全部目标中恢复。',
          _ => '目标已归档，之前的记录会保留。',
        });
    }
  }

  Future<void> completeGoal(CompanionDay day, Json goal) async {
    final count = goal['count'] as int? ?? 0;
    final target = goal['target'] as int? ?? 1;
    final revision = goal['revision'] as int?;
    final key = (day.id, day.date, goal['id'] as int, count, revision);
    // A timeout may follow a successful write. Reuse this receipt until the
    // server acknowledges the operation or a different count is rendered.
    final receipt = await day.post(
      api,
      '/goals/${goal["id"]}/complete',
      day.supportsProgress
          ? {
              'expected_revision': ?revision,
              'submission_id': pendingTaps.putIfAbsent(
                key,
                newPersonalSubmissionId,
              ),
            }
          : null,
    );
    // Keep the receipt until we have actually seen a new count. An old
    // snapshot can still be visible if the read after a write timed out.
    if (!currentOwner) return;
    unawaited(routine.acknowledge());
    final text = switch ((receipt['credited'], receipt['experience'])) {
      (true, sproutExperience) => '我又长大一点啦！',
      (true, bloomExperience) => '我长成大猪啦！',
      (true, _) => '哼哼，一起长大啦！',
      _ when count + 1 < target => '再来 ${target - count - 1} 次就好啦',
      _ => '这件小事记下啦！',
    };
    reactionTimer?.cancel();
    setState(() => reaction = text);
    reactionTimer = Timer(const Duration(milliseconds: 2200), () {
      if (mounted) setState(() => reaction = '');
    });
  }

  Future<void> openJournal() async {
    final account = ref.read(authProvider).user?.id;
    final proof = await verifyOwner(context, ref);
    if (proof == null ||
        !mounted ||
        ref.read(authProvider).user?.id != account) {
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: 'privateJournal'),
        builder: (ctx) => Theme(
          data: personalTheme(Theme.of(ctx)),
          child: PrivateJournal(proof: proof),
        ),
      ),
    );
  }

  Widget journal(Json h) {
    final before = h['next_before'] as int?;
    return TravelJournal(
      day: CompanionDay(h),
      journeys: rows(h, 'journeys'),
      onMood: () => run(openJournal),
      onStory: (trip) => run(() => story(trip)),
      onArchive: before == null
          ? null
          : () => run(() async {
              final account = ref.read(authProvider).user?.id;
              await Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (ctx) => Theme(
                    data: personalTheme(Theme.of(ctx)),
                    child: JourneyArchive(
                      before: before,
                      account: account,
                      onRead: story,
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
    Future<Json> write(String path, String? companionId) => companionId == null
        ? api.post(path)
        : api.postInSpace(companionId, path);
    return PersonalWardrobe(
      homeProvider: personalHomeProvider(account),
      shop: tab == PersonalTab.shop,
      startWithEgg: openEgg,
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
      onTravel: () {
        selectTab(PersonalTab.today);
        if (day.trip == null && !day.needsEnergy && !day.paused) {
          run(() => depart(day.home));
        } else if (day.trip == null) {
          message(
            day.paused
                ? '结束暂停后就能继续旅行。'
                : '再做 ${day.needed - day.energy} 件小事就能出发。',
          );
        }
      },
      onShelf: (value) => setState(() => shelf = value),
      scene: (home, item) => scene(home, preview: item, fittingRoom: true),
      onEquip: (item, wear, companionId) => run(() async {
        if (!sameOwner()) return;
        await write('/equip/${item["id"]}?wear=$wear', companionId);
      }, refreshOnError: true),
      onRedeem: (item, wear, companionId) => run(() async {
        if (!sameOwner()) return;
        final result = await write(
          '/redeem/${item["id"]}${wear ? "?wear=true" : ""}',
          companionId,
        );
        if (sameOwner()) {
          final wearing = item['slot'] == 'head' || item['slot'] == 'neck';
          final status = wear && result['equipped'] == true
              ? (wearing ? '已穿戴' : '已摆放')
              : '已收入收藏';
          message('「${item["title"]}」$status');
        }
      }, refreshOnError: true),
      onPay: () => run(() async {
        if (sameOwner()) await pay();
      }),
      onStory: (trip) => run(() async {
        if (sameOwner()) await story(trip);
      }),
    );
  }

  String goalSchedule(Json goal, String day) {
    final days = goal['weekdays'] as String? ?? '';
    final schedule = days.isEmpty
        ? '做一次'
        : days == '1234567'
        ? '每天'
        : '每周${days.split('').map((v) => '一二三四五六日'[int.parse(v) - 1]).join('、')}';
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
          onMood: () => run(openJournal),
          onDiscoveries: () => push(
            GrowthOverview(
              day: CompanionDay(h),
              onStory: (trip) => run(() => story(trip)),
            ),
          ),
        ),
      PersonalSettingsSection(
        title: '常用功能',
        children: [
          ListTile(
            leading: const Icon(Icons.cottage_outlined),
            title: const Text('家庭'),
            tileColor: widget.familyPanel != null ? PersonalPalette.sage : null,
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
          ListTile(
            leading: const Icon(Icons.stars_outlined),
            title: const Text('主题会员与恢复购买'),
            subtitle: h['premium'] == true ? const Text('主题会员已生效') : null,
            trailing: const Icon(Icons.chevron_right),
            onTap: () => run(pay),
          ),
        ],
      ),
      if (h['adopted'] == true || CompanionReminders.supported)
        PersonalSettingsSection(
          title: '日常陪伴',
          children: [
            if (h['adopted'] == true)
              ExpansionTile(
                key: PageStorageKey(('managed-goals', h['companion_id'])),
                leading: const Icon(Icons.event_repeat),
                title: const Text('管理目标'),
                children: [
                  if (rows(
                    h,
                    'goals',
                  ).where((g) => g['finished'] != true).isEmpty)
                    const ListTile(title: Text('还没有进行中的目标')),
                  for (final g in rows(
                    h,
                    'goals',
                  ).where((g) => g['finished'] != true))
                    ListTile(
                      title: Text(g['title']),
                      subtitle: Text(goalSchedule(g, h['day'])),
                      trailing: PopupMenuButton<String>(
                        tooltip: '管理${g["title"]}',
                        onSelected: (action) => run(() async {
                          if (action == 'edit') {
                            await goal(h, g['title'], g);
                            return;
                          }
                          if (action == 'retire' &&
                              !await confirm(
                                context,
                                '结束这个目标？',
                                '之后不再安排这件小事。已获得的能量和成长经验会保留。',
                              )) {
                            return;
                          }
                          if (currentOwner) {
                            await CompanionDay(
                              h,
                            ).post(api, '/goals/${g["id"]}/$action');
                          }
                        }),
                        itemBuilder: (_) => [
                          const PopupMenuItem(
                            value: 'edit',
                            child: Text('编辑目标'),
                          ),
                          if (g['paused'] == true)
                            const PopupMenuItem(
                              value: 'resume',
                              child: Text('恢复目标'),
                            )
                          else
                            const PopupMenuItem(
                              value: 'pause',
                              child: Text('暂停目标'),
                            ),
                          const PopupMenuItem(
                            value: 'retire',
                            child: Text('结束目标'),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            if (widget.account != null && h['adopted'] == true)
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
                    : () => run(() => reminders(h)),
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
                onTap: () => run(
                  () async {
                    if (!await confirm(
                      context,
                      '删除整个个人空间？',
                      '个人伙伴、星星、装扮、发现和心情都将清除。家庭数据和账号会员资格保留。',
                    )) {
                      return;
                    }
                    if (!mounted || !currentOwner) return;
                    final owner = uid;
                    final proof = await verifyOwner(context, ref);
                    if (proof != null && currentOwner && mounted) {
                      final scope = ProviderScope.containerOf(
                        context,
                        listen: false,
                      );
                      final service = api;
                      final companionId = h['adopted'] == true
                          ? h['companion_id'] as String?
                          : 'unadopted';
                      if (companionId != null) {
                        await service.eraseCompanion(companionId, proof);
                      } else {
                        await service.erase('', proof);
                      }
                      await _finishRemoval(scope, service, owner, companionId);
                    }
                  },
                  refreshOnSuccess: false,
                  refreshOnError: true,
                ),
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
  static Future<void> _finishRemoval(
    ProviderContainer scope,
    PersonalService service,
    int owner,
    String? removed,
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
    final updated = await Navigator.of(context).push<CompanionRoutine>(
      MaterialPageRoute(builder: (_) => RoutineSettings(initial: initial)),
    );
    if (updated == null || !currentOwner) return;
    final saved = await updated.save(account);
    if (!currentOwner) return;
    ref.invalidate(provider);
    if (!saved) message('偏好没有保存成功，请再试一次。');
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
        ],
      ),
    );
    if (choice == null || !mounted || !stillOwner()) return;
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

  void selectTab(PersonalTab target, {bool egg = false}) {
    if (!mounted || busy || target == tab) return;
    setState(() {
      tab = target;
      openEgg = egg;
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
    push(
      PracticeLibrary(
        day: day,
        onRefresh: () => refreshHome(afterAction: true),
      ),
    );
  }

  void history(CompanionDay day, {bool areas = false}) {
    push(
      GoalHistory(
        day: day,
        areasOnly: areas,
        onRefresh: () => refreshHome(afterAction: true),
        onStory: story,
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
                              style: const TextStyle(
                                color: PersonalPalette.muted,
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
        run(() => reminders(day.home));
      case 'goals':
        allGoals(day);
      case 'me':
        selectTab(PersonalTab.me);
    }
  }

  void allGoals(CompanionDay day) {
    push(
      Scaffold(
        appBar: AppBar(
          title: const Text('全部目标'),
          actions: [
            IconButton(
              tooltip: '添加目标',
              icon: const Icon(Icons.add_rounded),
              onPressed: () => run(() => goal(day.home)),
            ),
          ],
        ),
        body: SafeArea(
          child: Consumer(
            builder: (_, ref, _) {
              final snapshot = ref.watch(personalHomeProvider(widget.account));
              final value = snapshot.valueOrNull;
              if (snapshot.hasError ||
                  value == null ||
                  value['companion_id'] != day.id ||
                  value['adopted'] != true) {
                return Center(
                  child: TextButton(
                    onPressed: () => refreshHome(),
                    child: const Text('重新加载'),
                  ),
                );
              }
              final stored = CompanionDay(value);
              return page(
                'goals',
                PersonalSettingsSection(
                  title: '进行中和已暂停',
                  children: [
                    if (stored.goals
                        .where((g) => g['finished'] != true)
                        .isEmpty)
                      const ListTile(title: Text('还没有进行中的目标')),
                    for (final g in stored.goals.where(
                      (g) => g['finished'] != true,
                    ))
                      ListTile(
                        title: Text(g['title']),
                        subtitle: Text(goalSchedule(g, stored.date)),
                        trailing: g['paused'] == true
                            ? TextButton(
                                onPressed: () => run(() async {
                                  await stored.post(
                                    api,
                                    '/goals/${g["id"]}/resume',
                                  );
                                }),
                                child: const Text('恢复'),
                              )
                            : const Icon(Icons.chevron_right_rounded),
                        onTap: () => run(() => adjust(stored, g, null)),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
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
        onAdopt: () => run(
          () => chooseAdoption(
            context,
            (home['starter_goals'] as List? ?? []).whereType<String>().toList(),
            coat: coat ?? 'rose',
            onAdopt: (choice) async {
              if (!currentOwner) return;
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
          refreshOnError: true,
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
    final showPet =
        h?['adopted'] == true &&
        active == PersonalTab.today &&
        isPersonalConnectionFailure(error);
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
          if (isPersonalConnectionFailure(error) && at != null)
            Padding(
              padding: const EdgeInsets.only(top: 9),
              child: Text(
                '上次同步  ${at.month} 月 ${at.day} 日  ${TimeOfDay.fromDateTime(at).format(context)}',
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
          if (showPet)
            TextButton(
              onPressed: () => practices(CompanionDay(h!)),
              child: const Text('先做个放松练习'),
            ),
          if (active == PersonalTab.me) ...[
            if (ref.watch(authProvider).user?.familyId != null)
              ListTile(
                leading: const Icon(Icons.cottage_rounded),
                tileColor: widget.familyPanel != null
                    ? PersonalPalette.sage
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
      return day.adopted ? today(day) : adoption(home);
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
                  run(pay);
                case 'weekly':
                  history(day, areas: true);
                case 'egg':
                  selectTab(PersonalTab.bag, egg: true);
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
        space: (day.id, openEgg),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = personalHomeProvider(widget.account);
    final state = ref.watch(provider);
    ref.listen(provider, (previous, next) {
      if (next.hasError &&
          !isPersonalConnectionFailure(next.error) &&
          currentOwner) {
        needsFreshHome = true;
        unawaited(CompanionWidget.clear());
      }
      if (!next.hasValue || next.hasError || next.isLoading) return;
      needsFreshHome = false;
      syncedAt = DateTime.now();
      final home = next.requireValue;
      if (currentOwner) {
        final day = CompanionDay(home);
        if (!day.adopted) {
          unawaited(CompanionWidget.clear());
        } else {
          final state = switch (day.trip) {
            {'ready': false} => 'away',
            {'answer': null} => 'story',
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
      if (previous?.valueOrNull?['companion_id'] != home['companion_id']) {
        pendingTaps.clear();
        lastPet = null;
        visitStreak = null;
        reaction = '';
        openEgg = false;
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
