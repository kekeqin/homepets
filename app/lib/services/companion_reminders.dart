import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'personal_service.dart' show newPersonalSubmissionId;

part 'goal_reminders.dart';

typedef _ArrivalTarget = ({
  String link,
  String companion,
  int id,
  int returnsAt,
});

class CompanionReminders {
  static const _channel = MethodChannel('pickstarpet/reminders');
  static const _maxArrivalTargets = 8;

  /// A warm tap is a signal only. Resolve its code locally via [takeArrival].
  static void setArrivalListener(VoidCallback? listener) {
    _channel.setMethodCallHandler(
      listener == null
          ? null
          : (call) async {
              if (call.method != 'arrivalTapped') {
                throw MissingPluginException();
              }
              listener();
            },
    );
  }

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
    String? storyLink,
    int? hour,
    int? minute,
  }) async {
    if (!supported) return false;
    return _ordered(id, () async {
      if (arrival != null && !arrival.isAfter(DateTime.now())) return false;
      return await _channel.invokeMethod<bool>('schedule', {
            'id': id,
            'arrival': arrival?.millisecondsSinceEpoch,
            'storyLink': ?storyLink,
            'hour': hour,
            'minute': minute,
          }) ??
          false;
    });
  }

  static Future<bool> openSettings() async {
    if (!supported) return false;
    try {
      return await _channel.invokeMethod<bool>('openSettings', {
            'id': 'permission',
          }) ??
          false;
    } catch (error) {
      debugPrint('无法打开通知设置 ${error.runtimeType}');
      return false;
    }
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

  // Each group retains the original four fields, so previously delivered
  // notifications survive an app update. The newest target comes first.
  static List<_ArrivalTarget> _arrivalTargets(
    SharedPreferences prefs,
    int uid,
  ) {
    final fields = prefs.getStringList('arrival_target_$uid');
    if (fields == null || fields.length % 4 != 0) return [];
    final targets = <_ArrivalTarget>[];
    for (var i = 0; i < fields.length; i += 4) {
      final id = int.tryParse(fields[i + 2]);
      final returnsAt = int.tryParse(fields[i + 3]);
      if (fields[i].isEmpty ||
          fields[i + 1].isEmpty ||
          id == null ||
          id <= 0 ||
          returnsAt == null) {
        continue;
      }
      targets.add((
        link: fields[i],
        companion: fields[i + 1],
        id: id,
        returnsAt: returnsAt,
      ));
    }
    return targets;
  }

  static Future<void> _saveArrivalTargets(
    SharedPreferences prefs,
    int uid,
    List<_ArrivalTarget> targets,
  ) async {
    final key = 'arrival_target_$uid';
    if (targets.isEmpty) {
      await prefs.remove(key);
      return;
    }
    await prefs.setStringList(key, [
      for (final target in targets.take(_maxArrivalTargets)) ...[
        target.link,
        target.companion,
        target.id.toString(),
        target.returnsAt.toString(),
      ],
    ]);
  }

  static Future<bool> setArrival(
    int uid, {
    required bool enabled,
    DateTime? arrival,
    String? companionId,
    int? journeyId,
    required bool Function() stillOwner,
  }) => _ordered(_accountQueue, () async {
    final prefs = await SharedPreferences.getInstance();
    if (!stillOwner() || prefs.getBool('paused_$uid') == true) return false;
    final key = 'arrival_$uid';
    final timeKey = 'return_time_$uid';
    final now = DateTime.now();
    final previous = enabled ? _arrivalTargets(prefs, uid) : <_ArrivalTarget>[];
    // Replacing the pending alarm must not invalidate an earlier notification
    // that's already in the notification tray.
    final targets = previous
        .where((t) => t.returnsAt <= now.millisecondsSinceEpoch)
        .toList();
    if (enabled && arrival != null && arrival.isAfter(now)) {
      final returnsAt = arrival.millisecondsSinceEpoch;
      String? link;
      if (companionId != null &&
          companionId.isNotEmpty &&
          journeyId != null &&
          journeyId > 0) {
        final existing = previous
            .where(
              (t) =>
                  t.companion == companionId &&
                  t.id == journeyId &&
                  t.returnsAt == returnsAt,
            )
            .firstOrNull;
        link = existing?.link ?? newPersonalSubmissionId();
        targets.insert(0, (
          link: link,
          companion: companionId,
          id: journeyId,
          returnsAt: returnsAt,
        ));
      }
      if (!await schedule(key, arrival: arrival, storyLink: link) &&
          arrival.isAfter(DateTime.now())) {
        return false;
      }
      await prefs.setString(timeKey, arrival.toUtc().toIso8601String());
    } else {
      if (!enabled) await cancel(key);
      await prefs.remove(timeKey);
    }
    await _saveArrivalTargets(prefs, uid, targets);
    await prefs.setBool(key, enabled);
    return true;
  });

  /// A notification carries only a one-time local code. Never accept a user or
  /// journey identifier supplied by an external launch intent as a destination.
  static Future<({int id, int returnsAt})?> takeArrival(
    int uid,
    String? companionId,
  ) async {
    if (!supported) return null;
    try {
      // A platform launch callback can arrive late. Don't block sign-out or
      // the user's reminder changes while waiting for it.
      final link = await _channel.invokeMethod<Object?>('takeArrival', {
        'id': 'arrival_$uid',
      });
      if (link is! String || link.isEmpty) return null;
      return await _ordered(_accountQueue, () async {
        final prefs = await SharedPreferences.getInstance();
        final targets = _arrivalTargets(prefs, uid);
        final target = targets.where((t) => t.link == link).firstOrNull;
        if (target == null) return null;
        targets.removeWhere((t) => t.link == link);
        await _saveArrivalTargets(prefs, uid, targets);
        if (companionId != target.companion ||
            prefs.getBool('arrival_$uid') == false ||
            prefs.getBool('paused_$uid') == true) {
          return null;
        }
        return (id: target.id, returnsAt: target.returnsAt);
      });
    } on MissingPluginException {
      return null;
    } catch (error) {
      debugPrint('无法定位归来提醒 ${error.runtimeType}');
      return null;
    }
  }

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
        'arrival_target_$uid',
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
          final target = _arrivalTargets(prefs, uid)
              .where((t) => t.returnsAt == arrival.millisecondsSinceEpoch)
              .firstOrNull;
          await schedule(
            'arrival_$uid',
            arrival: arrival,
            storyLink: target?.link,
          );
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
