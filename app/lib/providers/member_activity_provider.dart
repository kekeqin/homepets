import 'package:dio/dio.dart' show Options;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'auth_provider.dart';

typedef MemberActivity = ({
  String title,
  int points,
  String? status,
  String createdAt,
});

/// Both family views use the same recent records, scoped to the signed-in member.
final memberActivityProvider = FutureProvider.autoDispose
    .family<List<MemberActivity>, (int, int)>((ref, scope) async {
      final (memberId, familyId) = scope;
      final response = await ref
          .watch(apiClientProvider)
          .dio
          .get<List<dynamic>>(
            '/api/families/$familyId/completions',
            queryParameters: {'mine': true},
            options: Options(extra: {'expectedUserId': memberId}),
          );
      return response.data!
          .cast<Map<String, dynamic>>()
          .where((entry) => entry['member_id'] == memberId)
          .take(10)
          .map(
            (entry) => (
              title: (entry['task_title'] ?? '任务 #${entry['task_id']}')
                  .toString(),
              points: entry['task_points'] as int? ?? 0,
              status: entry['status'] as String?,
              createdAt: (entry['created_at'] ?? '').toString(),
            ),
          )
          .toList(growable: false);
    });
