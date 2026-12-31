import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/auth_provider.dart';
import 'personal_input.dart';

export 'personal_input.dart';

typedef Json = Map<String, dynamic>;

String newPersonalSubmissionId() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

typedef JournalSnapshot = ({List<Json> entries, String? key});
final personalServiceProvider = Provider((ref) {
  // An open journal or confirmation dialog may hold this service across login.
  final account = ref.watch(authProvider.select((s) => s.user?.id));
  return PersonalService(
    ref.watch(apiClientProvider).dio,
    owner: () => account ?? (throw StateError('请先登录')),
  );
});
final personalHomeProvider = FutureProvider.autoDispose.family<Json, int?>((
  ref,
  account,
) {
  final api = ref.watch(personalServiceProvider);
  if (account != ref.read(authProvider).user?.id) {
    throw StateError('账号已切换，请重新操作');
  }
  return api.home();
});

class PersonalService {
  PersonalService(this.dio, {this.owner});
  final int? Function()? owner;
  final Dio dio;
  Options options([
    String? proof,
    String? day,
    String? journalKey,
    String? companionId,
  ]) => Options(
    extra: {'expectedUserId': ?owner?.call()},
    headers: {
      'X-Utc-Offset': DateTime.now().timeZoneOffset.inMinutes,
      'X-Journal-Proof': ?proof,
      'X-Journal-Space': ?journalKey,
      'X-Personal-Day': ?day,
      'X-Companion-Id': ?companionId,
    },
  );
  Future<Json> home() async => (await dio.get<Json>(
    '/api/personal',
    queryParameters: {'journey_limit': 12},
    options: options(),
  )).data!;
  Future<Json> archive(int before) async => (await dio.get<Json>(
    '/api/personal/journeys',
    queryParameters: {'before': before},
    options: options(),
  )).data!;
  Future<Json> postForDay(String path, String day, [Json? data]) =>
      _post(path, data, options(null, day));
  Future<Json> postInSpace(
    String companionId,
    String path, {
    Json? data,
    String? day,
  }) => _post(path, data, options(null, day, null, companionId));

  Future<Json> readInSpace(
    String companionId,
    String path, {
    required String day,
    Json? query,
  }) async => (await dio.get<Json>(
    '/api/personal$path',
    queryParameters: query,
    options: options(null, day, null, companionId),
  )).data!;

  Future<Json> putInSpace(
    String companionId,
    String path, {
    required String day,
    required Json data,
  }) async =>
      (await dio.put<Json>(
        '/api/personal$path',
        data: data,
        options: options(null, day, null, companionId),
      )).data ??
      {};
  Future<void> renameCompanion(
    String companionId,
    String previous,
    String name,
  ) async {
    await dio.put(
      '/api/personal/companion/name',
      options: options(),
      data: {
        'companion_id': companionId,
        'previous_name': previous,
        'name': name,
      },
    );
  }

  Future<void> eraseCompanion(String companionId, String proof) async {
    await dio.delete(
      '/api/personal',
      options: options(proof, null, null, companionId),
    );
  }

  Future<Json> post(String path, [Json? data, String? proof]) =>
      _post(path, data, options(proof));
  Future<Json> _post(String path, Json? data, Options requestOptions) async =>
      (await dio.post<Json>(
        '/api/personal$path',
        data: data,
        options: requestOptions,
      )).data!;
  Future<void> editGoal(int id, Json data) async {
    await dio.put('/api/personal/goals/$id', data: data, options: options());
  }

  Future<JournalSnapshot> moods(
    String proof, {
    String? journalKey,
    String? companionId,
  }) async {
    final response = await dio.get<List>(
      '/api/personal/moods',
      options: options(proof, null, journalKey, companionId),
    );
    // Older servers may silently ignore the initiating companion header.
    if (companionId != null &&
        response.headers.value('X-Companion-Id') != companionId) {
      return (entries: const <Json>[], key: null);
    }
    return (
      entries: response.data!.cast<Json>(),
      key: response.headers.value('X-Journal-Space'),
    );
  }

  Future<void> saveMood(String proof, String companionId, Json entry) async {
    await _post('/moods', entry, options(proof, null, null, companionId));
  }

  Future<void> erase(
    String path,
    String proof, {
    String? journalKey,
    String? companionId,
  }) async {
    await dio.delete(
      '/api/personal$path',
      options: options(proof, null, journalKey, companionId),
    );
  }

  Future<String> verify(String method, Json data) async =>
      (await dio.post<Json>(
            '/api/auth/$method?personal=true&journal=true',
            data: data,
            options: options(),
          )).data!['access_token']
          as String;
}

bool isPersonalConflict(Object error) =>
    error is DioException && error.response?.statusCode == 409;

bool isPersonalValidationFailure(Object error) =>
    error is DioException && error.response?.statusCode == 422;

bool isPersonalConnectionFailure(Object? error) =>
    error is DioException &&
    switch (error.type) {
      DioExceptionType.connectionError ||
      DioExceptionType.connectionTimeout ||
      DioExceptionType.sendTimeout ||
      DioExceptionType.receiveTimeout => true,
      _ => false,
    };

/// Parse only known request paths. Never display echoed input or raw
/// validation messages, which can contain private journal text.
String? _validationMessage(Object error, [PersonalInput? field]) {
  if (error is! DioException || error.response?.statusCode != 422) return null;
  final data = error.response?.data;
  final detail = data is Map ? data['detail'] : null;
  if (detail is! List) return null;
  for (final issue in detail) {
    if (issue is! Map) continue;
    final (target, label) = switch (issue['loc']) {
      ['body', 'name'] => (PersonalInput.name, null),
      ['body', 'title'] => (PersonalInput.title, null),
      ['body', 'first_goal', 'title'] => (PersonalInput.title, '第一件小事'),
      ['body', 'area'] ||
      ['body', 'first_goal', 'area'] => (PersonalInput.area, null),
      ['body', 'note'] => (PersonalInput.note, null),
      _ => (null, null),
    };
    if (target == null || (field != null && target != field)) continue;
    return target.message(issue['type'], label: label);
  }
  return null;
}

String? personalFieldError(Object error, PersonalInput field) =>
    _validationMessage(error, field);

String personalError(Object error) {
  if (error is DioException) {
    final data = error.response?.data;
    final detail = data is Map ? data['detail'] : null;
    if (detail is String && detail.trim().isNotEmpty) return detail;
    if (error.response?.statusCode == 422) {
      return _validationMessage(error) ?? '请检查填写内容后再试。';
    }
    return '连接未成功，请检查网络后重试。';
  }
  return '操作未完成，请再试一次。';
}
