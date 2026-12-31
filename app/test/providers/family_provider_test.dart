import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flame_riverpod/flame_riverpod.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickstarpet/core/api_client.dart';
import 'package:pickstarpet/core/auth_session_bus.dart';
import 'package:pickstarpet/models/user.dart';
import 'package:pickstarpet/providers/auth_provider.dart';
import 'package:pickstarpet/providers/family_creation_provider.dart';
import 'package:pickstarpet/providers/family_provider.dart' as family_provider;
import 'package:pickstarpet/providers/subscription_provider.dart';
import 'package:pickstarpet/screens/family/family_screen.dart';
import 'package:pickstarpet/screens/home/game/home_scene_game.dart';
import 'package:pickstarpet/screens/home/home_scene_screen.dart';
import 'package:pickstarpet/services/apple_sign_in_service.dart';
import 'package:pickstarpet/services/auth_service.dart';
import 'package:pickstarpet/services/family_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FailingCompletionStorage extends Fake implements SharedPreferences {
  String? cached;
  String? persisted;
  bool allowWrites = false;
  bool throwOnWrite = false;
  bool failRemoval = false;
  bool throwOnRemoval = false;

  @override
  String? getString(String key) => cached;

  @override
  Future<bool> setString(String key, String value) async {
    cached = value;
    if (throwOnWrite) throw StateError('storage unavailable');
    if (allowWrites) persisted = value;
    return allowWrites;
  }

  @override
  Future<bool> remove(String key) async {
    cached = null;
    if (throwOnRemoval) throw StateError('sensitive key $key');
    if (failRemoval) return false;
    persisted = null;
    return true;
  }
}

void main() {
  const pet = {
    'id': 24,
    'owner_id': 1,
    'family_id': 99,
    'pet_type': 'cat',
    'name': '团团',
    'level': 2,
    'experience': 101,
  };
  const members = [
    {'id': 1, 'nickname': '家长', 'pet_id': 24},
  ];

  const taskDraft = (title: '浇花', points: 12);
  const memberDraft = (nickname: '小松', petType: 'dog', petName: '松果');
  Future<ProviderContainer> replayContainer() async {
    final container = _container(
      _FakeFamilyService(
        memberResponse: {},
        familyResult: const FamilyLoadResult(
          familyName: '家',
          memberMaps: [],
          petMaps: [],
          supportsCreationReplay: true,
        ),
      ),
    );
    await container.read(family_provider.familyProvider.notifier).loadFamily();
    return container;
  }

  Future<String> timeout(FamilyCreations session, Record details) async {
    late final String first;
    await expectLater(
      session.draft().submit(
        details: details,
        choose: () async => fail('首次提交不需要选择'),
        write: (id) async {
          first = id;
          throw DioException.receiveTimeout(
            requestOptions: RequestOptions(),
            timeout: const Duration(seconds: 5),
          );
        },
      ),
      throwsA(isA<DioException>()),
    );
    return first;
  }

  for (final firstFlag in <Object?>[null, false, 1, 'true', true]) {
    test(
      '首次能力 $firstFlag (${firstFlag.runtimeType}) 与当前能力必须都为真，改稿和继续选择不能绕过核对',
      () async {
        final api = _FakeApiClient();
        Object? flag = firstFlag;
        api.dio.interceptors.clear();
        api.dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (r, h) {
              h.resolve(
                Response(
                  requestOptions: r,
                  data: {
                    'name': '家庭',
                    'members': [],
                    'pets': [],
                    'supports_creation_replay': ?flag,
                  },
                ),
              );
            },
          ),
        );
        final container = _container(FamilyService(api));
        final family = container.read(family_provider.familyProvider.notifier);
        await family.loadFamily();
        final session = container.read(familyCreationProvider);
        final first = session.draft();
        final failed = Completer<void>();
        var writes = 0;
        final pending = first.submit(
          details: taskDraft,
          choose: () async => fail('首次无需选择'),
          write: (id) {
            writes++;
            return failed.future;
          },
        );
        flag = firstFlag != true;
        await family.loadFamily();
        failed.completeError(DioException(requestOptions: RequestOptions()));
        await expectLater(pending, throwsA(isA<DioException>()));

        Future<bool> submit(FamilyCreationDraft draft, Record details) =>
            draft.submit(
              details: details,
              choose: () async => FamilyCreationChoice.resume,
              write: (_) async {
                writes++;
              },
            );
        expect(await submit(first, taskDraft), isFalse);
        expect(await submit(first, (title: '浇花', points: 15)), isFalse);
        expect(await submit(session.draft(), taskDraft), isFalse);
        expect(writes, 1);
      },
    );
  }

  for (final order in ['先成功', '先超时', '均明确拒绝']) {
    test('创建并发回执$order时，晚到的结果不得恢复已解决的编号', () async {
      final container = await replayContainer();
      final session = container.read(familyCreationProvider);
      final ids = <String>[];
      final attempts = [Completer<void>(), Completer<void>()];
      Future<bool> send(int index) => session.draft().submit(
        details: taskDraft,
        choose: () async => FamilyCreationChoice.resume,
        write: (id) {
          ids.add(id);
          return attempts[index].future;
        },
      );
      final first = send(0);
      final second = send(1);
      await Future<void>.delayed(Duration.zero);
      expect(ids, hasLength(2));
      expect(ids.first, ids.last, reason: '发包前必须登记，原请求仍在途中');
      final request = RequestOptions();
      if (order == '均明确拒绝') {
        for (final (i, result) in [first, second].indexed) {
          final refused = expectLater(result, throwsA(isA<DioException>()));
          attempts[i].completeError(
            DioException(
              requestOptions: request,
              response: Response(requestOptions: request, statusCode: 422),
            ),
          );
          await refused;
        }
      } else {
        if (order == '先成功') {
          attempts[1].complete();
          expect(await second, isTrue);
        }
        final late = order == '先超时'
            ? expectLater(first, throwsA(isA<DioException>()))
            : expectLater(first, completion(isTrue));
        attempts[0].completeError(
          DioException.receiveTimeout(
            requestOptions: request,
            timeout: const Duration(seconds: 3),
          ),
        );
        await late;
        if (order == '先超时') {
          attempts[1].complete();
          expect(await second, isTrue);
        }
      }
      await session.draft().submit(
        details: taskDraft,
        choose: () async => fail('已收到回执或均已明确拒绝，无需再问'),
        write: (id) async => expect(ids, isNot(contains(id))),
      );
    });
  }

  test('成员回执已确认但列表仍在同步，即使曾超时也应只复用至同步完成', () async {
    final session = (await replayContainer()).read(familyCreationProvider);
    final firstId = await timeout(session, memberDraft);
    final refresh = Completer<void>();
    final draft = session.draft();
    final pending = draft.submit(
      details: memberDraft,
      choose: () async => FamilyCreationChoice.resume,
      write: (id) async {
        expect(id, firstId);
        expect(draft.memberCreated(2), isTrue);
        await refresh.future;
      },
    );
    await Future<void>.delayed(Duration.zero);
    expect(draft.unconfirmed, isFalse);
    final reopened = session.draft();
    expect(
      await reopened.submit(
        details: memberDraft,
        choose: () async {
          expect(reopened.previousConfirmed, isTrue);
          return FamilyCreationChoice.resume;
        },
        write: (_) async => fail('刷新中不能再写入'),
      ),
      isTrue,
    );
    expect(reopened.createdMemberId, 2);
    refresh.complete();
    expect(await pending, isTrue);
    expect(
      await session.draft().submit(
        details: memberDraft,
        choose: () async => fail('同步完成后，主动另建无需再问'),
        write: (id) async => expect(id, isNot(firstId)),
      ),
      isTrue,
    );
  });

  test('家庭创建按完整内容区分待确认的请求，刷新用户资料不会丢失记录', () async {
    final container = await replayContainer();
    final original = container.read(familyCreationProvider);
    final task = await timeout(original, taskDraft);
    final member = await timeout(original, memberDraft);
    await container.read(authProvider.notifier).refreshUser();
    final session = container.read(familyCreationProvider);
    for (final other in <Record>[
      (title: '浇花', points: 13),
      (title: '喂鱼', points: 12),
      (nickname: '小松', petType: 'dog', petName: '松子'),
      (nickname: '小松', petType: 'cat', petName: '松果'),
      (nickname: '小雨', petType: 'dog', petName: '松果'),
    ]) {
      expect(
        await session.draft().submit(
          details: other,
          choose: () async => fail('不同草稿不能被拦截'),
          write: (id) async => expect([task, member], isNot(contains(id))),
        ),
        isTrue,
      );
    }
    for (final (details, first) in <(Record, String)>[
      (taskDraft, task),
      (memberDraft, member),
    ]) {
      expect(
        await session.draft().submit(
          details: details,
          choose: () async => FamilyCreationChoice.resume,
          write: (id) async => expect(id, first),
        ),
        isTrue,
      );
    }
  });

  test('家庭创建遇到冲突保留旧请求，另建的回复不会清除原编号', () async {
    final container = await replayContainer();
    final session = container.read(familyCreationProvider);
    final original = await timeout(session, taskDraft);
    final another = session.draft();
    late final String second;
    await expectLater(
      another.submit(
        details: taskDraft,
        choose: () async => FamilyCreationChoice.another,
        write: (id) async {
          second = id;
          expect(id, isNot(original));
          final request = RequestOptions();
          throw DioException(
            requestOptions: request,
            response: Response(requestOptions: request, statusCode: 409),
          );
        },
      ),
      throwsA(isA<DioException>()),
    );
    expect(
      await another.submit(
        details: taskDraft,
        choose: () async => fail('原弹窗重试不需要再次选择'),
        write: (id) async => expect(id, second),
      ),
      isTrue,
    );
    expect(
      await session.draft().submit(
        details: taskDraft,
        choose: () async => FamilyCreationChoice.resume,
        write: (id) async => expect(id, original),
      ),
      isTrue,
    );
  });

  for (final change in ['切换账号', '切换家庭', '退出后重新登录']) {
    test('家庭创建在$change时清除旧编号，未结束的选择也无法写入', () async {
      final container = _container(FamilyService(_FakeApiClient()));
      await Future<void>.delayed(Duration.zero);
      final session = container.read(familyCreationProvider);
      final first = await timeout(session, taskDraft);
      final choice = Completer<FamilyCreationChoice?>();
      final pending = session.draft().submit(
        details: taskDraft,
        choose: () => choice.future,
        write: (_) async => fail('旧的确认窗口不能写入'),
      );
      final auth = container.read(authProvider.notifier) as _FakeAuthNotifier;
      if (change == '退出后重新登录') {
        await auth.logout();
      } else {
        auth.switchTo(change == '切换账号' ? 2 : 1, change == '切换家庭' ? 91 : 99);
      }
      auth.switchTo(1, 99);
      choice.complete(FamilyCreationChoice.resume);
      expect(await pending, isFalse);
      expect(
        await container
            .read(familyCreationProvider)
            .draft()
            .submit(
              details: taskDraft,
              choose: () async => fail('新会话不能沿用旧的编号'),
              write: (id) async => expect(id, isNot(first)),
            ),
        isTrue,
      );
    });
  }

  for (final switchAccount in [true, false]) {
    testWidgets('家庭删除确认期间切换账号=$switchAccount', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final service = _FakeFamilyService(
        memberResponse: {},
        familyResult: _namedFamily('家庭'),
      );
      final container = _container(service);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: FamilyScreen()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.longPress(find.text('小宝'));
      await tester.pumpAndSettle();
      expect(find.text('确认删除「小宝」吗？'), findsOneWidget);
      expect(find.textContaining('无法恢复'), findsOneWidget);
      expect(find.text('删除'), findsOneWidget);
      if (switchAccount) {
        final auth = container.read(authProvider.notifier) as _FakeAuthNotifier;
        auth.switchTo(8, 77);
        auth.switchTo(1, 99);
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(service.deletedMembers, switchAccount ? isEmpty : [2]);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });
  }

  testWidgets('家庭首页首次打开只读一次家庭和一次任务，同步宠物不会重复请求', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final client = _FakeApiClient();
    final requests = <RequestOptions>[];
    client.dio.interceptors
      ..clear()
      ..add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            requests.add(request);
            handler.resolve(
              Response(
                requestOptions: request,
                data: switch (request.path) {
                  '/api/families/99' => {
                    'name': '小家',
                    'members': members,
                    'pets': [pet],
                  },
                  '/api/families/99/members' => members,
                  '/api/families/99/pets' => [pet],
                  '/api/families/77' => {
                    'name': '空房间',
                    'members': [],
                    'pets': [],
                  },
                  _ => [],
                },
              ),
            );
          },
        ),
      );
    final container = _container(FamilyService(client), client: client);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: HomeSceneScreen())),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final view = tester.widget<RiverpodAwareGameWidget<HomeSceneGame>>(
      find.byType(RiverpodAwareGameWidget<HomeSceneGame>),
    );
    expect(view.game!.debugPetDetailAvatarAssetPaths().keys, [24]);
    final family = container.read(family_provider.familyProvider);
    expect(family.members.single.pet?.experience, 101);
    expect(
      requests.map((r) => r.path).where((p) => p.startsWith('/api/families/')),
      unorderedEquals(['/api/families/99', '/api/families/99/tasks']),
    );
    expect(
      requests
          .where((r) => r.path.startsWith('/api/families/'))
          .map((r) => r.extra['expectedUserId']),
      everyElement(1),
    );
    requests.clear();
    (container.read(authProvider.notifier) as _FakeAuthNotifier).switchTo(
      8,
      77,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final switched = tester.widget<RiverpodAwareGameWidget<HomeSceneGame>>(
      find.byType(RiverpodAwareGameWidget<HomeSceneGame>),
    );
    expect(switched.game!.debugPetDetailAvatarAssetPaths(), isEmpty);
    expect(container.read(family_provider.familyProvider).familyName, '空房间');
    expect(
      requests.map((r) => r.path).where((p) => p.startsWith('/api/families/')),
      unorderedEquals(['/api/families/77', '/api/families/77/tasks']),
    );
    expect(
      requests
          .where((r) => r.path.startsWith('/api/families/'))
          .map((r) => r.extra['expectedUserId']),
      everyElement(8),
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  test('旧版家庭接口只补查缺少的宠物数据', () async {
    final client = _FakeApiClient();
    final paths = <String>[];
    client.dio.interceptors
      ..clear()
      ..add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            paths.add(request.path);
            handler.resolve(
              Response(
                requestOptions: request,
                data: request.path.endsWith('/pets')
                    ? [pet]
                    : {'name': '小家', 'members': members},
              ),
            );
          },
        ),
      );
    final container = _container(FamilyService(client));
    await container.read(family_provider.familyProvider.notifier).loadFamily();
    expect(paths, ['/api/families/99', '/api/families/99/pets']);
    expect(
      container.read(family_provider.familyProvider).members.single.pet?.name,
      '团团',
    );
  });

  const splitMember = <String, dynamic>{
    'id': 2,
    'nickname': '小松',
    'role': 'child',
    'family_profile': true,
    'pet_id': null,
    'pet_type': null,
    'needs_pet_selection': true,
  };
  for (final (reason, change) in <(String, Map<String, dynamic>)>[
    ('家长', {'id': 1, 'role': 'admin', 'family_profile': false}),
    ('当前账号', {'id': 1}),
    ('其他管理员', {'role': 'admin'}),
    ('独立账号', {'family_profile': false}),
    ('已有成员编号', {'id': 8}),
    ('角色缺失', {'role': null}),
    ('其他家庭', {'family_id': 100}),
    ('宠物状态矛盾', {'pet_id': 23, 'pet_type': 'dog'}),
  ]) {
    test('成员回执指向$reason时待核对，不确认也不发选宠请求', () async {
      final api = _FakeApiClient();
      final writes = <String>[];
      api.dio.interceptors.clear();
      api.dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (r, h) {
            if (r.method == 'GET') {
              h.resolve(
                Response(
                  requestOptions: r,
                  statusCode: 200,
                  data: {
                    'name': '家',
                    'members': [
                      {'id': 8, 'nickname': '其他家人', 'role': 'child'},
                    ],
                    'pets': [],
                  },
                ),
              );
              return;
            }
            writes.add(r.method);
            h.resolve(
              Response(
                requestOptions: r,
                statusCode: 201,
                data: {...splitMember, ...change},
              ),
            );
          },
        ),
      );
      final container = _container(FamilyService(api));
      final family = container.read(family_provider.familyProvider.notifier);
      await Future<void>.delayed(Duration.zero);
      await family.loadFamily();
      var confirmed = false;
      await expectLater(
        family.addMemberWithPet(
          nickname: '小松',
          petType: 'dog',
          petName: '松果',
          submissionId: FamilyService.newSubmissionId(),
          onMemberCreated: (_) => confirmed = true,
        ),
        throwsA(isA<InvalidCreationReceipt>()),
      );
      expect(confirmed, isFalse);
      expect(writes, ['POST']);
    });
  }

  test('家庭成员及名称的每笔写入都绑定操作人账号', () async {
    final client = _FakeApiClient();
    final writes = <RequestOptions>[];
    client.dio.interceptors.clear();
    client.dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          if (request.method != 'GET') writes.add(request);
          handler.resolve(
            Response(
              requestOptions: request,
              statusCode: 200,
              data: <String, dynamic>{
                'id': 2,
                'nickname': '小宝',
                'role': 'child',
                'name': '家',
                'members': [],
                'pets': [],
              },
            ),
          );
        },
      ),
    );
    final container = _container(FamilyService(client));
    final family = container.read(family_provider.familyProvider.notifier);
    await Future<void>.delayed(Duration.zero);
    await family.addMember('小宝');
    await family.addMemberWithPet(
      nickname: '小宝',
      petType: 'cat',
      petName: '团团',
    );
    await family.assignMemberPet(memberId: 2, petType: 'cat', petName: '团团');
    await family.updateMemberAvatar(memberId: 2, avatarUrl: null);
    await family.updateFamilyName('新的家');
    await family.deleteMember(memberId: 2);
    expect(writes, hasLength(7));
    expect(writes.map((r) => r.extra['expectedUserId']), everyElement(1));
  });

  test('同家庭另一账号登录后，旧账号的改名回执不会写入新页面', () async {
    final api = _DelayedFamilyService();
    final container = _container(api);
    final family = container.read(family_provider.familyProvider.notifier);
    await Future<void>.delayed(Duration.zero);
    final old = family.updateFamilyName('旧界面的操作');
    await Future<void>.delayed(Duration.zero);
    (container.read(authProvider.notifier) as _FakeAuthNotifier).switchTo(
      8,
      99,
    );
    final loaded = family.loadFamily();
    api.reads.last.complete(_namedFamily('最近的名字'));
    await loaded;
    final stale = expectLater(old, throwsStateError);
    api.rename.complete({'name': '旧界面的操作'});
    await stale;
    expect(family.state.familyName, '最近的名字');
  });
  test('更新头像后强制重读，刷新期间拿到的旧头像不能覆盖新头像', () async {
    final api = _DelayedFamilyService();
    final family = _notifier(api);
    await Future<void>.delayed(Duration.zero);
    final saving = family.updateMemberAvatar(memberId: 2, avatarUrl: 'new');
    final old = family.loadFamily(reusePending: true);
    api.avatarSaved.complete();
    await Future<void>.delayed(Duration.zero);
    expect(api.reads, hasLength(2));
    api.reads.last.complete(
      _familyResult(
        members: [
          {'id': 2, 'nickname': '小宝', 'avatar_url': 'new'},
        ],
        pets: [],
      ),
    );
    await saving;
    api.reads.first.complete(_namedFamily('旧数据'));
    await old;
    expect(family.state.members.single.avatarUrl, 'new');
  });

  test('头像已保存时，家庭资料刷新失败只记录同步错误', () async {
    final api = _DelayedFamilyService();
    final family = _notifier(api);
    await Future<void>.delayed(Duration.zero);
    final saving = family.updateMemberAvatar(memberId: 2, avatarUrl: 'new');
    api.avatarSaved.complete();
    await Future<void>.delayed(Duration.zero);
    api.reads.single.completeError(StateError('offline'));
    await saving;
    expect(family.state.errorMessage, contains('offline'));
    expect(family.state.loading, isFalse);
  });

  test('成员和宠物都已添加时，刷新失败不会误报写入失败', () async {
    final api = _DelayedFamilyService();
    final family = _notifier(api);
    await Future<void>.delayed(Duration.zero);
    final saving = family.addMemberWithPet(
      nickname: '小宝',
      petType: 'cat',
      petName: '团团',
    );
    api.member.complete({'id': 2, 'nickname': '小宝', 'pet_type': 'cat'});
    await Future<void>.delayed(Duration.zero);
    api.reads.single.completeError(StateError('offline'));
    expect((await saving).id, 2);
    expect(family.state.errorMessage, contains('offline'));
    expect(family.state.loading, isFalse);
  });

  test('本地缓存先写入但存盘失败，重试旧编号也必须先存盘才能发包', () async {
    final storage = _FailingCompletionStorage();
    final client = _FakeApiClient();
    final requests = <RequestOptions>[];
    const target = (accountId: 1, familyId: 99, taskId: 2, memberId: 7);
    client.dio.interceptors
      ..clear()
      ..add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            requests.add(request);
            expect(storage.persisted, request.data['submission_id']);
            handler.reject(
              DioException(
                requestOptions: request,
                type: DioExceptionType.receiveTimeout,
              ),
            );
          },
        ),
      );
    final api = FamilyService(client, preferences: () async => storage);
    await expectLater(api.submitCompletion(target), throwsStateError);
    expect(requests, isEmpty);
    expect(await api.pendingCompletion(target), isNull);
    storage.cached = 'old-attempt';
    for (final throws in [false, true]) {
      storage.throwOnWrite = throws;
      await expectLater(
        api.submitCompletion(target, retrySubmissionId: 'old-attempt'),
        throwsStateError,
      );
      expect(requests, isEmpty);
      expect(storage.persisted, isNull);
    }
    storage.throwOnWrite = false;
    storage.allowWrites = true;
    await expectLater(
      api.submitCompletion(target, retrySubmissionId: 'old-attempt'),
      throwsA(isA<DioException>()),
    );
    expect(requests.single.data['submission_id'], 'old-attempt');
    expect(storage.persisted, 'old-attempt');
  });

  for (final throwOnRemoval in [true, false]) {
    test('清理编号失败仍保留新回执、核对回执和服务端冲突，抛错=$throwOnRemoval', () async {
      final storage = _FailingCompletionStorage()
        ..allowWrites = true
        ..failRemoval = true
        ..throwOnRemoval = throwOnRemoval;
      final client = _FakeApiClient();
      const target = (accountId: 1, familyId: 99, taskId: 2, memberId: 7);
      const receipt = {
        'id': 1,
        'task_id': 2,
        'member_id': 7,
        'status': 'approved',
        'created_at': '2026-12-27T10:00:00Z',
        'task_title': '散步',
        'task_points': 5,
      };
      var requests = 0;
      client.dio.interceptors
        ..clear()
        ..add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              requests++;
              if (requests == 3) {
                handler.reject(
                  DioException(
                    requestOptions: request,
                    type: DioExceptionType.badResponse,
                    response: Response(
                      requestOptions: request,
                      statusCode: 409,
                      data: {'detail': '任务已更新'},
                    ),
                  ),
                );
                return;
              }
              final lookup = request.path.endsWith('/lookup');
              handler.resolve(
                Response(
                  requestOptions: request,
                  statusCode: lookup ? 200 : 201,
                  data: lookup ? {'receipt': receipt} : receipt,
                ),
              );
            },
          ),
        );
      final api = FamilyService(client, preferences: () async => storage);
      final original = await api.submitCompletion(target);
      expect(original.shouldCelebrate, isTrue);
      expect(await api.pendingCompletion(target), isNull);
      // A restart may bring back the ID if platform storage was unavailable.
      storage.cached = storage.persisted;
      final replay = await api.lookupCompletion(target, storage.persisted!);
      expect(replay?.id, original.id);
      expect(replay?.shouldCelebrate, isFalse);
      await expectLater(
        api.submitCompletion(target),
        throwsA(
          isA<DioException>().having(
            (e) => e.response?.statusCode,
            'status',
            409,
          ),
        ),
      );
      expect(requests, 3);
    });
  }

  test('同一成员同一任务的并发打卡只发一次，每次新打卡独立结算', () async {
    SharedPreferences.setMockInitialValues({});
    final client = _FakeApiClient();
    final writes = <RequestOptions>[];
    client.dio.interceptors
      ..clear()
      ..add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            writes.add(request);
            handler.resolve(
              Response(
                requestOptions: request,
                statusCode: 201,
                data: {
                  'id': writes.length,
                  'task_id': 2,
                  'member_id': request.data['member_id'],
                  'status': 'approved',
                  'created_at': '2026-12-27T10:00:00Z',
                  'task_title': '散步',
                  'task_points': request.data['member_id'],
                },
              ),
            );
          },
        ),
      );
    final api = FamilyService(client);
    Future<int> send(int member) async => (await api.submitCompletion((
      accountId: 1,
      familyId: 99,
      memberId: member,
      taskId: 2,
    ))).points;
    final burst = List.generate(100, (_) => send(7));
    expect(await send(8), 8);
    expect(await Future.wait(burst), everyElement(7));
    expect(writes, hasLength(2));
    expect(await send(7), 7);
    expect(writes.map((r) => r.data['submission_id']).toSet(), hasLength(3));
  });

  test('只读核对限定账号家庭与收分人，旧服务器、错人和残缺回执均保留提交编号', () async {
    SharedPreferences.setMockInitialValues({
      'pending_completion_1_99_2_7': 'old',
      'pending_completion_8_99_2_7': 'other',
    });
    const target = (accountId: 1, familyId: 99, taskId: 2, memberId: 7);
    const receipt = {
      'id': 2,
      'task_id': 2,
      'member_id': 7,
      'status': 'approved',
      'created_at': '2026-10-16T11:00:00Z',
      'task_title': '散步',
      'task_points': -5,
    };
    final client = _FakeApiClient();
    final reads = <RequestOptions>[];
    client.dio.interceptors
      ..clear()
      ..add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            reads.add(request);
            if (reads.length == 1) {
              handler.reject(
                DioException(
                  requestOptions: request,
                  response: Response(requestOptions: request, statusCode: 404),
                ),
              );
              return;
            }
            handler.resolve(
              Response(
                requestOptions: request,
                data: switch (reads.length) {
                  2 => <String, dynamic>{},
                  3 => {
                    'receipt': {...receipt, 'member_id': 8},
                  },
                  4 => {
                    'receipt': {...receipt, 'status': 'rejected'},
                  },
                  _ => {'receipt': receipt},
                },
              ),
            );
          },
        ),
      );
    final api = FamilyService(client);
    expect(
      await api.pendingCompletion((
        accountId: 1,
        familyId: 88,
        taskId: 2,
        memberId: 7,
      )),
      isNull,
    );
    for (var attempt = 0; attempt < 4; attempt++) {
      await expectLater(api.lookupCompletion(target, 'old'), throwsA(anything));
      expect(await api.pendingCompletion(target), 'old');
    }
    final old = (await api.lookupCompletion(target, 'old'))!;
    expect(old.points, -5);
    expect(old.isReplay, isTrue);
    expect(await api.pendingCompletion(target), isNull);
    expect(
      await api.pendingCompletion((
        accountId: 8,
        familyId: 99,
        taskId: 2,
        memberId: 7,
      )),
      'other',
    );
    expect(
      reads.map((r) => r.path),
      everyElement('/api/tasks/2/completions/lookup'),
    );
    expect(reads.map((r) => r.extra['expectedUserId']), everyElement(1));
  });

  test('家庭面板和首页共享进行中的读取，失败后可以重试', () async {
    final api = _DelayedFamilyService();
    final family = _notifier(api);
    await Future<void>.delayed(Duration.zero);
    final first = family.loadFamily(reusePending: true);
    final panel = family.loadFamily(reusePending: true);
    expect(api.reads, hasLength(1));
    final checks = [
      expectLater(first, throwsStateError),
      expectLater(panel, throwsStateError),
    ];
    api.reads.single.completeError(StateError('offline'));
    await Future.wait(checks);
    final retry = family.loadFamily(reusePending: true);
    expect(api.reads, hasLength(2));
    api.reads.last.complete(_namedFamily('小家'));
    await retry;
    expect(family.state.familyName, '小家');
  });

  test('二次刷新成功后，一次较早的请求失败不会重新显示错误', () async {
    final api = _DelayedFamilyService();
    final container = _container(api);
    final family = container.read(family_provider.familyProvider.notifier);
    await Future<void>.delayed(Duration.zero);
    final first = family.loadFamily();
    final second = family.loadFamily();
    api.reads[1].complete(_namedFamily('返回成功'));
    await second;
    api.reads[0].completeError(StateError('较早的请求断开'));
    await first;
    expect(family.state.errorMessage, isNull);
    expect(family.state.familyName, '返回成功');
  });
  test('家庭切换会立即清除原成员，迟到的读取无法覆盖当前家庭', () async {
    final api = _DelayedFamilyService();
    final container = _container(api);
    final family = container.read(family_provider.familyProvider.notifier);
    await Future<void>.delayed(Duration.zero);
    final loaded = family.loadFamily();
    api.reads.last.complete(_namedFamily('原来的家'));
    await loaded;
    final old = family.loadFamily();
    final oldRead = api.reads.last;
    final auth = container.read(authProvider.notifier) as _FakeAuthNotifier;
    auth.switchTo(8, 77);
    expect(container.read(family_provider.familyProvider).members, isEmpty);
    expect(container.read(family_provider.familyProvider).familyName, '家庭');
    expect(api.reads, hasLength(3));
    api.reads.last.complete(_namedFamily('现在的家'));
    await Future<void>.delayed(Duration.zero);
    oldRead.complete(_namedFamily('原来的家'));
    await old;
    expect(container.read(family_provider.familyProvider).familyName, '现在的家');
  });

  test('改名成功后，较早的查询可更新成员但不能把名字改回去', () async {
    final api = _DelayedFamilyService();
    final container = _container(api);
    final family = container.read(family_provider.familyProvider.notifier);
    await Future<void>.delayed(Duration.zero);
    final loading = family.loadFamily();
    final renamed = family.updateFamilyName('新名字');
    await Future<void>.delayed(Duration.zero);
    api.rename.complete({'name': '新名字'});
    await renamed;
    api.reads.last.complete(_namedFamily('旧名字'));
    await loading;
    expect(family.state.familyName, '新名字');
    expect(family.state.members, hasLength(1));
  });

  test('分步选宠回执后清单仍在核对，同一成员不可重写且不阻塞其他家人', () async {
    final api = _DelayedFamilyService();
    final family = _notifier(api);
    await Future<void>.delayed(Duration.zero);
    final creating = family.addMemberWithPet(
      nickname: '小宝',
      petType: 'dog',
      petName: '团团',
    );
    api.member.complete({...splitMember, 'nickname': '小宝'});
    await Future<void>.delayed(Duration.zero);
    expect(api.reads, hasLength(1));
    Future<void> assign(int member) =>
        family.assignMemberPet(memberId: member, petType: 'dog', petName: '团团');
    final rejected = expectLater(assign(2), throwsStateError);
    final other = assign(3);
    await Future<void>.delayed(Duration.zero);
    for (final read in api.reads) {
      read.complete(_namedFamily('家'));
    }
    await creating;
    await other;
    await rejected;
    expect(api.assignMemberPetCalls, 2);
    final retry = assign(2);
    await Future<void>.delayed(Duration.zero);
    api.reads.last.complete(_namedFamily('家'));
    await retry;
    expect(api.assignMemberPetCalls, 3);
  });

  test('成员创建在途时刷新发现编号属于其他成员，不可补选宠物', () async {
    final api = _DelayedFamilyService();
    final container = _container(api);
    final family = container.read(family_provider.familyProvider.notifier);
    await Future<void>.delayed(Duration.zero);
    final pending = family.addMemberWithPet(
      nickname: '小松',
      petType: 'dog',
      petName: '松果',
    );
    final reading = family.loadFamily();
    api.reads.single.complete(_namedFamily('家'));
    await reading;
    final outcome = expectLater(
      pending,
      throwsA(isA<InvalidCreationReceipt>()),
    );
    api.member.complete(splitMember);
    await Future<void>.delayed(Duration.zero);
    for (final read in api.reads.where((r) => !r.isCompleted)) {
      read.complete(_namedFamily('家'));
    }
    await outcome;
    expect(api.assignMemberPetCalls, 0);
  });

  for (final revoked in [true, false]) {
    test('成员创建在${revoked ? '失去管理权限' : '换号'}后中断后续宠物分配', () async {
      final api = _DelayedFamilyService();
      final container = _container(api);
      final family = container.read(family_provider.familyProvider.notifier);
      await Future<void>.delayed(Duration.zero);
      final pending = family.addMemberWithPet(
        nickname: '小宝',
        petType: 'cat',
        petName: '团团',
      );
      (container.read(authProvider.notifier) as _FakeAuthNotifier).switchTo(
        revoked ? 1 : 8,
        revoked ? 99 : 77,
        role: revoked ? 'member' : 'admin',
      );
      api.member.complete({'id': 3, 'nickname': '小宝', 'role': 'child'});
      final outcome = expectLater(pending, throwsStateError);
      await Future<void>.delayed(Duration.zero);
      for (final read in api.reads.where((r) => !r.isCompleted)) {
        read.complete(_namedFamily('新的家'));
      }
      await outcome;
      expect(api.assignMemberPetCalls, 0);
      expect(api.reads, hasLength(revoked ? 1 : 0));
    });
  }

  test('addMemberWithPet keeps pet returned by one-step member API', () async {
    final service = _FakeFamilyService(
      memberResponse: const <String, dynamic>{
        'id': 2,
        'nickname': '小宝',
        'role': 'child',
        'points': 0,
        'pet_id': 10,
        'pet_type': 'dog',
        'needs_pet_selection': false,
      },
      familyResult: _familyResult(
        members: const <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 2,
            'nickname': '小宝',
            'role': 'child',
            'points': 0,
            'pet_id': 10,
            'pet_type': 'dog',
            'needs_pet_selection': false,
          },
        ],
        pets: const <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 10,
            'name': '团团',
            'pet_type': 'dog',
            'level': 1,
            'experience': 0,
            'owner_id': 2,
            'family_id': 99,
            'created_at': '2026-05-18T00:00:00Z',
            'level_threshold': 100,
          },
        ],
      ),
    );
    final notifier = _notifier(service);

    final member = await notifier.addMemberWithPet(
      nickname: '小宝',
      petType: 'dog',
      petName: '团团',
    );

    expect(service.addMemberCalls, 1);
    expect(service.assignMemberPetCalls, 0);
    expect(member.petType, 'dog');
    expect(member.pet?.name, '团团');
    expect(notifier.state.members.single.pet?.name, '团团');
  });

  test('addMemberWithPet falls back to assigning pet for split API', () async {
    final service = _FakeFamilyService(
      memberResponse: const <String, dynamic>{
        'id': 2,
        'nickname': '小宝',
        'role': 'child',
        'points': 0,
        'pet_id': null,
        'pet_type': null,
        'needs_pet_selection': true,
      },
      familyResult: _familyResult(
        members: const <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 2,
            'nickname': '小宝',
            'role': 'child',
            'points': 0,
            'pet_id': 10,
            'pet_type': 'rabbit',
            'needs_pet_selection': false,
          },
        ],
        pets: const <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 10,
            'name': '团团',
            'pet_type': 'rabbit',
            'level': 1,
            'experience': 0,
            'owner_id': 2,
            'family_id': 99,
            'created_at': '2026-05-18T00:00:00Z',
            'level_threshold': 100,
          },
        ],
      ),
    );
    final notifier = _notifier(service);

    final member = await notifier.addMemberWithPet(
      nickname: '小宝',
      petType: 'rabbit',
      petName: '团团',
    );

    expect(service.addMemberCalls, 1);
    expect(service.assignMemberPetCalls, 1);
    expect(service.assignedMemberId, 2);
    expect(member.petType, 'rabbit');
    expect(member.pet?.name, '团团');
  });

  test(
    'assignMemberPet refreshes family and binds pet to existing owner',
    () async {
      final service = _FakeFamilyService(
        memberResponse: const <String, dynamic>{
          'id': 2,
          'nickname': '小宝',
          'role': 'child',
          'points': 0,
          'pet_id': null,
          'pet_type': null,
          'needs_pet_selection': true,
        },
        familyResult: _familyResult(
          members: const <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 1,
              'nickname': '家长',
              'role': 'admin',
              'points': 0,
              'pet_id': 20,
              'pet_type': 'cat',
              'needs_pet_selection': false,
            },
          ],
          pets: const <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 20,
              'name': '米米',
              'pet_type': 'cat',
              'level': 1,
              'experience': 0,
              'owner_id': 1,
              'family_id': 99,
              'created_at': '2026-05-18T00:00:00Z',
              'level_threshold': 100,
            },
          ],
        ),
      );
      final notifier = _notifier(service);

      await notifier.assignMemberPet(
        memberId: 1,
        petType: 'cat',
        petName: '团团',
      );

      expect(service.assignMemberPetCalls, 1);
      expect(service.assignedMemberId, 1);
      expect(notifier.state.members.single.petType, 'cat');
      expect(notifier.state.members.single.pet?.name, '米米');
    },
  );

  test('write operations are blocked when trial requires membership', () async {
    final service = _FakeFamilyService(
      memberResponse: const <String, dynamic>{
        'id': 2,
        'nickname': '小宝',
        'role': 'child',
        'points': 0,
        'pet_id': null,
        'pet_type': null,
        'needs_pet_selection': true,
      },
      familyResult: _familyResult(
        members: const <Map<String, dynamic>>[],
        pets: const <Map<String, dynamic>>[],
      ),
    );
    final notifier = _notifier(service, subscriptionAllowed: false);

    await expectLater(
      notifier.addMemberWithPet(nickname: '小宝', petType: 'cat', petName: '团团'),
      throwsA(isA<StateError>()),
    );
    expect(service.addMemberCalls, 0);
    expect(service.assignMemberPetCalls, 0);
  });
}

family_provider.FamilyNotifier _notifier(
  _FakeFamilyService service, {
  bool subscriptionAllowed = true,
}) {
  final container = _container(
    service,
    subscriptionAllowed: subscriptionAllowed,
  );
  return container.read(family_provider.familyProvider.notifier);
}

ProviderContainer _container(
  FamilyService service, {
  bool subscriptionAllowed = true,
  ApiClient? client,
}) {
  final container = ProviderContainer(
    overrides: [
      authProvider.overrideWith(
        (_) => _FakeAuthNotifier(
          AuthState(
            isAuthenticated: true,
            isInitialized: true,
            user: User(
              id: 1,
              publicId: 'A3K9M2',
              phone: '13800000001',
              nickname: '家长',
              role: 'admin',
              familyId: 99,
            ),
          ),
        ),
      ),
      family_provider.familyServiceProvider.overrideWithValue(service),
      if (client != null) apiClientProvider.overrideWithValue(client),
      coreMutationBlockedProvider.overrideWithValue(!subscriptionAllowed),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

FamilyLoadResult _familyResult({
  required List<Map<String, dynamic>> members,
  required List<Map<String, dynamic>> pets,
}) {
  return FamilyLoadResult(
    familyName: 'JJJHA',
    memberMaps: members,
    petMaps: pets,
  );
}

class _FakeFamilyService extends FamilyService {
  _FakeFamilyService({required this.memberResponse, required this.familyResult})
    : super(_FakeApiClient());

  final Map<String, dynamic> memberResponse;
  final FamilyLoadResult familyResult;
  final deletedMembers = <int>[];

  @override
  Future<void> deleteMember({
    required int accountId,
    required int familyId,
    required int memberId,
  }) async {
    deletedMembers.add(memberId);
  }

  int addMemberCalls = 0;
  int assignMemberPetCalls = 0;
  int? assignedMemberId;

  @override
  Future<FamilyLoadResult> fetchFamily(
    int familyId, {
    required int accountId,
  }) async {
    return familyResult;
  }

  @override
  Future<MemberCreationReceipt> addMember({
    required int accountId,
    required int familyId,
    required String nickname,
    String? petType,
    String? petName,
    String? submissionId,
  }) async {
    addMemberCalls += 1;
    expect(familyId, 99);
    expect(nickname, '小宝');
    expect(petType, isNotNull);
    expect(petName, '团团');
    return (member: memberResponse, hasReplayStatus: false);
  }

  @override
  Future<void> assignMemberPet({
    required int accountId,
    required int familyId,
    required int memberId,
    required String petType,
    required String petName,
  }) async {
    assignMemberPetCalls += 1;
    assignedMemberId = memberId;
    expect(familyId, 99);
    expect(petName, '团团');
  }
}

FamilyLoadResult _namedFamily(String name) => FamilyLoadResult(
  familyName: name,
  memberMaps: const [
    {'id': 2, 'nickname': '小宝', 'role': 'child', 'family_profile': true},
  ],
  petMaps: const [],
);

class _DelayedFamilyService extends _FakeFamilyService {
  _DelayedFamilyService()
    : super(memberResponse: {}, familyResult: _namedFamily('家庭'));
  final reads = <Completer<FamilyLoadResult>>[];
  final rename = Completer<Map<String, dynamic>>();
  final avatarSaved = Completer<void>();

  @override
  Future<void> updateMemberAvatar({
    required int accountId,
    required int memberId,
    required String? avatarUrl,
  }) => avatarSaved.future;

  final member = Completer<Map<String, dynamic>>();
  @override
  Future<FamilyLoadResult> fetchFamily(int familyId, {required int accountId}) {
    final read = Completer<FamilyLoadResult>();
    reads.add(read);
    return read.future;
  }

  @override
  Future<Map<String, dynamic>> updateFamily({
    required int accountId,
    required int familyId,
    String? name,
    String? petTitle,
  }) => rename.future;
  @override
  Future<MemberCreationReceipt> addMember({
    required int accountId,
    required int familyId,
    required String nickname,
    String? petType,
    String? petName,
    String? submissionId,
  }) async => (member: await member.future, hasReplayStatus: false);
}

class _FakeAuthNotifier extends AuthNotifier {
  void switchTo(int uid, int familyId, {String role = 'admin'}) {
    state = AuthState(
      isAuthenticated: true,
      isInitialized: true,
      user: User(
        id: uid,
        publicId: 'A11234',
        nickname: '家长',
        role: role,
        familyId: familyId,
      ),
    );
  }

  _FakeAuthNotifier(AuthState initialState)
    : super(_FakeAuthService(), _FakeAppleSignInService(), AuthSessionBus()) {
    state = initialState;
  }
}

class _FakeAppleSignInService extends AppleSignInService {}

class _FakeAuthService extends AuthService {
  _FakeAuthService() : super(_FakeApiClient());

  static final _user = User(
    id: 1,
    publicId: 'A3K9M2',
    phone: '13800000001',
    nickname: '家长',
    role: 'admin',
    familyId: 99,
  );

  @override
  Future<String?> getSavedToken() async => 'token';

  @override
  Future<User> getMe() async => _user;

  // Keep unit tests free of SharedPreferences / platform channels.
  @override
  Future<DateTime?> getTokenExpiresAt() async =>
      DateTime.now().toUtc().add(const Duration(days: 30));

  @override
  Future<void> refreshAccessTokenIfNeeded({DateTime? now}) async {}

  @override
  Future<void> logout() async {}
}

class _FakeApiClient extends ApiClient {
  _FakeApiClient() : super(AuthSessionBus());
}
