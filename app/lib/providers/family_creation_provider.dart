import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../screens/family/models/family_screen_state.dart';
import '../services/family_service.dart';
import 'auth_provider.dart';
import 'family_provider.dart';

/// Creation and subsequent reads can overlap across routes. Only this login
/// and family share unfinished requests, never persisted to preferences.
final familyCreationProvider = ChangeNotifierProvider<FamilyCreations>((ref) {
  ref.watch(
    authProvider.select(
      (state) => (state.isAuthenticated, state.user?.id, state.user?.familyId),
    ),
  );
  return FamilyCreations(readFamily: () => ref.read(familyProvider));
});

enum FamilyCreationChoice { resume, review, another }

class FamilyCreations extends ChangeNotifier {
  FamilyCreations({required FamilyScreenState Function() readFamily})
    : _readFamily = readFamily;

  final FamilyScreenState Function() _readFamily;
  final _pending = <_CreationRequest>{};
  // The first successful draft owns any legacy PUT and the list refresh.
  // A concurrent replay finishing earlier must not release this receipt.
  final _syncingMembers = <FamilyCreationDraft, _CreationRequest>{};
  int? _unseenMemberId;
  bool _active = true;
  int _taskRevision = 0;

  bool get hasPendingTasks => _pending.any((request) => request.isTask);
  int get taskRevision => _taskRevision;
  int? get unseenMemberId => _unseenMemberId;

  /// Keep a receipt across navigation until its card can actually be shown.
  void memberShown(int id) {
    if (!_active || _unseenMemberId != id) return;
    _unseenMemberId = null;
    notifyListeners();
  }

  FamilyCreationDraft draft() => FamilyCreationDraft._(this);

  @override
  void dispose() {
    _active = false;
    _pending.clear();
    _syncingMembers.clear();
    super.dispose();
  }

  void _confirm(_CreationRequest request) {
    if (request.confirmed) return;
    request.confirmed = true;
    if (request.isTask) _taskRevision++;
    // A retry may have edited its details after a timeout. One receipt resolves
    // that ID, never another ID created explicitly for the same content.
    _pending.removeWhere((other) => other.id == request.id);
    notifyListeners();
  }
}

// The original call and a retry can overlap. Share their outcome even if
// navigation removed the original editor while its request was in flight.
class _CreationRequest {
  _CreationRequest(
    this.details,
    this.id,
    FamilyScreenState family,
    _CreationRequest? original,
  ) : replaySupported =
          original?.replaySupported ?? family.supportsCreationReplay,
      initialMemberIds =
          original?.initialMemberIds ??
          Set<int>.unmodifiable(family.members.map((member) => member.id));

  final Record details;
  final String id;
  final bool replaySupported;
  final Set<int> initialMemberIds;
  int inFlight = 0;
  bool uncertain = false;
  bool confirmed = false;
  int? memberId;

  bool get isTask => details is ({String title, int points});
}

/// One draft belongs to one open editor, including validation and retries.
class FamilyCreationDraft {
  FamilyCreationDraft._(FamilyCreations session)
    : _session = session,
      _atOpen = [...session._pending, ...session._syncingMembers.values];

  final FamilyCreations _session;
  // A response can arrive between opening the editor and pressing Save.
  // Keep references, so only successful results remain eligible after removal.
  final List<_CreationRequest> _atOpen;
  _CreationRequest? _offered;
  _CreationRequest? _request;
  String? _id;
  Record? _choseAnotherFor;
  bool _reusingSubmission = false;
  bool _reviewRequested = false;

  bool get reusingSubmission => _reusingSubmission;
  Set<int>? get initialMemberIds => _request?.initialMemberIds;
  bool get reviewRequested => _reviewRequested;

  bool get previousConfirmed => _offered?.confirmed == true;
  bool get previousSupportsReplay => _offered?.replaySupported == true;
  int? get createdMemberId => _request?.memberId;
  _CreationRequest? get _original =>
      _session._pending.where((request) => request.id == _id).firstOrNull;
  bool get unconfirmed => _original != null;

  // An upgrade cannot give an old POST a replay record. A downgrade also
  // makes resending unsafe. Check by ID even after editing the form.
  bool get requiresReview {
    final original = _original;
    return original != null &&
        (!original.replaySupported ||
            !_session._readFamily().supportsCreationReplay);
  }

  /// Some servers assign a pet in a second call. The member POST has already
  /// committed, regardless of the result of that PUT or a subsequent refresh.
  bool memberCreated(int memberId) {
    final request = _request;
    if (!_session._active ||
        request == null ||
        request.isTask ||
        request.confirmed) {
      return false;
    }
    request.memberId = memberId;
    _session._unseenMemberId = memberId;
    _session._syncingMembers[this] = request;
    _session._confirm(request);
    return true;
  }

  Future<bool> submit({
    required Record details,
    required Future<FamilyCreationChoice?> Function() choose,
    required Future<void> Function(String submissionId) write,
  }) async {
    if (!_session._active || requiresReview) return false;
    final matches = _session._pending.where((item) => item.details == details);
    final previous =
        matches.lastOrNull ??
        _atOpen
            .where((item) => item.confirmed && item.details == details)
            .lastOrNull;
    if (previous != null &&
        !matches.any((request) => request.id == _id) &&
        _choseAnotherFor != details) {
      _offered = previous;
      final choice = await choose();
      if (choice == null || !_session._active) return false;
      if (choice == FamilyCreationChoice.review) {
        _id = previous.id;
        _reviewRequested = true;
        return false;
      }
      if (choice == FamilyCreationChoice.resume) {
        _choseAnotherFor = null;
        _id = previous.id;
        if (previous.confirmed) {
          _request = previous;
          return true;
        }
        if (!previous.replaySupported || requiresReview) return false;
      } else {
        _choseAnotherFor = details;
        _id = FamilyService.newSubmissionId();
      }
    }

    final id = _id ??= FamilyService.newSubmissionId();
    final retry = matches.where((item) => item.id == id).firstOrNull;
    _reusingSubmission = retry != null;
    final request =
        retry ??
        _CreationRequest(details, id, _session._readFamily(), _original);
    _request = request;
    _session._pending.add(request);
    request.inFlight++;
    try {
      await write(id);
      if (!_session._active) return false;
      _session._confirm(request);
      return true;
    } catch (error) {
      if (!_session._active) return false;
      if (request.confirmed) return true;
      if (FamilyService.saveUnconfirmed(error)) request.uncertain = true;
      rethrow;
    } finally {
      _session._syncingMembers.remove(this);
      request.inFlight--;
      // Only definite rejections can release an ID without a receipt. Never
      // reinsert a request after a successful parallel call has removed it.
      if (request.inFlight == 0 && !request.uncertain) {
        _session._pending.remove(request);
      }
    }
  }
}
