import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'companion_audio.dart';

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
    this.softNight = false,
    this.sound = false,
    this.interactions = false,
    this.music = false,
    this.haptics = false,
  });

  final int wake, bed;
  final bool softNight;
  final bool showStreak, reducedMotion, sound, haptics, interactions, music;
  bool get valid =>
      wake >= 0 && wake < 1440 && bed >= 0 && bed < 1440 && wake != bed;

  bool restingAt(DateTime now) {
    final minute = now.hour * 60 + now.minute;
    if (bed < wake) return minute >= bed && minute < wake;
    return minute >= bed || minute < wake;
  }

  bool softNightAt(DateTime now) => softNight && valid && restingAt(now);

  // Both Flutter and the host may cache a write before the device confirms
  // it. Never use unconfirmed audio consent on a new route or sign-in.
  static final _writing = <int, Future<bool>>{};
  static final _rejected = <int, String>{};

  static Future<CompanionRoutine> load(
    int account, {
    SharedPreferences? storage,
  }) async {
    try {
      final prefs = storage ?? await SharedPreferences.getInstance();
      while (_writing.containsKey(account)) {
        await _writing[account];
      }
      final rejected = _rejected[account];
      if (rejected != null) await prefs.reload();
      final raw = prefs.getString('companion_routine_$account');
      if (raw == null || raw == rejected) return const CompanionRoutine();
      _rejected.remove(account);
      final record = jsonDecode(raw) as Map<String, dynamic>;
      final result = CompanionRoutine(
        wake: record['wake'] as int,
        bed: record['bed'] as int,
        showStreak: record['showStreak'] != false,
        reducedMotion: record['reducedMotion'] == true,
        softNight: record['softNight'] == true,
        sound: record['sound'] == true,
        interactions: record['interactions'] == true,
        music: record['music'] == true,
        haptics: record['haptics'] == true,
      );
      if (result.valid) return result;
    } catch (error) {
      debugPrint('无法读取作息偏好 ${error.runtimeType}');
    }
    return const CompanionRoutine();
  }

  Future<bool> save(int account, {SharedPreferences? storage}) async {
    if (!valid || _writing.containsKey(account)) return false;
    return _writing[account] = _persist(account, storage).whenComplete(() {
      _writing.remove(account);
    });
  }

  Future<bool> _persist(int account, SharedPreferences? storage) async {
    final key = 'companion_routine_$account';
    final encoded = jsonEncode({
      'wake': wake,
      'bed': bed,
      'showStreak': showStreak,
      'reducedMotion': reducedMotion,
      'softNight': softNight,
      'sound': sound,
      'interactions': interactions,
      'music': music,
      'haptics': haptics,
    });
    try {
      final prefs = storage ?? await SharedPreferences.getInstance();
      final cached = prefs.getString(key);
      final prior = cached == _rejected[account] ? null : cached;
      // Saving a previously confirmed, unchanged record cannot revoke it.
      if (prior == encoded) return true;
      try {
        if (await prefs.setString(key, encoded)) {
          _rejected.remove(account);
          return true;
        }
        debugPrint('本机未能写入作息偏好');
      } catch (error) {
        debugPrint('无法写入作息偏好 ${error.runtimeType}');
      }
      _rejected[account] = encoded;
      // Restore the platform cache too. A subsequent, unrelated write
      // could otherwise persist the rejected draft along with other keys.
      if (prefs.getString(key) == encoded && prior != encoded) {
        if (prior == null) {
          await prefs.remove(key);
        } else {
          await prefs.setString(key, prior);
        }
      }
    } catch (error) {
      debugPrint('无法保存作息偏好 ${error.runtimeType}');
    }
    return false;
  }

  Future<void> acknowledge({bool growth = false, bool partial = false}) async {
    if (!CompanionAudio.foreground) return;
    final cue = growth
        ? CompanionCue.growth
        : partial
        ? CompanionCue.progress
        : CompanionCue.complete;
    try {
      await Future.wait([
        if (haptics) HapticFeedback.lightImpact(),
        if (sound) CompanionAudio.play(cue),
      ]);
    } catch (error) {
      // A system preference or a missing platform channel must never fail a goal.
      debugPrint('本机打卡反馈不可用 ${error.runtimeType}');
    }
  }
}
