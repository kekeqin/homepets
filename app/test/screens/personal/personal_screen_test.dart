import 'dart:io';
import 'dart:async';
import 'package:dio/dio.dart';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pickstarpet/models/user.dart';
import 'package:pickstarpet/providers/auth_provider.dart';
import 'package:pickstarpet/services/auth_service.dart';
import 'package:pickstarpet/services/companion_routine.dart';
import 'package:pickstarpet/screens/personal/personal_screen.dart';
import 'package:pickstarpet/screens/personal/piglet.dart';
import 'package:pickstarpet/screens/personal/companion_scene.dart';
import 'package:pickstarpet/screens/personal/companion_profile.dart';
import 'package:pickstarpet/screens/personal/companion_backdrop.dart';
import 'package:pickstarpet/screens/personal/personal_dialogs.dart';
import 'package:pickstarpet/screens/personal/practice_library.dart';
import 'package:pickstarpet/services/personal_service.dart';

class _Account extends Fake implements AuthService {
  int id = 1;
  Completer<void>? sending;
  @override
  Future<SmsCodeSendResult> sendSmsCode({required String phone}) async {
    await sending?.future;
    return const SmsCodeSendResult(cooldownSeconds: 60);
  }

  @override
  Future<String?> getSavedToken() async => null;
  @override
  Future<String> login({required String phone, required String code}) async =>
      'session';
  @override
  Future<User> getMe() async => User(
    id: id,
    publicId: 'ABC234',
    phone: '13800000001',
    nickname: '我',
    role: 'admin',
  );
}

class _PersonalApi extends Fake implements PersonalService {
  bool adopted = false, done = false, answered = false;
  int homeLoads = 0;
  Future<Json>? pendingHome;
  Future<Json>? pendingStory;
  Json? displayedKeepsake;
  bool conflict = false;
  final calls = <String>[];
  final verification = Completer<String>();
  @override
  Future<String> verify(String method, Json data) {
    calls.add('/verify');
    return verification.future;
  }

  @override
  Future<JournalSnapshot> moods(
    String proof, {
    String? journalKey,
    String? companionId,
  }) async => (
    entries: [
      {'id': 1, 'day': '2026-11-24', 'mood': '开心', 'note': '给自己的话'},
    ],
    key: 'space-key',
  );
  bool overnight = false, older = false, historicalRead = false;
  @override
  Future<Json> archive(int before) async => {
    'journeys': [
      {...trip, 'id': 6, 'title': '旧日的种子', 'read': historicalRead},
    ],
    'next_before': null,
  };
  String goalName = '喝几口水';
  Json? adoptionRequest;
  bool hasGoal = true;
  String goalDays = '135';
  @override
  Future<void> editGoal(int id, Json data) async {
    goalName = data['title'];
    goalDays = data['weekdays'];
    calls.add('edit/$id');
  }

  @override
  Future<Json> home() async {
    homeLoads++;
    if (pendingHome case final pending?) return pending;
    return {
      'adopted': adopted,
      if (!adopted) 'starter_goals': ['喝几口水', '让肩膀放松下来'],
      'name': '星芽',
      'experience': done ? 1 : 0,
      'day': '2026-11-24',
      'gentle': false,
      'energy': done ? 1 : 0,
      'needed': 1,
      'stars': answered ? 6 : 0,
      if (displayedKeepsake != null) 'keepsake_memory': displayedKeepsake,
      'goals': [
        if (hasGoal)
          {
            'id': 1,
            'title': goalName,
            'weekdays': goalDays,
            'visible': true,
            'done': done,
            'paused': false,
          },
      ],
      'templates': ['站起来伸个懒腰'],
      'shop': [
        {
          'id': 'find_0',
          'slot': 'keepsake',
          'title': '透明的叶子',
          'price': 0,
          'premium': false,
        },
      ],
      'equipped': [if (displayedKeepsake != null) 'find_0'],
      'owned': answered ? ['find_0'] : [],
      'premium': false,
      'places': ['雨后庭院', '潮汐书屋'],
      'journeys': overnight
          ? [
              {
                ...trip,
                'day': '2026-11-23',
                'ready': false,
                'returns_at': '2026-11-24T02:00:00Z',
              },
            ]
          : calls.contains('/journeys') || older
          ? [trip]
          : [],
      'next_before': older ? 7 : null,
    };
  }

  Json get trip => {
    'id': 7,
    'day': '2026-11-24',
    'place': '雨后庭院',
    'ready': true,
    'answer': answered ? 0 : null,
    'title': '透明的叶子',
    'text': '星芽从庭院捎来了一片叶子。',
    'answers': ['夹进书里', '对着窗看'],
    'companion_reply': answered ? '我把它夹在那一页了。' : null,
    'stars': 6,
    'keepsake': 'find_0',
  };
  @override
  Future<Json> postForDay(String path, String day, [Json? data]) {
    expect(day, '2026-11-24');
    return post(path, data);
  }

  @override
  Future<Json> post(String path, [Json? data, String? proof]) async {
    calls.add(path);
    switch (path) {
      case '/adopt':
        adopted = true;
        adoptionRequest = data;
        final starter = data?['first_goal'] as Json?;
        hasGoal = starter != null;
        if (starter != null) {
          goalName = starter['title'];
          goalDays = starter['weekdays'] ?? '';
        }
      case '/goals/1/complete':
        done = true;
        if (conflict) {
          final request = RequestOptions(path: path);
          throw DioException(
            requestOptions: request,
            response: Response(
              requestOptions: request,
              statusCode: 409,
              data: {'detail': '目标已由另一台设备完成'},
            ),
          );
        }
      case '/journeys':
        return trip;
      case '/journeys/7/read':
        if (pendingStory case final pending?) return pending;
      case '/journeys/6/read':
        historicalRead = true;
      case '/journeys/7/respond':
        answered = true;
        return trip;
    }
    return {'ok': true};
  }
}

class _AdoptionReceiptApi extends _PersonalApi {
  final submitted = <Json>[];

  @override
  Future<Json> post(String path, [Json? data, String? proof]) async {
    if (path == '/adopt') {
      submitted.add(data!);
      if (submitted.length == 1) {
        throw DioException.receiveTimeout(
          timeout: const Duration(seconds: 5),
          requestOptions: RequestOptions(path: path),
        );
      }
    }
    return super.post(path, data, proof);
  }
}

class _GoalDraftApi extends _PersonalApi {
  final requests = <Json>[];
  final spaces = <String>[];
  @override
  Future<Json> postInSpace(
    String companionId,
    String path, {
    Json? data,
    String? day,
  }) {
    spaces.add(companionId);
    return post(path, data);
  }

  @override
  Future<Json> home() async => {
    ...await super.home(),
    'companion_id': 'a' * 32,
    'goals': [
      for (final title in ['喝几口水', '站起来伸个懒腰'])
        {
          'id': 5,
          'title': title,
          'visible': false,
          'done': false,
          'paused': true,
        },
    ],
    'templates': ['喝几口水', '站起来伸个懒腰', '看看天空'],
  };
  @override
  Future<Json> post(String path, [Json? data, String? proof]) async {
    if (path != '/goals') return super.post(path, data, proof);
    requests.add({...data!});
    if (requests.length == 1) {
      throw DioException.connectionTimeout(
        timeout: const Duration(seconds: 5),
        requestOptions: RequestOptions(path: path),
      );
    }
    return {'id': 7};
  }
}

class _GoalReceiptApi extends _PersonalApi {
  _GoalReceiptApi({
    required this.credited,
    this.experience = 8,
    this.hatched = false,
  });
  final bool credited;
  final int experience;
  final bool hatched;
  @override
  Future<Json> home() async => {
    ...await super.home(),
    'experience': done ? experience : experience - 1,
  };

  @override
  Future<Json> post(String path, [Json? data, String? proof]) async {
    if (path == '/goals/1/complete') {
      done = true;
      return {
        'ok': true,
        'credited': credited,
        'experience': experience,
        'hatched': hatched,
      };
    }
    return super.post(path, data, proof);
  }
}

class _DeletedOffline extends _PersonalApi {
  Completer<void>? delay;
  bool removed = false;
  bool offline = true;

  @override
  Future<Json> home() async {
    if (removed && offline) {
      throw DioException(
        requestOptions: RequestOptions(path: '/api/personal'),
        type: DioExceptionType.connectionTimeout,
      );
    }
    return {
      ...await super.home(),
      if (!removed) 'companion_id': 'deleted-space',
      if (!removed) 'coat': 'rose',
    };
  }

  @override
  Future<void> eraseCompanion(String companionId, String proof) async {
    expect(companionId, 'deleted-space');
    expect(proof, 'delete-proof');
    await delay?.future;
    removed = true;
    adopted = false;
  }
}

class _CountingApi extends _PersonalApi {
  int? revision;
  final receipts = <String>[];
  int count = 0;

  @override
  Future<Json> home() async => {
    ...await super.home(),
    'companion_id': 'my-pig',
    'coat': 'rose',
    'goals': [
      {
        'id': 1,
        'title': '浇花',
        if (revision != null) 'revision': revision,
        'weekdays': '1234567',
        'visible': true,
        'done': false,
        'count': count,
        'target': 3,
      },
    ],
    'egg': {'count': 1, 'target': 7},
  };

  @override
  Future<Json> readInSpace(
    String companionId,
    String path, {
    required String day,
    Json? query,
  }) async {
    expect(path, '/rewards');
    return {'daily': [], 'weekly': [], 'months': [], 'enabled': true};
  }

  @override
  Future<Json> postInSpace(
    String companionId,
    String path, {
    String? day,
    Json? data,
  }) async {
    expect(path, '/goals/1/complete');
    receipts.add(data!['submission_id'] as String);
    if (revision != null) {
      expect(data['expected_revision'], revision);
      // Another device undid the original tap before we could read home.
      revision = revision! + 2;
      return {'credited': false};
    }
    // The first projection still shows count 0 after a successful response.
    if (receipts.length >= 2) count = receipts.toSet().length;
    return {'credited': false};
  }
}

class _ProgressApi extends _CountingApi {
  _ProgressApi() {
    adopted = true;
    revision = 5;
  }

  bool timeout = false;
  bool replay = false;
  bool revisedElsewhere = false;
  bool nextDay = false;

  @override
  Future<Json> home() async {
    final home = await super.home();
    final goal = (home['goals'] as List).first as Json;
    goal['can_undo'] = count > 0;
    if (nextDay) home['day'] = '2026-11-25';
    return home;
  }

  @override
  Future<Json> postInSpace(
    String companionId,
    String path, {
    String? day,
    Json? data,
  }) async {
    expect(companionId, 'my-pig');
    expect(day, '2026-11-24');
    expect(data!['expected_revision'], revision);
    receipts.add(data['submission_id'] as String);
    if (timeout) {
      throw DioException(
        type: DioExceptionType.receiveTimeout,
        requestOptions: RequestOptions(path: path),
      );
    }
    if (replay) return {'advanced': false, 'credited': false};
    revision = revision! + (revisedElsewhere ? 3 : 1);
    if (path.endsWith('/undo')) {
      calls.add(path);
      count--;
      return {'credited': false};
    }
    expect(path, '/goals/1/complete');
    count++;
    return {
      'advanced': true,
      'count': count,
      'target': 3,
      'credited': count == 3,
    };
  }
}

class _DelayedFeedbackApi extends _ProgressApi {
  final response = Completer<Json>();
  @override
  Future<Json> postInSpace(
    String companionId,
    String path, {
    String? day,
    Json? data,
  }) {
    calls.add(path);
    return response.future;
  }
}

class _PracticeConflictApi extends _DelayedFeedbackApi {
  bool paused = false;
  Completer<void>? reading;

  @override
  Future<Json> home() async {
    final home = await super.home();
    await reading?.future;
    final goal = (home['goals'] as List).first as Json;
    if (nextDay) goal['title'] = '给阳台浇花';
    goal['paused'] = paused;
    goal['visible'] = !paused;
    return home;
  }

  void reject({required bool midnight}) {
    nextDay = midnight;
    paused = !midnight;
    final request = RequestOptions(path: '/practices');
    response.completeError(
      DioException.badResponse(
        statusCode: 409,
        requestOptions: request,
        response: Response(
          requestOptions: request,
          statusCode: 409,
          headers: Headers.fromMap({
            if (!midnight) 'x-practice-conflict': ['goal-unavailable'],
          }),
        ),
      ),
    );
  }
}

class _OvernightApi extends _PersonalApi {
  bool newTrip = false;
  Completer<Json>? reading;
  String companion = 'space-1';
  static const returned = '2026-11-24T00:20:00+08:00';

  @override
  Future<Json> post(String path, [Json? data, String? proof]) async {
    if (reading != null && path == '/journeys/7/read') {
      calls.add(path);
      return reading!.future;
    }
    return super.post(path, data, proof);
  }

  @override
  Future<Json> home() async => {
    ...await super.home(),
    'adopted': true,
    'companion_id': companion,
    'coat': 'cream',
    'journeys': [
      if (newTrip)
        {
          ...trip,
          'id': 8,
          'place': '潮汐书屋',
          'ready': false,
          'returns_at': '2026-11-24T11:40:00+08:00',
        },
      {...trip, 'day': '2026-11-23', 'returns_at': returned, 'read': answered},
    ],
  };
}

class _DestinationApi extends _PersonalApi {
  bool premium = false;
  final destinations = <int>[];
  bool offline = false;
  @override
  Future<Json> home() async {
    if (offline) {
      throw DioException(
        requestOptions: RequestOptions(path: '/personal'),
        type: DioExceptionType.connectionError,
      );
    }
    return {...await super.home(), 'premium': premium, 'adopted': true};
  }

  @override
  Future<Json> postForDay(String path, String day, [Json? data]) {
    if (path == '/journeys') destinations.add(data!['place'] as int);
    return super.postForDay(path, day, data);
  }
}

class _KeepsakeApi extends _OvernightApi {
  bool previous = false;
  bool fail = false;

  @override
  Json get trip => {...super.trip, 'new_keepsake': answered ? true : null};

  @override
  Future<Json> home() async {
    final data = await super.home();
    return {
      ...data,
      'shop': [
        ...data['shop'],
        {
          'id': 'find_1',
          'title': '口袋里的种子',
          'slot': 'keepsake',
          'price': 0,
          'premium': false,
        },
      ],
      if (previous && displayedKeepsake == null) 'equipped': ['find_1'],
    };
  }

  @override
  Future<Json> postInSpace(
    String companionId,
    String path, {
    Json? data,
    String? day,
  }) async {
    expect(companionId, companion);
    calls.add(path);
    if (fail) {
      throw DioException(
        requestOptions: RequestOptions(path: path),
        type: DioExceptionType.connectionError,
      );
    }
    displayedKeepsake = trip;
    return {'ok': true, 'changed': true, 'equipped': true};
  }
}

class _SocialAccessApi extends _OvernightApi {
  bool allowed = true;

  @override
  Future<Json> home() async => {
    ...await super.home(),
    'social_enabled': allowed,
  };

  @override
  Future<Json> readInSpace(
    String companionId,
    String path, {
    required String day,
    Json? query,
  }) async {
    expect(path, '/social');
    calls.add(path);
    return {'enabled': false};
  }
}

class _DelayedArchive extends _PersonalApi {
  final pending = Completer<Json>();
  int reads = 0;

  Json get archived => {
    ...trip,
    'id': 6,
    'title': '旧日的种子',
    'day': '2026-11-23',
    'read': true,
  };

  @override
  Future<Json> home() async => {
    ...await super.home(),
    'companion_id': 'space-1',
    'coat': 'cream',
  };

  @override
  Future<Json> archive(int before) async => {
    'journeys': [if (before == 7) archived],
    'next_before': before == 7 ? 6 : null,
  };

  @override
  Future<Json> readInSpace(
    String companionId,
    String path, {
    required String day,
    Json? query,
  }) async => {
    'day': query!['day'],
    'goals': [],
    'practices': [],
    'journeys': [
      if (query['day'] == day) {...archived, 'day': day},
    ],
  };

  @override
  Future<Json> post(String path, [Json? data, String? proof]) async {
    if (path == '/journeys/6/read') {
      reads++;
      return reads == 1 ? await pending.future : archived;
    }
    return super.post(path, data, proof);
  }
}

class _LongListApi extends _GoalReceiptApi {
  _LongListApi({super.experience = 1, super.hatched}) : super(credited: true);

  @override
  Future<Json> home() async {
    final home = await super.home();
    final first = (home['goals'] as List).first as Json;
    return {
      ...home,
      'goals': [
        first,
        for (var id = 2; id <= 11; id++)
          {...first, 'id': id, 'title': '小事 $id', 'done': false},
      ],
    };
  }
}

class _ProfileApi extends _PersonalApi {
  String name = '团栗';
  int attempts = 0;
  @override
  Future<Json> home() async => {
    ...await super.home(),
    'name': name,
    'adopted_on': '2026-11-02',
    'companion_id': 'current-pet',
  };
  @override
  Future<void> renameCompanion(
    String companionId,
    String previous,
    String next,
  ) async {
    expect(companionId, 'current-pet');
    expect(previous, '团栗');
    if (attempts++ == 0) {
      throw DioException(
        requestOptions: RequestOptions(path: '/companion/name'),
        type: DioExceptionType.connectionError,
      );
    }
    name = next;
  }
}

class _ExpiringShop extends _PersonalApi {
  bool premium = true;
  @override
  Future<Json> home() async => {
    ...await super.home(),
    'premium': premium,
    'stars': 12,
    'shop': [
      {
        'id': 'sea_head',
        'slot': 'head',
        'title': '水手帽',
        'price': 12,
        'premium': true,
      },
    ],
  };
  @override
  Future<Json> post(String path, [Json? data, String? proof]) async {
    if (path == '/redeem/sea_head') {
      premium = false;
      final request = RequestOptions(path: path);
      throw DioException(
        requestOptions: request,
        response: Response(
          requestOptions: request,
          statusCode: 403,
          data: {'detail': '这件装扮需要主题会员'},
        ),
      );
    }
    return super.post(path, data, proof);
  }
}

class _AnsweredOnAnotherDevice extends _PersonalApi {
  @override
  Future<Json> post(String path, [Json? data, String? proof]) async {
    if (path == '/journeys/7/read') return trip;
    if (path == '/journeys/7/respond') {
      answered = true;
      final request = RequestOptions(path: path);
      throw DioException(
        requestOptions: request,
        response: Response(requestOptions: request, statusCode: 409),
      );
    }
    return super.post(path, data, proof);
  }
}

class _FittingRoomShop extends _PersonalApi {
  bool placed = false;

  @override
  Future<Json> home() async => {
    ...await super.home(),
    'companion_id': 'first-companion',
    'stars': placed ? 0 : 6,
    'shop': [
      {
        'id': 'cup',
        'slot': 'desk',
        'title': '陶土茶杯',
        'price': 6,
        'premium': false,
      },
    ],
    'owned': [if (placed) 'cup'],
    'equipped': [if (placed) 'cup'],
  };

  @override
  Future<Json> postInSpace(
    String companionId,
    String path, {
    Json? data,
    String? day,
  }) async {
    calls.add('$companionId$path');
    if (path == '/redeem/cup?wear=true') placed = true;
    return {'ok': true, 'equipped': placed, 'changed': true};
  }
}

Future<void> nextFrame(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> openToday(
    WidgetTester tester,
    _PersonalApi api, {
    bool feedback = false,
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          personalServiceProvider.overrideWithValue(api),
          companionRoutineProvider(null).overrideWith(
            (_) async => CompanionRoutine(
              sound: feedback,
              haptics: feedback,
              reducedMotion: true,
            ),
          ),
        ],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
  }

  List<String> captureFeedback(WidgetTester tester) {
    final events = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    const audio = MethodChannel('pickstarpet/audio');
    messenger.setMockMethodCallHandler(audio, (call) async {
      if (call.method == 'play') events.add(call.arguments as String);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(audio, null));
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemSound.play' ||
          call.method == 'HapticFeedback.vibrate') {
        events.add(call.arguments.toString());
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    return events;
  }

  List<bool> captureMusic(WidgetTester tester) {
    final garden = <bool>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    const audio = MethodChannel('pickstarpet/audio');
    messenger.setMockMethodCallHandler(audio, (call) async {
      if (call.method == 'garden') garden.add(call.arguments as bool);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(audio, null));
    return garden;
  }

  testWidgets('确认地点到第一篇故事打开之间不会短暂恢复背景音乐', (tester) async {
    final garden = captureMusic(tester);
    final reading = Completer<Json>();
    final api = _PersonalApi()
      ..adopted = true
      ..done = true
      ..pendingStory = reading.future;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          personalServiceProvider.overrideWithValue(api),
          companionRoutineProvider(null).overrideWith(
            (_) async =>
                const CompanionRoutine(music: true, reducedMotion: true),
          ),
        ],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    expect(garden, [true]);
    await tester.tap(find.text('一起出发'));
    await nextFrame(tester);
    expect(garden, [true, false]);
    await tester.tap(find.text('雨后庭院').last);
    await nextFrame(tester);
    expect(api.calls, contains('/journeys/7/read'));
    expect(garden, [true, false]);
    reading.complete(api.trip);
    await nextFrame(tester);
    expect(garden, [true, false]);
    await tester.tap(find.text('稍后回应'));
    await nextFrame(tester);
    expect(garden, [true, false, true]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('关闭今天的背景音乐，保存偏好期间不重放旧音乐', (tester) async {
    final garden = captureMusic(tester);
    final updated = Completer<CompanionRoutine>();
    var loads = 0;
    final container = ProviderContainer(
      overrides: [
        personalServiceProvider.overrideWithValue(
          _PersonalApi()..adopted = true,
        ),
        authServiceProvider.overrideWithValue(_Account()),
        companionRoutineProvider(1).overrideWith((ref) async {
          loads++;
          if (loads > 1) return updated.future;
          return const CompanionRoutine(music: true, reducedMotion: true);
        }),
      ],
    );
    addTearDown(container.dispose);
    await container.read(authProvider.notifier).login('13800000001', '123456');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    expect(garden, [true]);
    await tester.tap(find.byTooltip('自我照顾'));
    await nextFrame(tester);
    for (final label in ['作息与偏好', '今天的背景音乐']) {
      final button = find.text(label);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await nextFrame(tester);
    }
    expect(garden.last, isFalse);
    garden.clear();
    await tester.tap(find.text('保存'));
    await nextFrame(tester);
    expect(loads, 2);
    expect(garden, isEmpty);
    updated.complete(const CompanionRoutine(reducedMotion: true));
    await tester.pumpAndSettle();
    expect(find.text('保存'), findsNothing);
    expect(garden, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  for (final returnFirst in [false, true]) {
    testWidgets('请求期间进入后台不补播反馈，先回前台 $returnFirst', (tester) async {
      final api = _DelayedFeedbackApi();
      await openToday(tester, api, feedback: true);
      final events = captureFeedback(tester);
      await tester.tap(find.byKey(const ValueKey('check-1')));
      await tester.pump();
      expect(api.calls, contains('/goals/1/complete'));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      if (returnFirst) {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      }
      api.response.complete({
        'advanced': true,
        'count': 1,
        'target': 3,
        'credited': false,
      });
      await nextFrame(tester);
      if (!returnFirst) {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      }
      await nextFrame(tester);
      expect(events, isEmpty);
      expect(find.text('已做 1 / 3 次'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }

  Future<void> practiceTap(WidgetTester tester, String title) async {
    final target = find.text(title);
    await tester.ensureVisible(target);
    await tester.tap(target);
    await nextFrame(tester);
  }

  Future<void> openLibrary(WidgetTester tester) async {
    await tester.tap(find.byTooltip('自我照顾'));
    await nextFrame(tester);
    await practiceTap(tester, '放松练习');
  }

  Future<void> practiceNote(WidgetTester tester) async {
    await practiceTap(tester, '随手记录');
    await tester.enterText(find.byType(TextField), '此刻的想法');
    await nextFrame(tester);
    await practiceTap(tester, '写好了');
  }

  testWidgets('旧版伙伴资料缺少进度字段，仍能本地练习但不上传', (tester) async {
    final api = _PersonalApi()..adopted = true;
    await openToday(tester, api);
    final loads = api.homeLoads;
    await openLibrary(tester);
    expect(find.textContaining('小猪已变更'), findsNothing);
    await practiceNote(tester);
    expect(find.text('记录这次练习'), findsNothing);
    expect(find.text('不关联'), findsNothing);
    await practiceTap(tester, '返回练习库');
    expect(api.calls, isNot(contains('/practices')));
    expect(api.homeLoads, loads);
  });

  for (final midnight in [false, true]) {
    testWidgets('练习冲突后取消，回今天再进库仍保留最新安排，跨天 $midnight', (tester) async {
      final api = _PracticeConflictApi();
      await openToday(tester, api);
      final loads = api.homeLoads;
      await openLibrary(tester);
      await practiceNote(tester);
      await practiceTap(tester, '浇花');
      await practiceTap(tester, '记录这次练习');
      api.reject(midnight: midnight);
      await nextFrame(tester);
      expect(
        find.textContaining(midnight ? '日期已更新' : '关联的小事已更新'),
        findsOneWidget,
      );
      expect(find.text('浇花'), findsNothing);
      await practiceTap(tester, '不记录，返回');
      await tester.binding.handlePopRoute();
      await nextFrame(tester);
      expect(find.text('浇花'), findsNothing);
      await openLibrary(tester);
      await practiceNote(tester);
      expect(find.text('浇花'), findsNothing);
      expect(find.text('给阳台浇花'), midnight ? findsOneWidget : findsNothing);
      expect(api.homeLoads, loads + 1);
      expect(api.calls.where((path) => path == '/practices'), hasLength(1));
    });
  }

  for (final (stage, reading, reopen) in [
    ('不关联，提交时返回', false, false),
    ('不关联，提交时连续返回', false, true),
    ('关联目标，读取时连续返回', true, true),
  ]) {
    testWidgets('练习跨天冲突只核对一次并使用今天的安排，$stage', (tester) async {
      final events = captureFeedback(tester);
      final api = _PracticeConflictApi();
      await openToday(tester, api, feedback: true);
      final loads = api.homeLoads;
      await openLibrary(tester);
      await practiceNote(tester);
      if (reading) await practiceTap(tester, '浇花');
      await practiceTap(tester, '记录这次练习');
      if (reading) {
        api.reading = Completer<void>();
        api.reject(midnight: true);
        await nextFrame(tester);
        expect(find.text('正在加载今天…'), findsOneWidget);
      }
      await tester.binding.handlePopRoute();
      await nextFrame(tester);
      if (reopen) {
        await tester.binding.handlePopRoute();
        await nextFrame(tester);
        await openLibrary(tester);
      }
      expect(find.text('正在同步小事进度…'), findsOneWidget);
      // The exiting session can still have the same title in its app bar.
      expect(
        find.descendant(
          of: find.byType(PracticeLibrary),
          matching: find.text('随手记录'),
        ),
        findsNothing,
      );
      expect(api.homeLoads, loads + (reading ? 1 : 0));
      if (reading) {
        api.reading!.complete();
      } else {
        api.reject(midnight: true);
      }
      await nextFrame(tester);
      expect(api.homeLoads, loads + 1);
      expect(find.textContaining('重新打开练习库'), findsNothing);
      await practiceNote(tester);
      expect(find.text('浇花'), findsNothing);
      expect(find.text('给阳台浇花'), findsOneWidget);
      expect(api.calls.where((path) => path == '/practices'), hasLength(1));
      expect(events, isEmpty);
    });
  }

  for (final savedBefore in [false, true]) {
    testWidgets('前台慢刷新时打开练习库，等待同一份首页进度，已有练习 $savedBefore', (tester) async {
      final api = _DelayedFeedbackApi();
      await openToday(tester, api);
      if (savedBefore) {
        await openLibrary(tester);
        await practiceNote(tester);
        api.response.complete({'ok': true});
        await practiceTap(tester, '记录这次练习');
        await tester.binding.handlePopRoute();
        await nextFrame(tester);
      }
      final loads = api.homeLoads;
      final home = Completer<Json>();
      api.pendingHome = home.future;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await nextFrame(tester);
      await openLibrary(tester);
      expect(api.homeLoads, loads + 1);
      expect(find.text('正在同步小事进度…'), findsOneWidget);
      expect(find.text('重新加载进度'), findsNothing);
      expect(find.text('随手记录'), findsNothing);
      api.count = 3;
      api.pendingHome = null;
      home.complete(await _ProgressApi().home());
      await nextFrame(tester);
      expect(find.text('重新加载进度'), findsNothing);
      await practiceNote(tester);
      expect(find.text('浇花'), findsNothing);
      expect(api.homeLoads, loads + 1);
      expect(
        api.calls.where((path) => path == '/practices'),
        hasLength(savedBefore ? 1 : 0),
      );
      expect(tester.takeException(), isNull);
    });
  }

  for (final leave in [false, true]) {
    testWidgets('全部目标里打卡只在原页面仍打开时反馈，已离开 $leave', (tester) async {
      final api = _DelayedFeedbackApi();
      await openToday(tester, api, feedback: true);
      await tester.tap(find.byTooltip('自我照顾'));
      await nextFrame(tester);
      await tester.tap(find.text('全部目标'));
      await nextFrame(tester);
      final events = captureFeedback(tester);
      await tester.tap(find.widgetWithText(ListTile, '浇花'));
      await nextFrame(tester);
      final button = find.text('打卡一次');
      await tester.ensureVisible(button);
      await tester.tap(button);
      await nextFrame(tester);
      expect(api.calls, contains('/goals/1/complete'));
      if (leave) {
        await tester.pageBack();
        await nextFrame(tester);
        events.clear();
      }
      api.response.complete({
        'advanced': true,
        'count': 1,
        'target': 3,
        'credited': false,
      });
      await nextFrame(tester);
      expect(
        events,
        leave
            ? isEmpty
            : unorderedEquals(['progress', 'HapticFeedbackType.lightImpact']),
      );
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final fromDetails in [false, true]) {
    for (final feedback in [false, true]) {
      testWidgets('打卡只为新进度反馈一次（详情 $fromDetails，声音和触感 $feedback）', (
        tester,
      ) async {
        final api = _CountingApi()..adopted = true;
        await openToday(tester, api, feedback: feedback);
        final events = captureFeedback(tester);
        for (final count in [1, 1, 2]) {
          if (fromDetails) {
            await tester.tap(find.text('浇花'));
            await nextFrame(tester);
            expect(events, isEmpty);
          }
          final button = fromDetails
              ? find.text('打卡一次')
              : find.byKey(const ValueKey('check-1'));
          if (button.hitTestable().evaluate().isEmpty) {
            await tester.ensureVisible(button);
          }
          await tester.tap(button);
          await nextFrame(tester);
          final progressed = api.receipts.length != 2;
          expect(
            events,
            feedback && progressed
                ? unorderedEquals([
                    'progress',
                    'HapticFeedbackType.lightImpact',
                  ])
                : isEmpty,
          );
          events.clear();
          if (progressed) {
            expect(find.text('已做 $count / 3 次'), findsOneWidget);
            expect(
              tester
                  .widget<CompanionScene>(find.byType(CompanionScene))
                  .celebrating,
              isFalse,
            );
          }
        }
        expect(api.receipts.toSet(), hasLength(2));
        await tester.pumpWidget(const SizedBox());
      });
    }
  }

  for (final undo in [false, true]) {
    testWidgets('静音时进入目标详情和${undo ? "撤销" : "关闭"}也不播放点击声', (tester) async {
      final api = _ProgressApi();
      await openToday(tester, api);
      final events = captureFeedback(tester);
      if (undo) {
        await tester.tap(find.byKey(const ValueKey('check-1')));
        await nextFrame(tester);
      }
      await tester.tap(find.text('浇花'));
      await nextFrame(tester);
      expect(events, isEmpty);
      final action = find.text(undo ? '撤销上一次' : '关闭');
      await tester.ensureVisible(action);
      await tester.tap(action);
      await nextFrame(tester);
      expect(api.count, 0);
      expect(events, isEmpty);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('超时和随后核对到的旧回执都安静，不显示新的成功或撤销', (tester) async {
    final api = _ProgressApi()..timeout = true;
    await openToday(tester, api, feedback: true);
    final events = captureFeedback(tester);
    final check = find.byKey(const ValueKey('check-1'));
    await tester.tap(check);
    await nextFrame(tester);
    api.timeout = false;
    api.replay = true;
    await tester.tap(check);
    await nextFrame(tester);
    expect(api.receipts, hasLength(2));
    expect(api.receipts.toSet(), hasLength(1));
    expect(events, isEmpty);
    expect(find.text('已做 1 / 3 次'), findsNothing);
    expect(find.text('撤销'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  for (final otherChange in [false, true]) {
    testWidgets('只允许立即撤销本人刚打卡的版本，另有改动 $otherChange', (tester) async {
      final api = _ProgressApi()..revisedElsewhere = otherChange;
      await openToday(tester, api, feedback: true);
      final events = captureFeedback(tester);
      await tester.tap(find.byKey(const ValueKey('check-1')));
      await nextFrame(tester);
      expect(find.text('已做 1 / 3 次'), findsOneWidget);
      expect(events, hasLength(2));
      final undo = find.text('撤销');
      if (otherChange) {
        expect(undo, findsNothing);
      } else {
        await tester.tap(undo);
        await nextFrame(tester);
        expect(api.calls, contains('/goals/1/undo'));
        expect(api.count, 0);
        expect(find.text('已做 1 / 3 次'), findsNothing);
        expect(undo, findsNothing);
        expect(events, hasLength(2));
      }
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final scrolled in [false, true]) {
    testWidgets('进度和撤销出现及消失时，打卡按钮保持原位（已滚动 $scrolled）', (tester) async {
      final api = _ProgressApi();
      await openToday(tester, api);
      if (scrolled) {
        await tester.drag(
          find.byType(CustomScrollView).first,
          const Offset(0, -360),
        );
        await tester.pumpAndSettle();
      }
      final target = find.byKey(const ValueKey('check-1'));
      final point = tester.getCenter(target);
      await tester.tap(target);
      await nextFrame(tester);
      expect(find.text('已做 1 / 3 次'), findsOneWidget);
      expect(find.text('撤销').hitTestable(), findsOneWidget);
      expect(tester.getCenter(target), point);
      await tester.pump(const Duration(seconds: 5));
      expect(find.text('撤销'), findsNothing);
      expect(tester.getCenter(target), point);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('打卡后刷新延迟五秒，仍为新版本留足可点的撤销时间', (tester) async {
    final api = _ProgressApi();
    await openToday(tester, api);
    final gate = Completer<Json>();
    api.pendingHome = gate.future;
    await tester.tap(find.byKey(const ValueKey('check-1')));
    await nextFrame(tester);
    expect(find.text('已做 1 / 3 次'), findsOneWidget);
    expect(find.text('撤销'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    api.pendingHome = null;
    gate.complete(api.home());
    await nextFrame(tester);
    await tester.pump(const Duration(seconds: 2));
    final undo = find.text('撤销').hitTestable();
    expect(undo, findsOneWidget);
    await tester.tap(undo);
    await nextFrame(tester);
    expect(api.count, 0);
    expect(api.calls.where((path) => path.endsWith('/undo')), hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('打卡后首页跨天，昨天的进度条和撤销不会留在今天', (tester) async {
    final api = _ProgressApi();
    await openToday(tester, api);
    api.nextDay = true;
    await tester.tap(find.byKey(const ValueKey('check-1')));
    await nextFrame(tester);
    expect(api.receipts, hasLength(1));
    expect(find.text('已做 1 / 3 次'), findsNothing);
    expect(find.text('撤销'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  for (final (experience, hatched, text) in [
    (1, false, '已完成 · 经验 +1'),
    (8, false, '进入成长期 · 经验 +1'),
    (24, false, '进入成年期 · 经验 +1'),
    (7, true, '小伙伴破壳啦 · 经验 +1'),
    (8, true, '进入成长期 · 小伙伴破壳啦 · 经验 +1'),
  ]) {
    testWidgets('小猪离屏时仍能看见回执 $text', (tester) async {
      final api = _LongListApi(experience: experience, hatched: hatched)
        ..adopted = true;
      await openToday(tester, api);
      final compact = hatched && experience == 8;
      if (compact) {
        tester.view.physicalSize = const Size(320, 568);
        tester.platformDispatcher.textScaleFactorTestValue = 1.6;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await nextFrame(tester);
      }
      await tester.drag(
        find.byType(CustomScrollView).first,
        Offset(0, compact ? -160 : -340),
      );
      await nextFrame(tester);
      final check = find.byKey(const ValueKey('check-1'));
      expect(check.hitTestable(), findsOneWidget);
      await tester.tap(check);
      await nextFrame(tester);
      expect(find.text('一起出发'), findsOneWidget);
      expect(find.bySemanticsLabel(text), findsOneWidget);
      for (final phrase in text.split(' · ')) {
        final result = find.text(phrase);
        expect(result, findsOneWidget);
        final rect = tester.getRect(result);
        expect(rect.top, greaterThanOrEqualTo(0));
        expect(rect.bottom, lessThan(tester.view.physicalSize.height));
        if (compact) {
          // Even enlarged, the amount must stay on the line with 经验.
          final paragraph = tester.renderObject<RenderParagraph>(result);
          final boxes = paragraph.getBoxesForSelection(
            TextSelection(baseOffset: 0, extentOffset: phrase.length),
            boxHeightStyle: ui.BoxHeightStyle.max,
          );
          expect(boxes.map((box) => box.top).toSet(), hasLength(1));
        }
      }
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final adopted in [true, false]) {
    testWidgets('慢网取消${adopted ? "添加目标" : "领养"}不请求首页也不锁导航', (tester) async {
      final api = _PersonalApi()..adopted = adopted;
      await openToday(tester, api);
      final enter = adopted
          ? find.byKey(const Key('add-goal'))
          : find.text('领养伙伴');
      await tester.ensureVisible(enter);
      await tester.tap(enter);
      await nextFrame(tester);
      final loads = api.homeLoads;
      final wait = Completer<Json>();
      api.pendingHome = wait.future;
      await tester.tap(find.text('取消'));
      await nextFrame(tester);
      await tester.tap(find.byKey(const ValueKey('tab-me')));
      await nextFrame(tester);
      expect(api.homeLoads, loads);
      expect(find.text('家庭'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('旧首页缺伙伴标识时无法提交删除，不向新空间申请删除凭证', (tester) async {
    final api = _PersonalApi()..adopted = true;
    await openToday(tester, api);
    for (final entry in ['我的', '数据管理', '删除个人空间']) {
      final button = find.text(entry).last;
      await tester.ensureVisible(button);
      await tester.tap(button);
      await nextFrame(tester);
    }
    expect(find.text('伙伴信息不完整，请刷新后再试。'), findsOneWidget);
    expect(api.calls, isNot(contains('/verify')));
    expect(find.text('删除整个个人空间？'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  for (final navigating in [false, true]) {
    testWidgets('删除个人空间成功后遇上网络超时，不再显示旧伙伴或练习目标（切换路由 $navigating）', (
      tester,
    ) async {
      const channel = MethodChannel('pickstarpet/reminders');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (method) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final api = _DeletedOffline()..adopted = true;
      if (navigating) api.delay = Completer<void>();
      api.verification.complete('delete-proof');
      final container = ProviderContainer(
        overrides: [
          personalServiceProvider.overrideWithValue(api),
          authServiceProvider.overrideWithValue(_Account()),
        ],
      );
      addTearDown(container.dispose);
      await container
          .read(authProvider.notifier)
          .login('13800000001', '123456');
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: PersonalScreen()),
        ),
      );
      await nextFrame(tester);
      expect(find.bySemanticsLabel('摸摸星芽'), findsOneWidget);
      Future<void> select(String label) async {
        final button = find.text(label).last;
        await tester.ensureVisible(button);
        await nextFrame(tester);
        await tester.tap(button);
        await nextFrame(tester);
      }

      await select('我的');
      await select('数据管理');
      await select('删除个人空间');
      await select('确定');
      await select('确定');
      await tester.enterText(find.byType(TextFormField), '123456');
      await select('确定');
      if (navigating) {
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: PersonalScreen(key: ValueKey('from-widget')),
            ),
          ),
        );
        await nextFrame(tester);
        api.delay!.complete();
        await nextFrame(tester);
      }
      expect(api.removed, isTrue);
      expect(find.text('重新加载'), findsOneWidget);
      expect(find.bySemanticsLabel('摸摸星芽'), findsNothing);
      expect(find.text('喝几口水'), findsNothing);
      Future<void> checkPublicPreview() async {
        await select('先做个放松练习');
        final preview = tester
            .widget<PracticeLibrary>(find.byType(PracticeLibrary))
            .day;
        expect(preview.goals, isEmpty);
        expect(preview.id, isNull);
        expect(preview.name, '小猪');
        expect(find.text('喝几口水'), findsNothing);
        await tester.pageBack();
        await nextFrame(tester);
      }

      await checkPublicPreview();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: PersonalScreen(key: ValueKey('back-from-family')),
          ),
        ),
      );
      await nextFrame(tester);
      expect(find.bySemanticsLabel('摸摸星芽'), findsNothing);
      await checkPublicPreview();
      api.offline = false;
      await select('重新加载');
      expect(find.text('领养伙伴'), findsOneWidget);
    });
  }

  testWidgets('另一台设备刚刚撤销时，同一计数可以重新打卡', (tester) async {
    final api = _CountingApi()
      ..adopted = true
      ..revision = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    for (var i = 0; i < 2; i++) {
      final button = find.byKey(const ValueKey('check-1'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await nextFrame(tester);
    }
    expect(api.receipts.toSet(), hasLength(2));
    expect(api.revision, 4);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('相同旧快照的重复点击复用收据，计数改变后才提交下一次', (tester) async {
    final api = _CountingApi()..adopted = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    expect(find.text('今天轻松一点'), findsNothing);
    for (var i = 0; i < 3; i++) {
      final check = find.byKey(const ValueKey('check-1'));
      await tester.ensureVisible(check);
      await tester.tap(check);
      await nextFrame(tester);
    }
    expect(api.receipts, hasLength(3));
    expect(api.receipts[1], api.receipts[0]);
    expect(api.receipts[2], isNot(api.receipts[1]));
    expect(api.count, 2);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('奖励中的伙伴蛋直达背包孵化页，再从底栏进入时打开衣橱', (tester) async {
    final api = _CountingApi()..adopted = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    await tester.tap(find.byKey(const ValueKey('tab-rewards')));
    await nextFrame(tester);
    await tester.ensureVisible(find.text('照顾一枚蛋'));
    await tester.tap(find.text('照顾一枚蛋'));
    await nextFrame(tester);
    expect(find.text('小伙伴的蛋'), findsOneWidget);
    expect(find.text('浇花'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tab-today')));
    await nextFrame(tester);
    await tester.tap(find.byKey(const ValueKey('tab-bag')));
    await nextFrame(tester);
    expect(find.text('小伙伴的蛋'), findsNothing);
    final shop = find.text('去商店');
    await tester.ensureVisible(shop);
    await tester.tap(shop);
    await nextFrame(tester);
    expect(find.text('去背包'), findsOneWidget);
    final clothes = find.ancestor(
      of: find.text('衣服'),
      matching: find.byType(Semantics),
    );
    expect(
      tester
          .widgetList<Semantics>(clothes)
          .any((s) => s.properties.selected == true),
      isTrue,
    );
  });

  testWidgets('未开放联网好友时只有五项导航，祝福卡和家庭均从我的进入', (tester) async {
    final api = _PersonalApi()..adopted = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    for (final label in ['今天', '奖励', '商店', '背包', '我的']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('tab-friends')), findsNothing);
    expect(find.text('家庭'), findsNothing);
    expect(find.text('今天的小事'), findsOneWidget);
    expect(
      tester.widget<CompanionScene>(find.byType(CompanionScene)).edgeToEdge,
      isTrue,
    );
    await tester.tap(find.text('我的'));
    await nextFrame(tester);
    expect(find.text('家庭'), findsOneWidget);
    expect(find.text('旅行手记'), findsOneWidget);
    expect(find.text('私密心情'), findsOneWidget);
    final blessing = find.text('祝福卡');
    await tester.ensureVisible(blessing);
    await tester.tap(blessing);
    await nextFrame(tester);
    expect(find.text('送一张祝福卡'), findsOneWidget);
    await tester.ensureVisible(find.text('轻点翻面'));
    await tester.tap(find.text('轻点翻面'));
    await nextFrame(tester);
    expect(find.text('翻回正面'), findsOneWidget);
    expect(find.text('复制短句'), findsOneWidget);
    expect(api.calls, isNot(contains('/family')));
  });

  testWidgets('仅对有资格的账号展示好友，取消后回到我的并保留本机祝福', (tester) async {
    final api = _SocialAccessApi();
    await openToday(tester, api);
    expect(api.calls, isNot(contains('/social')));
    final friends = find.byKey(const ValueKey('tab-friends'));
    await tester.tap(friends);
    await nextFrame(tester);
    expect(api.calls, contains('/social'));
    api.allowed = false;
    await tester.pump(const Duration(minutes: 1));
    await nextFrame(tester);
    expect(friends, findsNothing);
    expect(find.text('祝福卡'), findsOneWidget);
    expect(find.text('家庭'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('旧家庭链接在未领养时只高亮家庭按钮，不能自己创建家庭', (tester) async {
    final api = _PersonalApi();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen(familyPanel: 'tasks')),
      ),
    );
    await nextFrame(tester);
    expect(find.text('家庭'), findsOneWidget);
    expect(find.text('领养伙伴'), findsNothing);
    expect(api.calls, isNot(contains('/family')));
    await tester.tap(find.text('今天').last);
    await nextFrame(tester);
    expect(find.text('家庭'), findsNothing);
    expect(find.text('领养伙伴'), findsOneWidget);
  });

  testWidgets('下拉刷新、定时同步和切回前台共用进行中的首页请求', (tester) async {
    final api = _PersonalApi()..adopted = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    final next = await api.home();
    final loads = api.homeLoads;
    final pending = Completer<Json>();
    api.pendingHome = pending.future;
    final refresh = tester
        .widget<RefreshIndicator>(find.byType(RefreshIndicator))
        .onRefresh;
    final first = refresh();
    await tester.pump(const Duration(minutes: 1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await nextFrame(tester);
    final second = refresh();
    await tester.pump();
    pending.complete({...next, 'name': '团团'});
    await Future.wait([first, second]);
    await nextFrame(tester);
    expect(api.homeLoads - loads, 1);
    expect(find.bySemanticsLabel('摸摸团团'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('打卡后强制读取写入结果，较早的首页请求不能覆盖新进度', (tester) async {
    tester.view.physicalSize = const Size(414, 896);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = _PersonalApi()..adopted = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    final outdated = await api.home();
    final pending = Completer<Json>();
    api.pendingHome = pending.future;
    await tester.pump(const Duration(minutes: 1));
    await nextFrame(tester);
    final loads = api.homeLoads;
    api.pendingHome = null;
    final goal = find.byKey(const ValueKey('check-1'));
    await tester.ensureVisible(goal);
    await tester.tap(goal);
    await nextFrame(tester);
    expect(api.homeLoads - loads, 1);
    expect(find.text('一起出发'), findsOneWidget);
    pending.complete(outdated);
    await nextFrame(tester);
    expect(find.text('一起出发'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('试穿时首页同步失败，不可再用旧余额兑换', (tester) async {
    final api = _ExpiringShop()..adopted = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    for (final label in ['商店', '水手帽']) {
      final target = find.text(label).last;
      await tester.ensureVisible(target);
      await tester.tap(target);
      await nextFrame(tester);
    }
    final redeem = find.text('用 12 颗星星兑换');
    expect(redeem, findsOneWidget);
    final before = tester.getRect(find.byType(CompanionScene).last);
    final pending = Completer<Json>();
    api.pendingHome = pending.future;
    await tester.pump(const Duration(minutes: 1));
    await nextFrame(tester);
    expect(tester.getRect(find.byType(CompanionScene).last), before);
    expect(find.bySemanticsLabel('正在核对星星和物品'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '用 12 颗星星兑换'))
          .onPressed,
      isNull,
    );
    await tester.tap(redeem);
    await nextFrame(tester);
    expect(api.calls.where((path) => path.contains('/redeem')), isEmpty);
    pending.completeError(
      DioException(
        requestOptions: RequestOptions(path: '/api/personal'),
        type: DioExceptionType.connectionError,
      ),
    );
    await nextFrame(tester);
    expect(find.text('用 12 颗星星兑换'), findsNothing);
    expect(find.text('返回衣橱'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('房间里的纪念品唤起领取时的那句话', (tester) async {
    final api = _PersonalApi()
      ..adopted = true
      ..answered = true
      ..older = true
      ..displayedKeepsake = {
        ..._PersonalApi().trip,
        'title': '风的铃声',
        'answers': ['记住节拍', '跟着哼唱'],
        'answer': 1,
      };
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    expect(find.textContaining('跟着哼唱'), findsNothing);
    await tester.tap(find.bySemanticsLabel('透明的叶子'));
    await nextFrame(tester);
    expect(find.text('风的铃声'), findsOneWidget);
    expect(find.text('你说：跟着哼唱'), findsOneWidget);
    expect(api.calls, contains('/journeys/7/read'));
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('从成长入口查看相遇日期，改名失败保留草稿，成功后首页更新', (tester) async {
    final api = _ProfileApi()..adopted = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    await tester.tap(find.text('我的'));
    await nextFrame(tester);
    await tester.tap(find.text('团栗'));
    await nextFrame(tester);
    expect(find.text('我们相遇在 2026年11月2日'), findsOneWidget);
    await tester.tap(find.text('修改名字'));
    await nextFrame(tester);
    await tester.enterText(find.byType(TextFormField), '晚栗');
    await tester.pump();
    await tester.tap(find.text('保存名字'));
    await nextFrame(tester);
    expect(api.attempts, 1);
    expect(find.text('晚栗'), findsOneWidget);
    expect(find.text('连接未成功，请检查网络后重试。'), findsOneWidget);
    await tester.tap(find.text('保存名字'));
    await nextFrame(tester);
    expect(find.text('晚栗'), findsOneWidget);
    await tester.tap(find.text('今天'));
    await nextFrame(tester);
    expect(find.bySemanticsLabel('摸摸晚栗'), findsOneWidget);
    expect(find.byType(CompanionProfile), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
  for (final credited in [true, false]) {
    testWidgets('成长回应以服务端是否实际增加经验为准 ($credited)', (tester) async {
      tester.view.physicalSize = const Size(414, 896);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = _GoalReceiptApi(credited: credited)..adopted = true;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [personalServiceProvider.overrideWithValue(api)],
          child: const MaterialApp(home: PersonalScreen()),
        ),
      );
      await nextFrame(tester);
      final goal = find.byKey(const ValueKey('check-1'));
      await tester.tap(goal);
      await nextFrame(tester);
      final scene = tester.widget<CompanionScene>(find.byType(CompanionScene));
      expect(scene.message, credited ? '我又长大一点啦！' : '这件小事记下啦！');
      expect(scene.celebrating, credited);
      expect(
        find.byWidgetPredicate(
          (w) => w is Text && w.semanticsLabel == scene.message,
        ),
        findsOneWidget,
      );
    });
  }
  testWidgets('短暂掉线时仍能摸摸本次打开的伙伴，重连后恢复今日目标', (tester) async {
    final api = _PersonalApi()..adopted = true;
    final container = ProviderContainer(
      overrides: [personalServiceProvider.overrideWithValue(api)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    final interrupted = Completer<Json>();
    api.pendingHome = interrupted.future;
    final refresh = expectLater(
      tester
          .widget<RefreshIndicator>(find.byType(RefreshIndicator))
          .onRefresh(),
      completes,
    );
    await tester.pump();
    interrupted.completeError(
      DioException(
        requestOptions: RequestOptions(path: '/api/personal'),
        type: DioExceptionType.connectionError,
      ),
    );
    await refresh;
    await nextFrame(tester);
    expect(find.byType(CompanionScene), findsOneWidget);
    expect(find.text('喝几口水'), findsNothing);
    final scene = find.bySemanticsLabel('摸摸星芽');
    await tester.drag(scene, const Offset(56, 0));
    await tester.pump();
    expect(find.text('眯起眼睛，轻轻蹭了蹭你的手。'), findsOneWidget);
    expect(api.calls.where((p) => p.contains('complete')), isEmpty);
    final practice = find.text('先做个放松练习');
    await tester.ensureVisible(practice);
    await tester.tap(practice);
    await nextFrame(tester);
    final preview = tester
        .widget<PracticeLibrary>(find.byType(PracticeLibrary))
        .day;
    expect(preview.goals, isEmpty);
    expect(preview.id, isNull);
    expect(preview.name, '小猪');
    await tester.binding.handlePopRoute();
    await nextFrame(tester);
    await nextFrame(tester);
    api.pendingHome = null;
    await tester.tap(find.text('重新加载'));
    await nextFrame(tester);
    await tester.ensureVisible(find.text('喝几口水'));
    expect(find.text('喝几口水'), findsOneWidget);
    final request = RequestOptions(path: '/api/personal');
    final denied = Completer<Json>();
    api.pendingHome = denied.future;
    container.invalidate(personalHomeProvider(null));
    await tester.pump();
    denied.completeError(
      DioException.badResponse(
        statusCode: 403,
        requestOptions: request,
        response: Response(requestOptions: request, statusCode: 403),
      ),
    );
    await nextFrame(tester);
    expect(find.byType(CompanionScene), findsNothing);
    expect(find.bySemanticsLabel('摸摸星芽'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('今日建议尊重已推迟或暂停的小事，断网后可重试同一份目标草稿', (tester) async {
    final api = _GoalDraftApi()..adopted = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    expect(find.text('喝几口水'), findsNothing);
    expect(find.text('站起来伸个懒腰'), findsNothing);
    expect(find.text('看看天空'), findsOneWidget);
    final add = find.byKey(const Key('add-goal'));
    await tester.ensureVisible(add);
    await tester.tap(add);
    await nextFrame(tester);
    await tester.enterText(find.byType(TextFormField), '换好睡衣');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, '加入目标'));
    await nextFrame(tester);
    expect(find.text('换好睡衣'), findsOneWidget);
    await tester.tap(find.text('重试保存'));
    await nextFrame(tester);
    expect(api.requests, hasLength(2));
    expect(api.requests.last, api.requests.first);
    expect(api.spaces, ['a' * 32, 'a' * 32]);
    expect(api.requests.first['submission_id'], matches(r'^[0-9a-f]{32}$'));
    expect(find.byType(AlertDialog), findsNothing);
  });

  test('按天操作以展示日期和当前账号标记请求', () async {
    final seen = <RequestOptions>[];
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          seen.add(request);
          handler.resolve(
            Response(
              requestOptions: request,
              data: <String, dynamic>{},
              statusCode: 200,
            ),
          );
        },
      ),
    );
    var account = 19;
    final api = PersonalService(dio, owner: () => account);
    await api.postForDay('/journeys', '2026-11-24', {'place': 1});
    account = 27;
    await api.post('/goals', {'title': '喝水'});
    expect(seen.first.headers['X-Personal-Day'], '2026-11-24');
    expect(seen.first.extra['expectedUserId'], 19);
    expect(seen.first.data, {'place': 1});
    expect(seen.last.headers.containsKey('X-Personal-Day'), isFalse);
    expect(seen.last.extra['expectedUserId'], 27);
  });

  testWidgets('换号时关掉旧目标草稿，等待新首页期间隐藏旧账号进度', (tester) async {
    final accounts = _Account();
    final api = _PersonalApi()..adopted = true;
    final container = ProviderContainer(
      overrides: [
        personalServiceProvider.overrideWithValue(api),
        authServiceProvider.overrideWithValue(accounts),
      ],
    );
    addTearDown(container.dispose);
    final auth = container.read(authProvider.notifier);
    await auth.login('13800000001', '123456');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    final add = find.byKey(const Key('add-goal'));
    await tester.ensureVisible(add);
    await tester.tap(add);
    await nextFrame(tester);
    await tester.enterText(find.byType(TextFormField), '只属于第一个账号的目标');
    final next = Completer<Json>();
    api.pendingHome = next.future;
    accounts.id = 2;
    await auth.login('13800000002', '123456');
    await nextFrame(tester);
    expect(find.text('只属于第一个账号的目标'), findsNothing);
    expect(find.bySemanticsLabel('摸摸星芽'), findsNothing);
    expect(find.text('喝几口水'), findsNothing);
    next.complete({'adopted': false});
    await nextFrame(tester);
    expect(find.text('领养伙伴'), findsOneWidget);
    expect(api.calls, isNot(contains('/goals')));
  });

  testWidgets('小屏大字下目的地可取消，切换账号会关闭旧选择', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final accounts = _Account();
    final api = _PersonalApi()
      ..adopted = true
      ..done = true;
    final container = ProviderContainer(
      overrides: [
        personalServiceProvider.overrideWithValue(api),
        authServiceProvider.overrideWithValue(accounts),
      ],
    );
    addTearDown(container.dispose);
    final auth = container.read(authProvider.notifier);
    await auth.login('13800000001', '123456');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.7)),
            child: child!,
          ),
          home: const PersonalScreen(),
        ),
      ),
    );
    await nextFrame(tester);
    Future<void> press(String label) async {
      final target = find.text(label).last;
      await tester.ensureVisible(target);
      await tester.tap(target);
      await nextFrame(tester);
    }

    await press('一起出发');
    expect(find.text('雨后庭院'), findsOneWidget);
    expect(find.text('潮汐书屋'), findsOneWidget);
    expect(find.text('主题会员'), findsOneWidget);
    await press('取消');
    expect(find.text('今天去哪里？'), findsNothing);
    await press('一起出发');
    accounts.id = 2;
    await auth.login('13800000002', '123456');
    await nextFrame(tester);
    expect(find.text('今天去哪里？'), findsNothing);
    expect(api.calls, isNot(contains('/journeys')));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    '提醒设置保留时间选择与取消，也能直接关闭已有每日提醒',
    (tester) async {
      const channel = MethodChannel('pickstarpet/reminders');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final actions = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        actions.add(call.method);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      SharedPreferences.setMockInitialValues({'daily_1': 420});
      final container = ProviderContainer(
        overrides: [
          personalServiceProvider.overrideWithValue(
            _PersonalApi()..adopted = true,
          ),
          authServiceProvider.overrideWithValue(_Account()),
        ],
      );
      addTearDown(container.dispose);
      await container
          .read(authProvider.notifier)
          .login('13800000001', '123456');
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: PersonalScreen()),
        ),
      );
      await nextFrame(tester);
      Future<void> press(String label) async {
        final target = find.text(label).last;
        await tester.ensureVisible(target);
        await tester.tap(target);
        await nextFrame(tester);
      }

      await press('我的');
      await press('提醒设置');
      expect(find.text('开启归来提醒'), findsOneWidget);
      await press('系统通知设置');
      expect(actions, contains('openSettings'));
      expect(actions, isNot(contains('authorize')));
      await press('提醒设置');
      await press('更改提醒时间');
      expect(find.byType(TimePickerDialog), findsOneWidget);
      await press('取消');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt('daily_1'), 420);
      await press('提醒设置');
      await press('关闭每日提醒');
      expect(prefs.getInt('daily_1'), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets('打卡时服务端报告状态冲突会刷新今天的目标', (tester) async {
    tester.view.physicalSize = const Size(414, 896);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = _PersonalApi()
      ..adopted = true
      ..conflict = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    final target = find.byKey(const ValueKey('check-1'));
    await tester.ensureVisible(target);
    await tester.tap(target);
    await nextFrame(tester);
    expect(find.text('目标已由另一台设备完成'), findsOneWidget);
    expect(find.text('一起出发'), findsOneWidget);
    expect(api.calls.where((p) => p == '/goals/1/complete'), hasLength(1));
  });

  testWidgets('兑换时会员刚到期会更新商店，预览打开时也能同步另一台设备续费', (tester) async {
    final api = _ExpiringShop()..adopted = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    Future<void> tapLabel(String label) async {
      final target = find.text(label).last;
      await tester.ensureVisible(target);
      await tester.tap(target);
      await nextFrame(tester);
    }

    await tapLabel('商店');
    await tapLabel('水手帽');
    await tapLabel('用 12 颗星星兑换');
    expect(find.text('这件装扮需要主题会员'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await nextFrame(tester);
    await tapLabel('水手帽');
    expect(find.text('查看会员'), findsOneWidget);
    api.premium = true;
    await tester.pump(const Duration(minutes: 1));
    await nextFrame(tester);
    expect(find.text('用 12 颗星星兑换'), findsOneWidget);
  });

  for (final option in ['取消会员', '开通会员', '攒能量', '取消出发', '确认页改选会员地点', '断网重试']) {
    testWidgets('潮汐书屋预览在$option 后保留，确认才会出发', (tester) async {
      final api = _DestinationApi()
        ..done = option != '攒能量'
        ..premium = option == '攒能量' || option == '取消出发';
      final router = GoRouter(
        routes: [
          GoRoute(path: '/', builder: (_, _) => const PersonalScreen()),
          GoRoute(
            path: '/paywall',
            builder: (context, _) => Scaffold(
              body: TextButton(
                onPressed: () {
                  api.premium = option == '开通会员';
                  api.offline = option == '断网重试';
                  context.pop();
                },
                child: const Text('返回旅行'),
              ),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            personalServiceProvider.overrideWithValue(api),
            companionRoutineProvider(null).overrideWith(
              (_) async => const CompanionRoutine(reducedMotion: true),
            ),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await nextFrame(tester);

      Future<void> press(String label) async {
        final target = find.text(label).last;
        if (target.hitTestable().evaluate().isEmpty) {
          await tester.ensureVisible(target);
        }
        await tester.tap(target);
        await nextFrame(tester);
      }

      await press('商店');
      await press('旅行');
      final fromConfirmation = option == '确认页改选会员地点';
      if (fromConfirmation) await press('确认旅行地点');
      await press('潮汐书屋');
      if (!api.premium) {
        if (!fromConfirmation) await press('查看会员');
        await press('返回旅行');
        await nextFrame(tester);
        if (api.offline) {
          expect(find.text('查看会员'), findsNothing);
          api.offline = false;
          await press('重新加载');
          await nextFrame(tester);
        }
        expect(find.textContaining('翻开海边书屋'), findsOneWidget);
        expect(api.destinations, isEmpty);
        if (!api.premium) {
          expect(find.text('查看会员'), findsOneWidget);
          return;
        }
      }
      if (option == '攒能量') {
        await press('去今天攒能量');
        final check = find.byKey(const ValueKey('check-1'));
        await tester.ensureVisible(check);
        await tester.tap(check);
        await nextFrame(tester);
        await press('一起出发');
      } else {
        await press('确认旅行地点');
      }
      expect(api.destinations, isEmpty);
      expect(find.text('已选地点'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('潮汐书屋').last).dy,
        lessThan(tester.getTopLeft(find.text('雨后庭院').last).dy),
      );
      if (option == '取消出发') {
        await press('取消');
        expect(find.textContaining('翻开海边书屋'), findsOneWidget);
        expect(api.destinations, isEmpty);
      } else {
        await press('潮汐书屋');
        expect(api.destinations, [1]);
      }
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('在小铺一次兑换并摆放，回首页就能看到同一件家具', (tester) async {
    final api = _FittingRoomShop()..adopted = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          personalServiceProvider.overrideWithValue(api),
          companionRoutineProvider(null).overrideWith(
            (_) async => const CompanionRoutine(interactions: true),
          ),
        ],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    final events = captureFeedback(tester);
    Future<void> tap(String label) async {
      final target = find.text(label).last;
      await tester.ensureVisible(target);
      await tester.tap(target);
      await nextFrame(tester);
    }

    await tap('商店');
    await tap('家具');
    await tap('陶土茶杯');
    expect(events, isNot(contains('place')));
    await tap('用 6 颗星星兑换并摆放');
    expect(events.where((e) => e == 'place'), hasLength(1));
    expect(api.calls, contains('first-companion/redeem/cup?wear=true'));
    expect(find.text('「陶土茶杯」已摆放'), findsOneWidget);
    await tap('去背包');
    expect(find.text('陶土茶杯'), findsOneWidget);
    expect(find.text('已摆放'), findsOneWidget);
    await tap('去商店');
    expect(find.text('陶土茶杯'), findsOneWidget);
    expect(find.text('去背包'), findsOneWidget);
    expect(api.calls.where((path) => path.contains('/redeem')), hasLength(1));
    await tap('今天');
    expect(
      tester
          .widget<CompanionScene>(find.byType(CompanionScene))
          .furniture['desk'],
      ('cup', '陶土茶杯'),
    );
  });

  testWidgets('打卡成功后等待新首页时旧按钮不能重复提交', (tester) async {
    tester.view.physicalSize = const Size(414, 896);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = _PersonalApi()..adopted = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    final pending = Completer<Json>();
    api.pendingHome = pending.future;
    final goal = find.byKey(const ValueKey('check-1'));
    await tester.tap(goal);
    await nextFrame(tester);
    await tester.tap(goal, warnIfMissed: false);
    await nextFrame(tester);
    expect(api.calls.where((v) => v == '/goals/1/complete'), hasLength(1));
    api.pendingHome = null;
    pending.complete(await api.home());
    await nextFrame(tester);
    expect(find.text('一起出发'), findsOneWidget);
  });

  testWidgets('减少动态效果时角色静止，放大对白留在场景下方', (tester) async {
    const memory = '我还记得你说过的话。下次我们再一起去看雨后的庭院。';
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            disableAnimations: true,
            textScaler: TextScaler.linear(2),
          ),
          child: const Scaffold(
            body: SingleChildScrollView(
              child: CompanionScene(name: '星芽', message: memory),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final art = find.descendant(
      of: find.byType(CompanionScene),
      matching: find.byType(CompanionBackdrop),
    );
    expect(
      tester.getBottomLeft(art).dy,
      lessThan(tester.getTopLeft(find.text(memory)).dy),
    );
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('领养时可以取消或跳过第一件小事', (tester) async {
    final api = _PersonalApi();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    Future<void> press(String label) async {
      final target = find.text(label).last;
      await tester.ensureVisible(target);
      await tester.tap(target);
      await nextFrame(tester);
    }

    await press('领养伙伴');
    await press('取消');
    expect(api.adoptionRequest, isNull);
    await press('领养伙伴');
    await press('喝几口水');
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isFalse,
    );
    await press('喝几口水');
    await press('确定');
    expect(api.adoptionRequest, {'name': '星芽'});
    expect(find.bySemanticsLabel('完成目标，喝几口水'), findsNothing);
  });

  testWidgets('领养确认超时后可以保留名字和第一件小事原样重试', (tester) async {
    final api = _AdoptionReceiptApi();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    Future<void> press(String label) async {
      final target = find.text(label).last;
      await tester.ensureVisible(target);
      await tester.tap(target);
      await nextFrame(tester);
    }

    await press('领养伙伴');
    await tester.enterText(find.byType(TextFormField), '团团');
    await press('喝几口水');
    await press('每天重复');
    await press('确定');
    expect(find.text('团团'), findsOneWidget);
    expect(api.submitted.single, {
      'name': '团团',
      'first_goal': {'title': '喝几口水', 'weekdays': '1234567'},
    });
    await press('重试领养');
    expect(api.submitted.last, api.submitted.first);
    expect(api.submitted, hasLength(2));
    expect(find.bySemanticsLabel('完成目标，喝几口水'), findsOneWidget);
  });

  testWidgets('领养响应超时后返回首页会读取已生效的领养', (tester) async {
    final api = _AdoptionReceiptApi();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    await tester.ensureVisible(find.text('领养伙伴'));
    await tester.tap(find.text('领养伙伴'));
    await nextFrame(tester);
    await tester.tap(find.text('确定'));
    await nextFrame(tester);
    api.adopted = true;
    await tester.tap(find.text('返回首页'));
    await nextFrame(tester);
    expect(api.submitted, hasLength(1));
    expect(find.bySemanticsLabel('摸摸星芽'), findsOneWidget);
  });

  testWidgets('领养前今天和我的各有独立入口', (tester) async {
    final api = _PersonalApi();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    expect(find.byKey(const ValueKey('tab-today')), findsOneWidget);
    expect(find.byKey(const ValueKey('tab-me')), findsOneWidget);
    for (final key in ['shop', 'friends', 'bag', 'rewards']) {
      expect(find.byKey(ValueKey('tab-$key')), findsNothing);
    }
    expect(find.text('领养伙伴'), findsOneWidget);
    await tester.tap(find.text('我的').last);
    await nextFrame(tester);
    expect(find.text('领养伙伴'), findsNothing);
    final loads = api.homeLoads;
    await tester.tap(find.text('家庭'));
    await nextFrame(tester);
    await tester.tap(find.text('取消'));
    await nextFrame(tester);
    expect(api.calls, isNot(contains('/family')));
    expect(api.homeLoads, loads);
  });

  testWidgets('小屏大字可以读出能量并完成小事', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final api = _PersonalApi()..adopted = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: const PersonalScreen(),
        ),
      ),
    );
    await nextFrame(tester);
    await tester.ensureVisible(find.text('0 / 1'));
    await nextFrame(tester);
    expect(find.bySemanticsLabel('出发能量，已完成 0 件，需要 1 件'), findsOneWidget);
    final goal = find.byKey(const ValueKey('check-1'));
    await tester.ensureVisible(goal);
    await tester.tap(goal);
    await nextFrame(tester);
    expect(api.calls, contains('/goals/1/complete'));
    expect(find.text('一起出发'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('已登录用户看到领养页算一次访问，后台停留不刷新', (tester) async {
    final api = _PersonalApi();
    final container = ProviderContainer(
      overrides: [
        personalServiceProvider.overrideWithValue(api),
        authServiceProvider.overrideWithValue(_Account()),
      ],
    );
    addTearDown(container.dispose);
    final auth = container.read(authProvider.notifier);
    await auth.login('13800000001', '123456');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    expect(find.text('领养伙伴'), findsOneWidget);
    expect(api.calls.where((p) => p == '/visits'), hasLength(1));
    final loads = api.homeLoads;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(minutes: 2));
    expect(api.homeLoads, loads);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await nextFrame(tester);
    expect(api.homeLoads, greaterThan(loads));
    expect(api.calls.where((p) => p == '/visits'), hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  for (final step in ['停留', '切换标签再切回', '退出旅行手记', '等待短信时离开']) {
    testWidgets('私密心情验证绑定发起页面 · $step', (tester) async {
      final api = _ProfileApi()..adopted = true;
      final account = _Account();
      if (step == '等待短信时离开') account.sending = Completer<void>();
      final container = ProviderContainer(
        overrides: [
          personalServiceProvider.overrideWithValue(api),
          authServiceProvider.overrideWithValue(account),
        ],
      );
      addTearDown(container.dispose);
      await container
          .read(authProvider.notifier)
          .login('13800000001', '123456');
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: PersonalScreen(openMine: true)),
        ),
      );
      await nextFrame(tester);
      Future<void> press(String label) async {
        final target = find.text(label);
        await tester.ensureVisible(target);
        await tester.tap(target);
        await nextFrame(tester);
      }

      final travel = step == '退出旅行手记';
      if (travel) await press('旅行手记');
      await press(travel ? '我的心情' : '私密心情');
      await press('确定');
      if (account.sending == null) {
        await tester.enterText(find.byType(TextFormField), '123456');
        await press('确定');
        expect(api.calls, contains('/verify'));
      }
      if (travel) {
        await tester.pageBack();
        await nextFrame(tester);
      } else if (step != '停留') {
        await press('今天');
        await press('我的');
      }
      await tester.pump(const Duration(seconds: 5));
      account.sending?.complete();
      api.verification.complete('proof');
      await nextFrame(tester);
      await nextFrame(tester);
      expect(find.text('输入短信验证码'), findsNothing);
      expect(
        find.byType(PrivateJournal),
        step == '停留' ? findsOneWidget : findsNothing,
      );
      expect(find.text('给自己的话'), step == '停留' ? findsOneWidget : findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('验证响应迟到时不能在用户回到前台后自动打开心情手记', (tester) async {
    final api = _PersonalApi()..adopted = true;
    final container = ProviderContainer(
      overrides: [
        personalServiceProvider.overrideWithValue(api),
        authServiceProvider.overrideWithValue(_Account()),
      ],
    );
    addTearDown(container.dispose);
    await container.read(authProvider.notifier).login('13800000001', '123456');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    await tester.tap(find.text('我的'));
    await nextFrame(tester);
    await tester.tap(find.text('旅行手记'));
    await nextFrame(tester);
    await tester.tap(find.text('我的心情'));
    await nextFrame(tester);
    await tester.tap(find.text('确定'));
    await nextFrame(tester);
    await tester.enterText(find.byType(TextFormField), '123456');
    await tester.tap(find.text('确定'));
    await nextFrame(tester);
    expect(api.calls, contains('/verify'));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    api.verification.complete('proof');
    await nextFrame(tester);
    expect(find.text('给自己的话'), findsNothing);
    expect(find.text('验证身份后打开'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('手机切到后台时，心情手记和打开的编辑弹窗一起收起', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(_PersonalApi())],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                child: const Text('查看'),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    settings: const RouteSettings(name: 'privateJournal'),
                    builder: (_) => const PrivateJournal(
                      proof: 'fixture',
                      companionId: 'original',
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('查看'));
    await tester.pumpAndSettle();
    expect(find.text('给自己的话'), findsOneWidget);
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    expect(find.text('此刻感觉如何？'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('查看'), findsOneWidget);
    expect(find.text('给自己的话'), findsNothing);
    expect(find.text('此刻感觉如何？'), findsNothing);
  });

  for (final add in [true, false]) {
    testWidgets('故事读取缓慢时可${add ? "新增" : "查看"}小事，迟到的故事不会盖住弹窗', (tester) async {
      final api = _OvernightApi()..reading = Completer<Json>();
      await openToday(tester, api);
      final story = find.text('昨天的故事回来了');
      await tester.tap(story);
      await nextFrame(tester);
      await tester.tap(story);
      await nextFrame(tester);
      expect(api.calls.where((p) => p.endsWith('/read')), hasLength(1));
      final button = add
          ? find.byKey(const Key('add-goal'))
          : find.text('喝几口水');
      await tester.ensureVisible(button);
      await tester.tap(button);
      await nextFrame(tester);
      final action = find.text(add ? '取消' : '关闭');
      expect(action, findsOneWidget);
      api.reading!.complete(api.trip);
      await nextFrame(tester);
      expect(find.text('透明的叶子'), findsNothing);
      expect(action, findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final option in ['摆放', '只收藏', '替换', '失败']) {
    testWidgets('回应后在手记内安放纪念品，$option 不重复结算', (tester) async {
      final api = _KeepsakeApi()
        ..previous = option == '替换'
        ..fail = option == '失败';
      await openToday(tester, api);
      Future<void> press(String label) async {
        final target = find.text(label).last;
        if (target.hitTestable().evaluate().isEmpty) {
          await tester.ensureVisible(target);
        }
        await tester.tap(target);
        await nextFrame(tester);
      }

      await press('昨天的故事回来了');
      expect(find.text('摆到窗边'), findsNothing);
      await press('夹进书里');
      expect(find.text('摆到窗边'), findsOneWidget);
      if (option == '替换') expect(find.textContaining('口袋里的种子'), findsOneWidget);
      await press(option == '只收藏' ? '先收进背包' : '摆到窗边');
      if (api.fail) {
        expect(find.textContaining('已经收进背包'), findsOneWidget);
        await press('合上手记');
      }
      expect(api.calls.where((s) => s.endsWith('/respond')), hasLength(1));
      expect(api.calls.where((s) => s.startsWith('/equip')), [
        if (option != '只收藏')
          '/equip/find_0?expected_keepsake=${api.previous ? 'find_1' : ''}',
      ]);
      await nextFrame(tester);
      expect(find.text('摆到窗边'), findsNothing);
      expect(
        find.byType(CompanionScene),
        findsOneWidget,
        reason: tester
            .widgetList<Text>(find.byType(Text))
            .map((e) => e.data)
            .join(' / '),
      );
      final room = tester.widget<CompanionScene>(find.byType(CompanionScene));
      final placed = option == '摆放' || option == '替换';
      expect(room.furniture['keepsake']?.$1, placed ? 'find_0' : isNull);
      if (placed) {
        expect(room.place, 'room');
        expect(find.textContaining('我把它夹在那一页了。'), findsOneWidget);
        expect(find.byKey(const ValueKey('new-keepsake')), findsOneWidget);
        await tester.pump(const Duration(seconds: 8));
        await nextFrame(tester);
        expect(find.byKey(const ValueKey('new-keepsake')), findsNothing);
        await press('商店');
        await press('今天');
        expect(find.textContaining('我把它夹在那一页了。'), findsNothing);
      }
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    });
  }

  for (final nextTrip in [false, true]) {
    testWidgets('跨夜的故事单独可读，保留今天的进度或新旅行 ($nextTrip)', (tester) async {
      final api = _OvernightApi()..newTrip = nextTrip;
      await openToday(tester, api);
      final current = find.text(nextTrip ? '正在去潮汐书屋' : '再做 1 件小事就能出发');
      expect(current, findsOneWidget);
      final link = find.text('昨天的故事回来了');
      await tester.tap(link);
      await nextFrame(tester);
      expect(api.calls, contains('/journeys/7/read'));
      expect(api.calls, isNot(contains('/journeys/8/read')));
      expect(find.text('透明的叶子'), findsOneWidget);
      await tester.tap(find.text('夹进书里'));
      await nextFrame(tester);
      await tester.tap(find.text('合上手记'));
      await nextFrame(tester);
      expect(api.calls, contains('/journeys/7/respond'));
      expect(current, findsOneWidget);
      expect(link, findsNothing);
    });
  }

  for (final editing in [true, false]) {
    testWidgets('点击归来提醒不盖住${editing ? "草稿" : "旅行手记"}，返回后打开指定故事一次', (
      tester,
    ) async {
      const channel = MethodChannel('pickstarpet/reminders');
      final messenger = tester.binding.defaultBinaryMessenger;
      String? link;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'takeArrival') return null;
        final code = link;
        link = null;
        return code;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      SharedPreferences.setMockInitialValues({
        'arrival_target_1': [
          'delayed',
          'space-1',
          '7',
          DateTime.parse(
            _OvernightApi.returned,
          ).millisecondsSinceEpoch.toString(),
        ],
      });
      final api = _OvernightApi()..newTrip = true;
      final container = ProviderContainer(
        overrides: [
          personalServiceProvider.overrideWithValue(api),
          authServiceProvider.overrideWithValue(_Account()),
        ],
      );
      addTearDown(container.dispose);
      await container
          .read(authProvider.notifier)
          .login('13800000001', '123456');
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(home: PersonalScreen(openMine: !editing)),
        ),
      );
      await nextFrame(tester);
      if (editing) {
        final more = find.text('想再做一点');
        await tester.ensureVisible(more);
        await tester.tap(more);
        await nextFrame(tester);
      }
      final target = editing
          ? find.byKey(const Key('add-goal'))
          : find.text('旅行手记');
      await tester.ensureVisible(target);
      await tester.tap(target);
      await nextFrame(tester);
      link = 'delayed';
      container.read(arrivalRequestProvider(1).notifier).state++;
      await nextFrame(tester);
      await nextFrame(tester);
      expect(link, 'delayed');
      expect(api.calls.where((p) => p.endsWith('/read')), isEmpty);
      if (editing) {
        await tester.tap(find.text('取消'));
      } else {
        await tester.pageBack();
      }
      await nextFrame(tester);
      await nextFrame(tester);
      await nextFrame(tester);
      expect(link, isNull);
      expect(api.calls.where((p) => p.endsWith('/read')), ['/journeys/7/read']);
      expect(find.text('透明的叶子'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final target in [
    'same',
    'different user',
    'new companion',
    'stale trip',
  ]) {
    testWidgets('归来提醒仅打开同一账号和伙伴的指定故事 ($target)', (tester) async {
      const channel = MethodChannel('pickstarpet/reminders');
      final messenger = tester.binding.defaultBinaryMessenger;
      String? link = 'local-code';
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'takeArrival') return null;
        final value = link;
        link = null;
        return value;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      SharedPreferences.setMockInitialValues({
        'arrival_target_${target == "different user" ? 2 : 1}': [
          'local-code',
          'space-1',
          target == 'stale trip' ? '66' : '7',
          DateTime.parse(
            _OvernightApi.returned,
          ).millisecondsSinceEpoch.toString(),
        ],
      });
      final api = _OvernightApi()..newTrip = true;
      if (target == 'new companion') api.companion = 'other-space';
      final container = ProviderContainer(
        overrides: [
          personalServiceProvider.overrideWithValue(api),
          authServiceProvider.overrideWithValue(_Account()),
        ],
      );
      addTearDown(container.dispose);
      await container
          .read(authProvider.notifier)
          .login('13800000001', '123456');
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: PersonalScreen()),
        ),
      );
      await nextFrame(tester);
      await nextFrame(tester);
      expect(api.calls.contains('/journeys/7/read'), target == 'same');
      expect(api.calls, isNot(contains('/journeys/8/read')));
      expect(api.calls, isNot(contains('/journeys/7/respond')));
      expect(link, isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('昨天仍在旅行时可以给今天选轻松日', (tester) async {
    final api = _PersonalApi()
      ..adopted = true
      ..overnight = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    final gentle = find.text('今天轻松一点');
    await tester.ensureVisible(gentle);
    await nextFrame(tester);
    await tester.tap(gentle);
    await nextFrame(tester);
    await tester.tap(find.text('确定'));
    await nextFrame(tester);
    expect(api.calls, contains('/gentle'));
    expect(find.text('一起出发'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('tab-bag')));
    await nextFrame(tester);
    await tester.tap(find.text('看装扮'));
    await nextFrame(tester);
    expect(
      tester.widget<CompanionScene>(find.byType(CompanionScene)).away,
      isFalse,
    );
  });

  for (final history in [true, false]) {
    testWidgets('${history ? "历史" : "旅行"}翻页再回来，可在旧请求结束前重新点开同一篇', (
      tester,
    ) async {
      final api = _DelayedArchive()
        ..adopted = true
        ..older = true;
      await openToday(tester, api);
      Future<void> press(String label) async {
        final target = find.text(label);
        await tester.ensureVisible(target);
        await tester.tap(target);
        await nextFrame(tester);
      }

      if (history) {
        await tester.tap(find.byTooltip('自我照顾'));
        await nextFrame(tester);
        await press('历史与回顾');
      } else {
        await press('我的');
        await press('旅行手记');
        await press('更早的旅行');
      }
      await press('旧日的种子');
      expect(api.reads, 1);
      await press(history ? '前一天' : '下一页');
      await press(history ? '后一天' : '上一页');
      await press('旧日的种子');
      api.pending.complete({...api.archived, 'title': '旧响应'});
      await nextFrame(tester);
      expect(api.reads, 2);
      expect(find.text('夹进书里'), findsOneWidget);
      expect(find.text('旧响应'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('翻看更早的旅行，关掉未回应的故事也会标记已读', (tester) async {
    final api = _PersonalApi()
      ..adopted = true
      ..older = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    await tester.tap(find.text('我的'));
    await nextFrame(tester);
    await tester.tap(find.text('旅行手记'));
    await nextFrame(tester);
    await tester.tap(find.text('更早的旅行'));
    await nextFrame(tester);
    await tester.tap(find.text('旧日的种子'));
    await nextFrame(tester);
    await tester.binding.handlePopRoute();
    await nextFrame(tester);
    expect(find.byTooltip('已读'), findsOneWidget);
    expect(api.calls, isNot(contains('/journeys/6/respond')));
  });

  testWidgets('另一台设备先回应时，在同一篇故事读到已确认的对话', (tester) async {
    final api = _AnsweredOnAnotherDevice()
      ..adopted = true
      ..older = true;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: const MaterialApp(home: PersonalScreen()),
      ),
    );
    await nextFrame(tester);
    await tester.tap(find.text('我的'));
    await nextFrame(tester);
    await tester.tap(find.text('旅行手记'));
    await nextFrame(tester);
    await tester.tap(find.text('透明的叶子'));
    await nextFrame(tester);
    await tester.tap(find.text('对着窗看'));
    await nextFrame(tester);
    expect(find.text('你说：夹进书里'), findsOneWidget);
    expect(find.text('我把它夹在那一页了。'), findsOneWidget);
    expect(find.textContaining('收下了'), findsNothing);
    expect(find.text('合上手记'), findsOneWidget);
  });

  testWidgets('领养、完成小事、出发并将发现收进手记', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(414, 896);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final loader = FontLoader('PickStarPetFont')
      ..addFont(rootBundle.load('assets/fonts/TsangerShuYuanW03.ttf'));
    await tester.runAsync(loader.load);
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await tester.runAsync(icons.load);
    final api = _PersonalApi();
    final boundary = GlobalKey();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [personalServiceProvider.overrideWithValue(api)],
        child: RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(
              fontFamily: 'PickStarPetFont',
              colorScheme: ColorScheme.fromSeed(seedColor: Colors.orange),
            ),
            home: const PersonalScreen(),
          ),
        ),
      ),
    );
    Future<void> frame() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();
    }

    Future<void> press(String label) async {
      final destination = find.widgetWithText(NavigationDestination, label);
      final filter = find.widgetWithText(FilterChip, label);
      final target = destination.evaluate().isNotEmpty
          ? destination
          : filter.evaluate().isNotEmpty
          ? filter
          : find.text(label).last;
      await tester.ensureVisible(target);
      await tester.tap(target);
      await frame();
    }

    await frame();
    await press('领养伙伴');
    await press('喝几口水');
    await press('每天重复');
    await press('确定');
    expect(api.adoptionRequest, {
      'name': '星芽',
      'first_goal': {'title': '喝几口水', 'weekdays': '1234567'},
    });
    expect(find.text('喝几口水'), findsOneWidget);
    if (const bool.fromEnvironment('EXPORT_PERSONAL_PREVIEW')) {
      await tester.runAsync(() async {
        final layer =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final img = await layer.toImage(pixelRatio: 3);
        final png = await img.toByteData(format: ui.ImageByteFormat.png);
        await File(
          '../website/assets/personal-home.png',
        ).writeAsBytes(png!.buffer.asUint8List());
        img.dispose();
      });
    }
    await tester.tap(find.byKey(const ValueKey('check-1')));
    await frame();
    await press('一起出发');
    await press('雨后庭院');
    expect(
      tester
          .widgetList<Piglet>(find.byType(Piglet))
          .any((p) => p.action == PigletAction.reunion && p.actionId != null),
      isTrue,
    );
    await press('夹进书里');
    expect(find.text('我把它夹在那一页了。'), findsOneWidget);
    await press('合上手记');
    expect(
      api.calls,
      containsAllInOrder([
        '/adopt',
        '/goals/1/complete',
        '/journeys',
        '/journeys/7/read',
        '/journeys/7/respond',
      ]),
    );
    await press('我的');
    await press('旅行手记');
    expect(find.text('透明的叶子'), findsOneWidget);
    expect(find.text('验证身份后打开'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await frame();
    await frame();
    expect(find.text('验证身份后打开'), findsNothing);
    await press('背包');
    await press('纪念品');
    await press('透明的叶子');
    await press('重温发现它的故事');
    expect(find.textContaining('你说：夹进书里'), findsOneWidget);
    expect(find.text('我把它夹在那一页了。'), findsOneWidget);
    await press('合上手记');
    await frame();
    await tester.tap(find.byKey(const ValueKey('tab-me')));
    await frame();
    expect(find.text('旅行手记'), findsOneWidget);
    await press('管理目标');
    expect(find.text('每天'), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('管理喝几口水'));
    await tester.tap(find.byTooltip('管理喝几口水'));
    await frame();
    await press('编辑目标');
    await tester.enterText(find.byType(TextFormField), '喝温水');
    final weekly = find.widgetWithText(ChoiceChip, '选择星期');
    await tester.ensureVisible(weekly);
    await tester.tap(weekly);
    await frame();
    await press('二');
    await press('四');
    await press('保存修改');
    expect(api.calls, contains('edit/1'));
    expect(find.text('喝温水'), findsOneWidget);
    expect(find.text('每周一、三、五'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
