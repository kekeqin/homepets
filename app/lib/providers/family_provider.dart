import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/pet.dart';
import '../screens/family/models/family_member_view_data.dart';
import '../screens/family/models/family_screen_state.dart';
import '../services/family_service.dart';
import 'auth_provider.dart';
import 'subscription_provider.dart';

final familyServiceProvider = Provider<FamilyService>((ref) {
  return FamilyService(ref.read(apiClientProvider));
});

final profilePetProvider = FutureProvider.autoDispose.family<Pet?, (int, int)>(
  (ref, scope) =>
      ref.watch(familyServiceProvider).fetchOwnPet(scope.$1, scope.$2),
);

final familyProvider = StateNotifierProvider<FamilyNotifier, FamilyScreenState>(
  (ref) => FamilyNotifier(ref, ref.read(familyServiceProvider)),
);

typedef _FamilyScope = ({int uid, int family, int generation});

class FamilyNotifier extends StateNotifier<FamilyScreenState> {
  FamilyNotifier(this._ref, this._familyService)
    : super(const FamilyScreenState()) {
    _ref.listen(authProvider.select((s) => (s.user?.id, s.user?.familyId)), (
      _,
      next,
    ) {
      _generation++;
      _pendingLoad = null;
      _nameWrites = Future<void>.value();
      final reload = _hasLoaded && next.$2 != null;
      state = FamilyScreenState(loading: reload, hasFamily: next.$2 != null);
      if (reload) unawaited(refreshInBackground());
    });
  }

  final Ref _ref;
  final FamilyService _familyService;

  int _generation = 0;
  int _loadVersion = 0;
  int _nameRevision = 0;
  bool _hasLoaded = false;
  Future<void> _nameWrites = Future<void>.value();

  _FamilyScope? get _scope {
    final user = _ref.read(authProvider).user;
    final family = user?.familyId;
    return user == null || family == null
        ? null
        : (uid: user.id, family: family, generation: _generation);
  }

  bool _isCurrent(_FamilyScope scope) => mounted && _scope == scope;

  Future<void>? _pendingLoad;

  // Screens opening together can share a read. Explicit refreshes and writes
  // always start a newer request so an older snapshot cannot undo a change.
  Future<void> loadFamily({bool reusePending = false}) {
    final pending = _pendingLoad;
    if (reusePending && pending != null) return pending;
    final next = _loadFamily();
    _pendingLoad = next;
    return next.whenComplete(() {
      if (identical(_pendingLoad, next)) _pendingLoad = null;
    });
  }

  Future<void> refreshInBackground({bool reusePending = false}) async {
    try {
      await loadFamily(reusePending: reusePending);
    } catch (error) {
      // The error is available in state. A read failure must not turn a
      // completed write into a failed operation.
      debugPrint('家庭资料刷新失败：${error.runtimeType}');
    }
  }

  Future<void> _loadFamily() async {
    _hasLoaded = true;
    final load = ++_loadVersion;
    final versionOfName = _nameRevision;
    final scope = _scope;
    if (scope == null) {
      state = state.copyWith(
        loading: false,
        hasFamily: false,
        familyName: '家庭',
        members: const <FamilyMemberViewData>[],
        errorMessage: null,
      );
      return;
    }

    state = state.copyWith(loading: true, hasFamily: true, errorMessage: null);

    try {
      final result = await _familyService.fetchFamily(
        scope.family,
        accountId: scope.uid,
      );
      if (!_isCurrent(scope) || load != _loadVersion) return;
      final pets = result.petMaps.map(Pet.fromJson).toList(growable: false);
      final members = FamilyMemberViewData.listFromDynamic(
        result.memberMaps,
        pets: pets,
      )..sort((a, b) => a.id.compareTo(b.id));

      state = state.copyWith(
        loading: false,
        hasFamily: true,
        familyName: _nameRevision == versionOfName
            ? result.familyName
            : state.familyName,
        members: members,
        errorMessage: null,
      );
    } catch (error) {
      if (!_isCurrent(scope) || load != _loadVersion) return;
      state = state.copyWith(loading: false, errorMessage: error.toString());
      rethrow;
    }
  }

  Future<void> refresh() async {
    await loadFamily();
  }

  Future<FamilyMemberViewData> addMember(String nickname) async {
    final scope = _requireWritableFamily();
    final memberMap = await _familyService.addMember(
      accountId: scope.uid,
      familyId: scope.family,
      nickname: nickname,
    );
    _ensureCurrent(scope);
    return FamilyMemberViewData.fromJson(memberMap);
  }

  Future<FamilyMemberViewData> addMemberWithPet({
    required String nickname,
    required String petType,
    required String petName,
  }) async {
    final scope = _requireWritableFamily();
    final memberMap = await _familyService.addMember(
      accountId: scope.uid,
      familyId: scope.family,
      nickname: nickname,
      petType: petType,
      petName: petName,
    );
    _ensureCurrent(scope);
    var member = FamilyMemberViewData.fromJson(memberMap);

    if (member.petType == null) {
      await _familyService.assignMemberPet(
        accountId: scope.uid,
        familyId: scope.family,
        memberId: member.id,
        petType: petType,
        petName: petName,
      );
    }

    _ensureCurrent(scope);
    await loadFamily();
    _ensureCurrent(scope);
    for (final loadedMember in state.members) {
      if (loadedMember.id == member.id) {
        member = loadedMember;
        break;
      }
    }
    return member;
  }

  Future<void> assignMemberPet({
    required int memberId,
    required String petType,
    required String petName,
  }) async {
    final scope = _requireWritableFamily();
    await _familyService.assignMemberPet(
      accountId: scope.uid,
      familyId: scope.family,
      memberId: memberId,
      petType: petType,
      petName: petName,
    );
    _ensureCurrent(scope);
    await loadFamily();
    _ensureCurrent(scope);
  }

  Future<void> deleteMember({required int memberId}) async {
    final scope = _requireWritableFamily();
    await _familyService.deleteMember(
      accountId: scope.uid,
      familyId: scope.family,
      memberId: memberId,
    );
    _ensureCurrent(scope);
    await loadFamily();
    _ensureCurrent(scope);
  }

  Future<void> updateMemberAvatar({
    required int memberId,
    required String? avatarUrl,
  }) async {
    final scope = _requireWritableFamily();
    await _familyService.updateMemberAvatar(
      accountId: scope.uid,
      memberId: memberId,
      avatarUrl: avatarUrl,
    );
    _ensureCurrent(scope);
    await refreshInBackground();
    _ensureCurrent(scope);
  }

  Future<void> updateFamilyName(String familyName) async {
    final scope = _requireWritableFamily();
    final trimmed = familyName.trim();
    final write = _nameWrites.then((_) async {
      _ensureCurrent(scope);
      final result = await _familyService.updateFamily(
        accountId: scope.uid,
        familyId: scope.family,
        name: trimmed,
      );
      _ensureCurrent(scope);
      _nameRevision++;
      final name = (result['name'] as String?)?.trim();
      state = state.copyWith(
        familyName: name == null || name.isEmpty ? trimmed : name,
        errorMessage: null,
      );
    });
    _nameWrites = write.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    await write;
  }

  void _ensureCurrent(_FamilyScope scope) {
    if (!_isCurrent(scope)) throw StateError('账号或家庭已切换，请重新操作');
  }

  _FamilyScope _requireWritableFamily() {
    if (_ref.read(coreMutationBlockedProvider)) {
      throw StateError('当前家庭处于只读状态');
    }
    final scope = _scope;
    if (scope == null) throw StateError('当前用户还未加入家庭');
    return scope;
  }
}
