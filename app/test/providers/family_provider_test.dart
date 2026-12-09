import 'dart:async';

import 'package:dio/dio.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pickstarpet/core/api_client.dart';
import 'package:pickstarpet/core/auth_session_bus.dart';
import 'package:pickstarpet/models/user.dart';
import 'package:pickstarpet/providers/auth_provider.dart';
import 'package:pickstarpet/providers/family_provider.dart' as family_provider;
import 'package:pickstarpet/providers/subscription_provider.dart';
import 'package:pickstarpet/services/apple_sign_in_service.dart';
import 'package:pickstarpet/services/auth_service.dart';
import 'package:pickstarpet/services/family_service.dart';

void main() {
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

  test('成员添加完成前换号会中断旧家庭的后续宠物分配', () async {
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
      8,
      77,
    );
    api.member.complete({'id': 3, 'nickname': '小宝', 'role': 'child'});
    final outcome = expectLater(pending, throwsStateError);
    await Future<void>.delayed(Duration.zero);
    for (final read in api.reads.where((r) => !r.isCompleted)) {
      read.complete(_namedFamily('新的家'));
    }
    await outcome;
    expect(api.assignMemberPetCalls, 0);
  });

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
  int addMemberCalls = 0;
  int assignMemberPetCalls = 0;
  int? assignedMemberId;

  @override
  Future<FamilyLoadResult> fetchFamily(int familyId) async {
    return familyResult;
  }

  @override
  Future<Map<String, dynamic>> addMember({
    required int accountId,
    required int familyId,
    required String nickname,
    String? petType,
    String? petName,
  }) async {
    addMemberCalls += 1;
    expect(familyId, 99);
    expect(nickname, '小宝');
    expect(petType, isNotNull);
    expect(petName, '团团');
    return memberResponse;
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
    {'id': 2, 'nickname': '小宝', 'role': 'child'},
  ],
  petMaps: const [],
);

class _DelayedFamilyService extends _FakeFamilyService {
  _DelayedFamilyService()
    : super(memberResponse: {}, familyResult: _namedFamily('家庭'));
  final reads = <Completer<FamilyLoadResult>>[];
  final rename = Completer<Map<String, dynamic>>();
  final member = Completer<Map<String, dynamic>>();
  @override
  Future<FamilyLoadResult> fetchFamily(int familyId) {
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
  Future<Map<String, dynamic>> addMember({
    required int accountId,
    required int familyId,
    required String nickname,
    String? petType,
    String? petName,
  }) => member.future;
}

class _FakeAuthNotifier extends AuthNotifier {
  void switchTo(int uid, int familyId) {
    state = AuthState(
      isAuthenticated: true,
      isInitialized: true,
      user: User(
        id: uid,
        publicId: 'A11234',
        nickname: '家长',
        role: 'admin',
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
