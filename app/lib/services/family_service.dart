import 'dart:math';

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api_client.dart';
import '../models/pet.dart';

class FamilyLoadResult {
  const FamilyLoadResult({
    required this.familyName,
    required this.memberMaps,
    required this.petMaps,
  });

  final String familyName;
  final List<Map<String, dynamic>> memberMaps;
  final List<Map<String, dynamic>> petMaps;
}

class FamilyService {
  FamilyService(this._apiClient);

  final ApiClient _apiClient;

  /// Keep the same submission on retry if the connection drops after settlement.
  Future<int?> submitCompletion({
    required int accountId,
    required int familyId,
    required int memberId,
    required int taskId,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final key =
        'pending_completion_${accountId}_${familyId}_${taskId}_$memberId';
    var submission = prefs.getString(key);
    if (submission == null) {
      final random = Random.secure();
      submission = List.generate(
        16,
        (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      if (!await prefs.setString(key, submission)) {
        throw StateError('暂时无法保存本次打卡，请重试');
      }
    }
    final response = await _apiClient.dio.post(
      '/api/tasks/$taskId/completions',
      data: {'member_id': memberId, 'submission_id': submission},
      options: Options(extra: {'expectedUserId': accountId}),
    );
    if (prefs.getString(key) == submission) await prefs.remove(key);
    final data = response.data;
    if (data is Map &&
        data['task_title'] is String &&
        data['task_points'] is int) {
      return data['task_points'] as int;
    }
    return null;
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

  Future<FamilyLoadResult> fetchFamily(int familyId) async {
    final responses = await Future.wait<dynamic>([
      _apiClient.dio.get('/api/families/$familyId'),
      _apiClient.dio.get('/api/families/$familyId/members'),
      _apiClient.dio.get('/api/families/$familyId/pets'),
    ]);

    return FamilyLoadResult(
      familyName: _extractFamilyName(responses[0].data),
      memberMaps: _extractMemberMaps(responses[1].data),
      petMaps: _extractMemberMaps(responses[2].data),
    );
  }

  Future<Map<String, dynamic>> addMember({
    required int accountId,
    required int familyId,
    required String nickname,
    String? petType,
    String? petName,
  }) async {
    final data = <String, dynamic>{'nickname': nickname};
    if (petType != null && petName != null) {
      data['pet_type'] = petType;
      data['pet_name'] = petName;
    }

    final response = await _apiClient.dio.post(
      '/api/families/$familyId/members',
      data: data,
      options: Options(extra: {'expectedUserId': accountId}),
    );
    return _extractMap(response.data, fallbackMessage: '成员信息返回异常');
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

  List<Map<String, dynamic>> _extractMemberMaps(dynamic payload) {
    if (payload is! List) {
      return const <Map<String, dynamic>>[];
    }

    final members = <Map<String, dynamic>>[];
    for (final item in payload) {
      if (item is Map) {
        members.add(Map<String, dynamic>.from(item));
      }
    }
    return members;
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
