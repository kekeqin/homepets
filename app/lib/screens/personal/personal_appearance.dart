import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/companion_routine.dart';
import 'personal_theme.dart';

/// Changes the reading surfaces above the personal navigator without replacing
/// the current route, dropping a draft or waking the network.
class PersonalAppearance extends StatefulWidget {
  const PersonalAppearance({
    super.key,
    required this.routine,
    required this.child,
    this.now = DateTime.now,
  });

  final CompanionRoutine? routine;
  final Widget child;
  final DateTime Function() now;

  @override
  State<PersonalAppearance> createState() => _PersonalAppearanceState();
}

class _PersonalAppearanceState extends State<PersonalAppearance>
    with WidgetsBindingObserver {
  Timer? _transition;
  bool _night = false;
  bool _active = true;

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    _active =
        binding.lifecycleState == null ||
        binding.lifecycleState == AppLifecycleState.resumed;
    _night = _schedule();
  }

  @override
  void didUpdateWidget(PersonalAppearance oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.routine != widget.routine || oldWidget.now != widget.now) {
      _night = _schedule();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _active = state == AppLifecycleState.resumed;
    if (_active) {
      _refresh();
    } else {
      _transition?.cancel();
    }
  }

  void _refresh() {
    final night = _schedule();
    if (night != _night) setState(() => _night = night);
  }

  bool _schedule() {
    _transition?.cancel();
    final routine = widget.routine;
    if (routine == null || !routine.softNight || !routine.valid) return false;
    final now = widget.now();
    final night = routine.restingAt(now);
    if (_active) {
      final at = night ? routine.wake : routine.bed;
      // Build tomorrow's local time from calendar fields, even if the UTC
      // offset changes overnight. No polling while a reading page is open.
      final day = now.day + (at <= now.hour * 60 + now.minute ? 1 : 0);
      final next = DateTime(now.year, now.month, day, 0, at);
      _transition = Timer(next.difference(now), _refresh);
    }
    return night;
  }

  @override
  void dispose() {
    _transition?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: personalTheme(Theme.of(context), softNight: _night),
    child: _DialogAppearance(
      routine: widget.routine,
      now: widget.now,
      child: widget.child,
    ),
  );
}

// The root navigator is above the personal privacy and deletion pages. Flutter
// captures a fixed Theme when an overlay crosses this boundary. Capture the
// schedule too so open confirmations and code fields can change at bedtime.
class _DialogAppearance extends InheritedTheme {
  const _DialogAppearance({
    required this.routine,
    required this.now,
    required super.child,
  });

  final CompanionRoutine? routine;
  final DateTime Function() now;

  @override
  Widget wrap(BuildContext context, Widget child) =>
      PersonalAppearance(routine: routine, now: now, child: child);

  @override
  bool updateShouldNotify(_DialogAppearance oldWidget) =>
      routine != oldWidget.routine || now != oldWidget.now;
}
