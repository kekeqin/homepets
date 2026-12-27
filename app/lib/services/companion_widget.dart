import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Only display codes and an optional trip deadline reach the Android widget.
abstract final class CompanionWidget {
  static const _channel = MethodChannel('pickstarpet/companion_widget');
  static const _coats = {'rose', 'cream', 'peach'};
  static const _states = {'home', 'away', 'story', 'rest'};
  static Future<void> _pending = Future<void>.value();

  static Future<void> update({
    required String coat,
    required String state,
    DateTime? returnsAt,
  }) {
    if (!_coats.contains(coat) || !_states.contains(state)) return clear();
    return _send('update', {
      'coat': coat,
      'state': state,
      if (state == 'away' && returnsAt != null)
        'returnsAtMillis': returnsAt.millisecondsSinceEpoch,
    });
  }

  static Future<void> clear() => _send('clear');

  // A slow update from a previous account must finish before its clear.
  static Future<void> _send(String method, [Map<String, Object>? payload]) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return Future<void>.value();
    }
    return _pending = _pending.then((_) async {
      try {
        await _channel.invokeMethod<void>(method, payload);
      } on MissingPluginException {
        // Older Android builds have no widget channel.
      } catch (error) {
        if (kDebugMode) debugPrint('桌面小组件暂不可用 ${error.runtimeType}');
      }
    });
  }
}
