import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api_client.dart';
import '../models/pet.dart';
import '../models/task_completion.dart';

/// Keep the HTTP replay signal separate from untrusted JSON fields.
typedef MemberCreationReceipt = ({
  Map<String, dynamic> member,
  bool hasReplayStatus,
});

class FamilyLoadResult {
  const FamilyLoadResult({
    required this.familyName,
    required this.memberMaps,
    required this.petMaps,
    this.supportsCreationReplay = false,
  });

  final String familyName;
  final List<Map<String, dynamic>> memberMaps;
  final List<Map<String, dynamic>> petMaps;
  final bool supportsCreationReplay;
}

/// The server may already have committed this write even though its response
/// could not be read. A retry must keep the original submission ID.
class InvalidCreationReceipt implements Exception {
  const InvalidCreationReceipt();
}

class FamilyService {
  FamilyService(
    this._apiClient, {
    Future<SharedPreferences> Function() preferences =
        SharedPreferences.getInstance,
  }) : _preferences = preferences;

  /// Generate once per draft. A retry cannot tell whether its first POST committed.
  static String newSubmissionId() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  static bool saveUnconfirmed(Object error) {
    if (error is InvalidCreationReceipt) return true;
    if (error is! DioException) return false;
    final status = error.response?.statusCode;
    return status == null ||
        (status >= 200 && status < 300) ||
        status == 408 ||
        status >= 500;
  }

  final ApiClient _apiClient;
  final Future<SharedPreferences> Function() _preferences;
  final _submissions = <CompletionTarget, Future<TaskCompletionReceipt>>{};

  String _pendingPrefix(int accountId, int familyId) =>
      'pending_completion_${accountId}_${familyId}_';

  String _pendingKey(CompletionTarget target) =>
      '${_pendingPrefix(target.accountId, target.familyId)}'
      '${target.taskId}_${target.memberId}';

  Future<String?> pendingCompletion(CompletionTarget target) async =>
      (await _preferences()).getString(_pendingKey(target));

  /// Cleanup must not replace a server receipt or the original refusal.
  Future<void> _clearPending(
    SharedPreferences prefs,
    String key,
    String submissionId,
  ) async {
    try {
      if (prefs.getString(key) != submissionId) return;
      if (!await prefs.remove(key)) debugPrint('本机打卡编号清理失败');
    } catch (error) {
      debugPrint('本机打卡编号清理失败：${error.runtimeType}');
    }
  }

  /// Surface unfinished check-ins on the task board after an app restart.
  Future<Map<int, Set<int>>> pendingRecipients(
    int accountId,
    int familyId,
  ) async {
    final prefs = await _preferences();
    final prefix = _pendingPrefix(accountId, familyId);
    final result = <int, Set<int>>{};
    for (final key in prefs.getKeys()) {
      if (!key.startsWith(prefix)) continue;
      final parts = key.substring(prefix.length).split('_');
      if (parts.length != 2) continue;
      final task = int.tryParse(parts.first);
      final member = int.tryParse(parts.last);
      if (task != null && member != null) {
        (result[task] ??= <int>{}).add(member);
      }
    }
    return result;
  }

  /// A missing or unsupported lookup never discards the old submission ID.
  Future<TaskCompletionReceipt?> lookupCompletion(
    CompletionTarget target,
    String submissionId,
  ) async {
    final prefs = await _preferences();
    final key = _pendingKey(target);
    if (_submissions.containsKey(target) ||
        prefs.getString(key) != submissionId) {
      throw StateError('打卡状态已变化，请重新核对');
    }
    final response = await _apiClient.dio.post(
      '/api/tasks/${target.taskId}/completions/lookup',
      data: {'member_id': target.memberId, 'submission_id': submissionId},
      options: Options(extra: {'expectedUserId': target.accountId}),
    );
    final data = response.data;
    if (data is! Map || !data.containsKey('receipt')) {
      throw const FormatException('暂时无法核对上次结果');
    }
    if (data['receipt'] == null) return null;
    final receipt = TaskCompletionReceipt.fromPayload(
      data['receipt'],
      target,
      isReplay: true,
    );
    await _clearPending(prefs, key, submissionId);
    return receipt;
  }

  Future<TaskCompletionReceipt> submitCompletion(
    CompletionTarget target, {
    FamilyTask? confirmedTask,
    int expectedRecentId = 0,
    String? retrySubmissionId,
  }) {
    return _submissions.putIfAbsent(
      target,
      () => _submit(target, confirmedTask, expectedRecentId, retrySubmissionId)
          .whenComplete(() {
            _submissions.remove(target);
          }),
    );
  }

  Future<TaskCompletionReceipt> _submit(
    CompletionTarget target,
    FamilyTask? confirmedTask,
    int expectedRecentId,
    String? retrySubmissionId,
  ) async {
    final prefs = await _preferences();
    final key = _pendingKey(target);
    var submission = prefs.getString(key);
    // A fresh confirmation must never be consumed by an older check-in.
    if (submission != retrySubmissionId) {
      throw StateError('上次结果待核对');
    }
    submission ??= newSubmissionId();
    // SharedPreferences updates its cache before the platform confirms the write.
    // A retry must persist the same ID again before it can change the balance.
    try {
      if (!await prefs.setString(key, submission)) {
        throw StateError('暂时无法保存本次打卡，请重试');
      }
    } catch (_) {
      if (retrySubmissionId == null) {
        await _clearPending(prefs, key, submission);
      }
      rethrow;
    }
    try {
      final response = await _apiClient.dio.post(
        '/api/tasks/${target.taskId}/completions',
        data: {
          'member_id': target.memberId,
          'submission_id': submission,
          'expected_recent_id': expectedRecentId,
          'expected_title': ?confirmedTask?.title,
          'expected_points': ?confirmedTask?.points,
        },
        options: Options(extra: {'expectedUserId': target.accountId}),
      );
      final receipt = TaskCompletionReceipt.fromPayload(
        response.data,
        target,
        isReplay: response.statusCode != 201,
      );
      await _clearPending(prefs, key, submission);
      return receipt;
    } on DioException catch (error) {
      // Only an explicit refusal settles the outcome of a failed request.
      const refusals = {400, 401, 402, 403, 404, 409, 422};
      if (refusals.contains(error.response?.statusCode)) {
        await _clearPending(prefs, key, submission);
      }
      rethrow;
    }
  }

  Future<Pet?> fetchOwnPet(int accountId, int familyId) async {
    final response = await _apiClient.dio.get<List<dynamic>>(
      '/api/families/$familyId/pets',
      options: Options(extra: {'expectedUserId': accountId}),
    );
    for (final raw in response.data!) {
      final pet = Pet.fromJson(raw as Map<String, dynamic>);
      if (pet.ownerId == accountId) return pet;
    }
    return null;
  }

  Future<FamilyLoadResult> fetchFamily(
    int familyId, {
    required int accountId,
  }) async {
    final path = '/api/families/$familyId';
    final options = Options(extra: {'expectedUserId': accountId});
    final response = await _apiClient.dio.get(path, options: options);
    final family = _extractMap(response.data, fallbackMessage: '家庭信息返回异常');

    // Older servers only embed members. An empty list is already a complete result.
    Future<List<Map<String, dynamic>>> readList(String key) async {
      final payload =
          family[key] ??
          (await _apiClient.dio.get('$path/$key', options: options)).data;
      if (payload is! List) throw StateError('家庭数据返回异常');
      return payload.cast<Map<String, dynamic>>();
    }

    final lists = await Future.wait([readList('members'), readList('pets')]);

    return FamilyLoadResult(
      familyName: _extractFamilyName(family),
      memberMaps: lists[0],
      petMaps: lists[1],
      // Legacy APIs silently ignore submission_id and create a second row.
      supportsCreationReplay:
          family['supports_creation_replay'] == true &&
          (!family.containsKey('id') || family['id'] == familyId),
    );
  }

  static Map<String, dynamic> _creationReceipt(Object? data, int familyId) {
    if (data is! Map ||
        data['id'] is! int ||
        (data['id'] as int) <= 0 ||
        (data.containsKey('family_id') && data['family_id'] != familyId)) {
      throw const InvalidCreationReceipt();
    }
    try {
      return Map<String, dynamic>.from(data);
    } on TypeError {
      throw const InvalidCreationReceipt();
    }
  }

  Future<void> createTask({
    required int accountId,
    required int familyId,
    required String title,
    required int points,
    required String submissionId,
  }) async {
    final response = await _apiClient.dio.post(
      '/api/families/$familyId/tasks',
      data: {'title': title, 'points': points, 'submission_id': submissionId},
      options: Options(extra: {'expectedUserId': accountId}),
    );
    final task = _creationReceipt(response.data, familyId);
    if (task['title'] != title ||
        task['points'] is! int ||
        task['points'] != points ||
        task['is_active'] == false) {
      throw const InvalidCreationReceipt();
    }
  }

  Future<MemberCreationReceipt> addMember({
    required int accountId,
    required int familyId,
    required String nickname,
    String? petType,
    String? petName,
    String? submissionId,
  }) async {
    final data = <String, dynamic>{
      'nickname': nickname,
      'submission_id': ?submissionId,
    };
    if (petType != null && petName != null) {
      data['pet_type'] = petType;
      data['pet_name'] = petName;
    }

    final response = await _apiClient.dio.post(
      '/api/families/$familyId/members',
      data: data,
      options: Options(extra: {'expectedUserId': accountId}),
    );
    final member = _creationReceipt(response.data, familyId);
    if (member['nickname'] != nickname ||
        (member.containsKey('submission_id') &&
            member['submission_id'] != submissionId) ||
        member['id'] == accountId ||
        (member.containsKey('role') && member['role'] != 'child') ||
        (member.containsKey('family_profile') &&
            member['family_profile'] != true)) {
      throw const InvalidCreationReceipt();
    }
    if (petType != null) {
      final type = member['pet_type'];
      final id = member['pet_id'];
      final needsSelection = member['needs_pet_selection'];
      // Missing pet_type alone must never turn a one-step response into
      // another write to a member who may already have a pet.
      final assigned =
          type == petType &&
          id is int &&
          id > 0 &&
          (!member.containsKey('needs_pet_selection') ||
              needsSelection == false);
      final split = type == null && id == null && needsSelection == true;
      final compact =
          !member.containsKey('pet_id') &&
          !member.containsKey('needs_pet_selection') &&
          !member.containsKey('family_profile') &&
          (type == petType || (submissionId == null && type == null));
      if (!assigned && !split && !compact) {
        throw const InvalidCreationReceipt();
      }
    }
    return (
      member: member,
      hasReplayStatus:
          response.statusCode == 200 && submissionId?.isNotEmpty == true,
    );
  }

  Future<void> deleteMember({
    required int accountId,
    required int familyId,
    required int memberId,
  }) async {
    await _apiClient.dio.delete(
      '/api/families/$familyId/members/$memberId',
      options: Options(extra: {'expectedUserId': accountId}),
    );
  }

  Future<void> assignMemberPet({
    required int accountId,
    required int familyId,
    required int memberId,
    required String petType,
    required String petName,
  }) async {
    await _apiClient.dio.put(
      '/api/families/$familyId/members/$memberId/pet',
      data: {'pet_type': petType, 'name': petName},
      options: Options(extra: {'expectedUserId': accountId}),
    );
  }

  Future<void> updateMemberAvatar({
    required int accountId,
    required int memberId,
    required String? avatarUrl,
  }) async {
    await _apiClient.dio.put(
      '/api/users/$memberId',
      data: {'avatar_url': avatarUrl},
      options: Options(extra: {'expectedUserId': accountId}),
    );
  }

  Future<Map<String, dynamic>> updateFamily({
    required int accountId,
    required int familyId,
    String? name,
    String? petTitle,
  }) async {
    final data = <String, dynamic>{};
    if (name != null) {
      data['name'] = name;
    }
    if (petTitle != null) {
      data['pet_title'] = petTitle;
    }

    final response = await _apiClient.dio.put(
      '/api/families/$familyId',
      data: data,
      options: Options(extra: {'expectedUserId': accountId}),
    );
    return _extractMap(response.data, fallbackMessage: '家庭信息返回异常');
  }

  String _extractFamilyName(dynamic payload) {
    if (payload is Map && payload['name'] is String) {
      final name = (payload['name'] as String).trim();
      if (name.isNotEmpty) {
        return name;
      }
    }
    return '家庭';
  }

  Map<String, dynamic> _extractMap(
    dynamic payload, {
    required String fallbackMessage,
  }) {
    if (payload is Map) {
      return Map<String, dynamic>.from(payload);
    }
    throw StateError(fallbackMessage);
  }
}
