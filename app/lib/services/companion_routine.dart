import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

final companionRoutineProvider = FutureProvider.autoDispose
    .family<CompanionRoutine, int?>((ref, uid) {
      if (uid == null) return const CompanionRoutine();
      return CompanionRoutine.load(uid);
    });

/// Device-only appearance preferences. Never change the server's settlement day.
@immutable
class CompanionRoutine {
  const CompanionRoutine({
    this.wake = 7 * 60,
    this.bed = 22 * 60,
    this.showStreak = true,
    this.reducedMotion = false,
    this.sound = false,
    this.haptics = false,
  });

  final int wake, bed;
  final bool showStreak, reducedMotion, sound, haptics;
  bool get valid =>
      wake >= 0 && wake < 1440 && bed >= 0 && bed < 1440 && wake != bed;

  bool restingAt(DateTime now) {
    final minute = now.hour * 60 + now.minute;
    if (bed < wake) return minute >= bed && minute < wake;
    return minute >= bed || minute < wake;
  }

  static Future<CompanionRoutine> load(int account) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('companion_routine_$account');
      if (raw == null) return const CompanionRoutine();
      final record = jsonDecode(raw) as Map<String, dynamic>;
      final result = CompanionRoutine(
        wake: record['wake'] as int,
        bed: record['bed'] as int,
        showStreak: record['showStreak'] != false,
        reducedMotion: record['reducedMotion'] == true,
        sound: record['sound'] == true,
        haptics: record['haptics'] == true,
      );
      if (result.valid) return result;
    } catch (error) {
      debugPrint('无法读取作息偏好 ${error.runtimeType}');
    }
    return const CompanionRoutine();
  }

  Future<bool> save(int account) async {
    if (!valid) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      return await prefs.setString(
        'companion_routine_$account',
        jsonEncode({
          'wake': wake,
          'bed': bed,
          'showStreak': showStreak,
          'reducedMotion': reducedMotion,
          'sound': sound,
          'haptics': haptics,
        }),
      );
    } catch (error) {
      debugPrint('无法保存作息偏好 ${error.runtimeType}');
      return false;
    }
  }

  Future<void> acknowledge() async {
    try {
      await Future.wait([
        if (haptics) HapticFeedback.lightImpact(),
        if (sound) SystemSound.play(SystemSoundType.click),
      ]);
    } catch (error) {
      // A system preference or a missing platform channel must never fail a goal.
      debugPrint('本机打卡反馈不可用 ${error.runtimeType}');
    }
  }
}
