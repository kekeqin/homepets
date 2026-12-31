import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../models/pet.dart';
import '../../../models/pet_artwork.dart';
import '../models/family_member_view_data.dart';
import 'family_member_card.dart';
import 'family_sprite_slice.dart';

typedef FamilyPetTap = void Function(Pet pet, String? avatarAssetPath);

class FamilyMemberGrid extends StatefulWidget {
  const FamilyMemberGrid({
    super.key,
    required this.members,
    this.focusMemberId,
    required this.entryAnimation,
    required this.canAddMembers,
    required this.onAddMemberTap,
    this.petAvatarAssetPathsById = const <int, String>{},
    this.onPetTap,
    this.onMissingPetTap,
    this.canEditAvatar,
    this.onAvatarEditTap,
    this.updatingAvatarMemberId,
    this.canDeleteMember,
    this.onMemberLongPress,
  });

  static const int maxDisplayMembers = 8;

  final List<FamilyMemberViewData> members;
  final int? focusMemberId;
  final Animation<double> entryAnimation;
  final bool canAddMembers;
  final VoidCallback? onAddMemberTap;
  final Map<int, String> petAvatarAssetPathsById;
  final FamilyPetTap? onPetTap;
  final ValueChanged<FamilyMemberViewData>? onMissingPetTap;
  final bool Function(FamilyMemberViewData member)? canEditAvatar;
  final ValueChanged<FamilyMemberViewData>? onAvatarEditTap;
  final int? updatingAvatarMemberId;
  final bool Function(FamilyMemberViewData member)? canDeleteMember;
  final ValueChanged<FamilyMemberViewData>? onMemberLongPress;

  @override
  State<FamilyMemberGrid> createState() => _FamilyMemberGridState();
}

class _FamilyMemberGridState extends State<FamilyMemberGrid> {
  static const int _visibleSlotCount = 4;

  int _currentPage = 0;
  double _dragDelta = 0;
  bool _movingForward = true;

  int get _slotCount {
    return widget.members.length;
  }

  int get _pageCount {
    final slots = _slotCount;
    if (slots == 0) {
      return 1;
    }
    return (slots / _visibleSlotCount).ceil();
  }

  int? _revealedMemberId;

  @override
  void initState() {
    super.initState();
    _syncPage();
  }

  @override
  void didUpdateWidget(covariant FamilyMemberGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncPage();
  }

  void _syncPage() {
    _currentPage = math.min(_currentPage, _pageCount - 1);
    final id = widget.focusMemberId;
    if (id == null || id == _revealedMemberId) return;
    final index = widget.members.indexWhere((member) => member.id == id);
    // A failed refresh may still show the previous list. Only consume the
    // request once the server's exact member ID can be displayed.
    if (index < 0) return;
    _revealedMemberId = id;
    final page = index ~/ _visibleSlotCount;
    _movingForward = page > _currentPage;
    _currentPage = page;
  }

  String? _petAvatarAssetPathForMember(FamilyMemberViewData member) {
    final pet = member.pet;
    final petType = pet?.petType ?? member.petType;
    if (petType == null) {
      return null;
    }

    final effectivePetId = pet?.id ?? member.petId;
    final providedAssetPath = effectivePetId == null
        ? null
        : widget.petAvatarAssetPathsById[effectivePetId];
    if (providedAssetPath != null) {
      return providedAssetPath;
    }

    final seed = pet?.id ?? member.petId ?? member.id;
    final level = pet?.level ?? 1;
    return defaultGrowthPetDetailAvatarAssetPath(petType, level, seed);
  }

  void _setPage(int page) {
    if (page < 0 || page >= _pageCount || page == _currentPage) {
      return;
    }

    setState(() {
      _movingForward = page > _currentPage;
      _currentPage = page;
    });
  }

  Widget _buildSlot(int slotIndex) {
    final memberIndex = _currentPage * _visibleSlotCount + slotIndex;

    if (widget.members.length == 1 && memberIndex == 1) {
      return _AnimatedMemberCard(
        index: slotIndex,
        entryAnimation: widget.entryAnimation,
        child: _FamilyInviteCard(
          onTap: widget.canAddMembers ? widget.onAddMemberTap : null,
          canAddMembers: widget.canAddMembers,
        ),
      );
    }

    if (memberIndex >= widget.members.length) {
      return const SizedBox.shrink();
    }

    final member = widget.members[memberIndex];
    final short = FamilyMemberCard.shortName(member.nickname);
    final sharesLabel = widget.members.any(
      (other) =>
          other.id != member.id &&
          FamilyMemberCard.shortName(other.nickname) == short,
    );
    final pet = member.pet;
    final petAvatarAssetPath = _petAvatarAssetPathForMember(member);

    return _AnimatedMemberCard(
      index: slotIndex,
      entryAnimation: widget.entryAnimation,
      child: FamilyMemberCard(
        member: member,
        showMemberId: sharesLabel || member.needsIdIn(widget.members),
        displaySlot: memberIndex,
        petAvatarAssetPath: petAvatarAssetPath,
        onPetTap: pet != null
            ? () => widget.onPetTap?.call(pet, petAvatarAssetPath)
            : null,
        onMissingPetTap: pet == null && widget.onMissingPetTap != null
            ? () => widget.onMissingPetTap!.call(member)
            : null,
        onAvatarEditTap:
            (widget.canEditAvatar?.call(member) ?? false) &&
                widget.onAvatarEditTap != null
            ? () => widget.onAvatarEditTap!.call(member)
            : null,
        avatarEditBusy: widget.updatingAvatarMemberId == member.id,
        onLongPress:
            (widget.canDeleteMember?.call(member) ?? false) &&
                widget.onMemberLongPress != null
            ? () => widget.onMemberLongPress!.call(member)
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 430;
        final showPaging = _pageCount > 1;
        final wide =
            constraints.maxWidth >= 300 &&
            constraints.maxHeight < constraints.maxWidth * 0.7;
        // Leave the cards enough width for both pet and name in short frames.
        final arrowsBelow = showPaging && wide && constraints.maxWidth < 480;
        final arrowsBeside = showPaging && !arrowsBelow;
        final sideControlWidth = !arrowsBeside
            ? 0.0
            : compact
            ? 24.0
            : 32.0;
        final sideGap = showPaging && compact ? 3.0 : 6.0;
        final spacing = compact ? 10.0 : 14.0;
        final crossAxisCount = wide && widget.members.length > 2 ? 4 : 2;
        final rows = wide || widget.members.length <= 2 ? 1 : 2;
        final hasBoundedHeight =
            constraints.hasBoundedHeight && constraints.maxHeight.isFinite;
        final footerHeight = !showPaging
            ? 0.0
            : arrowsBelow
            ? 44.0
            : compact || wide
            ? 34.0
            : 40.0;
        final gridWidth =
            (constraints.maxWidth - sideControlWidth * 2 - sideGap * 2)
                .clamp(0.0, constraints.maxWidth)
                .toDouble();
        final availableGridHeight = hasBoundedHeight
            ? (constraints.maxHeight - footerHeight)
                  .clamp(0.0, double.infinity)
                  .toDouble()
            : double.infinity;
        final cardWidth =
            (gridWidth - spacing * (crossAxisCount - 1)) / crossAxisCount;
        final targetCardHeight = math.max(132.0, cardWidth / 0.72);
        final rowGap = spacing * (rows - 1);
        final slotHeight = (availableGridHeight - rowGap) / rows;
        final cardHeight = slotHeight.clamp(116.0, targetCardHeight).toDouble();
        final gridHeight = cardHeight * rows + rowGap;
        final contentHeight = hasBoundedHeight
            ? constraints.maxHeight
            : gridHeight + footerHeight;

        Widget pageArrow({required bool next}) {
          final target = _currentPage + (next ? 1 : -1);
          return SizedBox(
            width: arrowsBelow ? kMinInteractiveDimension : sideControlWidth,
            child: _PageArrowButton(
              key: next
                  ? const Key('family_member_grid_next')
                  : const Key('family_member_grid_prev'),
              enabled: target >= 0 && target < _pageCount,
              flipped: next,
              inFooter: arrowsBelow,
              onTap: () => _setPage(target),
            ),
          );
        }

        final grid = SizedBox(
          width: gridWidth,
          height: gridHeight,
          child: GridView.builder(
            padding: EdgeInsets.zero,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: rows * crossAxisCount,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: crossAxisCount,
              crossAxisSpacing: spacing,
              mainAxisSpacing: spacing,
              childAspectRatio: cardWidth / cardHeight,
            ),
            itemBuilder: (context, index) => _buildSlot(index),
          ),
        );

        return SizedBox(
          height: contentHeight,
          width: double.infinity,
          child: Column(
            children: [
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    if (arrowsBeside) pageArrow(next: false),
                    SizedBox(width: sideGap),
                    Expanded(
                      child: Center(
                        child: GestureDetector(
                          key: const Key('family_member_grid_swipe_area'),
                          behavior: HitTestBehavior.opaque,
                          onHorizontalDragStart: (_) => _dragDelta = 0,
                          onHorizontalDragUpdate: (details) {
                            _dragDelta += details.delta.dx;
                          },
                          onHorizontalDragEnd: (_) {
                            if (_dragDelta <= -36) {
                              _setPage(_currentPage + 1);
                            } else if (_dragDelta >= 36) {
                              _setPage(_currentPage - 1);
                            }
                            _dragDelta = 0;
                          },
                          child: ClipRect(
                            child: MediaQuery.disableAnimationsOf(context)
                                ? Center(child: grid)
                                : AnimatedSwitcher(
                                    duration: const Duration(milliseconds: 260),
                                    switchInCurve: Curves.easeOutCubic,
                                    switchOutCurve: Curves.easeInCubic,
                                    transitionBuilder: (child, animation) {
                                      final childKey = child.key;
                                      final isIncoming =
                                          childKey is ValueKey<int> &&
                                          childKey.value == _currentPage;
                                      final direction = _movingForward
                                          ? 1.0
                                          : -1.0;
                                      final horizontalOffset = isIncoming
                                          ? direction
                                          : -direction;
                                      final offsetAnimation = Tween<Offset>(
                                        begin: Offset(horizontalOffset, 0),
                                        end: Offset.zero,
                                      ).animate(animation);

                                      return SlideTransition(
                                        position: offsetAnimation,
                                        child: child,
                                      );
                                    },
                                    child: KeyedSubtree(
                                      key: ValueKey<int>(_currentPage),
                                      child: Align(
                                        alignment: Alignment.center,
                                        child: grid,
                                      ),
                                    ),
                                  ),
                          ),
                        ),
                      ),
                    ),
                    SizedBox(width: sideGap),
                    if (arrowsBeside) pageArrow(next: true),
                  ],
                ),
              ),
              if (showPaging)
                SizedBox(
                  key: const Key('family_member_grid_page_dots'),
                  height: footerHeight,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (arrowsBelow) pageArrow(next: false),
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: _PageText(
                            currentPage: _currentPage + 1,
                            pageCount: _pageCount,
                          ),
                        ),
                      ),
                      if (arrowsBelow) pageArrow(next: true),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _FamilyInviteCard extends StatelessWidget {
  const _FamilyInviteCard({required this.onTap, required this.canAddMembers});
  final bool canAddMembers;

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final label = enabled
        ? '添加家人'
        : canAddMembers
        ? '刷新后再添加'
        : '请家长添加家人';
    final border = BorderRadius.circular(16);
    return Semantics(
      container: true,
      excludeSemantics: true,
      label: label,
      button: enabled,
      onTap: onTap,
      child: Material(
        color: enabled ? const Color(0xFFFFF6D8) : const Color(0x55FFF8E8),
        shape: RoundedRectangleBorder(
          side: BorderSide(
            color: enabled ? const Color(0xFFA86627) : const Color(0xBDBF8A51),
            width: 1.6,
          ),
          borderRadius: border,
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: border,
          enableFeedback: false,
          child: Padding(
            padding: const EdgeInsets.all(9),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircleAvatar(
                    radius: 32,
                    backgroundColor: enabled
                        ? const Color(0xFFFFCB54)
                        : const Color(0xFFFFE5B9),
                    child: Icon(
                      enabled
                          ? Icons.person_add_alt_1_rounded
                          : Icons.family_restroom_rounded,
                      size: 36,
                      color: const Color(0xFF6B421F),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    label,
                    style: TextStyle(
                      color: const Color(0xFF5B361D),
                      fontWeight: FontWeight.w900,
                      fontSize: enabled ? 20 : 16,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PageArrowButton extends StatelessWidget {
  const _PageArrowButton({
    super.key,
    required this.enabled,
    required this.onTap,
    this.flipped = false,
    required this.inFooter,
  });

  final bool enabled;
  final VoidCallback onTap;
  final bool flipped;
  final bool inFooter;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: flipped ? '下一页' : '上一页',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? onTap : null,
        child: AnimatedOpacity(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 160),
          opacity: enabled ? 1 : 0.34,
          child: SizedBox(
            height: kMinInteractiveDimension,
            child: Transform.scale(
              scale: inFooter ? 0.72 : 1.45,
              child: Transform.scale(
                scaleX: flipped ? -1 : 1,
                child: Image.asset(
                  FamilyPopupAssets.pageArrow,
                  fit: BoxFit.contain,
                  filterQuality: FilterQuality.medium,
                  isAntiAlias: true,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PageText extends StatelessWidget {
  const _PageText({required this.currentPage, required this.pageCount});

  final int currentPage;
  final int pageCount;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Text(
        '$currentPage / $pageCount 页',
        style: const TextStyle(
          color: Color(0xFF3F230D),
          fontSize: 18,
          height: 1,
          fontWeight: FontWeight.w900,
          shadows: [
            Shadow(
              color: Colors.white,
              offset: Offset(0, 1.3),
              blurRadius: 0.2,
            ),
            Shadow(
              color: Color(0x99FFFFFF),
              offset: Offset(1.1, 0),
              blurRadius: 0.2,
            ),
          ],
        ),
      ),
    );
  }
}

class _AnimatedMemberCard extends StatelessWidget {
  const _AnimatedMemberCard({
    required this.index,
    required this.entryAnimation,
    required this.child,
  });

  final int index;
  final Animation<double> entryAnimation;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    final start = (0.14 + index * 0.08).clamp(0.0, 0.82).toDouble();
    final end = (start + 0.28).clamp(0.0, 1.0).toDouble();
    final moveCurve = CurvedAnimation(
      parent: entryAnimation,
      curve: Interval(start, end, curve: Curves.easeOutCubic),
    );
    final fadeCurve = CurvedAnimation(
      parent: entryAnimation,
      curve: Interval(start, end, curve: Curves.easeOut),
    );

    return FadeTransition(
      opacity: fadeCurve,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.08),
          end: Offset.zero,
        ).animate(moveCurve),
        child: child,
      ),
    );
  }
}
