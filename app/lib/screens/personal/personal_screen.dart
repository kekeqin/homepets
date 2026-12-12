import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../providers/auth_provider.dart';
import '../../services/personal_service.dart';
import '../../services/companion_reminders.dart';
import 'companion_scene.dart';
import 'goal_editor.dart';
import 'personal_theme.dart';
import 'today_journey.dart';
import 'personal_dialogs.dart';
import 'personal_paper_dialog.dart';
import 'adoption_dialog.dart';
import 'journey_archive.dart';
import 'journey_story.dart';
import 'travel_journal.dart';
import 'mode_entry.dart';
import 'personal_settings_section.dart';
import 'personal_wardrobe.dart';

class PersonalScreen extends ConsumerWidget {
  const PersonalScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(authProvider.select((s) => s.user?.id));
    return Theme(
      data: personalTheme(Theme.of(context)),
      child: ScaffoldMessenger(
        key: ValueKey(account),
        child: _PersonalNavigation(account: account),
      ),
    );
  }
}

// Drafts, journal routes and popup menus all belong to this account's navigator.
class _PersonalNavigation extends StatefulWidget {
  const _PersonalNavigation({required this.account});
  final int? account;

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
            builder: (_) =>
                _PersonalBody(account: widget.account, hostRoute: hostRoute),
          ),
        ),
      ),
    );
  }
}

class _PersonalBody extends ConsumerStatefulWidget {
  const _PersonalBody({required this.account, required this.hostRoute});
  final int? account;
  final ModalRoute<dynamic>? hostRoute;
  @override
  ConsumerState<_PersonalBody> createState() => _PersonalState();
}

class _PersonalState extends ConsumerState<_PersonalBody>
    with WidgetsBindingObserver {
  int tab = 0, suggestion = 0;
  bool busy = false;
  String reaction = '';
  (int, DateTime)? lastVisit;
  bool foreground = true;
  Timer? clock;
  Timer? reactionTimer;
  PersonalService get api => ref.read(personalServiceProvider);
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
        tab == 2 && foreground && widget.hostRoute?.isCurrent != false;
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
      await api.post('/visits');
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
  Future<void> goal(Json home, [String title = '', Json? existing]) async {
    final companionId = home['companion_id'] as String?;
    final submissionId = existing == null && companionId != null
        ? newPersonalSubmissionId()
        : null;
    await showDialog<void>(
      useRootNavigator: false,
      barrierDismissible: false,
      context: context,
      builder: (_) => GoalEditor(
        title: title,
        weekdays: existing?['weekdays'] as String? ?? '',
        editing: existing != null,
        supportsRetry: existing != null || submissionId != null,
        onSave: (data) async {
          if (!currentOwner) return;
          if (existing != null) {
            await api.editGoal(existing['id'], data);
          } else if (companionId != null) {
            await api.postInSpace(
              companionId,
              '/goals',
              data: {...data, 'submission_id': submissionId},
            );
          } else {
            await api.post('/goals', data);
          }
        },
      ),
    );
  }

  Future<void> depart(Json home) async {
    final owner = ref.read(authProvider).user?.id;
    final companionId = home['companion_id'] as String?;
    bool stillOwner() => mounted && ref.read(authProvider).user?.id == owner;
    final place = await showDialog<int>(
      useRootNavigator: false,
      context: context,
      builder: (ctx) => PersonalPaperDialog(
        title: '今天去哪里？',
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
        ],
        children: [
          PersonalDialogOption(
            icon: Icons.yard_outlined,
            title: home['places'][0],
            onTap: () => Navigator.pop(ctx, 0),
          ),
          const SizedBox(height: 8),
          PersonalDialogOption(
            icon: Icons.menu_book_rounded,
            title: home['places'][1],
            subtitle: '主题会员',
            trailingIcon: home['premium'] == true
                ? Icons.chevron_right
                : Icons.lock_outline_rounded,
            onTap: () => Navigator.pop(ctx, 1),
          ),
        ],
      ),
    );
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
    await showJourneyStory(
      context,
      trip,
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

  Widget scene(
    Json h, {
    Json? preview,
    bool fittingRoom = false,
    bool offline = false,
  }) {
    final items = rows(
      h,
      'shop',
    ).where((e) => (h['equipped'] as List).contains(e['id'])).toList();
    if (preview != null) {
      items.removeWhere((item) => item['slot'] == preview['slot']);
      items.add(preview);
    }
    String slot(String type) =>
        items.where((e) => e['slot'] == type).firstOrNull?['id'] ?? '';
    final trips = rows(h, 'journeys');
    final away = !fittingRoom && trips.any((j) => j['ready'] == false);
    final keepsake = h['keepsake_memory'] as Json?;
    final memory =
        h['last_memory'] as Json? ??
        trips.where((j) => j['answer'] != null).firstOrNull;
    final companionId = h['companion_id'] as String?;
    return CompanionScene(
      name: h['name'],
      experience: h['experience'],
      adoptedOn: DateTime.tryParse(h['adopted_on'] as String? ?? ''),
      onRename: fittingRoom || offline || companionId == null
          ? null
          : (name) async {
              try {
                await api.renameCompanion(companionId, h['name'], name);
              } finally {
                if (currentOwner) {
                  ref.invalidate(personalHomeProvider(widget.account));
                }
              }
            },
      showGrowth: !fittingRoom,
      interactive: !fittingRoom,
      head: slot('head'),
      neck: slot('neck'),
      away: away,
      celebrating: reaction.isNotEmpty,
      furniture: {
        for (final e in items)
          if (!['head', 'neck'].contains(e['slot']))
            e['slot'] as String: (e['id'] as String, e['title'] as String),
      },
      message: fittingRoom
          ? ''
          : offline
          ? '陪你安静待一会儿。'
          : away
          ? '我在路上，回来讲给你听。'
          : reaction.isNotEmpty
          ? reaction
          : keepsake != null
          ? '看到「${keepsake["title"]}」，我就想起你说的那句「${keepsake["answers"][keepsake["answer"]]}」。'
          : memory != null
          ? '上次发现「${memory["title"]}」时，你说「${memory["answers"][memory["answer"]]}」。我还记得。'
          : '你来啦。今天一起做件小事吧。',
    );
  }

  Widget today(Json h) {
    final trips = rows(h, 'journeys');
    final trip = trips
        .where((j) => j['day'] == h['day'] || j['ready'] == false)
        .firstOrNull;
    final managed = rows(h, 'goals');
    final goals = managed.where((g) => g['visible'] == true).toList();
    final titles = managed.map((g) => g['title']).toSet();
    final templates = (h['templates'] as List)
        .cast<String>()
        .where((title) => !titles.contains(title))
        .toList();
    final dailySuggestion = templates.isEmpty
        ? null
        : templates[(DateTime.parse(
                    h['day'],
                  ).difference(DateTime(2026)).inDays +
                  suggestion) %
              templates.length];
    final energy = h['energy'] as int, needed = h['needed'] as int;
    final hasDepartedToday = trips.any((j) => j['day'] == h['day']);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        scene(h),
        const SizedBox(height: 12),
        TodayJourney(
          energy: energy,
          needed: needed,
          gentle: h['gentle'] == true,
          trip: trip,
          onGentle: hasDepartedToday
              ? null
              : () => run(() async {
                  final companionId = h['companion_id'] as String?;
                  if (companionId != null) {
                    await api.postInSpace(
                      companionId,
                      '/gentle',
                      day: h['day'],
                    );
                  } else {
                    await api.postForDay('/gentle', h['day']);
                  }
                  message('已切换轻松日。已做的小事算数，故事完整，奖励星星较少。');
                }),
          onDepart: () => run(() => depart(h)),
          onRead: () => run(() => story(trip!)),
        ),
        const SizedBox(height: 12),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Semantics(
              header: true,
              child: Text(
                '今日小事',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            TextButton.icon(
              onPressed: () => run(() => goal(h)),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('添加目标'),
            ),
          ],
        ),
        if (managed.isEmpty && trips.isEmpty)
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final value in ['喝几口水', '站起来伸个懒腰', '安静坐一分钟'])
                if (value != dailySuggestion)
                  ActionChip(
                    label: Text(value),
                    onPressed: () => run(() => goal(h, value)),
                  ),
            ],
          ),
        for (final g in goals)
          Padding(
            padding: const EdgeInsets.only(bottom: 7),
            child: Card(
              clipBehavior: Clip.antiAlias,
              color: g['done'] == true
                  ? const Color(0xffedf2e9)
                  : PersonalPalette.surface,
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      button: g['done'] != true,
                      excludeSemantics: true,
                      onTap: g['done'] == true
                          ? null
                          : () => run(() => completeGoal(h, g)),
                      label: g['done'] == true
                          ? '已完成，${g["title"]}'
                          : '完成目标，${g["title"]}',
                      child: InkWell(
                        onTap: g['done'] == true
                            ? null
                            : () => run(() => completeGoal(h, g)),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 14,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                g['done'] == true
                                    ? Icons.check_circle
                                    : Icons.radio_button_unchecked,
                                color: PersonalPalette.pine,
                                size: 25,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  g['title'],
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    color: g['done'] == true
                                        ? PersonalPalette.muted
                                        : PersonalPalette.ink,
                                    decoration: g['done'] == true
                                        ? TextDecoration.lineThrough
                                        : null,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (g['done'] != true)
                    PopupMenuButton<String>(
                      tooltip: '调整目标：${g["title"]}',
                      onSelected: (v) => run(() async {
                        if (v == 'snooze') {
                          await api.postForDay(
                            '/goals/${g["id"]}/$v',
                            h['day'],
                          );
                        } else {
                          await api.post('/goals/${g["id"]}/$v');
                        }
                      }),
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'snooze', child: Text('推迟到明天')),
                        PopupMenuItem(value: 'pause', child: Text('暂停这个目标')),
                      ],
                    ),
                ],
              ),
            ),
          ),
        if (dailySuggestion != null) ...[
          const SizedBox(height: 7),
          Container(
            padding: const EdgeInsets.fromLTRB(14, 6, 6, 10),
            decoration: BoxDecoration(
              color: const Color(0xfff5edda),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.wb_sunny_outlined,
                      color: PersonalPalette.amber,
                      size: 17,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        '今天的小建议',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: PersonalPalette.amber,
                        ),
                      ),
                    ),
                    if (templates.length > 1)
                      IconButton(
                        tooltip: '换条建议',
                        icon: const Icon(Icons.refresh_rounded, size: 20),
                        onPressed: () => setState(() => suggestion++),
                      ),
                  ],
                ),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    Text(dailySuggestion, style: theme.textTheme.titleMedium),
                    TextButton.icon(
                      onPressed: () => run(() => goal(h, dailySuggestion)),
                      icon: const Icon(Icons.add, size: 16),
                      label: const Text('加入目标'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Future<void> completeGoal(Json home, Json goal) async {
    final receipt = await api.postForDay(
      '/goals/${goal["id"]}/complete',
      home['day'],
    );
    if (!currentOwner) return;
    reaction = switch ((receipt['credited'], receipt['experience'])) {
      (true, sproutExperience) => '看，我长出新芽了！',
      (true, bloomExperience) => '看，我的星花开了！',
      (true, _) => '收到了！和你一起又长大了一点。',
      _ => '这件小事今天已经记下了。',
    };
    reactionTimer?.cancel();
    reactionTimer = Timer(const Duration(seconds: 3), () {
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
  Widget wardrobe() {
    final account = ref.read(authProvider).user?.id;
    bool sameOwner() => mounted && ref.read(authProvider).user?.id == account;
    Future<Json> write(String path, String? companionId) => companionId == null
        ? api.post(path)
        : api.postInSpace(companionId, path);
    return PersonalWardrobe(
      homeProvider: personalHomeProvider(account),
      shelf: shelf,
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
    if (goal['skipped_day'] == day) return '$schedule · 已推迟到明天';
    return schedule;
  }

  Widget settings(Json h) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      PersonalSettingsSection(
        title: '空间与会员',
        children: [
          ListTile(
            leading: const Icon(Icons.cottage_outlined),
            title: const Text('家庭空间'),
            subtitle: Text(
              ref.watch(authProvider).user?.familyId == null
                  ? '创建家庭，与家人一起养宠物'
                  : '回到我的家庭',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => run(() async {
              if (ref.read(authProvider).user?.familyId == null) {
                if (!await confirm(context, '创建家庭？', '家庭成员、任务和宠物成长免费使用。')) {
                  return;
                }
                if (!currentOwner) return;
                await api.post('/family');
                if (!currentOwner) return;
                await ref.read(authProvider.notifier).refreshUser();
              }
              if (mounted && currentOwner) {
                await switchSpace(context, uid, '/home');
              }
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
                            await api.post('/goals/${g["id"]}/$action');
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
            if (CompanionReminders.supported)
              ListTile(
                leading: const Icon(Icons.notifications_none_rounded),
                title: const Text('提醒设置'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => run(() => reminders(h)),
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
            title: const Text('数据管理'),
            leading: const Icon(Icons.folder_outlined),
            tilePadding: const EdgeInsets.symmetric(horizontal: 14),
            children: [
              ListTile(
                title: const Text('删除个人空间'),
                subtitle: const Text('清除个人伙伴和手记，保留家庭与会员资格'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => run(() async {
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
                  if (proof != null && currentOwner) {
                    final companionId = h['adopted'] == true
                        ? h['companion_id'] as String?
                        : 'unadopted';
                    if (companionId != null) {
                      await api.eraseCompanion(companionId, proof);
                    } else {
                      await api.erase('', proof);
                    }
                    await CompanionReminders.forget(owner);
                    if (mounted) setState(() => tab = 0);
                  }
                }),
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

  Widget adoption(Json home) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const CompanionScene(name: '星芽', message: '我叫星芽，可以和你一起生活吗？'),
      const SizedBox(height: 24),
      const Text(
        '遇见你的星芽',
        style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold),
      ),
      const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Text('给它取个名字，再为自己做一件小事，就能读到它带回的第一个故事。'),
      ),
      FilledButton(
        onPressed: () => run(
          () => chooseAdoption(
            context,
            (home['starter_goals'] as List? ?? []).whereType<String>().toList(),
            onAdopt: (choice) async {
              if (!currentOwner) return;
              await api.post('/adopt', {
                'name': choice.name,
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
        child: const Text('领养伙伴'),
      ),
    ],
  );
  @override
  Widget build(BuildContext context) {
    final state = ref.watch(personalHomeProvider(widget.account));
    final disconnected = isPersonalConnectionFailure(state.error);
    final h = state.hasError && !disconnected ? null : state.valueOrNull;
    final account = widget.account;
    if (h != null && account != null && !state.hasError) {
      WidgetsBinding.instance.addPostFrameCallback((_) => recordVisit(account));
    }
    final adopted = h?['adopted'] == true;
    final visibleTabs = adopted ? const [0, 1, 2, 3] : const [0, 3];
    final currentTab = visibleTabs.contains(tab) ? tab : 0;
    const titles = ['今天', '旅行手记', '装扮与房间', '我的'];
    const destinations = [
      NavigationDestination(
        icon: Icon(Icons.wb_sunny_outlined),
        selectedIcon: Icon(Icons.wb_sunny),
        label: '今天',
      ),
      NavigationDestination(
        icon: Icon(Icons.auto_stories_outlined),
        selectedIcon: Icon(Icons.auto_stories),
        label: '手记',
      ),
      NavigationDestination(
        icon: Icon(Icons.checkroom_outlined),
        selectedIcon: Icon(Icons.checkroom),
        label: '装扮',
      ),
      NavigationDestination(
        icon: Icon(Icons.person_outline),
        selectedIcon: Icon(Icons.person),
        label: '我的',
      ),
    ];
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        centerTitle: false,
        automaticallyImplyLeading: false,
        titleSpacing: 18,
        title: Text(
          currentTab == 0 && adopted ? '${h!["name"]}的今天' : titles[currentTab],
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.bold,
            color: PersonalPalette.ink,
          ),
        ),
        actions: [
          if (adopted && !state.hasError)
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: Semantics(
                label: '星星余额，${h!["stars"]}颗',
                excludeSemantics: true,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: PersonalPalette.honey,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.star_rounded,
                          size: 20,
                          color: PersonalPalette.amber,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '${h["stars"]}',
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: PersonalPalette.amber,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      body: SafeArea(
        bottom: false,
        child: Stack(
          children: [
            Positioned.fill(
              child: AbsorbPointer(
                absorbing: busy,
                child: state.when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (e, _) {
                    final showPet = disconnected && adopted && currentTab == 0;
                    return ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 600),
                            child: Column(
                              children: [
                                if (showPet) scene(h!, offline: true),
                                const SizedBox(height: 16),
                                Text(
                                  showPet
                                      ? '这里是上次见到的伙伴。重新连接后就能查看今天的小事。'
                                      : personalError(e),
                                  textAlign: TextAlign.center,
                                ),
                                const SizedBox(height: 12),
                                OutlinedButton.icon(
                                  icon: const Icon(Icons.refresh),
                                  label: const Text('重新加载'),
                                  onPressed: () => ref.invalidate(
                                    personalHomeProvider(widget.account),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                  data: (home) => RefreshIndicator(
                    onRefresh: refreshHome,
                    child: ListView(
                      key: PageStorageKey(
                        'personal-$account-$currentTab-$adopted',
                      ),
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                      children: [
                        Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 600),
                            child: currentTab == 3
                                ? settings(home)
                                : !adopted
                                ? (home['enrollment_open'] == false
                                      ? Column(
                                          children: [
                                            const SizedBox(height: 24),
                                            const Text('个人伙伴暂缓开放领养。'),
                                            TextButton(
                                              onPressed: () =>
                                                  setState(() => tab = 3),
                                              child: const Text('查看家庭空间'),
                                            ),
                                          ],
                                        )
                                      : adoption(home))
                                : switch (currentTab) {
                                    0 => today(home),
                                    1 => journal(home),
                                    _ => wardrobe(),
                                  },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (busy)
              const Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: LinearProgressIndicator(minHeight: 2),
              ),
          ],
        ),
      ),
      bottomNavigationBar: DecoratedBox(
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: PersonalPalette.line)),
        ),
        child: NavigationBar(
          height: 66,
          selectedIndex: visibleTabs.indexOf(currentTab),
          onDestinationSelected: busy
              ? null
              : (index) => setState(() => tab = visibleTabs[index]),
          destinations: [for (final index in visibleTabs) destinations[index]],
        ),
      ),
    );
  }
}
