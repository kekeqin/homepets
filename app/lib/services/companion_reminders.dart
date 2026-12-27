import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

part 'goal_reminders.dart';

class CompanionReminders {
  static const _channel = MethodChannel('pickstarpet/reminders');
  static bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);
  // Sign-out cleanup and subsequent sign-in must also finish in order.
  static const _accountQueue = 'active-account';

  // A permission dialog can outlive logout. Cancel only after any preceding
  // request for the same notification has finished registering with the OS.
  static final _pending = <String, Future<void>>{};

  static Future<T> _ordered<T>(String id, Future<T> Function() action) {
    final result = (_pending[id] ?? Future<void>.value()).then((_) => action());
    final tail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _pending[id] = tail;
    tail.whenComplete(() {
      if (identical(_pending[id], tail)) _pending.remove(id);
    });
    return result;
  }

  static Future<bool> schedule(
    String id, {
    DateTime? arrival,
    int? hour,
    int? minute,
  }) async {
    if (!supported) return false;
    return _ordered(id, () async {
      if (arrival != null && !arrival.isAfter(DateTime.now())) return false;
      return await _channel.invokeMethod<bool>('schedule', {
            'id': id,
            'arrival': arrival?.millisecondsSinceEpoch,
            'hour': hour,
            'minute': minute,
          }) ??
          false;
    });
  }

  static Future<bool> authorized() async =>
      supported &&
      (await _channel.invokeMethod<bool>('status', {'id': 'permission'}) ??
          false);

  static Future<bool> authorize() async =>
      supported &&
      (await _channel.invokeMethod<bool>('authorize', {'id': 'permission'}) ??
          false);

  /// Persist the user's choice in the same operation that updates the OS alarm.
  /// Permission prompts are handled by the foreground UI before entering this queue.
  static Future<bool> setDaily(
    int uid,
    int? minutes,
    bool Function() stillOwner,
  ) => _ordered(_accountQueue, () async {
    final prefs = await SharedPreferences.getInstance();
    if (!stillOwner() || prefs.getBool('paused_$uid') == true) return false;
    final key = 'daily_$uid';
    if (minutes == null) {
      await cancel(key);
      await prefs.remove(key);
    } else {
      if (!await schedule(key, hour: minutes ~/ 60, minute: minutes % 60)) {
        return false;
      }
      await prefs.setInt(key, minutes);
    }
    return true;
  });

  static Future<bool> setArrival(
    int uid, {
    required bool enabled,
    DateTime? arrival,
    required bool Function() stillOwner,
  }) => _ordered(_accountQueue, () async {
    final prefs = await SharedPreferences.getInstance();
    if (!stillOwner() || prefs.getBool('paused_$uid') == true) return false;
    final key = 'arrival_$uid';
    final timeKey = 'return_time_$uid';
    if (enabled && arrival != null && arrival.isAfter(DateTime.now())) {
      if (!await schedule(key, arrival: arrival) &&
          arrival.isAfter(DateTime.now())) {
        return false;
      }
      await prefs.setString(timeKey, arrival.toUtc().toIso8601String());
    } else {
      if (!enabled) await cancel(key);
      await prefs.remove(timeKey);
    }
    await prefs.setBool(key, enabled);
    return true;
  });

  static Future<void> cancelAccount(int uid) async {
    if (!supported) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await Future.wait([
        cancel('arrival_$uid'),
        cancel('daily_$uid'),
        for (final key in _goalKeys(prefs, uid)) cancel(_alarmId(key)),
      ]);
    } on MissingPluginException {
      debugPrint('本机提醒服务不可用');
    } on PlatformException catch (error) {
      debugPrint('无法清理本地提醒 ${error.code}');
    }
  }

  /// A fresh home snapshot is the authority for today's goal status. Never
  /// restart goal alarms from preferences alone on account restoration.
  static Future<void> syncGoals(
    int uid,
    Map<String, dynamic> home,
    bool Function() stillOwner,
  ) async {
    if (!supported) return;
    try {
      await _ordered(_accountQueue, () => _syncGoals(uid, home, stillOwner));
    } catch (error) {
      debugPrint('本机目标提醒同步失败 ${error.runtimeType}');
    }
  }

  static Future<void> suspend(int? uid) async {
    if (!supported) return;
    await _ordered(_accountQueue, () async {
      final prefs = await SharedPreferences.getInstance();
      final current = prefs.getInt('active_reminder_uid');
      final account = uid ?? current;
      if (account != null) await cancelAccount(account);
      if (current == account) await prefs.remove('active_reminder_uid');
    });
  }

  /// Pause is synchronized across devices. Keep the clock and consent choices
  /// intact for when this companion resumes, including after an app restart.
  static Future<void> setPaused(
    int uid,
    bool paused,
    bool Function() stillOwner,
  ) async {
    if (!supported) return;
    final resume = await _ordered(_accountQueue, () async {
      final prefs = await SharedPreferences.getInstance();
      final key = 'paused_$uid';
      if (!stillOwner() || (prefs.getBool(key) ?? false) == paused) {
        return false;
      }
      if (paused) {
        await prefs.setBool(key, true);
        await cancelAccount(uid);
        return false;
      }
      await prefs.remove(key);
      return true;
    });
    if (resume && stillOwner()) await restore(uid, stillOwner);
  }

  static Future<void> forget(int uid, {bool account = false}) async {
    await _ordered(_accountQueue, () async {
      await cancelAccount(uid);
      final prefs = await SharedPreferences.getInstance();
      for (final key in [
        'arrival_$uid',
        'daily_$uid',
        'return_time_$uid',
        'paused_$uid',
        'companion_routine_$uid',
        ..._goalKeys(prefs, uid),
        if (account) 'home_space_$uid',
        if (account && prefs.getInt('active_reminder_uid') == uid)
          'active_reminder_uid',
        if (account)
          ...prefs.getKeys().where(
            (k) => k.startsWith('pending_completion_${uid}_'),
          ),
        if (account)
          ...prefs.getKeys().where(
            (k) => k.startsWith('home_guide_v') && k.contains('_user_${uid}_'),
          ),
      ]) {
        await prefs.remove(key);
      }
    });
  }

  static Future<void> restore(int uid, bool Function() stillSignedIn) async {
    if (!supported) return;
    await _ordered(_accountQueue, () async {
      final prefs = await SharedPreferences.getInstance();
      if (!stillSignedIn()) return;
      final previous = prefs.getInt('active_reminder_uid');
      if (previous != null && previous != uid) await cancelAccount(previous);
      if (!stillSignedIn()) return;
      await prefs.setInt('active_reminder_uid', uid);
      if (prefs.getBool('paused_$uid') == true) {
        await cancelAccount(uid);
        return;
      }
      try {
        final minutes = prefs.getInt('daily_$uid');
        final arrivalKey = 'return_time_$uid';
        final arrival = DateTime.tryParse(prefs.getString(arrivalKey) ?? '');
        final futureArrival =
            arrival != null && arrival.isAfter(DateTime.now());
        if (!futureArrival && prefs.containsKey(arrivalKey)) {
          await prefs.remove(arrivalKey);
        }
        final restoreArrival =
            futureArrival && prefs.getBool('arrival_$uid') == true;
        if (minutes == null && !restoreArrival) return;
        if (!await authorized() || !stillSignedIn()) return;
        if (minutes != null) {
          await schedule(
            'daily_$uid',
            hour: minutes ~/ 60,
            minute: minutes % 60,
          );
        }
        if (restoreArrival && stillSignedIn()) {
          await schedule('arrival_$uid', arrival: arrival);
        }
      } on MissingPluginException {
        debugPrint('本机提醒服务不可用');
      } on PlatformException catch (error) {
        debugPrint('无法恢复本地提醒 ${error.code}');
      } finally {
        if (!stillSignedIn()) await cancelAccount(uid);
      }
    });
  }

  static Future<void> cancel(String id) async {
    if (supported) {
      await _ordered(
        id,
        () => _channel.invokeMethod<void>('cancel', {'id': id}),
      );
    }
  }
}
