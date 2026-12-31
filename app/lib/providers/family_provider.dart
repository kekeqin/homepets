import 'dart:async';

import 'package:dio/dio.dart';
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
  final _petSelections = <(_FamilyScope, int)>{};

  bool isSelectingPet(int memberId) =>
      _petSelections.contains((_scope, memberId));

  /// Changes on account or family switches, including a switch back.
  int get generation => _generation;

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
      state = const FamilyScreenState(loading: false);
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
        supportsCreationReplay: result.supportsCreationReplay,
        errorMessage: null,
      );
    } catch (error) {
      if (!_isCurrent(scope) || load != _loadVersion) return;
      state = state.copyWith(
        loading: false,
        errorMessage: error.toString(),
        supportsCreationReplay: false,
      );
      rethrow;
    }
  }

  Future<void> refresh() => loadFamily();

  FamilyMemberViewData _createdMember(Map<String, dynamic> body) {
    try {
      return FamilyMemberViewData.fromJson(body);
    } on FormatException {
      throw const InvalidCreationReceipt();
    } on TypeError {
      throw const InvalidCreationReceipt();
    }
  }

  _FamilyScope _requireMemberCreation() {
    final scope = _requireWritableFamily();
    if (_ref.read(authProvider).user?.isAdmin != true) {
      throw StateError('只有家长可以添加成员');
    }
    return scope;
  }

  Future<FamilyMemberViewData> addMember(String nickname) async {
    final scope = _requireMemberCreation();
    final receipt = await _familyService.addMember(
      accountId: scope.uid,
      familyId: scope.family,
      nickname: nickname,
    );
    _ensureCurrent(scope);
    return _createdMember(receipt.member);
  }

  Future<FamilyMemberViewData> addMemberWithPet({
    required String nickname,
    required String petType,
    required String petName,
    String? submissionId,
    bool reusingSubmission = false,
    Set<int>? initialMemberIds,
    bool Function(int memberId)? onMemberCreated,
  }) async {
    final scope = _requireMemberCreation();
    final before = state.members;
    final receipt = await _familyService.addMember(
      accountId: scope.uid,
      familyId: scope.family,
      nickname: nickname,
      petType: petType,
      petName: petName,
      submissionId: submissionId,
    );
    _ensureCurrent(scope);
    final member = _createdMember(receipt.member);
    // HTTP 200 alone cannot turn an existing child with the same nickname
    // into the result of this draft, even on the second or later attempt.
    if ((initialMemberIds?.contains(member.id) ??
        before.any((known) => known.id == member.id))) {
      throw const InvalidCreationReceipt();
    }
    var assignPet = false;
    if (member.petType == null) {
      final previous = before.where((m) => m.id == member.id).firstOrNull;
      final current = state.members.where((m) => m.id == member.id).firstOrNull;
      bool sameChild(FamilyMemberViewData m) =>
          m.nickname == nickname &&
          m.role == 'child' &&
          m.familyProfile != false &&
          m.petId == null &&
          m.petType == null;

      // Only the same pending draft and a replay receipt can reconcile a
      // previously seen child. Never auto-assign a pet to a known member.
      final replay =
          reusingSubmission &&
          receipt.hasReplayStatus &&
          receipt.member['needs_pet_selection'] == true;
      if (member.petId != null ||
          receipt.member['needs_pet_selection'] == false ||
          member.role != 'child' ||
          (previous != null &&
              (!replay || current == null || !sameChild(previous))) ||
          (current != null && !sameChild(current))) {
        throw const InvalidCreationReceipt();
      }
      // Older servers may return 200 even for a first-time split creation.
      assignPet = current == null && !replay;
    }
    if (onMemberCreated != null && !onMemberCreated(member.id)) {
      // A parallel replay already owns the refresh and any legacy pet PUT.
      return state.members.firstWhere(
        (m) => m.id == member.id,
        orElse: () => member,
      );
    }
    // The member already exists even if write access changed during POST.
    // Refresh it in read-only mode and only offer pet selection from its card.
    if (assignPet && !_ref.read(coreMutationBlockedProvider)) {
      _ensureCurrent(scope);
      if (_ref.read(authProvider).user?.isAdmin != true) {
        await _refreshAfterWrite(scope);
        throw StateError('只有家长可以为新成员选择宠物');
      }
      await _assignPetAndRefresh(
        scope,
        member.id,
        petType,
        petName,
        afterCreation: true,
      );
    } else {
      await _refreshAfterWrite(scope);
    }
    return state.members.firstWhere(
      (m) => m.id == member.id,
      orElse: () => member,
    );
  }

  FamilyMemberViewData? _memberWithPet(int memberId) => state.members
      .where(
        (member) =>
            member.id == memberId &&
            (member.pet != null ||
                member.petId != null ||
                member.petType != null),
      )
      .firstOrNull;

  Future<FamilyMemberViewData?> assignMemberPet({
    required int memberId,
    required String petType,
    required String petName,
  }) async {
    final scope = _requireWritableFamily();
    if (_memberWithPet(memberId) != null) {
      throw StateError('这位家人已经有宠物了');
    }
    if (state.errorMessage != null) {
      throw StateError('请先刷新家庭，核对宠物信息');
    }
    await _assignPetAndRefresh(scope, memberId, petType, petName);
    return _memberWithPet(memberId);
  }

  Future<void> _assignPetAndRefresh(
    _FamilyScope scope,
    int memberId,
    String petType,
    String petName, {
    bool afterCreation = false,
  }) async {
    // This guard survives route changes and also covers the read after PUT.
    final target = (scope, memberId);
    if (!_petSelections.add(target)) {
      throw StateError('正在核对宠物，请稍后再试');
    }
    try {
      try {
        await _familyService.assignMemberPet(
          accountId: scope.uid,
          familyId: scope.family,
          memberId: memberId,
          petType: petType,
          petName: petName,
        );
      } catch (error) {
        final conflict =
            error is DioException && error.response?.statusCode == 409;
        if (!afterCreation &&
            !conflict &&
            !FamilyService.saveUnconfirmed(error)) {
          rethrow;
        }
        // The editor may already have been removed by a notification. Keep
        // the lock through the read and trust the pet returned by the list.
        debugPrint('宠物需要核对：${error.runtimeType}');
        await _refreshAfterWrite(scope);
        if (!afterCreation &&
            _memberWithPet(memberId) == null &&
            state.errorMessage == null) {
          rethrow;
        }
        return;
      }
      await _refreshAfterWrite(scope);
    } finally {
      _petSelections.remove(target);
    }
  }

  Future<void> deleteMember({required int memberId}) async {
    final scope = _requireWritableFamily();
    await _familyService.deleteMember(
      accountId: scope.uid,
      familyId: scope.family,
      memberId: memberId,
    );
    await _refreshAfterWrite(scope);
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
    await _refreshAfterWrite(scope);
  }

  Future<void> _refreshAfterWrite(_FamilyScope scope) async {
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
