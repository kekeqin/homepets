import 'package:flutter/foundation.dart' show debugPrint;
import 'package:shared_preferences/shared_preferences.dart';

enum HomeGuideStep {
  taskSticker,
  familyFrame,
  petArea,
  done;

  String get storageValue => switch (this) {
    HomeGuideStep.taskSticker => 'task_sticker',
    HomeGuideStep.familyFrame => 'family_frame',
    HomeGuideStep.petArea => 'pet_area',
    HomeGuideStep.done => 'done',
  };

  static HomeGuideStep fromStorageValue(String? value) {
    return switch (value) {
      'task_sticker' => HomeGuideStep.taskSticker,
      'family_frame' => HomeGuideStep.familyFrame,
      'pet_area' => HomeGuideStep.petArea,
      'done' => HomeGuideStep.done,
      _ => HomeGuideStep.taskSticker,
    };
  }
}

class HomeGuideProgress {
  const HomeGuideProgress({
    required this.currentStep,
    this.completed = false,
    this.skipped = false,
  });

  final HomeGuideStep currentStep;
  final bool completed;
  final bool skipped;

  bool get shouldShow =>
      !completed && !skipped && currentStep != HomeGuideStep.done;
}

class HomeGuideSnapshot {
  const HomeGuideSnapshot({
    this.canManageMembers = true,
    required this.hasFamilyMembers,
    required this.hasActiveTasks,
    required this.hasCurrentUserPet,
    required this.hasMembersMissingPets,
  });

  final bool canManageMembers;
  final bool hasFamilyMembers;
  final bool hasActiveTasks;
  final bool hasCurrentUserPet;
  final bool hasMembersMissingPets;

  bool get hasFinishedFirstDaySetup =>
      hasFamilyMembers &&
      hasActiveTasks &&
      hasCurrentUserPet &&
      (!canManageMembers || !hasMembersMissingPets);
}

class HomeGuideController {
  HomeGuideController({
    required SharedPreferences preferences,
    required String scopeId,
    this.guideVersion = 4,
  }) : _preferences = preferences,
       _scopeId = scopeId;

  final SharedPreferences _preferences;
  final String _scopeId;
  final int guideVersion;
  final _unsaved = <String, Object>{};

  String get _safeScopeId {
    final safe = _scopeId
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9_]+'), '_')
        .replaceAll(RegExp(r'_+'), '_');
    return safe.isEmpty ? 'anonymous' : safe;
  }

  String get _prefix => 'home_guide_v${guideVersion}_$_safeScopeId';
  String get _completedKey => '${_prefix}_completed';
  String get _skippedKey => '${_prefix}_skipped';
  String get _currentStepKey => '${_prefix}_current_step';
  String get _completionPaywallPendingKey =>
      '${_prefix}_completion_paywall_pending';
  String get _completionPaywallShownKey =>
      '${_prefix}_completion_paywall_shown';

  bool _flag(String key) =>
      _unsaved[key] as bool? ?? _preferences.getBool(key) ?? false;

  // A guide write must never interrupt an action such as a settled check-in.
  // Keep failed writes local to this account's controller for later refreshes.
  Future<void> _save(String key, Object value) async {
    _unsaved[key] = value;
    try {
      final saved = value is bool
          ? await _preferences.setBool(key, value)
          : await _preferences.setString(key, value as String);
      if (!saved) {
        debugPrint('家庭引导进度保存失败');
      } else if (_unsaved[key] == value) {
        _unsaved.remove(key);
      }
    } catch (error) {
      debugPrint('家庭引导进度保存失败：${error.runtimeType}');
    }
  }

  HomeGuideProgress readProgress(HomeGuideSnapshot snapshot) {
    final completed = _flag(_completedKey);
    final skipped = _flag(_skippedKey);
    if (completed || skipped) {
      return HomeGuideProgress(
        currentStep: HomeGuideStep.done,
        completed: completed,
        skipped: skipped,
      );
    }

    final storedStepValue =
        _unsaved[_currentStepKey] as String? ??
        _preferences.getString(_currentStepKey);
    if (storedStepValue == null && snapshot.hasFinishedFirstDaySetup) {
      return const HomeGuideProgress(
        currentStep: HomeGuideStep.done,
        completed: true,
      );
    }

    final storedStep = storedStepValue == null
        ? HomeGuideStep.familyFrame
        : HomeGuideStep.fromStorageValue(storedStepValue);
    final currentStep = _firstAvailableStep(storedStep, snapshot);
    return HomeGuideProgress(currentStep: currentStep);
  }

  Future<HomeGuideProgress> advance(
    HomeGuideStep completedStep,
    HomeGuideSnapshot snapshot,
  ) async {
    final nextStep = _firstAvailableStep(
      _nextStepAfter(completedStep),
      snapshot,
    );
    if (nextStep == HomeGuideStep.done) {
      await markCompleted();
      return const HomeGuideProgress(
        currentStep: HomeGuideStep.done,
        completed: true,
      );
    }

    await _save(_currentStepKey, nextStep.storageValue);
    return HomeGuideProgress(currentStep: nextStep);
  }

  Future<HomeGuideProgress> skip() async {
    await _save(_skippedKey, true);
    await _save(_completionPaywallPendingKey, false);
    await _save(_currentStepKey, HomeGuideStep.done.storageValue);
    return const HomeGuideProgress(
      currentStep: HomeGuideStep.done,
      skipped: true,
    );
  }

  Future<void> markCompleted() async {
    await _save(_completedKey, true);
    await _save(_completionPaywallPendingKey, true);
    await _save(_currentStepKey, HomeGuideStep.done.storageValue);
  }

  bool shouldShowCompletionPaywall() {
    return _flag(_completionPaywallPendingKey) &&
        !_flag(_completionPaywallShownKey);
  }

  Future<void> markCompletionPaywallShown() async {
    await _save(_completionPaywallShownKey, true);
    await _save(_completionPaywallPendingKey, false);
  }

  Future<void> reset() async {
    _unsaved.clear();
    await _preferences.remove(_completedKey);
    await _preferences.remove(_skippedKey);
    await _preferences.remove(_currentStepKey);
    await _preferences.remove(_completionPaywallPendingKey);
    await _preferences.remove(_completionPaywallShownKey);
  }

  HomeGuideStep _firstAvailableStep(
    HomeGuideStep preferred,
    HomeGuideSnapshot snapshot,
  ) {
    // A saved family step may predate a role change. Viewing tasks is always
    // available, even when another member still needs to adopt a pet.
    if (!snapshot.canManageMembers && preferred != HomeGuideStep.done) {
      return HomeGuideStep.taskSticker;
    }

    var step = preferred;
    while (step != HomeGuideStep.done && _shouldSkipStep(step, snapshot)) {
      step = _nextStepAfter(step);
    }
    return step;
  }

  bool _shouldSkipStep(HomeGuideStep step, HomeGuideSnapshot snapshot) {
    return switch (step) {
      HomeGuideStep.taskSticker => snapshot.hasActiveTasks,
      HomeGuideStep.familyFrame => false,
      HomeGuideStep.petArea => !snapshot.hasCurrentUserPet,
      HomeGuideStep.done => true,
    };
  }

  HomeGuideStep _nextStepAfter(HomeGuideStep step) {
    return switch (step) {
      HomeGuideStep.familyFrame => HomeGuideStep.petArea,
      HomeGuideStep.petArea => HomeGuideStep.taskSticker,
      HomeGuideStep.taskSticker => HomeGuideStep.done,
      HomeGuideStep.done => HomeGuideStep.done,
    };
  }
}
