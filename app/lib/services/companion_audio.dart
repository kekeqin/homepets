import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

enum CompanionCue { progress, complete, growth, pet, place }

/// A single native voice for short sounds, plus the opt-in garden loop.
/// Never queue an effect behind a network request, user switch or resume.
abstract final class CompanionAudio {
  static const _channel = MethodChannel('pickstarpet/audio');
  static Object? _gardenOwner;
  static int _gardenSession = 0;

  static bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  static bool get foreground {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null || state == AppLifecycleState.resumed;
  }

  static Future<void> _send(String method, bool enabled) async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<void>(method, enabled);
    } on MissingPluginException {
      // Older hosts have no custom audio. They can still show every result.
    } catch (error) {
      debugPrint('伙伴音频设置失败 ${error.runtimeType}');
    }
  }

  static void prepare(bool enabled) => unawaited(_send('prepare', enabled));

  static Future<void> play(CompanionCue cue) async {
    if (!foreground) return;
    try {
      if (supported) {
        try {
          await _channel.invokeMethod<void>('play', cue.name);
          return;
        } on MissingPluginException {
          // Retain the previous basic goal cue on hosts without this player.
        }
      }
      if (foreground && cue != CompanionCue.pet && cue != CompanionCue.place) {
        await SystemSound.play(SystemSoundType.click);
      }
    } catch (error) {
      debugPrint('伙伴音效不可用 ${error.runtimeType}');
    }
  }

  /// A sheet only pauses the track. Turning it off or ending the session
  /// also discards the in-memory playhead, even if the page is already gone.
  static void resetGarden() {
    _gardenSession++;
    final previous = _gardenOwner;
    if (previous != null) garden(previous, false);
    unawaited(_send('resetGarden', true));
  }

  static void garden(Object owner, bool enabled) {
    if (enabled) {
      _gardenOwner = owner;
    } else {
      if (!identical(owner, _gardenOwner)) return;
      _gardenOwner = null;
    }
    unawaited(_send('garden', enabled));
  }
}

/// Exists only on the adopted companion's Today tab. A modal or another
/// navigator covering that tab also pauses the loop.
class GardenMusic extends StatefulWidget {
  const GardenMusic({super.key, required this.enabled, required this.child});

  final bool enabled;
  final Widget child;

  @override
  State<GardenMusic> createState() => _GardenMusicState();
}

class _GardenMusicState extends State<GardenMusic> with WidgetsBindingObserver {
  bool playing = false;
  bool visible = false;
  late int _session;

  @override
  void initState() {
    super.initState();
    _session = CompanionAudio._gardenSession;
    WidgetsBinding.instance.addObserver(this);
  }

  void _sync() {
    // A session can expire in the background, while the old navigator
    // is still mounted and the frame that removes it has not run.
    final desired =
        widget.enabled &&
        _session == CompanionAudio._gardenSession &&
        visible &&
        CompanionAudio.foreground;
    if (playing == desired) return;
    playing = desired;
    CompanionAudio.garden(this, playing);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    visible =
        ModalRoute.isCurrentOf(context) != false &&
        TickerMode.valuesOf(context).enabled;
    _sync();
  }

  @override
  void didUpdateWidget(GardenMusic oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.enabled && widget.enabled) {
      _session = CompanionAudio._gardenSession;
    }
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _sync();

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (playing) CompanionAudio.garden(this, false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
